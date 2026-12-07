package ha

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
)

// EntityState holds the compact Home Assistant entity snapshot pushed into projection.
type EntityState struct {
	EntityID     string         `json:"entity_id"`
	State        string         `json:"state"`
	Attributes   map[string]any `json:"attributes"`
	LastChanged  string         `json:"last_changed,omitempty"`
	LastUpdated  string         `json:"last_updated,omitempty"`
	LastReported string         `json:"last_reported,omitempty"`
}

// Upstream abstracts Home Assistant subscription & service execution for tests and production.
type Upstream interface {
	CallService(ctx context.Context, domain, service string, data map[string]any) error
}

// EventSink receives initial full states, incremental entity updates, and upstream link status.
type EventSink interface {
	OnUpstreamStatus(connected bool)
	OnEntitySnapshot(states map[string]EntityState)
	OnEntityDelta(changed map[string]EntityState, removedAttrs map[string][]string, removedEntities []string)
}

// UpstreamError distinguishes deterministic upstream 4xx rejections from indeterminate transport failures.
type UpstreamError struct {
	Indeterminate bool
	Err           error
}

func (e *UpstreamError) Error() string { return e.Err.Error() }
func (e *UpstreamError) Unwrap() error { return e.Err }

type haWSResult struct {
	Success bool
	Result  json.RawMessage
}

// Client manages the single internal WebSocket connection to Home Assistant plus REST service fallback.
type Client struct {
	wsURL     string
	restURL   string
	token     string
	allowlist []string
	sink      EventSink
	httpCli   *http.Client

	mu             sync.Mutex
	conn           *websocket.Conn
	userAdminKnown bool
	userIsAdmin    bool

	writeMu   sync.Mutex
	pendingMu sync.Mutex
	pending   map[int64]chan haWSResult
	nextReqID atomic.Int64
}

func NewClient(wsURL, restURL, token string, allowlist []string, sink EventSink) *Client {
	c := &Client{
		wsURL:     strings.TrimSpace(wsURL),
		restURL:   strings.TrimRight(strings.TrimSpace(restURL), "/"),
		token:     strings.TrimSpace(token),
		allowlist: append([]string(nil), allowlist...),
		sink:      sink,
		httpCli: &http.Client{
			Timeout: 12 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return http.ErrUseLastResponse
			},
		},
		pending: make(map[int64]chan haWSResult),
	}
	c.nextReqID.Store(2)
	return c
}

// Run maintains the long-lived internal WS subscription with jittered exponential backoff until ctx ends.
func (c *Client) Run(ctx context.Context) {
	backoff := time.Second
	for {
		if ctx.Err() != nil {
			return
		}
		err := c.runOnce(ctx)
		c.sink.OnUpstreamStatus(false)
		if ctx.Err() != nil {
			return
		}
		log.Printf("ha upstream disconnected (%v), reconnecting in %s", err, backoff)
		timer := time.NewTimer(backoff)
		select {
		case <-ctx.Done():
			timer.Stop()
			return
		case <-timer.C:
		}
		backoff *= 2
		if backoff > 30*time.Second {
			backoff = 30 * time.Second
		}
	}
}

