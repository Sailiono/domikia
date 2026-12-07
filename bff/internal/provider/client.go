package provider

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

var manifestIDRegexp = regexp.MustCompile(`^[a-z0-9][a-z0-9._-]{1,63}$`)

const manifestTTLSec = 300

// VehicleClient talks to an external mobility provider over Domikia Provider Protocol v1.
type VehicleClient struct {
	baseURL      string
	token        string
	pollInterval time.Duration
	sink         VehicleSink
	httpCli      *http.Client
	nowFn        func() int64

	mu                sync.Mutex
	lastSnap          VehicleSnapshot
	manifest          *Manifest
	manifestReady     bool
	manifestFetchedAt int64
	lastError         string
	wakeCh            chan struct{}
}

func NewVehicleClient(baseURL, tokenFile string, pollInterval time.Duration, sink VehicleSink) (*VehicleClient, error) {
	baseURL = strings.TrimRight(strings.TrimSpace(baseURL), "/")
	if baseURL == "" {
		return nil, errors.New("vehicle provider base_url is required")
	}
	if strings.TrimSpace(tokenFile) == "" {
		return nil, errors.New("vehicle provider token_file is required")
	}
	raw, err := os.ReadFile(tokenFile)
	if err != nil {
		return nil, fmt.Errorf("read vehicle provider token file: %w", err)
	}
	tok := strings.TrimSpace(string(raw))
	if tok == "" {
		return nil, errors.New("vehicle provider token is empty")
	}
	return NewVehicleClientWithHTTP(baseURL, tok, pollInterval, sink, &http.Client{
		Timeout: 28 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	})
}

func NewVehicleClientWithHTTP(baseURL, token string, pollInterval time.Duration, sink VehicleSink, httpCli *http.Client) (*VehicleClient, error) {
	baseURL = strings.TrimRight(strings.TrimSpace(baseURL), "/")
	if baseURL == "" {
		return nil, errors.New("vehicle provider base_url is required")
	}
	if strings.TrimSpace(token) == "" {
		return nil, errors.New("vehicle provider token is empty")
	}
	if pollInterval <= 0 {
		pollInterval = 15 * time.Second
	}
	if httpCli == nil {
		httpCli = &http.Client{
			Timeout: 28 * time.Second,
		}
	}
	if httpCli.CheckRedirect == nil {
		httpCli.CheckRedirect = func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		}
	}
	return &VehicleClient{
		baseURL:      baseURL,
		token:        strings.TrimSpace(token),
		pollInterval: pollInterval,
		sink:         sink,
		httpCli:      httpCli,
		nowFn:        func() int64 { return time.Now().Unix() },
		wakeCh:       make(chan struct{}, 1),
	}, nil
}

// Run polls the external mobility provider until ctx exits.
func (c *VehicleClient) Run(ctx context.Context) {
	if _, err := c.FetchManifest(ctx); err != nil {
		log.Printf("vehicle provider manifest fetch notice: %v", err)
	}
	if _, err := c.PollOnce(ctx); err != nil {
		log.Printf("vehicle provider initial poll error: %v", err)
	}
	ticker := time.NewTicker(c.pollInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-c.wakeCh:
			if !c.ManifestReady() {
				if _, err := c.FetchManifest(ctx); err != nil {
					log.Printf("vehicle provider manifest retry notice: %v", err)
				}
			}
			if _, err := c.PollOnce(ctx); err != nil {
				log.Printf("vehicle provider woken poll error: %v", err)
			}
		case <-ticker.C:
			if !c.ManifestReady() {
				if _, err := c.FetchManifest(ctx); err != nil {
					log.Printf("vehicle provider manifest retry notice: %v", err)
				}
			}
			if _, err := c.PollOnce(ctx); err != nil {
				log.Printf("vehicle provider poll error: %v", err)
			}
		}
	}
}

func (c *VehicleClient) invalidateManifest() {
	c.mu.Lock()
	c.manifest = nil
	c.manifestReady = false
	c.manifestFetchedAt = 0
	c.mu.Unlock()
}

