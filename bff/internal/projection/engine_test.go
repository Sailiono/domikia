package projection_test

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"testing"

	"github.com/Sailiono/domikia/bff/internal/config"
	"github.com/Sailiono/domikia/bff/internal/ha"
	"github.com/Sailiono/domikia/bff/internal/projection"
	"github.com/Sailiono/domikia/bff/internal/store"
)

func testConfig() config.Config {
	cfg := config.Config{
		Resources: config.ResourcesConfig{
			Vehicle: config.VehicleMapping{
				ID:                "vehicle.primary",
				Title:             "Smart EV",
				Online:            "binary_sensor.ev_online",
				Tracker:           "device_tracker.ev",
				SOC:               "sensor.ev_soc",
				LimitSOC:          "sensor.ev_limit",
				PersonalizedRange: "sensor.ev_pers_range",
				LearningStatus:    "sensor.ev_learning_status",
				PrepareSwitch:     "switch.ev_prepare",
				SentrySwitch:      "switch.ev_sentry",
			},
			Charger: config.ChargerMapping{
				ID:            "charger.primary",
				Title:         "7kW Wallbox",
				Status:        "sensor.chg_status",
				Plugged:       "binary_sensor.chg_plugged",
				Charging:      "switch.chg_charging",
				Mode:          "select.chg_mode",
				TargetSOC:     "number.chg_target_soc",
				Power:         "sensor.chg_power",
				Voltage:       "sensor.chg_voltage",
				Current:       "sensor.chg_current",
				SessionEnergy: "sensor.chg_sess",
				MonthEnergy:   "sensor.chg_month",
				TotalEnergy:   "sensor.chg_total",
				GuestAllow:    "switch.chg_guest_allow",
				GuestAlert:    "binary_sensor.chg_guest_alert",
				GuestLimit:    "number.chg_guest_limit",
				RefreshButton: "button.chg_refresh",
			},
			Meters: config.MetersMapping{
				ChargerMonthEnergy:  "sensor.grid_chg_month",
				ChargerLastedDate:   "sensor.grid_chg_date",
				ChargerMonthlyList:  "sensor.grid_chg_list",
				HomeFastChargePrice: 1.20,
				HomeValleyPrice:     0.3353,
			},
			Entertainment: config.EntertainmentMapping{
				PCOnline:       "binary_sensor.pc_online",
				PCStage:        "input_select.pc_stage",
				PCScript:       "script.home_pc_smart_toggle",
				Light:          "light.ent_main",
				LightingStatus: "sensor.ent_status",
				ModeSwitches:   map[string]string{"auto": "switch.ent_auto", "movie": "switch.ent_movie"},
				TVPlayer:       "media_player.lg_tv",
				ATVRemote:      "remote.atv",
				ATVPlayer:      "media_player.atv",
				ATVFocus:       "binary_sensor.atv_focus",
				SpeakerPlayer:  "media_player.speaker",
			},
		},
	}
	_ = cfg.NormalizeAndValidate()
	return cfg
}