func (c *Client) runOnce(ctx context.Context) error {
	dialCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()

	conn, _, err := websocket.Dial(dialCtx, c.wsURL, &websocket.DialOptions{HTTPClient: c.httpCli})
	if err != nil {
		return err
	}
	conn.SetReadLimit(4 * 1024 * 1024)
	c.mu.Lock()
	c.conn = conn
	c.mu.Unlock()
	defer func() {
		c.mu.Lock()
		if c.conn == conn {
			c.conn = nil
			c.userAdminKnown = false
			c.userIsAdmin = false
		}
		c.mu.Unlock()
		c.pendingMu.Lock()
		for id, ch := range c.pending {
			close(ch)
			delete(c.pending, id)
		}
		c.pendingMu.Unlock()
		_ = conn.Close(websocket.StatusNormalClosure, "bye")
	}()

	var authMsg map[string]any
	if err := wsjson.Read(ctx, conn, &authMsg); err != nil {
		return err
	}
	if authMsg["type"] != "auth_required" {
		return fmt.Errorf("unexpected ha greeting: %v", authMsg["type"])
	}
	if err := c.writeWS(ctx, conn, map[string]any{"type": "auth", "access_token": c.token}); err != nil {
		return err
	}
	if err := wsjson.Read(ctx, conn, &authMsg); err != nil {
		return err
	}
	if authMsg["type"] != "auth_ok" {
		return fmt.Errorf("ha auth failed: %v", authMsg["message"])
	}

	subReq := map[string]any{
		"id":         1,
		"type":       "subscribe_entities",
		"entity_ids": c.allowlist,
	}
	if err := c.writeWS(ctx, conn, subReq); err != nil {
		return err
	}
	if err := c.writeWS(ctx, conn, map[string]any{"id": 2, "type": "auth/current_user"}); err != nil {
		return err
	}

	initialized := false
	for {
		var msg struct {
			ID      int64           `json:"id"`
			Type    string          `json:"type"`
			Success *bool           `json:"success"`
			Event   json.RawMessage `json:"event"`
			Result  json.RawMessage `json:"result"`
		}
		if err := wsjson.Read(ctx, conn, &msg); err != nil {
			return err
		}
		if msg.ID == 2 && msg.Type == "result" && msg.Success != nil && *msg.Success {
			c.updateAdminFromResult(msg.Result)
			continue
		}
		if msg.ID > 2 && msg.Type == "result" {
			ok := msg.Success != nil && *msg.Success
			c.pendingMu.Lock()
			ch, found := c.pending[msg.ID]
			if found {
				delete(c.pending, msg.ID)
			}
			c.pendingMu.Unlock()
			if found {
				ch <- haWSResult{Success: ok, Result: msg.Result}
				close(ch)
			}
			continue
		}
		if msg.Type == "result" && msg.Success != nil && !*msg.Success {
			if msg.ID == 2 {
				continue
			}
			return errors.New("subscribe_entities rejected by HA")
		}
		if msg.Type != "event" || len(msg.Event) == 0 {
			continue
		}
		c.handleCompressedEvent(msg.Event, &initialized)
	}
}

func (c *Client) writeWS(ctx context.Context, conn *websocket.Conn, v any) error {
	c.writeMu.Lock()
	defer c.writeMu.Unlock()
	return wsjson.Write(ctx, conn, v)
}

func (c *Client) updateAdminFromResult(raw json.RawMessage) (bool, bool) {
	var usr struct {
		IsAdmin bool `json:"is_admin"`
	}
	if json.Unmarshal(raw, &usr) != nil {
		return false, false
	}
	c.mu.Lock()
	c.userIsAdmin = usr.IsAdmin
	c.userAdminKnown = true
	c.mu.Unlock()
	return true, usr.IsAdmin
}

func (c *Client) handleCompressedEvent(raw json.RawMessage, initialized *bool) {
	var ev struct {
		A map[string]compressedState `json:"a"`
		C map[string]struct {
			Plus  *compressedState `json:"+"`
			Minus *struct {
				A []string `json:"a"`
			} `json:"-,"`
		} `json:"c"`
		R []string `json:"r"`
	}
	if err := json.Unmarshal(raw, &ev); err != nil {
		return
	}
	if !*initialized {
		*initialized = true
		snap := make(map[string]EntityState, len(ev.A))
		for eid, cs := range ev.A {
			snap[eid] = cs.toEntityState(eid, EntityState{})
		}
		c.sink.OnEntitySnapshot(snap)
		c.sink.OnUpstreamStatus(true)
		return
	}
	if len(ev.A) > 0 || len(ev.C) > 0 || len(ev.R) > 0 {
		changed := make(map[string]EntityState, len(ev.A)+len(ev.C))
		removedAttrs := make(map[string][]string)
		for eid, cs := range ev.A {
			changed[eid] = cs.toEntityState(eid, EntityState{})
		}
		for eid, diff := range ev.C {
			if diff.Plus != nil {
				changed[eid] = diff.Plus.toEntityState(eid, EntityState{})
			}
			if diff.Minus != nil && len(diff.Minus.A) > 0 {
				removedAttrs[eid] = append([]string(nil), diff.Minus.A...)
			}
		}
		c.sink.OnEntityDelta(changed, removedAttrs, ev.R)
	}
}

type compressedState struct {
	S  *string        `json:"s"`
	A  map[string]any `json:"a"`
	LC float64        `json:"lc"`
	LU float64        `json:"lu"`
	LR float64        `json:"lr"`
}

