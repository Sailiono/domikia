package charger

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
	"strings"
	"sync"
	"time"
)

// Snapshot represents direct telemetry + stats from an external charger provider service.
type Snapshot struct {
	Connected        bool               `json:"connected"`
	CloudOnline      bool               `json:"cloud_online"`
	StatusCode       int                `json:"status_code"`
	StatusDesc       string             `json:"status_desc"`
	Plugged          bool               `json:"plugged"`
	Charging         *bool              `json:"charging"`
	Vehicle          string             `json:"vehicle"`
	VehicleLabel     string             `json:"vehicle_label"`
	Mode             string             `json:"mode"`
	TargetSOC        int                `json:"target_soc"`
	PlugCycleID      string             `json:"plug_cycle_id"`
	PowerKw          *float64           `json:"power_kw"`
	VoltageV         *float64           `json:"voltage"`
	CurrentA         *float64           `json:"current"`
	SessionKwh       *float64           `json:"session_kwh"`
	EfficiencyPct    *float64           `json:"efficiency_pct"`
	MonthChargerKwh  *float64           `json:"month_charger_kwh"`
	TotalChargerKwh  *float64           `json:"total_charger_kwh"`
	GuestAllow       *bool              `json:"guest_allow"`
	GuestAlert       bool               `json:"guest_alert"`
	GuestLimitKwh    float64            `json:"guest_limit_kwh"`
	TokenRefreshDays *float64           `json:"token_refresh_days"`
	CurrentMonth     string             `json:"current_month"`
	MonthlyHistory   []map[string]any   `json:"monthly_history"`
	ExternalMonthly  map[string]float64 `json:"external_monthly"`
}

// Sink receives direct charger updates.
type Sink interface {
	OnDirectCharger(snap Snapshot)
}

// Client talks over HTTP to an external charger provider (default 127.0.0.1:8092).
type Client struct {
	baseURL      string
	token        string
	pollInterval time.Duration
	sink         Sink
	httpCli      *http.Client

	mu       sync.Mutex
	lastSnap Snapshot
	wakeCh   chan struct{}
}

// IndeterminateError marks a dispatched charger command whose execution outcome is unknown (e.g., 504 wait timeout).
type IndeterminateError struct {
	Cause error
}

func (e *IndeterminateError) Error() string { return e.Cause.Error() }
func (e *IndeterminateError) Unwrap() error { return e.Cause }
func (e *IndeterminateError) IsIndeterminate() bool {
	return true
}

func NewClient(baseURL, tokenFile string, pollInterval time.Duration, sink Sink) (*Client, error) {
	baseURL = strings.TrimRight(strings.TrimSpace(baseURL), "/")
	if baseURL == "" {
		return nil, errors.New("direct charger base_url is required")
	}
	if strings.TrimSpace(tokenFile) == "" {
		return nil, errors.New("direct charger token_file is required")
	}
	raw, err := os.ReadFile(tokenFile)
	if err != nil {
		return nil, fmt.Errorf("read charger token file: %w", err)
	}
	tok := strings.TrimSpace(string(raw))
	if tok == "" {
		return nil, errors.New("direct charger token is empty")
	}
	if pollInterval <= 0 {
		pollInterval = 5 * time.Second
	}
	return &Client{
		baseURL:      baseURL,
		token:        tok,
		pollInterval: pollInterval,
		sink:         sink,
		httpCli: &http.Client{
			Timeout: 28 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return http.ErrUseLastResponse
			},
		},
		wakeCh: make(chan struct{}, 1),
	}, nil
}

// Run polls domikia-charger until ctx completes.
func (c *Client) Run(ctx context.Context) {
	if _, err := c.PollOnce(ctx); err != nil {
		log.Printf("direct charger initial poll error: %v", err)
	}
	ticker := time.NewTicker(c.pollInterval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-c.wakeCh:
			if _, err := c.PollOnce(ctx); err != nil {
				log.Printf("direct charger woken poll error: %v", err)
			}
		case <-ticker.C:
			if _, err := c.PollOnce(ctx); err != nil {
				log.Printf("direct charger poll error: %v", err)
			}
		}
	}
}