func (c *VehicleClient) FetchManifest(ctx context.Context) (*Manifest, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.baseURL+"/v1/manifest", nil)
	if err != nil {
		c.invalidateManifest()
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	resp, err := c.httpCli.Do(req)
	if err != nil {
		c.invalidateManifest()
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		c.invalidateManifest()
		return nil, errors.New("manifest endpoint returned HTTP 404")
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		c.invalidateManifest()
		return nil, fmt.Errorf("manifest endpoint returned HTTP %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, 512*1024+1))
	if err != nil {
		c.invalidateManifest()
		return nil, err
	}
	if len(body) > 512*1024 {
		c.invalidateManifest()
		return nil, errors.New("manifest response exceeds 512 KiB limit")
	}
	m, err := DecodeAndValidateManifest(body, KindTelemetryMobility)
	if err != nil {
		c.invalidateManifest()
		return nil, err
	}
	c.mu.Lock()
	c.manifest = m
	c.manifestReady = true
	c.manifestFetchedAt = c.nowFn()
	c.mu.Unlock()
	return m, nil
}

func isJSONNull(raw []byte) bool {
	return bytes.Equal(bytes.TrimSpace(raw), []byte("null"))
}

func parseStrictJSONInt(raw []byte) (int, bool) {
	s := string(bytes.TrimSpace(raw))
	if s == "" {
		return 0, false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if c == '-' && i == 0 && len(s) > 1 {
			continue
		}
		if c < '0' || c > '9' {
			return 0, false
		}
	}
	v, err := strconv.Atoi(s)
	return v, err == nil
}

func toSchemaFloat(v any) (float64, bool) {
	switch x := v.(type) {
	case float64:
		return x, !math.IsNaN(x) && !math.IsInf(x, 0)
	case int:
		return float64(x), true
	case int64:
		return float64(x), true
	case json.Number:
		f, err := x.Float64()
		return f, err == nil && !math.IsNaN(f) && !math.IsInf(f, 0)
	}
	return 0, false
}

// ValidateParamsSchema ensures capability paramsSchema stays strictly within the executor's enforced JSON Schema subset.
func ValidateParamsSchema(schema map[string]any) error {
	if len(schema) == 0 {
		return nil
	}
	for k := range schema {
		switch k {
		case "type", "title", "description", "required", "properties", "additionalProperties":
		default:
			return fmt.Errorf("unsupported paramsSchema keyword %q", k)
		}
	}
	if rawType, ok := schema["type"]; ok {
		s, isStr := rawType.(string)
		if !isStr || s != "object" {
			return fmt.Errorf("paramsSchema top-level type must be \"object\"")
		}
	}
	for _, metaKey := range []string{"title", "description"} {
		if rawMeta, ok := schema[metaKey]; ok {
			if _, isStr := rawMeta.(string); !isStr {
				return fmt.Errorf("paramsSchema %s must be string", metaKey)
			}
		}
	}
	if rawAddl, ok := schema["additionalProperties"]; ok {
		if _, isBool := rawAddl.(bool); !isBool {
			return errors.New("paramsSchema additionalProperties must be boolean")
		}
	}
	if rawReq, ok := schema["required"]; ok {
		switch list := rawReq.(type) {
		case []any:
			for _, item := range list {
				field, isStr := item.(string)
				if !isStr || strings.TrimSpace(field) == "" {
					return errors.New("paramsSchema required entries must be non-empty strings")
				}
			}
		case []string:
			for _, field := range list {
				if strings.TrimSpace(field) == "" {
					return errors.New("paramsSchema required entries must be non-empty strings")
				}
			}
		default:
			return errors.New("paramsSchema required must be array of strings")
		}
	}
	if rawProps, ok := schema["properties"]; ok {
		props, isMap := rawProps.(map[string]any)
		if !isMap {
			return errors.New("paramsSchema properties must be object")
		}
		for propName, rawRule := range props {
			rule, isRuleMap := rawRule.(map[string]any)
			if !isRuleMap {
				return fmt.Errorf("paramsSchema property %q must be object", propName)
			}
			for rk := range rule {
				switch rk {
				case "type", "title", "description", "enum", "minimum", "maximum":
				default:
					return fmt.Errorf("paramsSchema property %q uses unsupported keyword %q", propName, rk)
				}
			}
			propType := ""
			if rawT, hasT := rule["type"]; hasT {
				s, isStr := rawT.(string)
				if !isStr {
					return fmt.Errorf("paramsSchema property %q type must be string", propName)
				}
				switch s {
				case "boolean", "string", "number", "integer":
					propType = s
				default:
					return fmt.Errorf("paramsSchema property %q unsupported type %q", propName, s)
				}
			}
			for _, metaKey := range []string{"title", "description"} {
				if rawMeta, hasMeta := rule[metaKey]; hasMeta {
					if _, isStr := rawMeta.(string); !isStr {
						return fmt.Errorf("paramsSchema property %q %s must be string", propName, metaKey)
					}
				}
			}
			minVal, hasMin := toSchemaFloat(rule["minimum"])
			if _, minSet := rule["minimum"]; minSet {
				if !hasMin || (propType != "number" && propType != "integer") {
					return fmt.Errorf("paramsSchema property %q minimum requires numeric type", propName)
				}
			}
			maxVal, hasMax := toSchemaFloat(rule["maximum"])
			if _, maxSet := rule["maximum"]; maxSet {
				if !hasMax || (propType != "number" && propType != "integer") {
					return fmt.Errorf("paramsSchema property %q maximum requires numeric type", propName)
				}
			}
			if hasMin && hasMax && minVal > maxVal {
				return fmt.Errorf("paramsSchema property %q minimum exceeds maximum", propName)
			}
			if rawEnum, hasEnum := rule["enum"]; hasEnum {
				enumList, isList := rawEnum.([]any)
				if !isList || len(enumList) == 0 {
					return fmt.Errorf("paramsSchema property %q enum must be non-empty array", propName)
				}
				for _, candidate := range enumList {
					switch candidate.(type) {
					case string, bool:
					default:
						if _, okNum := toSchemaFloat(candidate); !okNum {
							return fmt.Errorf("paramsSchema property %q enum contains non-scalar item", propName)
						}
					}
				}
			}
		}
	}
	return nil
}

// DecodeAndValidateManifest strictly validates raw manifest JSON against provider.schema.json and executor constraints.
func DecodeAndValidateManifest(raw []byte, expectedKind ProviderKind) (*Manifest, error) {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || trimmed[0] != '{' {
		return nil, errors.New("manifest root must be a JSON object")
	}
	var topMap map[string]json.RawMessage
	topDec := json.NewDecoder(bytes.NewReader(trimmed))
	if err := topDec.Decode(&topMap); err != nil {
		return nil, err
	}
	var extra any
	if err := topDec.Decode(&extra); !errors.Is(err, io.EOF) {
		return nil, errors.New("manifest body contains trailing JSON data")
	}
	allowedTop := map[string]bool{
		"schemaVersion": true, "id": true, "name": true, "version": true, "kind": true,
		"description": true, "pollIntervalSec": true, "configSchema": true, "capabilities": true,
	}
	for k, v := range topMap {
		if !allowedTop[k] {
			return nil, fmt.Errorf("manifest contains unknown field %q", k)
		}
		if isJSONNull(v) {
			return nil, fmt.Errorf("manifest field %q must not be null", k)
		}
	}
	for _, reqKey := range []string{"schemaVersion", "id", "name", "version", "kind", "capabilities"} {
		if _, ok := topMap[reqKey]; !ok {
			return nil, fmt.Errorf("manifest missing required field %q", reqKey)
		}
	}
	if sv, ok := parseStrictJSONInt(topMap["schemaVersion"]); !ok || sv != 1 {
		return nil, errors.New("manifest schemaVersion must be integer 1")
	}
	if rawPoll, ok := topMap["pollIntervalSec"]; ok {
		pollSec, okInt := parseStrictJSONInt(rawPoll)
		if !okInt || pollSec < 1 || pollSec > 3600 {
			return nil, errors.New("manifest pollIntervalSec must be integer between 1 and 3600")
		}
	}
	if rawCfgSchema, ok := topMap["configSchema"]; ok {
		if b := bytes.TrimSpace(rawCfgSchema); len(b) == 0 || b[0] != '{' {
			return nil, errors.New("manifest configSchema must be a JSON object")
		}
	}
	capsRaw := bytes.TrimSpace(topMap["capabilities"])
	if len(capsRaw) == 0 || capsRaw[0] != '[' {
		return nil, errors.New("manifest capabilities must be a JSON array")
	}
	var capItems []json.RawMessage
	if err := json.Unmarshal(capsRaw, &capItems); err != nil {
		return nil, err
	}
	allowedCap := map[string]bool{
		"actionId": true, "label": true, "level": true, "confirm": true,
		"requiresPrecondition": true, "paramsSchema": true, "reason": true,
	}
	for idx, rawItem := range capItems {
		itemTrim := bytes.TrimSpace(rawItem)
		if len(itemTrim) == 0 || itemTrim[0] != '{' {
			return nil, fmt.Errorf("manifest capability[%d] must be a JSON object", idx)
		}
		var capMap map[string]json.RawMessage
		if err := json.Unmarshal(itemTrim, &capMap); err != nil {
			return nil, fmt.Errorf("manifest capability[%d] decode error: %w", idx, err)
		}
		for ck, cv := range capMap {
			if !allowedCap[ck] {
				return nil, fmt.Errorf("manifest capability[%d] unknown field %q", idx, ck)
			}
			if isJSONNull(cv) {
				return nil, fmt.Errorf("manifest capability[%d] field %q must not be null", idx, ck)
			}
		}
		for _, reqKey := range []string{"actionId", "label", "level", "confirm"} {
			if _, ok := capMap[reqKey]; !ok {
				return nil, fmt.Errorf("manifest capability[%d] missing required field %q", idx, reqKey)
			}
		}
		if rawPre, ok := capMap["requiresPrecondition"]; ok {
			b := bytes.TrimSpace(rawPre)
			if !bytes.Equal(b, []byte("true")) && !bytes.Equal(b, []byte("false")) {
				return nil, fmt.Errorf("manifest capability[%d] requiresPrecondition must be boolean", idx)
			}
		}
		if rawPS, ok := capMap["paramsSchema"]; ok {
			if b := bytes.TrimSpace(rawPS); len(b) == 0 || b[0] != '{' {
				return nil, fmt.Errorf("manifest capability[%d] paramsSchema must be a JSON object", idx)
			}
		}
	}

	var m Manifest
	dec := json.NewDecoder(bytes.NewReader(trimmed))
	dec.UseNumber()
	dec.DisallowUnknownFields()
	if err := dec.Decode(&m); err != nil {
		return nil, err
	}
	if err := validateManifest(&m, expectedKind); err != nil {
		return nil, err
	}
	return &m, nil
}

// ValidateManifest enforces Domikia Provider Protocol v1 manifest structure and expected kind.
func ValidateManifest(m *Manifest, expectedKind ProviderKind) error {
	return validateManifest(m, expectedKind)
}

func validateManifest(m *Manifest, expectedKind ProviderKind) error {
	if m.SchemaVersion != 1 || !manifestIDRegexp.MatchString(m.ID) {
		return errors.New("manifest invalid schemaVersion or id")
	}
	if strings.TrimSpace(m.Name) == "" || strings.TrimSpace(m.Version) == "" {
		return errors.New("manifest missing name or version")
	}
	switch m.Kind {
	case KindEnergyMeter, KindEnergyEVSE, KindSpaceDevice, KindMediaHub, KindTelemetryMobility:
	default:
		return fmt.Errorf("manifest unknown kind %q", m.Kind)
	}
	if expectedKind != "" && m.Kind != expectedKind {
		return fmt.Errorf("manifest kind %q does not match expected %q", m.Kind, expectedKind)
	}
	if m.PollIntervalSec != nil && (*m.PollIntervalSec < 1 || *m.PollIntervalSec > 3600) {
		return fmt.Errorf("manifest invalid pollIntervalSec %d", *m.PollIntervalSec)
	}
	if m.Capabilities == nil {
		return errors.New("manifest missing capabilities array")
	}
	seen := make(map[string]struct{}, len(m.Capabilities))
	for _, cap := range m.Capabilities {
		if strings.TrimSpace(cap.ActionID) == "" || strings.TrimSpace(cap.Label) == "" {
			return errors.New("manifest capability missing actionId or label")
		}
		if _, dup := seen[cap.ActionID]; dup {
			return fmt.Errorf("manifest duplicate capability %q", cap.ActionID)
		}
		seen[cap.ActionID] = struct{}{}
		switch cap.Level {
		case "L0", "L1", "L2", "L3":
		default:
			return fmt.Errorf("manifest capability %q invalid level %q", cap.ActionID, cap.Level)
		}
		switch cap.Confirm {
		case "none", "slide", "longPress", "page":
		default:
			return fmt.Errorf("manifest capability %q invalid confirm %q", cap.ActionID, cap.Confirm)
		}
		if err := ValidateParamsSchema(cap.ParamsSchema); err != nil {
			return fmt.Errorf("manifest capability %q invalid paramsSchema: %w", cap.ActionID, err)
		}
	}
	return nil
}

// PollOnce fetches GET /v1/state (accepting either StateEnvelope or flat VehicleSnapshot) and notifies sink.
func (c *VehicleClient) PollOnce(ctx context.Context) (VehicleSnapshot, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.baseURL+"/v1/state", nil)
	if err != nil {
		return VehicleSnapshot{}, err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	resp, err := c.httpCli.Do(req)
	if err != nil {
		c.markDisconnected(err.Error())
		return VehicleSnapshot{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		msg := fmt.Sprintf("vehicle provider returned HTTP %d", resp.StatusCode)
		c.markDisconnected(msg)
		return VehicleSnapshot{}, errors.New(msg)
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 2*1024*1024))
	if err != nil {
		c.markDisconnected(err.Error())
		return VehicleSnapshot{}, err
	}
	snap, err := decodeVehicleState(raw, c.nowFn())
	if err != nil {
		c.markDisconnected(err.Error())
		return VehicleSnapshot{}, err
	}

	c.mu.Lock()
	c.lastSnap = snap
	c.lastError = ""
	c.mu.Unlock()
	if c.sink != nil {
		c.sink.OnDirectVehicle(snap)
	}
	return snap, nil
}

func applyMotionKnownFlags(snap *VehicleSnapshot, rawMap map[string]json.RawMessage) {
	if snap.MoveStatus == nil {
		snap.MoveStatusKnown = false
	} else if _, hasKnown := rawMap["moveStatusKnown"]; !hasKnown {
		snap.MoveStatusKnown = true
	}
	if snap.SpeedKmh == nil {
		snap.SpeedKnown = false
	} else if _, hasKnown := rawMap["speedKnown"]; !hasKnown {
		snap.SpeedKnown = true
	}
	if snap.Gear == nil {
		snap.GearKnown = false
	} else if _, hasKnown := rawMap["gearKnown"]; !hasKnown {
		snap.GearKnown = true
	}
}

func decodeVehicleState(raw []byte, _ int64) (VehicleSnapshot, error) {
	var env StateEnvelope
	if err := json.Unmarshal(raw, &env); err == nil && len(bytes.TrimSpace(env.Data)) > 0 {
		var snap VehicleSnapshot
		if err := json.Unmarshal(env.Data, &snap); err != nil {
			return VehicleSnapshot{}, err
		}
		var dataMap map[string]json.RawMessage
		_ = json.Unmarshal(env.Data, &dataMap)
		applyMotionKnownFlags(&snap, dataMap)
		snap.Connected = env.Connected
		if env.MeasuredAt != nil {
			if snap.MeasuredAt == nil || *env.MeasuredAt < *snap.MeasuredAt {
				snap.MeasuredAt = env.MeasuredAt
			}
		}
		if env.ObservedAt > 0 {
			snap.ReceivedAt = env.ObservedAt
		} else {
			snap.ReceivedAt = 0
		}
		envRev := strings.TrimSpace(env.StateRev)
		dataRev := strings.TrimSpace(snap.StateRev)
		if envRev != "" && dataRev != "" && envRev != dataRev {
			return VehicleSnapshot{}, fmt.Errorf("conflicting state rev: envelope=%q data=%q", envRev, dataRev)
		}
		if dataRev != "" {
			snap.StateRev = dataRev
		} else {
			snap.StateRev = envRev
		}
		return snap, nil
	}
	var rawMap map[string]json.RawMessage
	if err := json.Unmarshal(raw, &rawMap); err != nil {
		return VehicleSnapshot{}, err
	}
	var snap VehicleSnapshot
	if err := json.Unmarshal(raw, &snap); err != nil {
		return VehicleSnapshot{}, err
	}
	applyMotionKnownFlags(&snap, rawMap)
	if _, hasConnected := rawMap["connected"]; !hasConnected {
		snap.Connected = false
	}
	// Require contract-compliant observedAt; never treat flat receivedAt as an observation clock.
	if env.ObservedAt > 0 {
		snap.ReceivedAt = env.ObservedAt
	} else {
		snap.ReceivedAt = 0
	}
	snap.StateRev = strings.TrimSpace(snap.StateRev)
	return snap, nil
}

func (c *VehicleClient) markDisconnected(errMsg string) {
	c.mu.Lock()
	c.lastSnap.Connected = false
	c.lastError = errMsg
	snap := c.lastSnap
	c.mu.Unlock()
	if c.sink != nil {
		c.sink.OnDirectVehicle(snap)
	}
}

// ExecuteAction dispatches POST /v1/actions/{action} using Domikia Provider Protocol v1.
func (c *VehicleClient) ExecuteAction(ctx context.Context, action string, params map[string]any) error {
	cleanParams := make(map[string]any, len(params))
	idemKey := ""
	expectedStateRev := ""
	for k, v := range params {
		switch k {
		case "_idempotencyKey", "idempotencyKey":
			if s, ok := v.(string); ok && len(s) >= 8 && len(s) <= 128 {
				idemKey = s
			}
		case "_expectedStateRev", "expectedStateRev", "expected_state_rev":
			if s, ok := v.(string); ok {
				expectedStateRev = strings.TrimSpace(s)
			}
		default:
			cleanParams[k] = v
		}
	}
	if idemKey == "" {
		idemKey = newRandomHex(12)
	}
	payload := map[string]any{
		"idempotencyKey": idemKey,
		"params":         cleanParams,
	}
	if expectedStateRev != "" {
		payload["expectedStateRev"] = expectedStateRev
	}
	body, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	endpoint := fmt.Sprintf("%s/v1/actions/%s", c.baseURL, url.PathEscape(action))
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+c.token)
	resp, err := c.httpCli.Do(req)
	if err != nil {
		return &IndeterminateError{Cause: err}
	}
	defer resp.Body.Close()

	var out struct {
		OK        *bool  `json:"ok"`
		Uncertain *bool  `json:"uncertain"`
		Message   string `json:"message"`
		Error     string `json:"error"`
	}
	decErr := json.NewDecoder(io.LimitReader(resp.Body, 128*1024)).Decode(&out)
	if resp.StatusCode == http.StatusGatewayTimeout || resp.StatusCode >= 500 || (out.Uncertain != nil && *out.Uncertain) {
		msg := out.Error
		if msg == "" {
			msg = fmt.Sprintf("provider action %s indeterminate HTTP %d", action, resp.StatusCode)
		}
		return &IndeterminateError{Cause: errors.New(msg)}
	}
	if resp.StatusCode >= 200 && resp.StatusCode < 300 {
		if decErr != nil || out.OK == nil || out.Uncertain == nil {
			return &IndeterminateError{Cause: fmt.Errorf("provider action %s incomplete reply (HTTP %d)", action, resp.StatusCode)}
		}
		if !*out.OK {
			if out.Error != "" {
				return errors.New(out.Error)
			}
			return fmt.Errorf("provider action %s returned ok=false", action)
		}
		select {
		case c.wakeCh <- struct{}{}:
		default:
		}
		return nil
	}
	if out.Error != "" {
		return errors.New(out.Error)
	}
	return fmt.Errorf("provider action %s failed HTTP %d", action, resp.StatusCode)
}

func (c *VehicleClient) ManifestReady() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.manifestReady || c.manifest == nil {
		return false
	}
	return c.nowFn()-c.manifestFetchedAt <= manifestTTLSec
}

func (c *VehicleClient) Manifest() *Manifest {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.manifest == nil {
		return nil
	}
	cp := *c.manifest
	cp.Capabilities = append([]Capability(nil), c.manifest.Capabilities...)
	return &cp
}

func (c *VehicleClient) Status() ProviderStatus {
	c.mu.Lock()
	defer c.mu.Unlock()
	name := "Vehicle Provider"
	kind := string(KindTelemetryMobility)
	if c.manifest != nil {
		if c.manifest.Name != "" {
			name = c.manifest.Name
		}
		if c.manifest.Kind != "" {
			kind = string(c.manifest.Kind)
		}
	}
	return ProviderStatus{
		Name:      name,
		Kind:      kind,
		BaseURL:   c.baseURL,
		Connected: c.lastSnap.Connected,
		LastError: c.lastError,
	}
}

func newRandomHex(nBytes int) string {
	b := make([]byte, nBytes)
	if _, err := rand.Read(b); err != nil {
		return fmt.Sprintf("%d", time.Now().UnixNano())
	}
	return hex.EncodeToString(b)
}