func (cs compressedState) toEntityState(eid string, base EntityState) EntityState {
	out := base
	out.EntityID = eid
	if cs.S != nil {
		out.State = *cs.S
	}
	if cs.A != nil {
		out.Attributes = cs.A
	}
	if cs.LC > 0 {
		out.LastChanged = time.Unix(int64(cs.LC), 0).UTC().Format(time.RFC3339)
	}
	if cs.LU > 0 {
		out.LastUpdated = time.Unix(int64(cs.LU), 0).UTC().Format(time.RFC3339)
	} else if out.LastChanged != "" {
		out.LastUpdated = out.LastChanged
	}
	if cs.LR > 0 {
		out.LastReported = time.Unix(int64(cs.LR), 0).UTC().Format(time.RFC3339)
	}
	return out
}

// CallService executes a validated Home Assistant service call through the internal REST endpoint.
func (c *Client) CallService(ctx context.Context, domain, service string, data map[string]any) error {
	if c.restURL == "" {
		return errors.New("home assistant rest_url not configured")
	}
	if data == nil {
		data = map[string]any{}
	}
	body, err := json.Marshal(data)
	if err != nil {
		return err
	}
	url := fmt.Sprintf("%s/api/services/%s/%s", c.restURL, domain, service)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.httpCli.Do(req)
	if err != nil {
		return &UpstreamError{Indeterminate: true, Err: err}
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 500 || resp.StatusCode == http.StatusTooManyRequests {
		return &UpstreamError{Indeterminate: true, Err: fmt.Errorf("ha service %s.%s returned HTTP %d", domain, service, resp.StatusCode)}
	}
	if resp.StatusCode == http.StatusUnauthorized || resp.StatusCode == http.StatusForbidden {
		return &UpstreamError{Indeterminate: false, Err: fmt.Errorf("Home Assistant 权限不足（HTTP %d），请检查 HA 中 Domikia 账号权限", resp.StatusCode)}
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return &UpstreamError{Indeterminate: false, Err: fmt.Errorf("ha service %s.%s rejected with HTTP %d", domain, service, resp.StatusCode)}
	}
	return nil
}

// IsAdminKnown reports whether the connected Home Assistant user has administrator privileges.
func (c *Client) IsAdminKnown() (bool, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.userAdminKnown, c.userIsAdmin
}

// RefreshAdminStatus queries auth/current_user on the active WebSocket connection to get a fresh is_admin flag.
// Fails closed (returns false, false and invalidates cached admin state) whenever live verification fails.
func (c *Client) RefreshAdminStatus(ctx context.Context) (bool, bool) {
	invalidate := func() (bool, bool) {
		c.mu.Lock()
		c.userAdminKnown = false
		c.userIsAdmin = false
		c.mu.Unlock()
		return false, false
	}
	c.mu.Lock()
	conn := c.conn
	c.mu.Unlock()
	if conn == nil {
		return invalidate()
	}
	reqID := c.nextReqID.Add(1)
	ch := make(chan haWSResult, 1)
	c.pendingMu.Lock()
	c.pending[reqID] = ch
	c.pendingMu.Unlock()

	cleanup := func() {
		c.pendingMu.Lock()
		delete(c.pending, reqID)
		c.pendingMu.Unlock()
	}

	wCtx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	if err := c.writeWS(wCtx, conn, map[string]any{"id": reqID, "type": "auth/current_user"}); err != nil {
		cleanup()
		return invalidate()
	}

	select {
	case res, ok := <-ch:
		if !ok || !res.Success {
			return invalidate()
		}
		if parsed, isAdm := c.updateAdminFromResult(res.Result); parsed {
			return true, isAdm
		}
		return invalidate()
	case <-wCtx.Done():
		cleanup()
		return invalidate()
	}
}

// SetEntityState updates a single read-only state in Home Assistant via REST POST /api/states/{entity_id}.
func (c *Client) SetEntityState(ctx context.Context, entityID, state string, attrs map[string]any) error {
	if c.restURL == "" || c.token == "" || entityID == "" {
		return nil
	}
	payload := map[string]any{
		"state": state,
	}
	if attrs != nil {
		payload["attributes"] = attrs
	}
	body, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	endpoint := fmt.Sprintf("%s/api/states/%s", c.restURL, url.PathEscape(entityID))
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.httpCli.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("ha set state %s HTTP %d", entityID, resp.StatusCode)
	}
	return nil
}