// PollOnce fetches GET /v1/state and notifies the sink.
func (c *Client) PollOnce(ctx context.Context) (Snapshot, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.baseURL+"/v1/state", nil)
	if err != nil {
		return Snapshot{}, err
	}
	if c.token != "" {
		req.Header.Set("Authorization", "Bearer "+c.token)
	}
	resp, err := c.httpCli.Do(req)
	if err != nil {
		c.markDisconnected()
		return Snapshot{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		c.markDisconnected()
		return Snapshot{}, fmt.Errorf("charger service returned HTTP %d", resp.StatusCode)
	}
	rawBody, err := io.ReadAll(io.LimitReader(resp.Body, 2*1024*1024))
	if err != nil {
		c.markDisconnected()
		return Snapshot{}, err
	}
	var env struct {
		Connected *bool           `json:"connected"`
		CycleID   string          `json:"cycleId"`
		Data      json.RawMessage `json:"data"`
	}
	if err := json.Unmarshal(rawBody, &env); err != nil {
		c.markDisconnected()
		return Snapshot{}, err
	}
	var snap Snapshot
	if len(env.Data) > 0 && string(env.Data) != "null" {
		if err := json.Unmarshal(env.Data, &snap); err != nil {
			c.markDisconnected()
			return Snapshot{}, err
		}
		if snap.PlugCycleID == "" && env.CycleID != "" {
			snap.PlugCycleID = env.CycleID
		}
	} else {
		if err := json.Unmarshal(rawBody, &snap); err != nil {
			c.markDisconnected()
			return Snapshot{}, err
		}
	}
	if env.Connected != nil {
		snap.Connected = *env.Connected
	} else {
		snap.Connected = snap.CloudOnline
	}

	c.mu.Lock()
	c.lastSnap = snap
	c.mu.Unlock()
	if c.sink != nil {
		c.sink.OnDirectCharger(snap)
	}
	return snap, nil
}

func (c *Client) markDisconnected() {
	c.mu.Lock()
	c.lastSnap.Connected = false
	snap := c.lastSnap
	c.mu.Unlock()
	if c.sink != nil {
		c.sink.OnDirectCharger(snap)
	}
}

// ExecuteAction dispatches POST /v1/actions/{action} using Domikia Provider Protocol v1 ActionRequest.
func (c *Client) ExecuteAction(ctx context.Context, action string, params map[string]any) error {
	cleanParams := make(map[string]any, len(params))
	idemKey := ""
	expectedCycle := ""
	for k, v := range params {
		switch k {
		case "_idempotencyKey", "idempotencyKey":
			if s, ok := v.(string); ok && len(s) >= 8 && len(s) <= 128 {
				idemKey = s
			}
		case "_expectedCycleId", "expectedCycleId", "expected_plug_cycle_id":
			if s, ok := v.(string); ok {
				expectedCycle = strings.TrimSpace(s)
			}
		default:
			cleanParams[k] = v
		}
	}
	if idemKey == "" {
		b := make([]byte, 12)
		if _, err := rand.Read(b); err == nil {
			idemKey = hex.EncodeToString(b)
		} else {
			idemKey = fmt.Sprintf("chg_%d", time.Now().UnixNano())
		}
	}
	envelope := map[string]any{
		"idempotencyKey": idemKey,
		"params":         cleanParams,
	}
	if expectedCycle != "" {
		envelope["expectedCycleId"] = expectedCycle
	}
	body, err := json.Marshal(envelope)
	if err != nil {
		return err
	}
	endpoint := fmt.Sprintf("%s/v1/actions/%s", c.baseURL, url.PathEscape(action))
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	if c.token != "" {
		req.Header.Set("Authorization", "Bearer "+c.token)
	}
	resp, err := c.httpCli.Do(req)
	if err != nil {
		return &IndeterminateError{Cause: err}
	}
	defer resp.Body.Close()
	var out struct {
		OK        bool   `json:"ok"`
		Uncertain bool   `json:"uncertain"`
		Error     string `json:"error"`
	}
	decErr := json.NewDecoder(io.LimitReader(resp.Body, 128*1024)).Decode(&out)
	if resp.StatusCode == http.StatusGatewayTimeout || resp.StatusCode >= 500 || out.Uncertain || decErr != nil {
		msg := out.Error
		if msg == "" && decErr != nil {
			msg = fmt.Sprintf("charger action %s unreadable response HTTP %d: %v", action, resp.StatusCode, decErr)
		} else if msg == "" {
			msg = fmt.Sprintf("charger action %s indeterminate HTTP %d", action, resp.StatusCode)
		}
		return &IndeterminateError{Cause: errors.New(msg)}
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 || !out.OK {
		if out.Error != "" {
			return errors.New(out.Error)
		}
		return fmt.Errorf("charger action %s failed HTTP %d", action, resp.StatusCode)
	}

	pCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_, _ = c.PollOnce(pCtx)
	return nil
}

// Status reports current charger provider connectivity and endpoint.
func (c *Client) Status() (baseURL string, connected bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.baseURL, c.lastSnap.Connected
}
