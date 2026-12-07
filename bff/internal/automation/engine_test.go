package automation

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"net/http"
	"sync"
	"testing"
	"time"

	"github.com/Sailiono/domikia/bff/internal/charger"
	"github.com/Sailiono/domikia/bff/internal/commands"
	"github.com/Sailiono/domikia/bff/internal/config"
	"github.com/Sailiono/domikia/bff/internal/ha"
	"github.com/Sailiono/domikia/bff/internal/projection"
	"github.com/Sailiono/domikia/bff/internal/provider"
	"github.com/Sailiono/domikia/bff/internal/store"
)

type fakeDirectCommander struct {
	mu    sync.Mutex
	calls []string
}

func (f *fakeDirectCommander) ExecuteAction(_ context.Context, action string, _ map[string]any) error {
	f.mu.Lock()
	f.calls = append(f.calls, action)
	f.mu.Unlock()
	return nil
}

func (f *fakeDirectCommander) count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.calls)
}

type hookDirectCommander struct {
	mu     sync.Mutex
	calls  []string
	onExec func(action string) error
}

func (h *hookDirectCommander) ExecuteAction(_ context.Context, action string, _ map[string]any) error {
	h.mu.Lock()
	h.calls = append(h.calls, action)
	fn := h.onExec
	h.mu.Unlock()
	if fn != nil {
		return fn(action)
	}
	return nil
}

func (h *hookDirectCommander) count() int {
	h.mu.Lock()
	defer h.mu.Unlock()
	return len(h.calls)
}

func setupTestEnv(t *testing.T) (*store.Store, *projection.Engine, *commands.Executor, *fakeDirectCommander, *Engine) {
	t.Helper()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatalf("open memory sqlite: %v", err)
	}
	t.Cleanup(func() { _ = st.Close() })

	cfg := config.Config{}
	cfg.Resources.Vehicle.ID = "vehicle.primary"
	cfg.Resources.Charger.ID = "charger.primary"
	cfg.DirectVehicle.Enabled = true
	cfg.DirectCharger.Enabled = true

	proj := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, proj, nil)
	vehCmd := &fakeDirectCommander{}
	chgCmd := &fakeDirectCommander{}
	exec.SetDirectProviders(vehCmd, chgCmd)

	eng := NewEngine(st, proj, exec)
	return st, proj, exec, vehCmd, eng
}

func feedParkedVehicle(proj *projection.Engine, now int64, home, locked, moving bool, outTemp, cabTemp, soc float64) {
	mStatus := 0
	spd := 0.0
	if moving {
		mStatus = 1
		spd = 35.0
	}
	parkedTrue := true
	proj.OnDirectVehicle(provider.VehicleSnapshot{
		Connected:       true,
		Online:          true,
		Home:            &home,
		Locked:          &locked,
		Parked:          &parkedTrue,
		Moving:          moving,
		MoveStatus:      &mStatus,
		MoveStatusKnown: true,
		SpeedKmh:        &spd,
		SpeedKnown:      true,
		OutsideTempC:    &outTemp,
		CabinTempC:      &cabTemp,
		SOCPct:          &soc,
		StateRev:        "vrev_1",
		MeasuredAt:      &now,
		ReceivedAt:      now,
	})
}

func TestPresetsSeedDisabledByDefault(t *testing.T) {
	_, _, _, _, eng := setupTestEnv(t)
	if err := eng.SeedPresetsIfEmpty(); err != nil {
		t.Fatalf("seed presets: %v", err)
	}
	rules, err := eng.ListRules()
	if err != nil {
		t.Fatalf("list rules: %v", err)
	}
	if len(rules) != 5 {
		t.Fatalf("expected 5 presets, got %d", len(rules))
	}
	for _, r := range rules {
		if r.Enabled {
			t.Fatalf("preset %s should be disabled by default", r.ID)
		}
	}
}

func TestAllowlistRejectsHighRiskAndUnverifiedActions(t *testing.T) {
	_, _, _, _, eng := setupTestEnv(t)
	forbidden := []ActionSpec{
		{ResourceID: "vehicle.primary", ActionID: "sentry_off"},
		{ResourceID: "vehicle.primary", ActionID: "unlock"},
		{ResourceID: "vehicle.primary", ActionID: "fridge_set", Params: map[string]any{"active": true}},
		{ResourceID: "vehicle.primary", ActionID: "seat_vent", Params: map[string]any{"seat": "fl", "level": 1}},
		{ResourceID: "charger.primary", ActionID: "guest_allow"},
		{ResourceID: "room.entertainment", ActionID: "pc_power_off"},
	}
	for _, a := range forbidden {
		dto := RuleDTO{
			ID:      "bad_rule",
			Name:    "非法动作测试",
			Trigger: TriggerSpec{Kind: "manual"},
			Actions: []ActionSpec{a},
		}
		if _, err := eng.ValidateAndSave("dev_owner", dto, true); err == nil {
			t.Fatalf("expected rejection for %s.%s", a.ResourceID, a.ActionID)
		}
	}
}

