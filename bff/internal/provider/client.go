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
	"net/http"
	"net/url"
	"os"
	"regexp"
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
	var m Manifest
	dec := json.NewDecoder(bytes.NewReader(body))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&m); err != nil {
		c.invalidateManifest()
		return nil, err
	}
	var extra any
	if err := dec.Decode(&extra); !errors.Is(err, io.EOF) {
		c.invalidateManifest()
		return nil, errors.New("manifest body contains trailing JSON data")
	}
	if err := validateManifest(&m, KindTelemetryMobility); err != nil {
		c.invalidateManifest()
		return nil, err
	}
	c.mu.Lock()
	c.manifest = &m
	c.manifestReady = true
	c.manifestFetchedAt = c.nowFn()
	c.mu.Unlock()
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
	for k, v := range params {
		if k == "_idempotencyKey" || k == "idempotencyKey" {
			if s, ok := v.(string); ok && len(s) >= 8 && len(s) <= 128 {
				idemKey = s
			}
			continue
		}
		cleanParams[k] = v
	}
	if idemKey == "" {
		idemKey = newRandomHex(12)
	}
	payload := map[string]any{
		"idempotencyKey": idemKey,
		"params":         cleanParams,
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
