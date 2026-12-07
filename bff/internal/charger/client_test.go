package charger_test

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/Sailiono/domikia/bff/internal/charger"
)

type capSink struct {
	got charger.Snapshot
}

func (s *capSink) OnDirectCharger(snap charger.Snapshot) {
	s.got = snap
}

func TestDirectChargerPollAndAction(t *testing.T) {
	var started bool
	var gotEnvelope map[string]any
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer test-secret" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		switch r.URL.Path {
		case "/v1/manifest":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"schemaVersion": 1,
				"id":            "mock-evse",
				"name":          "Mock EVSE",
				"version":       "1.0.0",
				"kind":          "energy.evse",
				"capabilities": []map[string]any{
					{"actionId": "start", "label": "Start", "level": "L2", "confirm": "slide", "requiresPrecondition": true},
				},
			})
			return
		case "/v1/state":
			charging := started
			_ = json.NewEncoder(w).Encode(map[string]any{
				"connected":  true,
				"observedAt": 1765000000,
				"cycleId":    "cyc_1",
				"data": map[string]any{
					"cloud_online":       true,
					"status_code":        102,
					"status_desc":        "已插枪待机",
					"plugged":            true,
					"charging":           charging,
					"vehicle":            "self",
					"vehicle_label":      "Primary Vehicle",
					"token_refresh_days": 29.5,
					"mode":               "谷电定时(22:00)",
					"target_soc":         90,
					"plug_cycle_id":      "cyc_1",
					"current_month":      "2026.12",
				},
			})
		case "/v1/actions/start":
			_ = json.NewDecoder(r.Body).Decode(&gotEnvelope)
			started = true
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "uncertain": false, "message": "ok"})
		default:
			t.Fatalf("unexpected path: %s", r.URL.Path)
		}
	}))
	defer ts.Close()

	tokFile := filepath.Join(t.TempDir(), "charger.token")
	if err := os.WriteFile(tokFile, []byte("test-secret\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	sink := &capSink{}
	cli, err := charger.NewClient(ts.URL, tokFile, time.Second, sink)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := cli.FetchManifest(context.Background()); err != nil || !cli.ManifestReady() {
		t.Fatalf("expected valid charger manifest, err=%v ready=%v", err, cli.ManifestReady())
	}
	snap, err := cli.PollOnce(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if !snap.Connected || snap.Plugged == nil || !*snap.Plugged || snap.Charging == nil || *snap.Charging {
		t.Fatalf("unexpected initial snap: %+v", snap)
	}
	if snap.GuestAllow != nil {
		t.Fatalf("expected omitted guest_allow to decode as nil, got %+v", *snap.GuestAllow)
	}
	if err := cli.ExecuteAction(context.Background(), "start", map[string]any{"_idempotencyKey": "cmd_test_1234", "_expectedCycleId": "cyc_1"}); err != nil {
		t.Fatal(err)
	}
	if gotEnvelope["idempotencyKey"] != "cmd_test_1234" || gotEnvelope["expectedCycleId"] != "cyc_1" {
		t.Fatalf("expected Provider Protocol v1 ActionRequest envelope, got %+v", gotEnvelope)
	}
	if sink.got.Charging == nil || !*sink.got.Charging {
		t.Fatalf("expected post-action poll to observe charging=true, got %+v", sink.got.Charging)
	}
}

func TestDirectChargerEmptyTokenAnd504Uncertain(t *testing.T) {
	emptyTok := filepath.Join(t.TempDir(), "empty.token")
	_ = os.WriteFile(emptyTok, []byte("   \n"), 0o600)
	if _, err := charger.NewClient("http://127.0.0.1:8092", emptyTok, time.Second, nil); err == nil {
		t.Fatal("expected empty charger token to fail closed")
	}

	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusGatewayTimeout)
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "uncertain": true, "error": "timed out"})
	}))
	defer ts.Close()

	tokFile := filepath.Join(t.TempDir(), "charger.token")
	_ = os.WriteFile(tokFile, []byte("tok"), 0o600)
	cli, err := charger.NewClient(ts.URL, tokFile, time.Second, nil)
	if err != nil {
		t.Fatal(err)
	}
	err = cli.ExecuteAction(context.Background(), "start", nil)
	var ind interface{ IsIndeterminate() bool }
	if !errors.As(err, &ind) || !ind.IsIndeterminate() {
		t.Fatalf("expected 504 response to return indeterminate error, got %v", err)
	}
}

func TestDirectChargerKindMismatchAndMissingOKUncertain(t *testing.T) {
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/v1/manifest":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"schemaVersion": 1, "id": "wrong-kind", "name": "Wrong", "version": "1.0.0",
				"kind": "telemetry.mobility", "capabilities": []any{},
			})
		case "/v1/actions/start":
			_ = json.NewEncoder(w).Encode(map[string]any{"message": "missing ok and uncertain"})
		}
	}))
	defer ts.Close()
	tokFile := filepath.Join(t.TempDir(), "charger.token")
	_ = os.WriteFile(tokFile, []byte("tok"), 0o600)
	cli, err := charger.NewClient(ts.URL, tokFile, time.Second, nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := cli.FetchManifest(context.Background()); err == nil || cli.ManifestReady() {
		t.Fatal("expected manifest kind mismatch to fail closed")
	}
	err = cli.ExecuteAction(context.Background(), "start", nil)
	var ind interface{ IsIndeterminate() bool }
	if !errors.As(err, &ind) || !ind.IsIndeterminate() {
		t.Fatalf("expected missing ok/uncertain in 200 reply to return indeterminate error, got %v", err)
	}
}

func TestDirectChargerRejectsCycleConflictAndMissingEnvelopeConnected(t *testing.T) {
	mode := "missing_connected"
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch mode {
		case "missing_connected":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"observedAt": 1765000000,
				"data":       map[string]any{"cloud_online": true, "plugged": true},
			})
		case "cycle_conflict":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"connected":  true,
				"observedAt": 1765000000,
				"cycleId":    "cyc_env",
				"data":       map[string]any{"plugged": true, "plug_cycle_id": "cyc_nested"},
			})
		}
	}))
	defer ts.Close()
	tokFile := filepath.Join(t.TempDir(), "charger.token")
	_ = os.WriteFile(tokFile, []byte("tok"), 0o600)
	cli, err := charger.NewClient(ts.URL, tokFile, time.Second, nil)
	if err != nil {
		t.Fatal(err)
	}
	snap, err := cli.PollOnce(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if snap.Connected {
		t.Fatalf("expected missing envelope connected to fail closed even with cloud_online=true")
	}
	mode = "cycle_conflict"
	if _, err := cli.PollOnce(context.Background()); err == nil {
		t.Fatal("expected conflicting envelope cycleId and data.plug_cycle_id to fail")
	}
}