func TestParkingInterlockBlocksAutomatedExecutionWhileMoving(t *testing.T) {
	_, proj, _, vehCmd, eng := setupTestEnv(t)
	now := time.Now().Unix()
	feedParkedVehicle(proj, now, false, true, true, 10, 22, 70)

	_, err := eng.ValidateAndSave("", RuleDTO{
		ID:      "rule_ac_moving",
		Name:    "行驶拦截测试",
		Trigger: TriggerSpec{Kind: "manual"},
		Actions: []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "ac_on", Params: map[string]any{"tempC": 23}}},
	}, true)
	if err != nil {
		t.Fatalf("save rule: %v", err)
	}

	res, err := eng.RunRuleNow(context.Background(), "automation:test", "rule_ac_moving", false)
	if err != nil {
		t.Fatalf("run rule err: %v", err)
	}
	if res.Status != "failed" {
		t.Fatalf("expected failed status due to vehicle_moving interlock, got %s (%s)", res.Status, res.Summary)
	}
	if vehCmd.count() != 0 {
		t.Fatalf("vehicle commander must not be invoked when moving")
	}
}

func TestGeofenceEdgeTriggerAndCooldown(t *testing.T) {
	_, proj, _, vehCmd, eng := setupTestEnv(t)
	now := time.Now().Unix() - 120
	eng.nowFn = func() int64 { return now }

	_, err := eng.ValidateAndSave("", RuleDTO{
		ID:          "rule_away_sentry",
		Name:        "离家开哨兵",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "geofence", Zone: "away"},
		Conditions:  []ConditionSpec{{Kind: "locked"}},
		Actions:     []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "sentry_on"}},
		CooldownSec: 1800,
	}, true)
	if err != nil {
		t.Fatalf("save rule: %v", err)
	}

	// First tick primes baseline while at home -> zero fires
	feedParkedVehicle(proj, now, true, true, false, 15, 20, 80)
	if fired := eng.EvaluateTick(context.Background(), now); fired != 0 {
		t.Fatalf("first tick must only prime baseline, got fired=%d", fired)
	}

	// Edge transition home -> away triggers sentry_on once
	now += 30
	feedParkedVehicle(proj, now, false, true, false, 15, 20, 78)
	if fired := eng.EvaluateTick(context.Background(), now); fired != 1 {
		t.Fatalf("expected 1 trigger on home->away edge, got %d", fired)
	}
	if vehCmd.count() != 1 {
		t.Fatalf("expected 1 vehicle dispatch, got %d", vehCmd.count())
	}

	// Re-entering and leaving again within cooldown must NOT fire
	now += 60
	feedParkedVehicle(proj, now, true, true, false, 15, 20, 77)
	eng.EvaluateTick(context.Background(), now)
	now += 60
	feedParkedVehicle(proj, now, false, true, false, 15, 20, 76)
	if fired := eng.EvaluateTick(context.Background(), now); fired != 0 {
		t.Fatalf("expected cooldown block, got fired=%d", fired)
	}
	if vehCmd.count() != 1 {
		t.Fatalf("expected still 1 dispatch inside cooldown, got %d", vehCmd.count())
	}
}

func TestDryRunDoesNotInvokeVehicle(t *testing.T) {
	_, proj, _, vehCmd, eng := setupTestEnv(t)
	now := time.Now().Unix()
	feedParkedVehicle(proj, now, true, true, false, 4, 10, 80)

	_, err := eng.ValidateAndSave("", RuleDTO{
		ID:         "rule_dry",
		Name:       "冬季预热演练",
		Trigger:    TriggerSpec{Kind: "manual"},
		Conditions: []ConditionSpec{{Kind: "at_home"}, {Kind: "outside_temp_below", Value: 8}},
		Actions:    []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "prepare_on"}},
	}, true)
	if err != nil {
		t.Fatalf("save rule: %v", err)
	}

	res, err := eng.RunRuleNow(context.Background(), "automation:test", "rule_dry", true)
	if err != nil {
		t.Fatalf("dry run err: %v", err)
	}
	if res.Status != "dry_ok" {
		t.Fatalf("expected dry_ok, got %s (%s)", res.Status, res.Summary)
	}
	if vehCmd.count() != 0 {
		t.Fatalf("dry run must not execute real upstream command")
	}

	// Revoked/unknown device ID must fail closed inside ExecuteAutomated
	resRev, err := eng.RunRuleNow(context.Background(), "revoked_dev_xyz", "rule_dry", false)
	if err != nil {
		t.Fatalf("revoked run err: %v", err)
	}
	if resRev.Status != "failed" {
		t.Fatalf("expected revoked device manual run to fail, got %s (%s)", resRev.Status, resRev.Summary)
	}
	if vehCmd.count() != 0 {
		t.Fatalf("revoked device must never execute upstream command")
	}
}