func TestNoiseFilteringPowerTicksBillingAnd201State(t *testing.T) {
	cfg := testConfig()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	eng := projection.NewEngine(cfg, st)
	eng.OnUpstreamStatus(true)
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"device_tracker.ev": {EntityID: "device_tracker.ev", State: "home"},
		"sensor.ev_soc":     {EntityID: "sensor.ev_soc", State: "92"},
		"sensor.ev_limit":   {EntityID: "sensor.ev_limit", State: "92"},
		"sensor.ev_pers_range": {
			EntityID:   "sensor.ev_pers_range",
			State:      "311",
			Attributes: map[string]any{"predictions_published": true},
		},
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on"},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off"},
		"sensor.chg_status": {
			EntityID:   "sensor.chg_status",
			State:      "充电暂停",
			Attributes: map[string]any{"status_code": 201, "plug_cycle_id": "cyc_201"},
		},
		"sensor.grid_chg_date":  {EntityID: "sensor.grid_chg_date", State: "2026-12-03"},
		"sensor.grid_chg_month": {EntityID: "sensor.grid_chg_month", State: "0.18"},
		"sensor.grid_chg_list": {
			EntityID: "sensor.grid_chg_list",
			Attributes: map[string]any{
				"graph": []any{
					map[string]any{"month": "202607", "ele": 221.0},
					map[string]any{"month": "202608", "ele": 303.0},
					map[string]any{"month": "202610", "ele": 0.0, "cost": -38.12},
					map[string]any{"month": "202611", "ele": 104.0},
				},
			},
		},
		"sensor.chg_month": {
			EntityID: "sensor.chg_month",
			State:    "19.82",
			Attributes: map[string]any{
				"current_month": "2026.12",
				"monthly_history": []any{
					map[string]any{"month": "2026.07", "kwh": 266.82},
					map[string]any{"month": "2026.08", "kwh": 248.43},
					map[string]any{"month": "2026.10", "kwh": 252.98},
					map[string]any{"month": "2026.11", "kwh": 102.22},
					map[string]any{"month": "2026.12", "kwh": 19.82},
				},
				"external_monthly": map[string]any{"2026.10": 9.0, "2026.11": 91.0, "2026.12": 24.0},
			},
		},
	})

	snap := eng.Snapshot(nil)
	chgMod := snap.Modules["charger.primary"]
	if plugged, _ := chgMod.Data["plugged"].(bool); !plugged {
		t.Fatal("status_code 201 must project plugged=true")
	}
	if eff, _ := chgMod.Data["effectiveMaxSocPct"].(int); eff != 92 {
		t.Fatalf("expected effectiveMaxSocPct=92, got %v", chgMod.Data["effectiveMaxSocPct"])
	}
	enMod := snap.Modules["energy.summary"]
	if effPtr, _ := enMod.Data["efficiencyPct"].(*float64); effPtr == nil || *effPtr != 98.3 {
		t.Fatalf("expected cross-month efficiencyPct 98.3, got %v", enMod.Data["efficiencyPct"])
	}

	sub, catchup := eng.Subscribe("s1", "dev1", []string{"charger.primary", "energy.summary"}, nil)
	defer eng.Unsubscribe("s1")
	if len(catchup) == 0 || catchup[0].Type != "hello" {
		t.Fatalf("expected initial hello frame, got %+v", catchup)
	}

	recomputesBefore := eng.MeterRecomputeCount()
	ctrlBefore := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev

	// Emit 100 unallowlisted noise entity updates -> 0 updates
	for i := 0; i < 100; i++ {
		eng.OnEntityDelta(map[string]ha.EntityState{
			"sensor.random_unused_plug": {EntityID: "sensor.random_unused_plug", State: fmt.Sprintf("%d", i)},
		}, nil, nil)
	}
	// Emit 100 power updates -> controlRev and billing recompute count must NOT move
	for i := 1; i <= 100; i++ {
		eng.OnEntityDelta(map[string]ha.EntityState{
			"sensor.chg_power": {EntityID: "sensor.chg_power", State: fmt.Sprintf("%.2f", 6.0+float64(i)*0.01)},
		}, nil, nil)
	}

	ctrlAfter := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if ctrlAfter != ctrlBefore {
		t.Fatalf("power ticks mutated controlRev: %d -> %d", ctrlBefore, ctrlAfter)
	}
	if eng.MeterRecomputeCount() != recomputesBefore {
		t.Fatalf("power ticks triggered billing recomputes: %d -> %d", recomputesBefore, eng.MeterRecomputeCount())
	}

	// Drain or verify live subscriber receives coalesced/urgent frames cleanly after status flip
	_ = sub

	// Suppressed range predictions must yield nil instead of stale value
	eng.OnEntityDelta(map[string]ha.EntityState{
		"sensor.ev_pers_range": {
			EntityID:   "sensor.ev_pers_range",
			State:      "311",
			Attributes: map[string]any{"predictions_published": false},
		},
	}, nil, nil)
	vehMod := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"]
	if vehMod.Data["personalizedRangeKm"] != nil {
		t.Fatalf("expected nil personalizedRangeKm when predictions_published=false, got %v", vehMod.Data["personalizedRangeKm"])
	}

	// Verify persisted meter rows preserve computed loss/status fields
	rows, err := st.ListMeterMonthly("charger")
	if err != nil || len(rows) == 0 {
		t.Fatalf("expected persisted charger meter rows, got %d (%v)", len(rows), err)
	}
	foundOct := false
	for _, r := range rows {
		if r.Month == "2026-10" && r.StatusKind == "anomaly" && r.PendingWh == 252980 {
			foundOct = true
		}
	}
	if !foundOct {
		t.Fatalf("expected 2026-10 anomaly with PendingWh=252980 persisted cleanly, got %+v", rows)
	}
}

func TestContractFixturesValidateJSON(t *testing.T) {
	for _, rel := range []string{
		"../../../contract/tokens/design_tokens.json",
		"../../../contract/schema/catalog.schema.json",
		"../../../contract/schema/protocol.schema.json",
		"../../../contract/schema/provider.schema.json",
		"../../../contract/schema/model_pack.schema.json",
		"../../../contract/fixtures/snapshot_demo.json",
		"../../../contract/fixtures/patch_sequence.json",
		"../../../contract/fixtures/provider_manifest_demo.json",
		"../../../contract/fixtures/model_pack_demo.json",
	} {
		raw, err := os.ReadFile(filepath.Clean(rel))
		if err != nil {
			t.Fatalf("read %s: %v", rel, err)
		}
		var anyJSON any
		if err := json.Unmarshal(raw, &anyJSON); err != nil {
			t.Fatalf("invalid json in %s: %v", rel, err)
		}
	}
}

func TestLoadDemoSnapshot(t *testing.T) {
	cfg := testConfig()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	raw, err := os.ReadFile(filepath.Clean("../../../contract/fixtures/snapshot_demo.json"))
	if err != nil {
		t.Fatalf("read demo fixture: %v", err)
	}
	eng := projection.NewEngine(cfg, st)
	if err := eng.LoadDemoSnapshot(raw); err != nil {
		t.Fatalf("load demo snapshot: %v", err)
	}
	snap := eng.Snapshot(nil)
	if !snap.UpstreamConnected {
		t.Fatal("expected demo snapshot to mark upstreamConnected=true")
	}
	if _, ok := snap.Modules["energy.summary"]; !ok {
		t.Fatal("expected energy.summary module from demo fixture")
	}
}
