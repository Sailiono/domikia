package provider_test

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/Sailiono/domikia/bff/internal/provider"
)

type roundTripFunc func(*http.Request) (*http.Response, error)

func (f roundTripFunc) RoundTrip(r *http.Request) (*http.Response, error) {
	return f(r)
}

func jsonResp(status int, payload any) *http.Response {
	raw, _ := json.Marshal(payload)
	return &http.Response{
		StatusCode: status,
		Header:     http.Header{"Content-Type": []string{"application/json"}},
		Body:       io.NopCloser(bytes.NewReader(raw)),
	}
}

type captureVehicleSink struct {
	last provider.VehicleSnapshot
}

func (s *captureVehicleSink) OnDirectVehicle(snap provider.VehicleSnapshot) {
	s.last = snap
}

func TestVehicleProviderManifestStateAndActions(t *testing.T) {
	var seenActionBody map[string]any
	rt := roundTripFunc(func(r *http.Request) (*http.Response, error) {
		if r.Header.Get("Authorization") != "Bearer tok-123" {
			return jsonResp(http.StatusUnauthorized, map[string]any{"ok": false}), nil
		}
		switch r.URL.Path {
		case "/v1/manifest":
			return jsonResp(http.StatusOK, map[string]any{
				"schemaVersion": 1,
				"id":            "obd-vehicle",
				"name":          "OBD Mobility Adapter",
				"version":       "1.0.0",
				"kind":          "telemetry.mobility",
				"capabilities": []map[string]any{
					{"actionId": "refresh", "label": "Refresh", "level": "L1", "confirm": "none"},
					{"actionId": "ac_on", "label": "Climate On", "level": "L2", "confirm": "slide"},
				},
			}), nil
		case "/v1/state":
			return jsonResp(http.StatusOK, map[string]any{
				"connected":  true,
				"observedAt": 1765000000,
				"measuredAt": 1764999990,
				"data": map[string]any{
					"online":        true,
					"home":          true,
					"socPct":        78.5,
					"limitSocPct":   90,
					"chargingState": "stopped",
				},
			}), nil
		case "/v1/actions/ac_on":
			_ = json.NewDecoder(r.Body).Decode(&seenActionBody)
			return jsonResp(http.StatusOK, map[string]any{"ok": true, "uncertain": false, "message": "ok"}), nil
		case "/v1/actions/sentry_off":
			return jsonResp(http.StatusGatewayTimeout, map[string]any{"ok": false, "uncertain": true, "error": "timeout"}), nil
		case "/v1/actions/bad":
			return jsonResp(http.StatusBadRequest, map[string]any{"ok": false, "uncertain": false, "error": "rejected"}), nil
		default:
			return jsonResp(http.StatusNotFound, map[string]any{"ok": false}), nil
		}
	})

	sink := &captureVehicleSink{}
	cli, err := provider.NewVehicleClientWithHTTP("http://provider.local:8093", "tok-123", 10*time.Second, sink, &http.Client{Transport: rt})
	if err != nil {
		t.Fatal(err)
	}

	m, err := cli.FetchManifest(context.Background())
	if err != nil || m == nil || len(m.Capabilities) != 2 {
		t.Fatalf("unexpected manifest: m=%+v err=%v", m, err)
	}

	snap, err := cli.PollOnce(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if !snap.Connected || !snap.Online || snap.SOCPct == nil || *snap.SOCPct != 78.5 {
		t.Fatalf("unexpected state snapshot: %+v", snap)
	}
	if sink.last.ReceivedAt != 1765000000 {
		t.Fatalf("expected sink ReceivedAt=1765000000, got %d", sink.last.ReceivedAt)
	}

	if err := cli.ExecuteAction(context.Background(), "ac_on", map[string]any{"tempC": 22.5}); err != nil {
		t.Fatalf("unexpected action error: %v", err)
	}
	if key, _ := seenActionBody["idempotencyKey"].(string); len(key) < 8 {
		t.Fatalf("expected generated idempotencyKey, got %+v", seenActionBody)
	}

	err = cli.ExecuteAction(context.Background(), "sentry_off", nil)
	var ind interface{ IsIndeterminate() bool }
	if !errors.As(err, &ind) || !ind.IsIndeterminate() {
		t.Fatalf("expected IndeterminateError on 504, got %v", err)
	}

	err = cli.ExecuteAction(context.Background(), "bad", nil)
	if err == nil || !strings.Contains(err.Error(), "rejected") {
		t.Fatalf("expected clean rejection error, got %v", err)
	}
}

func TestVehicleProviderDisconnectedFlatAndTruncatedReply(t *testing.T) {
	rt := roundTripFunc(func(r *http.Request) (*http.Response, error) {
		switch r.URL.Path {
		case "/v1/state":
			return jsonResp(http.StatusOK, map[string]any{
				"connected": false,
				"online":    false,
			}), nil
		case "/v1/actions/ac_on":
			return &http.Response{
				StatusCode: http.StatusOK,
				Header:     http.Header{"Content-Type": []string{"application/json"}},
				Body:       io.NopCloser(strings.NewReader(`{"ok":true`)),
			}, nil
		default:
			return jsonResp(http.StatusNotFound, map[string]any{"ok": false}), nil
		}
	})
	cli, err := provider.NewVehicleClientWithHTTP("http://provider.local:8093", "tok-123", 10*time.Second, nil, &http.Client{Transport: rt})
	if err != nil {
		t.Fatal(err)
	}
	snap, err := cli.PollOnce(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if snap.Connected {
		t.Fatal("expected explicit connected=false in flat JSON to be preserved")
	}

	err = cli.ExecuteAction(context.Background(), "ac_on", nil)
	var ind interface{ IsIndeterminate() bool }
	if !errors.As(err, &ind) || !ind.IsIndeterminate() {
		t.Fatalf("expected IndeterminateError for truncated 200 reply, got %v", err)
	}
}

func TestVehicleProviderManifestRetryRecovery(t *testing.T) {
	step := 0
	rt := roundTripFunc(func(r *http.Request) (*http.Response, error) {
		step++
		switch step {
		case 1:
			return jsonResp(http.StatusServiceUnavailable, map[string]any{"ok": false}), nil
		case 2:
			return jsonResp(http.StatusNotFound, map[string]any{"ok": false}), nil
		case 3:
			return jsonResp(http.StatusOK, map[string]any{}), nil
		case 4:
			return jsonResp(http.StatusOK, map[string]any{
				"schemaVersion": 1,
				"id":            "ev-adapter",
				"name":          "EV Adapter",
				"version":       "1.0.0",
				"kind":          "telemetry.mobility",
				"capabilities": []map[string]any{
					{"actionId": "ac_on", "label": "Climate On", "level": "L9", "confirm": "slide"},
				},
			}), nil
		case 5:
			return jsonResp(http.StatusOK, map[string]any{
				"schemaVersion": 1,
				"id":            "ev-adapter",
				"name":          "EV Adapter",
				"version":       "1.0.0",
				"kind":          "telemetry.mobility",
				"capabilities": []map[string]any{
					{"actionId": "ac_on", "label": "Climate On", "level": "L3"},
				},
			}), nil
		case 6:
			return jsonResp(http.StatusOK, map[string]any{
				"schemaVersion":   1,
				"id":              "ev-adapter",
				"name":            "EV Adapter",
				"version":         "1.0.0",
				"kind":            "telemetry.mobility",
				"pollIntervalSec": 0,
				"capabilities": []map[string]any{
					{"actionId": "ac_on", "label": "Climate On", "level": "L3", "confirm": "slide"},
				},
			}), nil
		case 7:
			oversize := `{"schemaVersion":1,"id":"ev-adapter","name":"EV Adapter","version":"1.0.0","kind":"telemetry.mobility","description":"` + strings.Repeat("a", 512*1024) + `","capabilities":[]}`
			return &http.Response{
				StatusCode: http.StatusOK,
				Body:       io.NopCloser(strings.NewReader(oversize)),
				Header:     make(http.Header),
			}, nil
		case 8:
			return jsonResp(http.StatusOK, map[string]any{
				"schemaVersion": 1,
				"id":            "ev-adapter",
				"name":          "EV Adapter",
				"version":       "1.0.0",
				"kind":          "telemetry.mobility",
				"capabilities": []map[string]any{
					{"actionId": "ac_on", "label": "Climate On", "level": "L3", "confirm": "slide"},
				},
			}), nil
		default:
			return jsonResp(http.StatusServiceUnavailable, map[string]any{"ok": false}), nil
		}
	})
	cli, err := provider.NewVehicleClientWithHTTP("http://provider.local:8093", "tok-123", 10*time.Second, nil, &http.Client{Transport: rt})
	if err != nil {
		t.Fatal(err)
	}
	for i := 1; i <= 7; i++ {
		if _, err := cli.FetchManifest(context.Background()); err == nil || cli.ManifestReady() {
			t.Fatalf("case %d expected ManifestReady() false, ready=%v err=%v", i, cli.ManifestReady(), err)
		}
	}
	m, err := cli.FetchManifest(context.Background())
	if err != nil || !cli.ManifestReady() || m == nil || len(m.Capabilities) != 1 {
		t.Fatalf("expected valid manifest fetch to recover, ready=%v m=%+v err=%v", cli.ManifestReady(), m, err)
	}
	if _, err := cli.FetchManifest(context.Background()); err == nil || cli.ManifestReady() || cli.Manifest() != nil {
		t.Fatalf("expected subsequent 503 to invalidate cached manifest, ready=%v m=%+v err=%v", cli.ManifestReady(), cli.Manifest(), err)
	}
}

func TestVehicleProviderOmittedMotionFlagsAndMissingOK(t *testing.T) {
	rt := roundTripFunc(func(r *http.Request) (*http.Response, error) {
		switch r.URL.Path {
		case "/v1/state":
			// Deliberately omit moveStatus and speedKmh while setting *Known=true
			return jsonResp(http.StatusOK, map[string]any{
				"connected":  true,
				"observedAt": 1765000000,
				"data": map[string]any{
					"online":          true,
					"moveStatusKnown": true,
					"speedKnown":      true,
				},
			}), nil
		case "/v1/manifest":
			return jsonResp(http.StatusOK, map[string]any{
				"schemaVersion": 1, "id": "wrong", "name": "Wrong", "version": "1.0",
				"kind": "energy.evse", "capabilities": []any{},
			}), nil
		case "/v1/actions/ac_on":
			return jsonResp(http.StatusOK, map[string]any{"message": "missing ok/uncertain"}), nil
		}
		return jsonResp(http.StatusNotFound, map[string]any{}), nil
	})
	cli, err := provider.NewVehicleClientWithHTTP("http://provider.local:8093", "tok-123", 10*time.Second, nil, &http.Client{Transport: rt})
	if err != nil {
		t.Fatal(err)
	}
	snap, err := cli.PollOnce(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if snap.MoveStatusKnown || snap.SpeedKnown {
		t.Fatalf("omitted motion fields must force known=false even if sender sent true: %+v", snap)
	}
	// Verify flat reply omitting "connected" fails closed to Connected=false
	rtFlat := roundTripFunc(func(r *http.Request) (*http.Response, error) {
		return jsonResp(http.StatusOK, map[string]any{"online": true}), nil
	})
	cliFlat, _ := provider.NewVehicleClientWithHTTP("http://provider.local:8093", "tok-123", 10*time.Second, nil, &http.Client{Transport: rtFlat})
	snapFlat, err := cliFlat.PollOnce(context.Background())
	if err != nil || snapFlat.Connected {
		t.Fatalf("expected flat state omitting connected to fail closed (Connected=false), got %+v err=%v", snapFlat, err)
	}
	if snapFlat.ReceivedAt != 0 {
		t.Fatalf("expected flat state omitting observedAt to yield ReceivedAt=0, got %d", snapFlat.ReceivedAt)
	}
	// Verify flat state supplying receivedAt without observedAt still yields ReceivedAt=0
	rtFlatRecv := roundTripFunc(func(r *http.Request) (*http.Response, error) {
		return jsonResp(http.StatusOK, map[string]any{"connected": true, "online": true, "receivedAt": 1765000000}), nil
	})
	cliFlatRecv, _ := provider.NewVehicleClientWithHTTP("http://provider.local:8093", "tok-123", 10*time.Second, nil, &http.Client{Transport: rtFlatRecv})
	snapFlatRecv, err := cliFlatRecv.PollOnce(context.Background())
	if err != nil || snapFlatRecv.ReceivedAt != 0 {
		t.Fatalf("expected flat receivedAt without observedAt to stay 0, got %+v err=%v", snapFlatRecv, err)
	}
	if _, err := cli.FetchManifest(context.Background()); err == nil {
		t.Fatal("expected manifest kind mismatch error")
	}
	// Verify omitted observedAt stays 0 (never synthesized from local clock) & older envelope measuredAt wins
	rtNoObs := roundTripFunc(func(r *http.Request) (*http.Response, error) {
		return jsonResp(http.StatusOK, map[string]any{
			"connected":  true,
			"measuredAt": 1700000000,
			"data": map[string]any{
				"online":     true,
				"measuredAt": 1765000000,
			},
		}), nil
	})
	cliNoObs, _ := provider.NewVehicleClientWithHTTP("http://provider.local:8093", "tok-123", 10*time.Second, nil, &http.Client{Transport: rtNoObs})
	snapNoObs, err := cliNoObs.PollOnce(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if snapNoObs.ReceivedAt != 0 {
		t.Fatalf("expected omitted observedAt to remain 0, got %d", snapNoObs.ReceivedAt)
	}
	if snapNoObs.MeasuredAt == nil || *snapNoObs.MeasuredAt != 1700000000 {
		t.Fatalf("expected older envelope measuredAt to win, got %v", snapNoObs.MeasuredAt)
	}
	err = cli.ExecuteAction(context.Background(), "ac_on", map[string]any{"_idempotencyKey": "cmd-test-123456"})
	var ind interface{ IsIndeterminate() bool }
	if !errors.As(err, &ind) || !ind.IsIndeterminate() {
		t.Fatalf("expected IndeterminateError on incomplete 200 JSON, got %v", err)
	}
}

func TestManifestRejectsNullContractFieldsAndUnsupportedParamsSchema(t *testing.T) {
	baseCaps := func(capsRaw string) string {
		return `{"schemaVersion":1,"id":"ev-adapter","name":"EV Adapter","version":"1.0.0","kind":"telemetry.mobility","capabilities":` + capsRaw + `}`
	}
	badBodies := []struct {
		name string
		body string
	}{
		{"null_requiresPrecondition", baseCaps(`[{"actionId":"ac_on","label":"AC","level":"L2","confirm":"slide","requiresPrecondition":null}]`)},
		{"null_paramsSchema", baseCaps(`[{"actionId":"ac_on","label":"AC","level":"L2","confirm":"slide","paramsSchema":null}]`)},
		{"null_reason", baseCaps(`[{"actionId":"ac_on","label":"AC","level":"L2","confirm":"slide","reason":null}]`)},
		{"null_capability_entry", baseCaps(`[null]`)},
		{"null_description", `{"schemaVersion":1,"id":"ev-adapter","name":"EV Adapter","version":"1.0.0","kind":"telemetry.mobility","description":null,"capabilities":[]}`},
		{"null_pollInterval", `{"schemaVersion":1,"id":"ev-adapter","name":"EV Adapter","version":"1.0.0","kind":"telemetry.mobility","pollIntervalSec":null,"capabilities":[]}`},
		{"float_pollInterval", `{"schemaVersion":1,"id":"ev-adapter","name":"EV Adapter","version":"1.0.0","kind":"telemetry.mobility","pollIntervalSec":1.5,"capabilities":[]}`},
		{"unsupported_exclusiveMinimum", baseCaps(`[{"actionId":"ac_on","label":"AC","level":"L2","confirm":"slide","paramsSchema":{"type":"object","properties":{"tempC":{"type":"number","exclusiveMinimum":15}}}}]`)},
		{"unsupported_pattern", baseCaps(`[{"actionId":"ac_on","label":"AC","level":"L2","confirm":"slide","paramsSchema":{"type":"object","properties":{"mode":{"type":"string","pattern":"^[a-z]+$"}}}}]`)},
		{"unsupported_top_oneOf", baseCaps(`[{"actionId":"ac_on","label":"AC","level":"L2","confirm":"slide","paramsSchema":{"type":"object","oneOf":[{"required":["tempC"]}]}}]`)},
	}

	var curBody string
	rt := roundTripFunc(func(r *http.Request) (*http.Response, error) {
		return &http.Response{
			StatusCode: http.StatusOK,
			Header:     http.Header{"Content-Type": []string{"application/json"}},
			Body:       io.NopCloser(strings.NewReader(curBody)),
		}, nil
	})
	cli, err := provider.NewVehicleClientWithHTTP("http://provider.local:8093", "tok-123", 10*time.Second, nil, &http.Client{Transport: rt})
	if err != nil {
		t.Fatal(err)
	}

	for _, tc := range badBodies {
		curBody = tc.body
		if _, err := cli.FetchManifest(context.Background()); err == nil || cli.ManifestReady() {
			t.Fatalf("%s: expected contract-invalid manifest to be rejected with ManifestReady()=false, got err=%v ready=%v", tc.name, err, cli.ManifestReady())
		}
	}

	curBody = baseCaps(`[{"actionId":"ac_on","label":"AC","level":"L2","confirm":"slide","requiresPrecondition":true,"paramsSchema":{"type":"object","additionalProperties":false,"required":["tempC"],"properties":{"tempC":{"type":"number","minimum":16,"maximum":31},"mode":{"type":"string","enum":["cool","heat"]}}}}]`)
	m, err := cli.FetchManifest(context.Background())
	if err != nil || !cli.ManifestReady() || m == nil || len(m.Capabilities) != 1 {
		t.Fatalf("expected valid strict manifest to pass, err=%v ready=%v m=%+v", err, cli.ManifestReady(), m)
	}
}

func TestVehicleStateRevDecodeAndExpectedStateRevForwarding(t *testing.T) {
	var stateBody any
	var gotAction map[string]any
	rt := roundTripFunc(func(r *http.Request) (*http.Response, error) {
		switch r.URL.Path {
		case "/v1/state":
			return jsonResp(http.StatusOK, stateBody), nil
		case "/v1/actions/ac_on":
			if err := json.NewDecoder(r.Body).Decode(&gotAction); err != nil {
				t.Fatalf("decode action request: %v", err)
			}
			return jsonResp(http.StatusOK, map[string]any{"ok": true, "uncertain": false}), nil
		default:
			return jsonResp(http.StatusNotFound, map[string]any{"ok": false}), nil
		}
	})
	sink := &captureVehicleSink{}
	cli, err := provider.NewVehicleClientWithHTTP("http://provider.local:8093", "tok-123", 10*time.Second, sink, &http.Client{Transport: rt})
	if err != nil {
		t.Fatal(err)
	}

	nowTS := time.Now().Unix()
	stateBody = map[string]any{
		"connected":  true,
		"observedAt": nowTS,
		"measuredAt": nowTS - 2,
		"stateRev":   "vrev-env-1",
		"data": map[string]any{
			"online": true,
			"parked": true,
		},
	}
	snap, err := cli.PollOnce(context.Background())
	if err != nil || snap.StateRev != "vrev-env-1" || sink.last.StateRev != "vrev-env-1" {
		t.Fatalf("expected envelope stateRev vrev-env-1, err=%v snap=%q sink=%q", err, snap.StateRev, sink.last.StateRev)
	}

	stateBody = map[string]any{
		"connected":  true,
		"observedAt": nowTS,
		"measuredAt": nowTS - 2,
		"data": map[string]any{
			"online":   true,
			"parked":   true,
			"stateRev": "vrev-data-2",
		},
	}
	snap2, err := cli.PollOnce(context.Background())
	if err != nil || snap2.StateRev != "vrev-data-2" {
		t.Fatalf("expected data stateRev vrev-data-2, err=%v snap=%q", err, snap2.StateRev)
	}

	stateBody = map[string]any{
		"connected":  true,
		"observedAt": nowTS,
		"stateRev":   "vrev-env-1",
		"data": map[string]any{
			"stateRev": "vrev-data-2",
		},
	}
	if _, err := cli.PollOnce(context.Background()); err == nil {
		t.Fatal("expected conflicting envelope and data stateRev to fail closed")
	}

	if err := cli.ExecuteAction(context.Background(), "ac_on", map[string]any{
		"_idempotencyKey":   "cmd_vrev_1234",
		"_expectedStateRev": "vrev-data-2",
		"tempC":             24,
	}); err != nil {
		t.Fatalf("ExecuteAction failed: %v", err)
	}
	if gotAction["idempotencyKey"] != "cmd_vrev_1234" || gotAction["expectedStateRev"] != "vrev-data-2" {
		t.Fatalf("unexpected envelope fields: %+v", gotAction)
	}
	params, _ := gotAction["params"].(map[string]any)
	if len(params) != 1 || params["tempC"] != float64(24) {
		t.Fatalf("expected clean params {tempC:24}, got %+v", params)
	}
}