func TestRevokingOwnerDeviceDisablesOwnedAutomation(t *testing.T) {
	st, proj, _, vehCmd, eng := setupTestEnv(t)
	now := time.Now().Unix() - 120
	eng.nowFn = func() int64 { return now }
	eng.SetLocation(time.UTC)

	code, _, err := st.CreatePairingCode("OwnerPhone", time.Minute, now)
	if err != nil {
		t.Fatal(err)
	}
	dev, err := st.RedeemPairingCode(code, "ios", "OwnerPhone", "sessPub", "actPub", "jkt", now)
	if err != nil {
		t.Fatal(err)
	}
	_, err = eng.ValidateAndSave(dev.ID, RuleDTO{
		ID:          "owner_away_rule",
		Name:        "Owner Away Sentry",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "geofence", Zone: "away"},
		Conditions:  []ConditionSpec{{Kind: "locked"}},
		Actions:     []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "sentry_on"}},
		CooldownSec: 600,
	}, true)
	if err != nil {
		t.Fatal(err)
	}
	feedParkedVehicle(proj, now, true, true, false, 15, 20, 80)
	eng.EvaluateTick(context.Background(), now)

	if err := st.RevokeDevice(dev.ID, now+10); err != nil {
		t.Fatal(err)
	}
	rec, err := st.GetAutomation("owner_away_rule")
	if err != nil || rec.Enabled {
		t.Fatalf("expected revoking owner device to disable rule immediately, rec=%+v err=%v", rec, err)
	}
	now += 30
	feedParkedVehicle(proj, now, false, true, false, 15, 20, 78)
	if fired := eng.EvaluateTick(context.Background(), now); fired != 0 || vehCmd.count() != 0 {
		t.Fatalf("revoked owner rule must never fire: fired=%d calls=%d", fired, vehCmd.count())
	}
}

func TestStaleHALocationRejectedUnderFreshProviderAndOwnershipEnforced(t *testing.T) {
	st, proj, _, vehCmd, eng := setupTestEnv(t)
	now := time.Now().Unix()
	eng.nowFn = func() int64 { return now }

	// Seed stale HA home tracker alongside fresh direct mobility telemetry (without Home)
	proj.OnUpstreamStatus(true)
	_ = proj
	staleCfg := config.Config{}
	staleCfg.Resources.Vehicle.ID = "vehicle.primary"
	staleCfg.Resources.Vehicle.Tracker = "device_tracker.ev"
	staleCfg.DirectVehicle.Enabled = true
	proj2 := projection.NewEngine(staleCfg, st)
	exec2 := commands.NewExecutor(staleCfg, st, proj2, nil)
	exec2.SetDirectProviders(vehCmd, nil)
	eng2 := NewEngine(st, proj2, exec2)
	eng2.nowFn = func() int64 { return now }
	eng2.SetLocation(time.UTC)

	// Provide stale HA home tracker (>600s old) AND fresh direct vehicle provider omitting Home
	mStatus := 0
	spd := 0.0
	parked := true
	locked := true
	meas := now
	proj2.OnUpstreamStatus(true)
	proj2.OnEntitySnapshot(map[string]ha.EntityState{
		"device_tracker.ev": {
			EntityID:    "device_tracker.ev",
			State:       "home",
			LastUpdated: time.Unix(now-600, 0).UTC().Format(time.RFC3339),
		},
	})
	proj2.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, Parked: &parked, Locked: &locked,
		MoveStatus: &mStatus, MoveStatusKnown: true, SpeedKmh: &spd, SpeedKnown: true,
		StateRev:   "vrev_1",
		MeasuredAt: &meas, ReceivedAt: meas,
	})
	_, err := eng2.ValidateAndSave("dev_owner_a", RuleDTO{
		ID:         "rule_home_cond",
		Name:       "到家条件检查",
		Trigger:    TriggerSpec{Kind: "manual"},
		Conditions: []ConditionSpec{{Kind: "at_home"}},
		Actions:    []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "prepare_on"}},
	}, true)
	if err != nil {
		t.Fatalf("save rule: %v", err)
	}
	resNoHome, err := eng2.RunRuleNow(context.Background(), "dev_owner_a", "rule_home_cond", false)
	if err != nil || resNoHome.Status != "skipped" {
		t.Fatalf("expected at_home condition without fresh HA tracker to skip, got res=%+v err=%v", resNoHome, err)
	}

	// Non-owner device must be rejected (403) for update, toggle, delete, and manual run
	if _, err := eng2.ValidateAndSave("dev_other", RuleDTO{
		ID:      "rule_home_cond",
		Name:    "越权篡改",
		Trigger: TriggerSpec{Kind: "manual"},
		Actions: []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "prepare_on"}},
	}, false); err == nil {
		t.Fatal("expected non-owner update to fail")
	}
	if _, err := eng2.ToggleRule("dev_other", "rule_home_cond", true); err == nil {
		t.Fatal("expected non-owner toggle to fail")
	}
	if _, err := eng2.RunRuleNow(context.Background(), "dev_other", "rule_home_cond", true); err == nil {
		t.Fatal("expected non-owner run to fail")
	}
	if err := eng2.DeleteRule("dev_other", "rule_home_cond"); err == nil {
		t.Fatal("expected non-owner delete to fail")
	}
	if err := eng2.DeleteRule("dev_owner_a", "rule_home_cond"); err != nil {
		t.Fatalf("expected owner delete to succeed, got %v", err)
	}

	// Verify geofence edge trigger rejects stale HA tracker even with fresh mobility telemetry
	_, err = eng2.ValidateAndSave("dev_owner_a", RuleDTO{
		ID:          "rule_geo_stale_ha",
		Name:        "围栏陈旧检查",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "geofence", Zone: "away"},
		Actions:     []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "sentry_on"}},
		CooldownSec: 600,
	}, true)
	if err != nil {
		t.Fatal(err)
	}
	// Prime valid away->home transition with stale tracker (last_changed 700s ago)
	proj2.OnEntitySnapshot(map[string]ha.EntityState{
		"device_tracker.ev": {
			EntityID:    "device_tracker.ev",
			State:       "not_home",
			LastUpdated: time.Unix(now-700, 0).UTC().Format(time.RFC3339),
		},
	})
	eng2.EvaluateTick(context.Background(), now)
	if vehCmd.count() != 0 {
		t.Fatalf("stale HA tracker must not trigger geofence, got %d calls", vehCmd.count())
	}

	// Verify future-dated HA tracker (>15s ahead of now) is NOT made fresh by reconnect clamp
	proj2.OnEntitySnapshot(map[string]ha.EntityState{
		"device_tracker.ev": {
			EntityID:    "device_tracker.ev",
			State:       "home",
			LastUpdated: time.Unix(now+3600, 0).UTC().Format(time.RFC3339),
		},
	})
	mod := proj2.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"]
	if mod.Data["homeMeasuredAt"] != nil {
		t.Fatalf("future-dated HA tracker must yield nil homeMeasuredAt, got %v", mod.Data["homeMeasuredAt"])
	}
	_, err = eng2.ValidateAndSave("dev_owner_a", RuleDTO{
		ID:         "rule_home_future_check",
		Name:       "未来时钟检查",
		Trigger:    TriggerSpec{Kind: "manual"},
		Conditions: []ConditionSpec{{Kind: "at_home"}},
		Actions:    []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "prepare_on"}},
	}, true)
	if err != nil {
		t.Fatal(err)
	}
	eng2.EvaluateTick(context.Background(), now)
	resFuture, err := eng2.RunRuleNow(context.Background(), "dev_owner_a", "rule_home_future_check", false)
	if err != nil {
		t.Fatal(err)
	}
	if vehCmd.count() != 0 || resFuture.Status != "skipped" {
		t.Fatalf("future-dated tracker must skip at_home and not trigger geofence, status=%s calls=%d", resFuture.Status, vehCmd.count())
	}
}

func TestManualAutomationRunRejectedAfterSessionFamilyRevoked(t *testing.T) {
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatalf("open memory sqlite: %v", err)
	}
	t.Cleanup(func() { _ = st.Close() })

	cfg := config.Config{}
	cfg.Resources.Vehicle.ID = "vehicle.primary"
	cfg.Resources.Charger.ID = "charger.primary"
	cfg.DirectVehicle.Enabled = true
	cfg.DirectCharger.Enabled = true

	proj := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, proj, nil)
	vehCmd := &fakeDirectCommander{}
	chgCmd := &fakeDirectCommander{}
	exec.SetDirectProviders(vehCmd, chgCmd)

	eng := NewEngine(st, proj, exec)
	now := time.Now().Unix()
	eng.nowFn = func() int64 { return now }

	boolPtr := func(b bool) *bool { return &b }
	proj.OnDirectCharger(charger.Snapshot{
		Connected:   true,
		ObservedAt:  now,
		MeasuredAt:  &now,
		Plugged:     boolPtr(true),
		Charging:    boolPtr(false),
		PlugCycleID: "cyc_auto_fam",
	})

	genKey := func() (string, string) {
		priv, gErr := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if gErr != nil {
			t.Fatal(gErr)
		}
		der, _ := x509.MarshalPKIXPublicKey(&priv.PublicKey)
		xb, yb := make([]byte, 32), make([]byte, 32)
		priv.PublicKey.X.FillBytes(xb)
		priv.PublicKey.Y.FillBytes(yb)
		raw := make([]byte, 65)
		raw[0] = 0x04
		copy(raw[1:33], xb)
		copy(raw[33:65], yb)
		sum := sha256.Sum256(raw)
		return base64.StdEncoding.EncodeToString(der), hex.EncodeToString(sum[:])
	}
	sessPub, jkt := genKey()
	actPub, _ := genKey()

	code, _, err := st.CreatePairingCodeWithOptions("AutoFamPhone", time.Minute, false, now)
	if err != nil {
		t.Fatal(err)
	}
	dev, err := st.RedeemPairingCodeWithPolicy(code, "ios", "AutoFamPhone", sessPub, actPub, jkt, "legacy", now)
	if err != nil {
		t.Fatal(err)
	}
	rt1, famID, _, err := st.IssueRefreshToken(dev.ID, "", 24*time.Hour, now)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, _, err := st.RotateRefreshToken(rt1, 24*time.Hour, now+1, nil); err != nil {
		t.Fatalf("clean rotation failed: %v", err)
	}

	_, err = eng.ValidateAndSave(dev.ID, RuleDTO{
		ID:          "rule_auto_fam_rev",
		Name:        "自动充电规则",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "manual"},
		Actions:     []ActionSpec{{ResourceID: "charger.primary", ActionID: "start"}},
		CooldownSec: 60,
	}, true)
	if err != nil {
		t.Fatalf("save owned rule: %v", err)
	}

	// Revoke refresh family by replaying rt1 (keeps dev active)
	if _, _, _, err := st.RotateRefreshToken(rt1, 24*time.Hour, now+2, nil); err != store.ErrTokenReuse {
		t.Fatalf("expected ErrTokenReuse, got %v", err)
	}

	// Owned enabled rules belonging to that device must be atomically disabled
	rec, err := st.GetAutomation("rule_auto_fam_rev")
	if err != nil {
		t.Fatal(err)
	}
	if rec.Enabled {
		t.Fatalf("expected owned rule to be disabled when refresh family was revoked")
	}

	// Manual run with revoked family must fail closed (401 session_revoked) with 0 dispatches
	_, err = eng.RunRuleNowWithSession(context.Background(), dev.ID, famID, "rule_auto_fam_rev", false)
	var actErr *commands.ActionError
	if !errors.As(err, &actErr) || actErr.HTTPStatus != http.StatusUnauthorized || actErr.Code != "session_revoked" {
		t.Fatalf("expected 401 session_revoked on RunRuleNowWithSession, got err=%v", err)
	}

	// Lock-recheck inside ExecuteAutomatedOwnedWithSession must also reject revoked family directly
	_, err = exec.ExecuteAutomatedOwnedWithSession(context.Background(), dev.ID, dev.ID, famID, "charger.primary", "start", nil, false)
	if !errors.As(err, &actErr) || actErr.HTTPStatus != http.StatusUnauthorized || actErr.Code != "session_revoked" {
		t.Fatalf("expected 401 session_revoked inside ExecuteAutomatedOwnedWithSession, got err=%v", err)
	}
	if chgCmd.count() != 0 {
		t.Fatalf("expected 0 charger dispatches after session family revocation, got %d", chgCmd.count())
	}
}

func TestAutomationMutationsRejectedAfterSessionFamilyRevoked(t *testing.T) {
	cfg := config.Config{
		DirectCharger: config.DirectChargerConfig{Enabled: true},
		Resources: config.ResourcesConfig{
			Vehicle: config.VehicleMapping{ID: "vehicle.primary"},
			Charger: config.ChargerMapping{ID: "charger.primary"},
		},
	}
	_ = cfg.NormalizeAndValidate()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()

	proj := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, proj, nil)
	eng := NewEngine(st, proj, exec)
	now := time.Now().Unix()
	eng.nowFn = func() int64 { return now }
	genKey := func() (string, string) {
		k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		spki, err := x509.MarshalPKIXPublicKey(&k.PublicKey)
		if err != nil {
			t.Fatal(err)
		}
		h := sha256.Sum256(spki)
		return base64.StdEncoding.EncodeToString(spki), hex.EncodeToString(h[:])
	}
	sessPub, jkt := genKey()
	actPub, _ := genKey()

	code, _, err := st.CreatePairingCodeWithOptions("AutoMutPhone", time.Minute, false, now)
	if err != nil {
		t.Fatal(err)
	}
	dev, err := st.RedeemPairingCodeWithPolicy(code, "ios", "AutoMutPhone", sessPub, actPub, jkt, "legacy", now)
	if err != nil {
		t.Fatal(err)
	}
	rt1, famID, _, err := st.IssueRefreshToken(dev.ID, "", 24*time.Hour, now)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, _, err := st.RotateRefreshToken(rt1, 24*time.Hour, now+1, nil); err != nil {
		t.Fatalf("clean rotation failed: %v", err)
	}

	created, err := eng.ValidateAndSaveWithSession(dev.ID, famID, RuleDTO{
		ID:          "rule_mut_fam_rev",
		Name:        "自动停充规则",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "manual"},
		Actions:     []ActionSpec{{ResourceID: "charger.primary", ActionID: "stop"}},
		CooldownSec: 60,
	}, true)
	if err != nil {
		t.Fatalf("create rule with active family failed: %v", err)
	}

	// Revoke famID by replaying rt1 (keeps dev active, disables owned enabled rules)
	if _, _, _, err := st.RotateRefreshToken(rt1, 24*time.Hour, now+2, nil); err != store.ErrTokenReuse {
		t.Fatalf("expected ErrTokenReuse, got %v", err)
	}

	var actErr *commands.ActionError

	if _, err := eng.ToggleRuleWithSession(dev.ID, famID, created.ID, true); !errors.As(err, &actErr) || actErr.HTTPStatus != http.StatusUnauthorized || actErr.Code != "session_revoked" {
		t.Fatalf("expected 401 session_revoked on ToggleRuleWithSession, got err=%v", err)
	}
	recAfterToggle, err := st.GetAutomation(created.ID)
	if err != nil || recAfterToggle.Enabled {
		t.Fatalf("expected rule to remain disabled after revoked toggle, rec=%+v err=%v", recAfterToggle, err)
	}

	if _, err := eng.ValidateAndSaveWithSession(dev.ID, famID, RuleDTO{
		ID:          "rule_mut_new_blocked",
		Name:        "拦截新建规则",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "manual"},
		Actions:     []ActionSpec{{ResourceID: "charger.primary", ActionID: "stop"}},
		CooldownSec: 60,
	}, true); !errors.As(err, &actErr) || actErr.HTTPStatus != http.StatusUnauthorized || actErr.Code != "session_revoked" {
		t.Fatalf("expected 401 session_revoked on create with revoked family, got err=%v", err)
	}
	if _, err := st.GetAutomation("rule_mut_new_blocked"); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("expected blocked rule not to be persisted, got err=%v", err)
	}

	reEnableDTO := created
	reEnableDTO.Enabled = true
	if _, err := eng.ValidateAndSaveWithSession(dev.ID, famID, reEnableDTO, false); !errors.As(err, &actErr) || actErr.HTTPStatus != http.StatusUnauthorized || actErr.Code != "session_revoked" {
		t.Fatalf("expected 401 session_revoked on update with revoked family, got err=%v", err)
	}
	recAfterUpdate, err := st.GetAutomation(created.ID)
	if err != nil || recAfterUpdate.Enabled {
		t.Fatalf("expected rule to remain disabled after revoked update, rec=%+v err=%v", recAfterUpdate, err)
	}

	if err := eng.DeleteRuleWithSession(dev.ID, famID, created.ID); !errors.As(err, &actErr) || actErr.HTTPStatus != http.StatusUnauthorized || actErr.Code != "session_revoked" {
		t.Fatalf("expected 401 session_revoked on delete with revoked family, got err=%v", err)
	}
	if _, err := st.GetAutomation(created.ID); err != nil {
		t.Fatalf("expected rule still to exist after revoked delete, got err=%v", err)
	}

	// New active session family on the same active device CAN re-enable the rule
	_, famID2, _, err := st.IssueRefreshToken(dev.ID, "", 24*time.Hour, now+3)
	if err != nil {
		t.Fatal(err)
	}
	reEnabled, err := eng.ToggleRuleWithSession(dev.ID, famID2, created.ID, true)
	if err != nil || !reEnabled.Enabled {
		t.Fatalf("expected active session family to toggle rule on, err=%v rule=%+v", err, reEnabled)
	}
}

func TestScheduledAutomationActionBlockedAfterSessionRevocationMidRun(t *testing.T) {
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatalf("open memory sqlite: %v", err)
	}
	t.Cleanup(func() { _ = st.Close() })

	cfg := config.Config{}
	cfg.Resources.Vehicle.ID = "vehicle.primary"
	cfg.Resources.Charger.ID = "charger.primary"
	cfg.DirectVehicle.Enabled = true
	cfg.DirectCharger.Enabled = true

	proj := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, proj, nil)

	now := time.Now().Unix()
	boolPtr := func(b bool) *bool { return &b }
	intPtr := func(v int) *int { return &v }
	floatPtr := func(v float64) *float64 { return &v }

	proj.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, Parked: boolPtr(true), Moving: false,
		MoveStatus: intPtr(0), MoveStatusKnown: true,
		SpeedKmh: floatPtr(0), SpeedKnown: true,
		StateRev: "vrev_sched_1", MeasuredAt: &now, ReceivedAt: now,
	})
	proj.OnDirectCharger(charger.Snapshot{
		Connected: true, ObservedAt: now, MeasuredAt: &now,
		Plugged: boolPtr(true), Charging: boolPtr(false), PlugCycleID: "cyc_sched_1",
	})

	genKey := func() (string, string) {
		k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		spki, err := x509.MarshalPKIXPublicKey(&k.PublicKey)
		if err != nil {
			t.Fatal(err)
		}
		h := sha256.Sum256(spki)
		return base64.StdEncoding.EncodeToString(spki), hex.EncodeToString(h[:])
	}
	sessPub, jkt := genKey()
	actPub, _ := genKey()
	code, _, err := st.CreatePairingCodeWithOptions("SchedMidPhone", time.Minute, false, now)
	if err != nil {
		t.Fatal(err)
	}
	dev, err := st.RedeemPairingCodeWithPolicy(code, "ios", "SchedMidPhone", sessPub, actPub, jkt, "legacy", now)
	if err != nil {
		t.Fatal(err)
	}
	rt1, famID, _, err := st.IssueRefreshToken(dev.ID, "", 24*time.Hour, now)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, _, err := st.RotateRefreshToken(rt1, 24*time.Hour, now+1, nil); err != nil {
		t.Fatalf("clean rotation failed: %v", err)
	}

	vehHook := &hookDirectCommander{
		onExec: func(action string) error {
			// Simulate refresh-token reuse revoking famID mid-run after Action 1 executes
			if _, _, _, err := st.RotateRefreshToken(rt1, 24*time.Hour, now+2, nil); err != store.ErrTokenReuse {
				t.Fatalf("expected ErrTokenReuse during mid-run revocation, got %v", err)
			}
			_ = famID
			return nil
		},
	}
	chgCmd := &fakeDirectCommander{}
	exec.SetDirectProviders(vehHook, chgCmd)

	eng := NewEngine(st, proj, exec)
	eng.nowFn = func() int64 { return now }

	hhmm := time.Unix(now, 0).Format("15:04")
	created, err := eng.ValidateAndSaveWithSession(dev.ID, famID, RuleDTO{
		ID:          "rule_sched_mid_rev",
		Name:        "定时两步自动化",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "schedule", TimeHHMM: hhmm},
		Actions:     []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "ac_off"}, {ResourceID: "charger.primary", ActionID: "start"}},
		CooldownSec: 60,
	}, true)
	if err != nil {
		t.Fatalf("save scheduled rule: %v", err)
	}
	initialVer := created.Version

	// First tick initializes previous telemetry baselines
	eng.EvaluateTick(context.Background(), now-60)
	// Second tick matches hhmm, reserves rule, runs Action 1 (revoking family), and must block Action 2
	eng.EvaluateTick(context.Background(), now)

	if vehHook.count() != 1 {
		t.Fatalf("expected Action 1 to run once before revocation, got %d", vehHook.count())
	}
	if chgCmd.count() != 0 {
		t.Fatalf("expected Action 2 to be blocked after mid-run session revocation, got %d charger calls", chgCmd.count())
	}

	afterRec, err := st.GetAutomation(created.ID)
	if err != nil {
		t.Fatal(err)
	}
	if afterRec.Enabled || afterRec.Version <= initialVer {
		t.Fatalf("expected rule disabled and version incremented after revocation, got enabled=%v ver=%d initialVer=%d", afterRec.Enabled, afterRec.Version, initialVer)
	}

	_, err = exec.ExecuteAutomatedWithGuards(context.Background(), "automation:"+created.ID, dev.ID, "", commands.AutomatedGuardOpts{
		RuleID:              created.ID,
		RuleUID:             created.RuleUID,
		ExpectedRuleVersion: initialVer,
		RequireRuleEnabled:  true,
	}, "charger.primary", "start", nil, false)
	var actErr *commands.ActionError
	if !errors.As(err, &actErr) || actErr.HTTPStatus != http.StatusConflict || actErr.Code != "rule_revoked" {
		t.Fatalf("expected 409 rule_revoked for stale reservation, got err=%v", err)
	}
	if chgCmd.count() != 0 {
		t.Fatalf("expected 0 charger dispatches after stale reservation check, got %d", chgCmd.count())
	}
}

func TestAutomationConditionReevaluatedUnderLockAndRuleUIDBlocksDeleteRecreate(t *testing.T) {
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatalf("open memory sqlite: %v", err)
	}
	t.Cleanup(func() { _ = st.Close() })

	cfg := config.Config{}
	cfg.Resources.Vehicle.ID = "vehicle.primary"
	cfg.Resources.Charger.ID = "charger.primary"
	cfg.DirectVehicle.Enabled = true
	cfg.DirectCharger.Enabled = true

	proj := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, proj, nil)

	now := time.Now().Unix()
	boolPtr := func(b bool) *bool { return &b }
	intPtr := func(v int) *int { return &v }
	floatPtr := func(v float64) *float64 { return &v }

	seedParkedWithSOC := func(soc float64, rev string) {
		proj.OnDirectVehicle(provider.VehicleSnapshot{
			Connected: true, Online: true, Parked: boolPtr(true), Moving: false,
			MoveStatus: intPtr(0), MoveStatusKnown: true,
			SpeedKmh: floatPtr(0), SpeedKnown: true,
			SOCPct:   &soc,
			StateRev: rev, MeasuredAt: &now, ReceivedAt: now,
		})
	}
	seedParkedWithSOC(70, "vrev_cond_1")
	proj.OnDirectCharger(charger.Snapshot{
		Connected: true, ObservedAt: now, MeasuredAt: &now,
		Plugged: boolPtr(true), Charging: boolPtr(false), PlugCycleID: "cyc_cond_1",
	})

	genKey := func() (string, string) {
		k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		spki, err := x509.MarshalPKIXPublicKey(&k.PublicKey)
		if err != nil {
			t.Fatal(err)
		}
		h := sha256.Sum256(spki)
		return base64.StdEncoding.EncodeToString(spki), hex.EncodeToString(h[:])
	}
	sessPub, jkt := genKey()
	actPub, _ := genKey()
	code, _, err := st.CreatePairingCodeWithOptions("CondPhone", time.Minute, false, now)
	if err != nil {
		t.Fatal(err)
	}
	dev, err := st.RedeemPairingCodeWithPolicy(code, "ios", "CondPhone", sessPub, actPub, jkt, "legacy", now)
	if err != nil {
		t.Fatal(err)
	}
	rt1, famID, _, err := st.IssueRefreshToken(dev.ID, "", 24*time.Hour, now)
	if err != nil {
		t.Fatal(err)
	}
	_ = rt1

	var onVeh func()
	vehHook := &hookDirectCommander{
		onExec: func(_ string) error {
			if onVeh != nil {
				onVeh()
			}
			return nil
		},
	}
	chgCmd := &fakeDirectCommander{}
	exec.SetDirectProviders(vehHook, chgCmd)

	eng := NewEngine(st, proj, exec)
	eng.nowFn = func() int64 { return now }

	// Case 1: Condition expires mid-run before Action 2 acquires its resource lock
	onVeh = func() {
		seedParkedWithSOC(90, "vrev_cond_2")
	}
	rCond, err := eng.ValidateAndSaveWithSession(dev.ID, famID, RuleDTO{
		ID:          "rule_cond_mid",
		Name:        "低电量才允许执行",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "manual"},
		Conditions:  []ConditionSpec{{Kind: "soc_below", Value: 80}},
		Actions:     []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "ac_off"}, {ResourceID: "charger.primary", ActionID: "start"}},
		CooldownSec: 60,
	}, true)
	if err != nil {
		t.Fatalf("save cond rule: %v", err)
	}
	resCond, err := eng.RunRuleNowWithSession(context.Background(), dev.ID, famID, rCond.ID, false)
	if err != nil {
		t.Fatalf("RunRuleNowWithSession unexpected err: %v", err)
	}
	if resCond.Status != "partial" || vehHook.count() != 1 || chgCmd.count() != 0 {
		t.Fatalf("expected Action 2 blocked when condition failed mid-run, res=%+v veh=%d chg=%d", resCond, vehHook.count(), chgCmd.count())
	}

	// Case 2: Delete + recreate with the SAME ID (both start at version=1) must fail under-lock due to distinct RuleUID
	rRecreate, err := eng.ValidateAndSaveWithSession(dev.ID, famID, RuleDTO{
		ID:          "rule_recreate_uid",
		Name:        "重建规则 v1",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "manual"},
		Actions:     []ActionSpec{{ResourceID: "charger.primary", ActionID: "start"}},
		CooldownSec: 60,
	}, true)
	if err != nil || rRecreate.RuleUID == "" || rRecreate.Version != 1 {
		t.Fatalf("expected RuleUID populated and version=1, err=%v r=%+v", err, rRecreate)
	}
	if err := eng.DeleteRuleWithSession(dev.ID, famID, rRecreate.ID); err != nil {
		t.Fatalf("delete recreated rule: %v", err)
	}
	rRecreated, err := eng.ValidateAndSaveWithSession(dev.ID, famID, RuleDTO{
		ID:          "rule_recreate_uid",
		Name:        "重建规则 v2",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "manual"},
		Actions:     []ActionSpec{{ResourceID: "charger.primary", ActionID: "start"}},
		CooldownSec: 60,
	}, true)
	if err != nil || rRecreated.RuleUID == "" || rRecreated.RuleUID == rRecreate.RuleUID || rRecreated.Version != 1 {
		t.Fatalf("expected new unique RuleUID with version=1, orig=%q new=%q ver=%d err=%v", rRecreate.RuleUID, rRecreated.RuleUID, rRecreated.Version, err)
	}
	_, err = exec.ExecuteAutomatedWithGuards(context.Background(), "automation:"+rRecreate.ID, dev.ID, "", commands.AutomatedGuardOpts{
		RuleID:              rRecreate.ID,
		RuleUID:             rRecreate.RuleUID,
		ExpectedRuleVersion: rRecreate.Version,
		RequireRuleEnabled:  true,
	}, "charger.primary", "start", nil, false)
	var actErr *commands.ActionError
	if !errors.As(err, &actErr) || actErr.HTTPStatus != http.StatusConflict || actErr.Code != "rule_revoked" {
		t.Fatalf("expected 409 rule_revoked for stale RuleUID after delete+recreate, got %v", err)
	}
	if chgCmd.count() != 0 {
		t.Fatalf("expected 0 charger dispatches after stale RuleUID check, got %d", chgCmd.count())
	}

	// Case 3: Manual run edited mid-flight bumps version -> Action 2 blocked under lock
	seedParkedWithSOC(70, "vrev_cond_3")
	rManualEdit, err := eng.ValidateAndSaveWithSession(dev.ID, famID, RuleDTO{
		ID:          "rule_manual_mid_edit",
		Name:        "手动运行中途编辑",
		Enabled:     true,
		Trigger:     TriggerSpec{Kind: "manual"},
		Actions:     []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "ac_off"}, {ResourceID: "charger.primary", ActionID: "start"}},
		CooldownSec: 60,
	}, true)
	if err != nil {
		t.Fatal(err)
	}
	onVeh = func() {
		updated := rManualEdit
		updated.Name = "已编辑移除后续动作"
		updated.Actions = []ActionSpec{{ResourceID: "vehicle.primary", ActionID: "ac_off"}}
		if _, uErr := eng.ValidateAndSaveWithSession(dev.ID, famID, updated, false); uErr != nil {
			t.Fatalf("mid-run edit failed: %v", uErr)
		}
	}
	resManual, err := eng.RunRuleNowWithSession(context.Background(), dev.ID, famID, rManualEdit.ID, false)
	if err != nil {
		t.Fatalf("manual run err: %v", err)
	}
	if resManual.Status != "partial" || vehHook.count() != 2 || chgCmd.count() != 0 {
		t.Fatalf("expected Action 2 blocked after mid-run manual edit, res=%+v veh=%d chg=%d", resManual, vehHook.count(), chgCmd.count())
	}

	// Case 4: Malformed stored ConditionsJSON must fail closed in recordToDTO (never silent unconditional)
	badRec := store.AutomationRule{
		ID:             "rule_bad_cond",
		RuleUID:        "ruid_bad",
		Name:           "损坏条件",
		TriggerJSON:    `{"kind":"manual"}`,
		ConditionsJSON: `{"not":"an array"}`,
		ActionsJSON:    `[{"resourceId":"charger.primary","actionId":"start"}]`,
		Version:        1,
	}
	if _, err := recordToDTO(badRec); err == nil {
		t.Fatal("expected malformed ConditionsJSON to fail closed in recordToDTO")
	}
}
