package commands_test

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	_ "modernc.org/sqlite"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/Sailiono/domikia/bff/internal/auth"
	"github.com/Sailiono/domikia/bff/internal/charger"
	"github.com/Sailiono/domikia/bff/internal/commands"
	"github.com/Sailiono/domikia/bff/internal/config"
	"github.com/Sailiono/domikia/bff/internal/ha"
	"github.com/Sailiono/domikia/bff/internal/httpapi"
	"github.com/Sailiono/domikia/bff/internal/projection"
	"github.com/Sailiono/domikia/bff/internal/provider"
	"github.com/Sailiono/domikia/bff/internal/store"
)

func intPtr(v int) *int           { return &v }
func floatPtr(v float64) *float64 { return &v }
func boolPtr(v bool) *bool        { return &v }

type fakeUpstream struct {
	mu    sync.Mutex
	calls []string
}

func (f *fakeUpstream) CallService(_ context.Context, domain, service string, data map[string]any) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	b, _ := json.Marshal(data)
	f.calls = append(f.calls, domain+"."+service+":"+string(b))
	return nil
}

func newKeypair(t *testing.T) (*ecdsa.PrivateKey, string, string) {
	t.Helper()
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, _ := x509.MarshalPKIXPublicKey(&priv.PublicKey)
	return priv, base64.StdEncoding.EncodeToString(der), auth.JWKThumbprint(&priv.PublicKey)
}

func dpopHdr(t *testing.T, priv *ecdsa.PrivateKey, method, fullURL, accessTok string) string {
	t.Helper()
	xb, yb := make([]byte, 32), make([]byte, 32)
	priv.PublicKey.X.FillBytes(xb)
	priv.PublicKey.Y.FillBytes(yb)
	hdr, _ := json.Marshal(map[string]any{
		"typ": "dpop+jwt",
		"alg": "ES256",
		"jwk": auth.ECJWK{Kty: "EC", Crv: "P-256", X: base64.RawURLEncoding.EncodeToString(xb), Y: base64.RawURLEncoding.EncodeToString(yb)},
	})
	buf := make([]byte, 12)
	_, _ = rand.Read(buf)
	pldMap := map[string]any{
		"jti": base64.RawURLEncoding.EncodeToString(buf),
		"htm": method,
		"htu": fullURL,
		"iat": time.Now().Unix(),
	}
	if accessTok != "" {
		sum := sha256.Sum256([]byte(accessTok))
		pldMap["ath"] = base64.RawURLEncoding.EncodeToString(sum[:])
	}
	pld, _ := json.Marshal(pldMap)
	in := base64.RawURLEncoding.EncodeToString(hdr) + "." + base64.RawURLEncoding.EncodeToString(pld)
	d := sha256.Sum256([]byte(in))
	r, s, _ := ecdsa.Sign(rand.Reader, priv, d[:])
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	return in + "." + base64.RawURLEncoding.EncodeToString(sig)
}

func TestPairingRefreshReuseRevocationAndL1toL3CommandFlow(t *testing.T) {
	t.Setenv("DOMIKIA_ADMIN_TOKEN", "exec-test-admin-token-0123456789")
	cfg := config.Config{
		Server: config.ServerConfig{PublicBaseURLs: []string{"http://app.test"}},
		Resources: config.ResourcesConfig{
			Vehicle: config.VehicleMapping{
				ID: "vehicle.primary", LimitSOC: "sensor.ev_limit", SentrySwitch: "switch.ev_sentry",
			},
			Charger: config.ChargerMapping{
				ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged", Charging: "switch.chg_charging",
				GuestAllow: "switch.chg_guest_allow", GuestLimit: "number.chg_guest_limit",
				StartScript: "script.chg_start", StopScript: "script.chg_stop", GuestAllowScript: "script.chg_guest_allow", GuestDenyScript: "script.chg_guest_deny",
				TargetSOC: "number.chg_target_soc",
			},
			Entertainment: config.EntertainmentMapping{PCScript: "script.home_pc_smart_toggle"},
		},
		Rooms: []config.RoomConfig{{
			ID: "living", Name: "客厅",
			Cards: []config.CardConfig{{
				ID: "ac", Type: "control.climate", Entity: "climate.living_ac",
				Rules: []config.RuleConfig{{When: config.RuleWhen{}, Then: config.RuleThen{EscalateTo: "L0"}}},
			}},
		}},
	}
	_ = cfg.NormalizeAndValidate()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	eng.OnUpstreamStatus(true)
	nowISO := time.Now().UTC().Format(time.RFC3339)
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"sensor.ev_limit":           {EntityID: "sensor.ev_limit", State: "92", LastUpdated: nowISO},
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "充电暂停", Attributes: map[string]any{"status_code": 201, "plug_cycle_id": "cyc1"}, LastUpdated: nowISO},
		"climate.living_ac":         {EntityID: "climate.living_ac", State: "cool", LastUpdated: nowISO},
	})

	up := &fakeUpstream{}
	exec := commands.NewExecutor(cfg, st, eng, up)
	sec := make([]byte, 32)
	_, _ = rand.Read(sec)
	srv := httpapi.NewServer(cfg, st, eng, exec, sec)
	appTS := httptest.NewServer(srv.AppHandler())
	defer appTS.Close()
	adminTS := httptest.NewServer(srv.AdminHandler())
	defer adminTS.Close()

	// 1. Verify monotonic security escalation helper never downgrades
	if got := commands.EscalateLevel("L2", "L0"); got != "L2" {
		t.Fatalf("must never downgrade security level, got %s", got)
	}
	if got := commands.EscalateLevel("L1", "L3"); got != "L3" {
		t.Fatalf("expected escalation to L3, got %s", got)
	}

	// 2. Admin mints pairing code (with explicit allowBiometricV2) and also verify unapproved codes clamp to legacy
	unapprovedReq, _ := http.NewRequest("POST", adminTS.URL+"/admin/v1/pairing-codes", strings.NewReader(`{"deviceName":"LegacyOnlyPhone"}`))
	unapprovedReq.Header.Set("Authorization", "Bearer exec-test-admin-token-0123456789")
	unapprovedReq.Header.Set("Content-Type", "application/json")
	resUnapproved, err := http.DefaultClient.Do(unapprovedReq)
	if err != nil || resUnapproved.StatusCode != 200 {
		t.Fatalf("admin unapproved pairing code failed: %v", err)
	}
	var unappResp struct {
		Code string `json:"code"`
	}
	_ = json.NewDecoder(resUnapproved.Body).Decode(&unappResp)
	_ = resUnapproved.Body.Close()

	uSessPriv, uSessPub, _ := newKeypair(t)
	_, uActPub, _ := newKeypair(t)
	uPairBody, _ := json.Marshal(map[string]string{
		"code": unappResp.Code, "name": "LegacyOnly", "platform": "ios", "sessionPub": uSessPub, "actionPub": uActPub, "actionKeyPolicy": "biometric_v2",
	})
	uPairReq, _ := http.NewRequest("POST", appTS.URL+"/v1/pair", bytes.NewReader(uPairBody))
	uPairReq.Header.Set("DPoP", dpopHdr(t, uSessPriv, "POST", appTS.URL+"/v1/pair", ""))
	resUPair, err := http.DefaultClient.Do(uPairReq)
	if err != nil || resUPair.StatusCode != 200 {
		t.Fatalf("unapproved pair failed: %v", err)
	}
	var uPairOut struct {
		Device store.Device `json:"device"`
	}
	_ = json.NewDecoder(resUPair.Body).Decode(&uPairOut)
	_ = resUPair.Body.Close()
	if uPairOut.Device.ActionKeyPolicy != "legacy" {
		t.Fatalf("unapproved biometric_v2 claim must be clamped to legacy, got %q", uPairOut.Device.ActionKeyPolicy)
	}

	adminCodeReq, _ := http.NewRequest("POST", adminTS.URL+"/admin/v1/pairing-codes", strings.NewReader(`{"deviceName":"Harmony Phone","allowBiometricV2":true}`))
	adminCodeReq.Header.Set("Authorization", "Bearer exec-test-admin-token-0123456789")
	adminCodeReq.Header.Set("Content-Type", "application/json")
	resAdmin, err := http.DefaultClient.Do(adminCodeReq)
	if err != nil || resAdmin.StatusCode != 200 {
		t.Fatalf("admin pairing code failed: %v", err)
	}
	var pResp struct {
		Code string `json:"code"`
	}
	_ = json.NewDecoder(resAdmin.Body).Decode(&pResp)
	_ = resAdmin.Body.Close()

	sessPriv, sessPub, _ := newKeypair(t)
	actPriv, actPub, _ := newKeypair(t)
	pairBody, _ := json.Marshal(map[string]string{
		"code": pResp.Code, "name": "Demo Phone A", "platform": "harmony", "sessionPub": sessPub, "actionPub": actPub, "actionKeyPolicy": "biometric_v2",
	})
	pairReq, _ := http.NewRequest("POST", appTS.URL+"/v1/pair", bytes.NewReader(pairBody))
	pairReq.Header.Set("DPoP", dpopHdr(t, sessPriv, "POST", appTS.URL+"/v1/pair", ""))
	resPair, err := http.DefaultClient.Do(pairReq)
	if err != nil || resPair.StatusCode != 200 {
		t.Fatalf("pair failed: %v status=%d", err, resPair.StatusCode)
	}
	var pairOut struct {
		Device       store.Device `json:"device"`
		AccessToken  string       `json:"accessToken"`
		RefreshToken string       `json:"refreshToken"`
	}
	_ = json.NewDecoder(resPair.Body).Decode(&pairOut)
	_ = resPair.Body.Close()

	// 3. Charger start -> idempotent replay -> conflict -> stale controlRev 412 -> stop quota isolation
	ctrlRev := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	doCmd := func(tok string, body map[string]any) *http.Response {
		b, _ := json.Marshal(body)
		req, _ := http.NewRequest("POST", appTS.URL+"/v1/commands", bytes.NewReader(b))
		req.Header.Set("Authorization", "DPoP "+tok)
		req.Header.Set("DPoP", dpopHdr(t, sessPriv, "POST", appTS.URL+"/v1/commands", tok))
		r, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		return r
	}

	rStart := doCmd(pairOut.AccessToken, map[string]any{
		"resourceId": "charger.primary", "actionId": "start", "expectedControlRev": ctrlRev, "plugCycleId": "cyc1", "idempotencyKey": "idem-start-001",
	})
	if rStart.StatusCode != 200 {
		t.Fatalf("start command failed: %d", rStart.StatusCode)
	}
	var c1 store.CommandRecord
	_ = json.NewDecoder(rStart.Body).Decode(&c1)
	_ = rStart.Body.Close()

	// Same key + same payload returns original commandId
	rReplay := doCmd(pairOut.AccessToken, map[string]any{
		"resourceId": "charger.primary", "actionId": "start", "expectedControlRev": ctrlRev, "plugCycleId": "cyc1", "idempotencyKey": "idem-start-001",
	})
	var cReplay store.CommandRecord
	_ = json.NewDecoder(rReplay.Body).Decode(&cReplay)
	_ = rReplay.Body.Close()
	if cReplay.CommandID != c1.CommandID {
		t.Fatalf("idempotency replay returned new command %s vs %s", cReplay.CommandID, c1.CommandID)
	}

	// Same key + different payload returns 409 Conflict
	rConflict := doCmd(pairOut.AccessToken, map[string]any{
		"resourceId": "charger.primary", "actionId": "set_mode", "params": map[string]any{"mode": "仅手动"}, "expectedControlRev": 0, "idempotencyKey": "idem-start-001",
	})
	if rConflict.StatusCode != 409 {
		t.Fatalf("expected 409 conflict, got %d", rConflict.StatusCode)
	}
	_ = rConflict.Body.Close()

	// Exceed start rate limit (3 more times), then verify stop still succeeds on charger=charging
	for i := 0; i < 4; i++ {
		r := doCmd(pairOut.AccessToken, map[string]any{
			"resourceId": "charger.primary", "actionId": "start", "expectedControlRev": ctrlRev, "plugCycleId": "cyc1",
			"idempotencyKey": "idem-start-burst-" + string(rune('a'+i)),
		})
		_ = r.Body.Close()
	}
	eng.OnEntityDelta(map[string]ha.EntityState{
		"switch.chg_charging": {EntityID: "switch.chg_charging", State: "on", LastUpdated: nowISO},
		"sensor.chg_status":   {EntityID: "sensor.chg_status", State: "充电中", Attributes: map[string]any{"status_code": 104, "plug_cycle_id": "cyc1"}, LastUpdated: nowISO},
	}, nil, nil)
	ctrlCharging := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	// Stale old rev 412 rejected
	rStale := doCmd(pairOut.AccessToken, map[string]any{
		"resourceId": "charger.primary", "actionId": "stop", "expectedControlRev": ctrlRev, "plugCycleId": "cyc1", "idempotencyKey": "idem-stop-stale",
	})
	if rStale.StatusCode != 412 {
		t.Fatalf("expected 412 stale rev, got %d", rStale.StatusCode)
	}
	_ = rStale.Body.Close()
	// Fresh stop succeeds despite start burst
	rStop := doCmd(pairOut.AccessToken, map[string]any{
		"resourceId": "charger.primary", "actionId": "stop", "expectedControlRev": ctrlCharging, "plugCycleId": "cyc1", "idempotencyKey": "idem-stop-fresh",
	})
	if rStop.StatusCode != 200 {
		t.Fatalf("stop must remain unblocked after start burst, got %d", rStop.StatusCode)
	}
	_ = rStop.Body.Close()
	up.mu.Lock()
	stopCall := up.calls[len(up.calls)-1]
	up.mu.Unlock()
	if !strings.HasPrefix(stopCall, "script.chg_stop:") ||
		!strings.Contains(stopCall, `"action":"stop"`) ||
		!strings.Contains(stopCall, `"plug_cycle_id":"cyc1"`) {
		t.Fatalf("HA stop must invoke atomic script with action and plug_cycle_id, got: %s", stopCall)
	}

	// 4. L3 guest_allow without challenge rejected -> with valid P-256 signature succeeds -> challenge replay rejected
	rNoChg := doCmd(pairOut.AccessToken, map[string]any{
		"resourceId": "charger.primary", "actionId": "guest_allow", "expectedControlRev": ctrlCharging, "plugCycleId": "cyc1", "idempotencyKey": "idem-guest-001",
	})
	if rNoChg.StatusCode != 403 {
		t.Fatalf("L3 without challenge must return 403, got %d", rNoChg.StatusCode)
	}
	_ = rNoChg.Body.Close()

	chgBody, _ := json.Marshal(commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "guest_allow", ExpectedControlRev: ctrlCharging, PlugCycleID: "cyc1", IdempotencyKey: "idem-guest-001",
	})
	chgReq, _ := http.NewRequest("POST", appTS.URL+"/v1/commands/challenge", bytes.NewReader(chgBody))
	chgReq.Header.Set("Authorization", "DPoP "+pairOut.AccessToken)
	chgReq.Header.Set("DPoP", dpopHdr(t, sessPriv, "POST", appTS.URL+"/v1/commands/challenge", pairOut.AccessToken))
	resChg, err := http.DefaultClient.Do(chgReq)
	if err != nil || resChg.StatusCode != 200 {
		t.Fatalf("challenge failed: %v %d", err, resChg.StatusCode)
	}
	var chOut struct {
		ChallengeID        string `json:"challengeId"`
		Nonce              string `json:"nonce"`
		ExpectedControlRev int64  `json:"expectedControlRev"`
		PlugCycleID        string `json:"plugCycleId"`
		ParamsHash         string `json:"paramsHash"`
	}
	_ = json.NewDecoder(resChg.Body).Decode(&chOut)
	_ = resChg.Body.Close()

	msg := auth.CanonicalChallengeBytes(chOut.ChallengeID, pairOut.Device.ID, "charger.primary", "guest_allow", chOut.ParamsHash, chOut.ExpectedControlRev, chOut.PlugCycleID, "idem-guest-001", chOut.Nonce)
	d := sha256.Sum256(msg)
	rr, ss, _ := ecdsa.Sign(rand.Reader, actPriv, d[:])
	sig := make([]byte, 64)
	rr.FillBytes(sig[:32])
	ss.FillBytes(sig[32:])

	rGuest := doCmd(pairOut.AccessToken, map[string]any{
		"resourceId": "charger.primary", "actionId": "guest_allow", "expectedControlRev": ctrlCharging, "plugCycleId": "cyc1",
		"idempotencyKey": "idem-guest-001", "challengeId": chOut.ChallengeID, "signature": base64.RawURLEncoding.EncodeToString(sig),
	})
	if rGuest.StatusCode != 200 {
		t.Fatalf("L3 with valid signature failed: %d", rGuest.StatusCode)
	}
	_ = rGuest.Body.Close()
	up.mu.Lock()
	guestCall := up.calls[len(up.calls)-1]
	up.mu.Unlock()
	if !strings.HasPrefix(guestCall, "script.chg_guest_allow:") ||
		!strings.Contains(guestCall, `"plug_cycle_id":"cyc1"`) ||
		!strings.Contains(guestCall, `"guest_limit_entity":"number.chg_guest_limit"`) {
		t.Fatalf("HA guest_allow must invoke single atomic script with plug_cycle_id and guest_limit_entity, got: %s", guestCall)
	}

	// Challenge cannot be reused for a new idempotency key
	rChgReplay := doCmd(pairOut.AccessToken, map[string]any{
		"resourceId": "charger.primary", "actionId": "guest_allow", "expectedControlRev": ctrlCharging, "plugCycleId": "cyc1",
		"idempotencyKey": "idem-guest-002", "challengeId": chOut.ChallengeID, "signature": base64.RawURLEncoding.EncodeToString(sig),
	})
	if rChgReplay.StatusCode != 403 {
		t.Fatalf("replayed challenge must return 403, got %d", rChgReplay.StatusCode)
	}
	_ = rChgReplay.Body.Close()

	// 5. PC power explicit confirmed=true + on/off (never toggle)
	pcRev := eng.Snapshot([]string{"room.entertainment"}).Modules["room.entertainment"].ControlRev
	rPC := doCmd(pairOut.AccessToken, map[string]any{
		"resourceId": "room.entertainment", "actionId": "pc_power_on", "expectedControlRev": pcRev, "idempotencyKey": "idem-pc-on-1",
	})
	if rPC.StatusCode != 200 {
		t.Fatalf("pc_power_on failed: %d", rPC.StatusCode)
	}
	_ = rPC.Body.Close()
	up.mu.Lock()
	lastCall := up.calls[len(up.calls)-1]
	up.mu.Unlock()
	if !strings.HasPrefix(lastCall, "script.turn_on:") || !strings.Contains(lastCall, `"entity_id":"script.home_pc_smart_toggle"`) || !strings.Contains(lastCall, `"confirmed":true`) || !strings.Contains(lastCall, `"requested_action":"on"`) {
		t.Fatalf("PC script must dispatch non-blocking script.turn_on with confirmed=true and explicit action, got: %s", lastCall)
	}

	// 6. Refresh token rotation & reuse family revocation
	rt1 := pairOut.RefreshToken
	refReqBody, _ := json.Marshal(map[string]string{"refreshToken": rt1})
	refReq, _ := http.NewRequest("POST", appTS.URL+"/v1/session/refresh", bytes.NewReader(refReqBody))
	refReq.Header.Set("DPoP", dpopHdr(t, sessPriv, "POST", appTS.URL+"/v1/session/refresh", ""))
	resRef1, _ := http.DefaultClient.Do(refReq)
	if resRef1.StatusCode != 200 {
		t.Fatalf("first refresh failed: %d", resRef1.StatusCode)
	}
	var refOut struct {
		RefreshToken string `json:"refreshToken"`
		AccessToken  string `json:"accessToken"`
	}
	_ = json.NewDecoder(resRef1.Body).Decode(&refOut)
	_ = resRef1.Body.Close()

	// Reusing old rt1 revokes entire family (so rt2 also stops working)
	reuseReq, _ := http.NewRequest("POST", appTS.URL+"/v1/session/refresh", bytes.NewReader(refReqBody))
	reuseReq.Header.Set("DPoP", dpopHdr(t, sessPriv, "POST", appTS.URL+"/v1/session/refresh", ""))
	resReuse, _ := http.DefaultClient.Do(reuseReq)
	if resReuse.StatusCode != 401 {
		t.Fatalf("expected 401 on refresh token reuse, got %d", resReuse.StatusCode)
	}
	_ = resReuse.Body.Close()

	rt2Body, _ := json.Marshal(map[string]string{"refreshToken": refOut.RefreshToken})
	rt2Req, _ := http.NewRequest("POST", appTS.URL+"/v1/session/refresh", bytes.NewReader(rt2Body))
	rt2Req.Header.Set("DPoP", dpopHdr(t, sessPriv, "POST", appTS.URL+"/v1/session/refresh", ""))
	resRT2, _ := http.DefaultClient.Do(rt2Req)
	if resRT2.StatusCode != 401 {
		t.Fatalf("family revocation must invalidate rotated token rt2, got %d", resRT2.StatusCode)
	}
	_ = resRT2.Body.Close()
}

func TestStandbyNilUpstreamFailsClosed(t *testing.T) {
	cfg := config.Config{
		Resources: config.ResourcesConfig{
			Charger:       config.ChargerMapping{ID: "charger.primary", GuestAllow: "switch.chg_guest_allow"},
			Entertainment: config.EntertainmentMapping{Light: "light.ent_main"},
		},
	}
	_ = cfg.NormalizeAndValidate()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, eng, nil)

	dev := store.Device{ID: "dev_standby", Name: "Standby"}
	if _, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "guest_allow", IdempotencyKey: "idem-standby-l3",
	}); err == nil {
		t.Fatal("expected standby CreateChallenge error")
	} else {
		ae := err.(*commands.ActionError)
		if ae.HTTPStatus != 412 || ae.Code != "upstream_stale" {
			t.Fatalf("unexpected standby CreateChallenge error: %+v", ae)
		}
	}

	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.entertainment", ActionID: "light_toggle", IdempotencyKey: "idem-standby-l1",
	}); err == nil {
		t.Fatal("expected standby Execute error on non-precondition L1 command")
	} else {
		ae := err.(*commands.ActionError)
		if ae.HTTPStatus != 412 || ae.Code != "upstream_stale" {
			t.Fatalf("unexpected standby Execute error: %+v", ae)
		}
	}

	if _, found, err := st.LookupCommandByIdempotencyKey(dev.ID, "idem-standby-l1"); err != nil || found {
		t.Fatalf("standby must not persist command row; found=%v err=%v", found, err)
	}
}

type nonAdminUpstream struct {
	fakeUpstream
}

func (n *nonAdminUpstream) IsAdminKnown() (bool, bool) {
	return true, false
}

func TestNonAdminPCPowerOffFastFail(t *testing.T) {
	cfg := config.Config{
		Resources: config.ResourcesConfig{
			Entertainment: config.EntertainmentMapping{
				PCScript: "script.home_pc_smart_toggle",
				PCOnline: "binary_sensor.home_pc_online",
			},
		},
	}
	_ = cfg.NormalizeAndValidate()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	eng.OnUpstreamStatus(true)
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.home_pc_online": {EntityID: "binary_sensor.home_pc_online", State: "on"},
	})

	up := &nonAdminUpstream{}
	exec := commands.NewExecutor(cfg, st, eng, up)
	code, _, err := st.CreatePairingCode("HarmonyOS 设备", time.Minute, time.Now().Unix())
	if err != nil {
		t.Fatal(err)
	}
	_, sessPub, jkt := newKeypair(t)
	_, actPub, _ := newKeypair(t)
	dev, err := st.RedeemPairingCode(code, "harmony", "HarmonyOS 设备", sessPub, actPub, jkt, time.Now().Unix())
	if err != nil {
		t.Fatal(err)
	}
	rev := eng.Snapshot([]string{"room.entertainment"}).Modules["room.entertainment"].ControlRev
	_, err = exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.entertainment", ActionID: "pc_power_off", ExpectedControlRev: rev, IdempotencyKey: "idem-pc-off-noadmin",
	})
	if err == nil {
		t.Fatal("expected ha_admin_required error for non-admin pc_power_off")
	}
	ae := err.(*commands.ActionError)
	if ae.HTTPStatus != 403 || ae.Code != "ha_admin_required" {
		t.Fatalf("expected 403 ha_admin_required, got %+v", ae)
	}
	if len(up.calls) != 0 {
		t.Fatalf("must not dispatch service call when non-admin is rejected early, calls=%v", up.calls)
	}
}

type refreshingAdminUpstream struct {
	fakeUpstream
	isAdmin   bool
	refreshed int
}

func (r *refreshingAdminUpstream) IsAdminKnown() (bool, bool) {
	return true, false
}

func (r *refreshingAdminUpstream) RefreshAdminStatus(_ context.Context) (bool, bool) {
	r.refreshed++
	return true, r.isAdmin
}

func TestStaleAdminRefreshesBeforePCOff(t *testing.T) {
	cfg := config.Config{
		Resources: config.ResourcesConfig{
			Entertainment: config.EntertainmentMapping{
				PCScript: "script.home_pc_smart_toggle",
				PCOnline: "binary_sensor.home_pc_online",
			},
		},
	}
	_ = cfg.NormalizeAndValidate()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	eng.OnUpstreamStatus(true)
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.home_pc_online": {EntityID: "binary_sensor.home_pc_online", State: "on"},
	})

	up := &refreshingAdminUpstream{isAdmin: true}
	exec := commands.NewExecutor(cfg, st, eng, up)
	code, _, _ := st.CreatePairingCode("HarmonyOS 设备", time.Minute, time.Now().Unix())
	_, sessPub, jkt := newKeypair(t)
	_, actPub, _ := newKeypair(t)
	dev, err := st.RedeemPairingCode(code, "harmony", "HarmonyOS 设备", sessPub, actPub, jkt, time.Now().Unix())
	if err != nil {
		t.Fatal(err)
	}
	rev := eng.Snapshot([]string{"room.entertainment"}).Modules["room.entertainment"].ControlRev
	rec, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.entertainment", ActionID: "pc_power_off", ExpectedControlRev: rev, IdempotencyKey: "idem-pc-off-refreshed",
	})
	if err != nil {
		t.Fatalf("expected pc_power_off to succeed after admin refresh, got err: %v", err)
	}
	if up.refreshed != 1 || rec.Status != "confirmed" || len(up.calls) != 1 {
		t.Fatalf("unexpected refresh/dispatch outcome: refreshed=%d status=%s calls=%v", up.refreshed, rec.Status, up.calls)
	}
}

type fakeDirectCmd struct {
	calls []string
	err   error
}

func (f *fakeDirectCmd) ExecuteAction(_ context.Context, action string, params map[string]any) error {
	b, _ := json.Marshal(params)
	f.calls = append(f.calls, action+":"+string(b))
	return f.err
}

type fakeIndeterminateErr struct{}

func (fakeIndeterminateErr) Error() string         { return "timed out after dispatch" }
func (fakeIndeterminateErr) IsIndeterminate() bool { return true }

func TestDirectVehicleAndChargerRoutingBypassHA(t *testing.T) {
	cfg := config.Config{
		Resources: config.ResourcesConfig{
			Vehicle:       config.VehicleMapping{ID: "vehicle.primary"},
			Charger:       config.ChargerMapping{ID: "charger.primary"},
			Entertainment: config.EntertainmentMapping{Light: "light.ent"},
		},
	}
	_ = cfg.NormalizeAndValidate()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	// Deliberately pass nil HA upstream to prove vehicle & charger bypass HA!
	exec := commands.NewExecutor(cfg, st, eng, nil)
	vehCmd := &fakeDirectCmd{}
	chgCmd := &fakeDirectCmd{}
	exec.SetDirectProviders(vehCmd, chgCmd)

	// Seed a fresh parked sleeping EV snapshot with fresh MeasuredAt
	nowTS := time.Now().Unix()
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: false, Parked: boolPtr(true), MoveStatus: intPtr(0), MoveStatusKnown: true,
		SpeedKmh: floatPtr(0), SpeedKnown: true, StateRev: "vrev_1",
		MeasuredAt: &nowTS, ReceivedAt: nowTS,
	})
	vehRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev

	code, _, _ := st.CreatePairingCode("HarmonyOS 设备", time.Minute, nowTS)
	_, sessPub, jkt := newKeypair(t)
	_, actPub, _ := newKeypair(t)
	dev, _ := st.RedeemPairingCode(code, "harmony", "HarmonyOS 设备", sessPub, actPub, jkt, nowTS)

	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_on", Params: map[string]any{"tempC": 23.5},
		ExpectedControlRev: vehRev, IdempotencyKey: "idem-direct-ac-1",
	}); err != nil {
		t.Fatalf("direct ac_on on sleeping parked EV failed: %v", err)
	}
	if len(vehCmd.calls) != 1 || !strings.Contains(vehCmd.calls[0], "ac_on:") {
		t.Fatalf("expected direct vehicle call, got %v", vehCmd.calls)
	}

	// HA rooms still fail closed when HA upstream is nil
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.entertainment", ActionID: "light_toggle", IdempotencyKey: "idem-ha-standby",
	}); err == nil {
		t.Fatal("expected HA room command to fail when HA upstream is nil")
	}

	// sentry_off is L3 and must return 403 action_key_upgrade_required for legacy devices while sentry_on (L2) stays allowed
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "sentry_off",
		ExpectedControlRev: vehRev, IdempotencyKey: "idem-direct-sentry-off-1",
	}); err == nil {
		t.Fatal("expected sentry_off on legacy device to return 403 action_key_upgrade_required")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 || ae.Code != "action_key_upgrade_required" {
		t.Fatalf("expected 403 action_key_upgrade_required, got %+v", ae)
	}

	// Indeterminate error from direct provider must record "uncertain" rather than "rejected"
	vehCmd.err = fakeIndeterminateErr{}
	recUnc, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "sentry_on",
		ExpectedControlRev: vehRev, IdempotencyKey: "idem-direct-uncertain-1",
	})
	if err != nil {
		t.Fatalf("unexpected error recording uncertain outcome: %v", err)
	}
	if recUnc.Status != "uncertain" {
		t.Fatalf("expected status 'uncertain', got %q", recUnc.Status)
	}
}

func signP256(t *testing.T, priv *ecdsa.PrivateKey, msg []byte) string {
	t.Helper()
	d := sha256.Sum256(msg)
	rr, ss, _ := ecdsa.Sign(rand.Reader, priv, d[:])
	sig := make([]byte, 64)
	rr.FillBytes(sig[:32])
	ss.FillBytes(sig[32:])
	return base64.RawURLEncoding.EncodeToString(sig)
}

func TestVehicleParkingInterlockBoolStrictnessAndActionKeyRotation(t *testing.T) {
	t.Setenv("DOMIKIA_ADMIN_TOKEN", "interlock-test-admin-tok-0123456789")
	cfg := config.Config{
		Server: config.ServerConfig{PublicBaseURLs: []string{"http://app.test"}},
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
	eng := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, eng, nil)
	vehCmd := &fakeDirectCmd{}
	exec.SetDirectProviders(vehCmd, &fakeDirectCmd{})

	sec := make([]byte, 32)
	_, _ = rand.Read(sec)
	srv := httpapi.NewServer(cfg, st, eng, exec, sec)
	appTS := httptest.NewServer(srv.AppHandler())
	defer appTS.Close()
	adminTS := httptest.NewServer(srv.AdminHandler())
	defer adminTS.Close()

	// Unchanged provider poll updates ObservedAt without changing ControlRev/Rev, and HA update does not freshen vehicle ObservedAt
	t0 := time.Now().Unix()
	meas0 := t0
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: false, Parked: boolPtr(true), MoveStatus: intPtr(0), MoveStatusKnown: true,
		SpeedKmh: floatPtr(0), SpeedKnown: true, StateRev: "vrev_1",
		MeasuredAt: &meas0, ReceivedAt: t0 - 20,
	})
	m0 := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"]
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: false, Parked: boolPtr(true), MoveStatus: intPtr(0), MoveStatusKnown: true,
		SpeedKmh: floatPtr(0), SpeedKnown: true, StateRev: "vrev_1",
		MeasuredAt: &meas0, ReceivedAt: t0,
	})
	m1 := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"]
	if m1.Rev != m0.Rev || m1.ControlRev != m0.ControlRev || m1.ObservedAt != t0 {
		t.Fatalf("expected unchanged poll to preserve Rev/ControlRev and advance ObservedAt: m0=%+v m1=%+v", m0, m1)
	}
	eng.OnEntityDelta(map[string]ha.EntityState{}, nil, nil)
	eng.OnUpstreamStatus(true)
	m2 := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"]
	if m2.ObservedAt != t0 {
		t.Fatalf("unrelated HA update must not overwrite vehicle ObservedAt: got %d want %d", m2.ObservedAt, t0)
	}

	// Pair legacy device
	adminReq, _ := http.NewRequest("POST", adminTS.URL+"/admin/v1/pairing-codes", strings.NewReader(`{"deviceName":"Demo Phone B"}`))
	adminReq.Header.Set("Authorization", "Bearer interlock-test-admin-tok-0123456789")
	adminReq.Header.Set("Content-Type", "application/json")
	resAdmin, err := http.DefaultClient.Do(adminReq)
	if err != nil || resAdmin.StatusCode != 200 {
		t.Fatalf("admin pairing code failed: %v", err)
	}
	var pResp struct {
		Code string `json:"code"`
	}
	_ = json.NewDecoder(resAdmin.Body).Decode(&pResp)
	_ = resAdmin.Body.Close()
	sessPriv, sessPub, _ := newKeypair(t)
	oldPriv, oldPub, _ := newKeypair(t)
	pairBody, _ := json.Marshal(map[string]string{
		"code": pResp.Code, "name": "Demo Phone B", "platform": "harmony", "sessionPub": sessPub, "actionPub": oldPub,
	})
	pairReq, _ := http.NewRequest("POST", appTS.URL+"/v1/pair", bytes.NewReader(pairBody))
	pairReq.Header.Set("DPoP", dpopHdr(t, sessPriv, "POST", appTS.URL+"/v1/pair", ""))
	resPair, _ := http.DefaultClient.Do(pairReq)
	var pairOut struct {
		Device      store.Device `json:"device"`
		AccessToken string       `json:"accessToken"`
	}
	_ = json.NewDecoder(resPair.Body).Decode(&pairOut)
	_ = resPair.Body.Close()

	doJSON := func(method, path string, body any) *http.Response {
		b, _ := json.Marshal(body)
		req, _ := http.NewRequest(method, appTS.URL+path, bytes.NewReader(b))
		req.Header.Set("Authorization", "DPoP "+pairOut.AccessToken)
		req.Header.Set("DPoP", dpopHdr(t, sessPriv, method, appTS.URL+path, pairOut.AccessToken))
		r, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		return r
	}

	// 1. Strict enabled validation: missing, null, "true", 1, 0 -> 400 invalid_params
	for i, badParams := range []any{
		map[string]any{},
		map[string]any{"enabled": nil},
		map[string]any{"enabled": "true"},
		map[string]any{"enabled": 1},
		map[string]any{"enabled": 0},
	} {
		r := doJSON("POST", "/v1/commands", map[string]any{
			"resourceId": "vehicle.primary", "actionId": "ac_rapid_cool", "params": badParams,
			"expectedControlRev": m1.ControlRev, "idempotencyKey": "idem-bad-bool-" + string(rune('a'+i)),
		})
		_ = r.Body.Close()
		if r.StatusCode != 400 {
			t.Fatalf("case %d expected 400 invalid_params, got %d", i, r.StatusCode)
		}
	}

	// 2. Unverified comfort actions -> 409 control_unverified with zero upstream calls
	beforeCalls := len(vehCmd.calls)
	for i, act := range []string{"seat_heat", "seat_vent", "steering_heat", "fridge_set", "sunshade_set"} {
		r := doJSON("POST", "/v1/commands", map[string]any{
			"resourceId": "vehicle.primary", "actionId": act, "params": map[string]any{"level": 1},
			"expectedControlRev": m1.ControlRev, "idempotencyKey": "idem-unv-" + string(rune('a'+i)),
		})
		_ = r.Body.Close()
		if r.StatusCode != 409 {
			t.Fatalf("%s expected 409 control_unverified, got %d", act, r.StatusCode)
		}
	}
	// L4 door_unlock -> 400 invalid_action
	rL4 := doJSON("POST", "/v1/commands", map[string]any{
		"resourceId": "vehicle.primary", "actionId": "door_unlock",
		"expectedControlRev": m1.ControlRev, "idempotencyKey": "idem-l4-blocked-1",
	})
	_ = rL4.Body.Close()
	if rL4.StatusCode != 400 {
		t.Fatalf("L4 door_unlock expected 400, got %d", rL4.StatusCode)
	}
	if len(vehCmd.calls) != beforeCalls {
		t.Fatalf("blocked actions must invoke 0 upstream calls")
	}

	// 3. Parking interlock: stale, moving, unknown -> 412
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, MoveStatus: intPtr(1), MoveStatusKnown: true, SpeedKmh: floatPtr(12), SpeedKnown: true,
		MeasuredAt: &t0, ReceivedAt: t0,
	})
	movingRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	rMoving := doJSON("POST", "/v1/commands", map[string]any{
		"resourceId": "vehicle.primary", "actionId": "ac_off",
		"expectedControlRev": movingRev, "idempotencyKey": "idem-moving-1",
	})
	_ = rMoving.Body.Close()
	if rMoving.StatusCode != 412 {
		t.Fatalf("moving vehicle expected 412, got %d", rMoving.StatusCode)
	}

	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, MoveStatusKnown: false, SpeedKnown: false, MeasuredAt: &t0, ReceivedAt: t0,
	})
	unkRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	rUnk := doJSON("POST", "/v1/commands", map[string]any{
		"resourceId": "vehicle.primary", "actionId": "ac_off",
		"expectedControlRev": unkRev, "idempotencyKey": "idem-unk-1",
	})
	_ = rUnk.Body.Close()
	if rUnk.StatusCode != 412 {
		t.Fatalf("unknown motion expected 412, got %d", rUnk.StatusCode)
	}

	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: false, Parked: boolPtr(true), MoveStatus: intPtr(0), MoveStatusKnown: true, SpeedKmh: floatPtr(0), SpeedKnown: true, ReceivedAt: t0 - 300,
	})
	staleRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	rStale := doJSON("POST", "/v1/commands", map[string]any{
		"resourceId": "vehicle.primary", "actionId": "ac_off",
		"expectedControlRev": staleRev, "idempotencyKey": "idem-stale-ts-1",
	})
	_ = rStale.Body.Close()
	if rStale.StatusCode != 412 {
		t.Fatalf("stale vehicle snapshot (>120s) expected 412, got %d", rStale.StatusCode)
	}

	// Restore stale awake telemetry (>180s measuredAt while online=true) -> 412 vehicle_state_stale
	oldMeasured := time.Now().Unix() - 300
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, MoveStatus: intPtr(0), MoveStatusKnown: true, SpeedKmh: floatPtr(0), SpeedKnown: true,
		MeasuredAt: &oldMeasured, ReceivedAt: time.Now().Unix(),
	})
	awakeStaleRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	rAwakeStale := doJSON("POST", "/v1/commands", map[string]any{
		"resourceId": "vehicle.primary", "actionId": "ac_off",
		"expectedControlRev": awakeStaleRev, "idempotencyKey": "idem-awake-stale-1",
	})
	_ = rAwakeStale.Body.Close()
	if rAwakeStale.StatusCode != 412 {
		t.Fatalf("stale awake vehicle frame expected 412, got %d", rAwakeStale.StatusCode)
	}

	// Online=true with nil MeasuredAt must also fail closed with 412 vehicle_state_stale
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, MoveStatus: intPtr(0), MoveStatusKnown: true, SpeedKmh: floatPtr(0), SpeedKnown: true,
		MeasuredAt: nil, ReceivedAt: time.Now().Unix(),
	})
	nilMeasRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	rNilMeas := doJSON("POST", "/v1/commands", map[string]any{
		"resourceId": "vehicle.primary", "actionId": "ac_off",
		"expectedControlRev": nilMeasRev, "idempotencyKey": "idem-awake-nil-meas-1",
	})
	_ = rNilMeas.Body.Close()
	if rNilMeas.StatusCode != 412 {
		t.Fatalf("online vehicle with nil MeasuredAt expected 412, got %d", rNilMeas.StatusCode)
	}

	// HA-only vehicle path (even with fresh SOC timestamp, no motion proof) must fail closed with 412 vehicle_state_unknown
	haCfg := cfg
	haCfg.Resources.Vehicle.SOC = "sensor.ev_soc"
	_ = haCfg.NormalizeAndValidate()
	haEng := projection.NewEngine(haCfg, st)
	haEng.OnUpstreamStatus(true)
	haEng.OnEntitySnapshot(map[string]ha.EntityState{
		"sensor.ev_soc": {EntityID: "sensor.ev_soc", State: "84", LastUpdated: time.Now().UTC().Format(time.RFC3339)},
	})
	haExec := commands.NewExecutor(haCfg, st, haEng, &fakeUpstream{})
	haRev := haEng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	if _, err := haExec.Execute(context.Background(), pairOut.Device, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_off",
		ExpectedControlRev: haRev, IdempotencyKey: "idem-ha-no-motion-1",
	}); err == nil {
		t.Fatal("HA-only vehicle write without motion proof must fail closed")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 412 || ae.Code != "vehicle_state_unknown" {
		t.Fatalf("HA-only vehicle write expected 412 vehicle_state_unknown, got %+v", ae)
	}

	// Stationary motion (MoveStatus=0, SpeedKmh=0) with unknown Parked (Parked==nil) MUST fail closed with 412 vehicle_not_parked
	freshMeas := time.Now().Unix()
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, Parked: nil, MoveStatus: intPtr(0), MoveStatusKnown: true, SpeedKmh: floatPtr(0), SpeedKnown: true,
		MeasuredAt: &freshMeas, ReceivedAt: freshMeas,
	})
	unparkedRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	rUnparked := doJSON("POST", "/v1/commands", map[string]any{
		"resourceId": "vehicle.primary", "actionId": "ac_off",
		"expectedControlRev": unparkedRev, "idempotencyKey": "idem-unparked-nil-1",
	})
	_ = rUnparked.Body.Close()
	if rUnparked.StatusCode != 412 {
		t.Fatalf("stationary vehicle without affirmative parked flag expected 412, got %d", rUnparked.StatusCode)
	}

	// Restore fresh parked vehicle
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: false, Parked: boolPtr(true), MoveStatus: intPtr(0), MoveStatusKnown: true, SpeedKmh: floatPtr(0), SpeedKnown: true, StateRev: "vrev_1",
		MeasuredAt: &freshMeas, ReceivedAt: freshMeas,
	})
	parkedRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev

	// 4. Unapproved legacy device CANNOT challenge/rotate to biometric_v2 until explicit admin approval
	bioPriv, bioPub, _ := newKeypair(t)
	rAkcDenied := doJSON("POST", "/v1/device/action-key/challenge", map[string]any{"newActionPub": bioPub})
	_ = rAkcDenied.Body.Close()
	if rAkcDenied.StatusCode != 403 {
		t.Fatalf("unapproved action-key challenge expected 403, got %d", rAkcDenied.StatusCode)
	}
	rRotDenied := doJSON("POST", "/v1/device/action-key", map[string]any{
		"challengeId": "akc_fake", "newActionPub": bioPub, "actionKeyPolicy": "biometric_v2",
		"oldSignature": "aa", "newSignature": "bb",
	})
	_ = rRotDenied.Body.Close()
	if rRotDenied.StatusCode != 403 {
		t.Fatalf("unapproved action-key rotation expected 403, got %d", rRotDenied.StatusCode)
	}

	// Admin explicitly approves biometric L3 enrollment for Demo Phone B
	appBioReq, _ := http.NewRequest("POST", adminTS.URL+"/admin/v1/devices/"+pairOut.Device.ID+"/approve-biometric", nil)
	appBioReq.Header.Set("Authorization", "Bearer interlock-test-admin-tok-0123456789")
	resAppBio, err := http.DefaultClient.Do(appBioReq)
	if err != nil || resAppBio.StatusCode != 200 {
		t.Fatalf("admin approve-biometric failed: err=%v status=%v", err, resAppBio)
	}
	_ = resAppBio.Body.Close()

	// Zero-downtime dual-sig action key rotation -> L3 sentry_off works immediately with new bio key
	rAkc := doJSON("POST", "/v1/device/action-key/challenge", map[string]any{"newActionPub": bioPub})
	if rAkc.StatusCode != 200 {
		t.Fatalf("action-key challenge failed: %d", rAkc.StatusCode)
	}
	var akc struct {
		ChallengeID   string `json:"challengeId"`
		Nonce         string `json:"nonce"`
		ExpiresAt     int64  `json:"expiresAt"`
		OldKeyVersion int    `json:"oldKeyVersion"`
		NewPubHash    string `json:"newPubHash"`
	}
	_ = json.NewDecoder(rAkc.Body).Decode(&akc)
	_ = rAkc.Body.Close()

	rotMsg := auth.CanonicalActionKeyRotateBytes("rotate", akc.ChallengeID, pairOut.Device.ID, akc.NewPubHash, akc.OldKeyVersion, akc.Nonce, akc.ExpiresAt)
	oldSig := signP256(t, oldPriv, rotMsg)
	newSig := signP256(t, bioPriv, rotMsg)

	// Bad signature rejected
	rRotBad := doJSON("POST", "/v1/device/action-key", map[string]any{
		"challengeId": akc.ChallengeID, "newActionPub": bioPub, "actionKeyPolicy": "biometric_v2",
		"oldSignature": newSig, "newSignature": newSig,
	})
	_ = rRotBad.Body.Close()
	if rRotBad.StatusCode != 403 {
		t.Fatalf("mismatched oldSignature expected 403, got %d", rRotBad.StatusCode)
	}

	// Valid dual signature upgrades version 1 -> 2
	rRotOK := doJSON("POST", "/v1/device/action-key", map[string]any{
		"challengeId": akc.ChallengeID, "newActionPub": bioPub, "actionKeyPolicy": "biometric_v2",
		"oldSignature": oldSig, "newSignature": newSig,
	})
	if rRotOK.StatusCode != 200 {
		t.Fatalf("valid action-key rotation failed: %d", rRotOK.StatusCode)
	}
	_ = rRotOK.Body.Close()

	// Replay same rotation challenge fails
	rRotReplay := doJSON("POST", "/v1/device/action-key", map[string]any{
		"challengeId": akc.ChallengeID, "newActionPub": bioPub, "actionKeyPolicy": "biometric_v2",
		"oldSignature": oldSig, "newSignature": newSig,
	})
	_ = rRotReplay.Body.Close()
	if rRotReplay.StatusCode < 400 {
		t.Fatalf("replayed action-key challenge must fail, got %d", rRotReplay.StatusCode)
	}

	// Once biometric_v2 is enrolled, residual legacy oldPriv MUST NOT authorize rotating to a new bio key
	bioPriv2, bioPub2, _ := newKeypair(t)
	rAkc2 := doJSON("POST", "/v1/device/action-key/challenge", map[string]any{"newActionPub": bioPub2})
	if rAkc2.StatusCode != 200 {
		t.Fatalf("second action-key challenge failed: %d", rAkc2.StatusCode)
	}
	var akc2 struct {
		ChallengeID   string `json:"challengeId"`
		Nonce         string `json:"nonce"`
		ExpiresAt     int64  `json:"expiresAt"`
		OldKeyVersion int    `json:"oldKeyVersion"`
		NewPubHash    string `json:"newPubHash"`
	}
	_ = json.NewDecoder(rAkc2.Body).Decode(&akc2)
	_ = rAkc2.Body.Close()
	rotMsg2 := auth.CanonicalActionKeyRotateBytes("rotate", akc2.ChallengeID, pairOut.Device.ID, akc2.NewPubHash, akc2.OldKeyVersion, akc2.Nonce, akc2.ExpiresAt)
	legacyOldSig2 := signP256(t, oldPriv, rotMsg2)
	newSig2 := signP256(t, bioPriv2, rotMsg2)
	rRotLegacyOld := doJSON("POST", "/v1/device/action-key", map[string]any{
		"challengeId": akc2.ChallengeID, "newActionPub": bioPub2, "actionKeyPolicy": "biometric_v2",
		"oldSignature": legacyOldSig2, "newSignature": newSig2,
	})
	_ = rRotLegacyOld.Body.Close()
	if rRotLegacyOld.StatusCode != 403 {
		t.Fatalf("rotation signed by residual legacy key after biometric_v2 upgrade must fail with 403, got %d", rRotLegacyOld.StatusCode)
	}

	// Now L3 sentry_off challenge + biometric key signature succeeds!
	rChg := doJSON("POST", "/v1/commands/challenge", map[string]any{
		"resourceId": "vehicle.primary", "actionId": "sentry_off",
		"expectedControlRev": parkedRev, "idempotencyKey": "idem-sentry-off-bio-1",
	})
	if rChg.StatusCode != 200 {
		t.Fatalf("sentry_off challenge after upgrade failed: %d", rChg.StatusCode)
	}
	var ch struct {
		ChallengeID        string `json:"challengeId"`
		Nonce              string `json:"nonce"`
		ExpectedControlRev int64  `json:"expectedControlRev"`
		PlugCycleID        string `json:"plugCycleId"`
		ParamsHash         string `json:"paramsHash"`
	}
	_ = json.NewDecoder(rChg.Body).Decode(&ch)
	_ = rChg.Body.Close()

	l3Msg := auth.CanonicalChallengeBytes(ch.ChallengeID, pairOut.Device.ID, "vehicle.primary", "sentry_off", ch.ParamsHash, ch.ExpectedControlRev, ch.PlugCycleID, "idem-sentry-off-bio-1", ch.Nonce)
	l3Sig := signP256(t, bioPriv, l3Msg)
	rOff := doJSON("POST", "/v1/commands", map[string]any{
		"resourceId": "vehicle.primary", "actionId": "sentry_off",
		"expectedControlRev": parkedRev, "idempotencyKey": "idem-sentry-off-bio-1",
		"challengeId": ch.ChallengeID, "signature": l3Sig,
	})
	_ = rOff.Body.Close()
	if rOff.StatusCode != 200 {
		t.Fatalf("sentry_off with upgraded biometric key failed: %d", rOff.StatusCode)
	}
}

func TestGuestAllowRequiresLimitAndAtomicScriptInHAMode(t *testing.T) {
	nowISO := time.Now().UTC().Format(time.RFC3339)
	newEnv := func(chCfg config.ChargerMapping) (*store.Store, *projection.Engine, *fakeUpstream, *commands.Executor, store.Device, *ecdsa.PrivateKey) {
		cfg := config.Config{Resources: config.ResourcesConfig{Charger: chCfg}}
		_ = cfg.NormalizeAndValidate()
		st, err := store.Open(":memory:")
		if err != nil {
			t.Fatal(err)
		}
		eng := projection.NewEngine(cfg, st)
		eng.OnUpstreamStatus(true)
		eng.OnEntitySnapshot(map[string]ha.EntityState{
			"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
			"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_no_limit"}, LastUpdated: nowISO},
			"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "off", LastUpdated: nowISO},
		})
		up := &fakeUpstream{}
		exec := commands.NewExecutor(cfg, st, eng, up)
		code, _, err := st.CreatePairingCodeWithOptions("Demo Phone", time.Minute, true, time.Now().Unix())
		if err != nil {
			t.Fatal(err)
		}
		_, sessPub, jkt := newKeypair(t)
		actPriv, actPub, _ := newKeypair(t)
		dev, err := st.RedeemPairingCodeWithPolicy(code, "ios", "Demo Phone", sessPub, actPub, jkt, "biometric_v2", time.Now().Unix())
		if err != nil {
			t.Fatal(err)
		}
		return st, eng, up, exec, dev, actPriv
	}

	// Case 1: GuestAllowScript set, GuestLimit missing -> fail closed on CreateChallenge
	st1, eng1, up1, exec1, dev1, _ := newEnv(config.ChargerMapping{
		ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged",
		GuestAllow: "switch.chg_guest_allow", GuestAllowScript: "script.chg_guest_allow",
	})
	defer st1.Close()
	rev1 := eng1.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	for idx, params := range []map[string]any{nil, {"kwh": 15.0}} {
		idem := "idem-guest-nolimit-" + string(rune('a'+idx))
		_, err := exec1.CreateChallenge(dev1, commands.ChallengeRequest{
			ResourceID: "charger.primary", ActionID: "guest_allow",
			Params: params, ExpectedControlRev: rev1, PlugCycleID: "cyc_no_limit", IdempotencyKey: idem,
		})
		ae, ok := err.(*commands.ActionError)
		if !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "guest_limit_missing" {
			t.Fatalf("case %d expected 412 guest_limit_missing on CreateChallenge, got %v", idx, err)
		}
	}
	if len(up1.calls) != 0 {
		t.Fatalf("must not invoke upstream without guest_limit, got calls=%v", up1.calls)
	}

	// Case 2: GuestLimit set, GuestAllowScript missing or invalid domain -> fail closed on CreateChallenge & Execute
	for caseIdx, badScript := range []string{"", "switch.chg_guest_allow", "script.bad.name"} {
		st2, eng2, up2, exec2, dev2, _ := newEnv(config.ChargerMapping{
			ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged",
			GuestAllow: "switch.chg_guest_allow", GuestLimit: "number.chg_guest_limit", GuestAllowScript: badScript,
		})
		rev2 := eng2.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
		_, err := exec2.CreateChallenge(dev2, commands.ChallengeRequest{
			ResourceID: "charger.primary", ActionID: "guest_allow",
			Params: map[string]any{"kwh": 15.0}, ExpectedControlRev: rev2, PlugCycleID: "cyc_no_limit", IdempotencyKey: "idem-guest-noscript",
		})
		ae, ok := err.(*commands.ActionError)
		if !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "guest_allow_script_required" {
			t.Fatalf("badScript[%d]=%q expected 412 guest_allow_script_required, got %v", caseIdx, badScript, err)
		}
		if len(up2.calls) != 0 {
			t.Fatalf("must not invoke upstream without valid guest_allow_script, got calls=%v", up2.calls)
		}
		_ = st2.Close()
	}

	// Case 3: Both GuestLimit and valid GuestAllowScript set -> single atomic script call with plug_cycle_id + kwh + guest_limit_entity
	st3, eng3, up3, exec3, dev3, actPriv3 := newEnv(config.ChargerMapping{
		ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged",
		GuestAllow: "switch.chg_guest_allow", GuestLimit: "number.chg_guest_limit", GuestAllowScript: "script.chg_guest_allow",
	})
	defer st3.Close()
	rev3 := eng3.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	ch3, err := exec3.CreateChallenge(dev3, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "guest_allow",
		Params: map[string]any{"kwh": 15.0}, ExpectedControlRev: rev3, PlugCycleID: "cyc_no_limit", IdempotencyKey: "idem-guest-atomic-1",
	})
	if err != nil {
		t.Fatalf("CreateChallenge atomic failed: %v", err)
	}
	sig3 := signP256(t, actPriv3, auth.CanonicalChallengeBytes(ch3.ID, dev3.ID, "charger.primary", "guest_allow", ch3.ParamsHash, ch3.ExpectedControlRev, ch3.PlugCycleID, "idem-guest-atomic-1", ch3.Nonce))
	res3, err := exec3.Execute(context.Background(), dev3, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "guest_allow", Params: map[string]any{"kwh": 15.0},
		ExpectedControlRev: rev3, PlugCycleID: "cyc_no_limit", IdempotencyKey: "idem-guest-atomic-1",
		ChallengeID: ch3.ID, Signature: sig3,
	})
	if err != nil || res3.Status != "confirmed" {
		t.Fatalf("atomic guest_allow Execute failed: err=%v res=%+v", err, res3)
	}
	if len(up3.calls) != 1 {
		t.Fatalf("expected exactly 1 atomic HA script call, got %d: %v", len(up3.calls), up3.calls)
	}
	c := up3.calls[0]
	if !strings.HasPrefix(c, "script.chg_guest_allow:") ||
		!strings.Contains(c, `"plug_cycle_id":"cyc_no_limit"`) ||
		!strings.Contains(c, `"kwh":15`) ||
		!strings.Contains(c, `"guest_limit_entity":"number.chg_guest_limit"`) ||
		!strings.Contains(c, `"idempotency_key":"`+res3.CommandID+`"`) {
		t.Fatalf("unexpected atomic HA guest_allow call payload: %s", c)
	}
}

func TestSetGuestLimitAlwaysEnforcesL3InHAMode(t *testing.T) {
	cfg := config.Config{
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID:         "charger.primary",
				Status:     "sensor.chg_status",
				Plugged:    "binary_sensor.chg_plugged",
				GuestAllow: "switch.chg_guest_allow",
				GuestLimit: "number.chg_guest_limit",
			},
		},
	}
	_ = cfg.NormalizeAndValidate()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	up := &fakeUpstream{}
	exec := commands.NewExecutor(cfg, st, eng, up)

	code, _, err := st.CreatePairingCodeWithOptions("Demo Phone", time.Minute, true, time.Now().Unix())
	if err != nil {
		t.Fatal(err)
	}
	_, sessPub, jkt := newKeypair(t)
	actPriv, actPub, _ := newKeypair(t)
	dev, err := st.RedeemPairingCodeWithPolicy(code, "harmony", "Demo Phone", sessPub, actPub, jkt, "biometric_v2", time.Now().Unix())
	if err != nil {
		t.Fatal(err)
	}

	eng.OnUpstreamStatus(true)
	nowISO := time.Now().UTC().Format(time.RFC3339)
	staleISO := time.Now().Add(-10 * time.Minute).UTC().Format(time.RFC3339)

	// 1. Unknown guestAllow ("unavailable") rejects unsigned Execute with 403 L3
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_1"}, LastUpdated: nowISO},
		"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "unavailable", LastUpdated: nowISO},
	})
	revUnknown := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 20.0},
		ExpectedControlRev: revUnknown, IdempotencyKey: "idem-limit-unknown",
	}); err == nil {
		t.Fatal("expected L3 challenge required when guest_allow state is unavailable")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 {
		t.Fatalf("expected 403 for unsigned set_guest_limit while guest_allow unavailable, got %+v", ae)
	}

	// 1b. Stale LastUpdated fails closed with 412 upstream_stale on CreateChallenge & Execute
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: staleISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_1"}, LastUpdated: staleISO},
		"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "off", LastUpdated: staleISO},
	})
	revStaleOff := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if _, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 20.0},
		ExpectedControlRev: revStaleOff, IdempotencyKey: "idem-limit-stale-off",
	}); err == nil {
		t.Fatal("expected set_guest_limit CreateChallenge to fail closed when stale")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 412 {
		t.Fatalf("expected 412 when stale guest_allow=off, got %+v", ae)
	}

	// 2. Explicit fresh "off" STILL requires L3 challenge (no unsigned L2 race); signed L3 succeeds
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_1"}, LastUpdated: nowISO},
		"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "off", LastUpdated: nowISO},
	})
	revOff := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 20.0},
		ExpectedControlRev: revOff, IdempotencyKey: "idem-limit-off-unsigned",
	}); err == nil {
		t.Fatal("expected L3 challenge required even when HA guest_allow is off")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 {
		t.Fatalf("expected 403 for unsigned set_guest_limit when HA guest_allow is off, got %+v", ae)
	}
	chOff, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 20.0},
		ExpectedControlRev: revOff, IdempotencyKey: "idem-limit-off-l3",
	})
	if err != nil {
		t.Fatalf("CreateChallenge set_guest_limit failed: %v", err)
	}
	sigOff := signP256(t, actPriv, auth.CanonicalChallengeBytes(chOff.ID, dev.ID, "charger.primary", "set_guest_limit", chOff.ParamsHash, chOff.ExpectedControlRev, chOff.PlugCycleID, "idem-limit-off-l3", chOff.Nonce))
	resL3, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 20.0},
		ExpectedControlRev: revOff, IdempotencyKey: "idem-limit-off-l3", ChallengeID: chOff.ID, Signature: sigOff,
	})
	if err != nil || resL3.Status != "confirmed" {
		t.Fatalf("expected signed L3 set_guest_limit confirmed, res=%+v err=%v", resL3, err)
	}

	// 3. Explicit "on" also enforces L3
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_1"}, LastUpdated: nowISO},
		"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "on", LastUpdated: nowISO},
	})
	revOn := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 25.0},
		ExpectedControlRev: revOn, IdempotencyKey: "idem-limit-on",
	}); err == nil {
		t.Fatal("expected L3 challenge required when guest_allow is active")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 {
		t.Fatalf("expected 403 when guest_allow is active, got %+v", ae)
	}

	// 4. HA mode without guest_limit configured fails closed with 412 guest_limit_missing
	cfgNoLim := config.Config{
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged", GuestAllow: "switch.chg_guest_allow",
			},
		},
	}
	_ = cfgNoLim.NormalizeAndValidate()
	engNoLim := projection.NewEngine(cfgNoLim, st)
	engNoLim.OnUpstreamStatus(true)
	engNoLim.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_1"}, LastUpdated: nowISO},
		"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "off", LastUpdated: nowISO},
	})
	execNoLim := commands.NewExecutor(cfgNoLim, st, engNoLim, up)
	revNoLim := engNoLim.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if _, err := execNoLim.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 10.0},
		ExpectedControlRev: revNoLim, IdempotencyKey: "idem-limit-no-entity",
	}); err == nil {
		t.Fatal("expected CreateChallenge without guest_limit mapping to fail closed")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 412 || ae.Code != "guest_limit_missing" {
		t.Fatalf("expected 412 guest_limit_missing, got %+v", ae)
	}
}

type noopDirectCharger struct{}

func (n *noopDirectCharger) ExecuteAction(_ context.Context, _ string, _ map[string]any) error {
	return nil
}

func TestDirectChargerSetGuestLimitEnforcesL3AndProviderTelemetry(t *testing.T) {
	cfg := config.Config{
		DirectCharger: config.DirectChargerConfig{Enabled: true, BaseURL: "http://127.0.0.1:8092"},
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID:         "charger.primary",
				GuestAllow: "switch.chg_guest_allow",
				GuestLimit: "number.chg_guest_limit",
			},
		},
	}
	_ = cfg.NormalizeAndValidate()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, eng, nil)
	exec.SetDirectProviders(nil, &noopDirectCharger{})

	code, _, err := st.CreatePairingCodeWithOptions("Demo Phone", time.Minute, true, time.Now().Unix())
	if err != nil {
		t.Fatal(err)
	}
	_, sessPub, jkt := newKeypair(t)
	actPriv, actPub, _ := newKeypair(t)
	dev, err := st.RedeemPairingCodeWithPolicy(code, "ios", "Demo Phone", sessPub, actPub, jkt, "biometric_v2", time.Now().Unix())
	if err != nil {
		t.Fatal(err)
	}

	// 0. HA reports guest_allow=off first before direct charger sends any snapshot -> must fail closed (412 upstream_stale)
	eng.OnUpstreamStatus(true)
	nowISO := time.Now().UTC().Format(time.RFC3339)
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_ha"}, LastUpdated: nowISO},
		"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "off", LastUpdated: nowISO},
	})
	revHA := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if _, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 12.0},
		ExpectedControlRev: revHA, IdempotencyKey: "idem-dc-ha-first",
	}); err == nil {
		t.Fatal("expected fail closed when DirectCharger is enabled and only HA snapshot exists")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 412 || ae.Code != "upstream_stale" {
		t.Fatalf("expected 412 upstream_stale when only HA snapshot exists under DirectCharger, got %+v", ae)
	}

	// 1. Direct charger omits guest_allow (GuestAllow == nil) -> requires L3 (403)
	measNow := time.Now().Unix()
	eng.OnDirectCharger(charger.Snapshot{Connected: true, ObservedAt: measNow, MeasuredAt: &measNow, Plugged: boolPtr(true), StatusCode: 102, PlugCycleID: "cyc_d1"})
	revNil := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 15.0},
		ExpectedControlRev: revNil, IdempotencyKey: "idem-dc-nil",
	}); err == nil {
		t.Fatal("expected L3 challenge required when provider omits guest_allow")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 {
		t.Fatalf("expected 403 when guest_allow omitted, got %+v", ae)
	}

	// 2. Explicit GuestAllow=false STILL requires L3; signed L3 succeeds with confirmed
	f := false
	eng.OnDirectCharger(charger.Snapshot{Connected: true, ObservedAt: measNow, MeasuredAt: &measNow, Plugged: boolPtr(true), StatusCode: 102, PlugCycleID: "cyc_d1", GuestAllow: &f})
	revFalse := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 15.0},
		ExpectedControlRev: revFalse, IdempotencyKey: "idem-dc-false-unsigned",
	}); err == nil {
		t.Fatal("expected L3 challenge required even when provider reports guest_allow=false")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 {
		t.Fatalf("expected 403 for unsigned set_guest_limit when provider reports guest_allow=false, got %+v", ae)
	}
	chDC, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 15.0},
		ExpectedControlRev: revFalse, IdempotencyKey: "idem-dc-false-l3",
	})
	if err != nil {
		t.Fatalf("DirectCharger CreateChallenge set_guest_limit failed: %v", err)
	}
	sigDC := signP256(t, actPriv, auth.CanonicalChallengeBytes(chDC.ID, dev.ID, "charger.primary", "set_guest_limit", chDC.ParamsHash, chDC.ExpectedControlRev, chDC.PlugCycleID, "idem-dc-false-l3", chDC.Nonce))
	resL3, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 15.0},
		ExpectedControlRev: revFalse, IdempotencyKey: "idem-dc-false-l3", ChallengeID: chDC.ID, Signature: sigDC,
	})
	if err != nil || resL3.Status != "confirmed" {
		t.Fatalf("expected signed L3 confirmed for DirectCharger set_guest_limit, res=%+v err=%v", resL3, err)
	}

	// 3. Explicit GuestAllow=true -> requires L3 (403 without challenge)
	tr := true
	eng.OnDirectCharger(charger.Snapshot{Connected: true, ObservedAt: measNow, MeasuredAt: &measNow, Plugged: boolPtr(true), StatusCode: 102, PlugCycleID: "cyc_d1", GuestAllow: &tr})
	revTrue := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_guest_limit", Params: map[string]any{"kwh": 20.0},
		ExpectedControlRev: revTrue, IdempotencyKey: "idem-dc-true",
	}); err == nil {
		t.Fatal("expected L3 challenge required when provider reports guest_allow=true")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 {
		t.Fatalf("expected 403 when provider reports guest_allow=true, got %+v", ae)
	}
}

type unknownAdminUpstream struct {
	fakeUpstream
}

func (u *unknownAdminUpstream) IsAdminKnown() (bool, bool) {
	return false, false
}

func (u *unknownAdminUpstream) RefreshAdminStatus(context.Context) (bool, bool) {
	return false, false
}

func TestHardenedSecurityFailClosedMatrix(t *testing.T) {
	cfg := config.Config{
		DirectVehicle: config.DirectVehicleConfig{Enabled: true, BaseURL: "http://127.0.0.1:8093"},
		DirectCharger: config.DirectChargerConfig{Enabled: true, BaseURL: "http://127.0.0.1:8092"},
		Resources: config.ResourcesConfig{
			Vehicle: config.VehicleMapping{ID: "vehicle.primary"},
			Charger: config.ChargerMapping{ID: "charger.primary"},
			Entertainment: config.EntertainmentMapping{
				PCScript: "script.pc_toggle",
			},
		},
		Rooms: []config.RoomConfig{
			{
				ID: "living_room", Name: "Living Room",
				Cards: []config.CardConfig{
					{
						ID: "front_door_cover", Type: "control.cover", Entity: "cover.front_door",
						Rules: []config.RuleConfig{
							{When: config.RuleWhen{State: "open"}, Then: config.RuleThen{EscalateTo: "L3"}},
						},
					},
				},
			},
		},
	}
	if err := cfg.NormalizeAndValidate(); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	up := &fakeUpstream{}
	exec := commands.NewExecutor(cfg, st, eng, up)
	vehCmd := &fakeDirectCmd{}
	chgCmd := &fakeDirectCmd{}
	exec.SetDirectProviders(vehCmd, chgCmd)

	now := time.Now().Unix()
	code, _, _ := st.CreatePairingCodeWithOptions("HardeningPhone", time.Minute, true, now)
	_, sessPub, jkt := newKeypair(t)
	_, actPub, _ := newKeypair(t)
	dev, _ := st.RedeemPairingCodeWithPolicy(code, "ios", "HardeningPhone", sessPub, actPub, jkt, "biometric_v2", now)

	// 1. EscalateLevel rejects unknown levels to L4
	if got := commands.EscalateLevel("L1", "UNKNOWN"); got != "L4" {
		t.Fatalf("expected unknown EscalateLevel to fail closed to L4, got %q", got)
	}

	// 2. Room action with unknown/stale state triggers L3 escalation from state-dependent rule
	eng.OnUpstreamStatus(false)
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.living_room", ActionID: "cover_open", Params: map[string]any{"cardId": "front_door_cover"},
		ExpectedControlRev: 1, IdempotencyKey: "idem-room-stale-l3",
	}); err == nil {
		t.Fatal("expected room action with unknown state to escalate/fail closed")
	}

	// 3. PC shutdown fails closed when HA admin status is unknown
	eng.OnUpstreamStatus(true)
	eng.OnEntitySnapshot(map[string]ha.EntityState{})
	entRev := eng.Snapshot([]string{"room.entertainment"}).Modules["room.entertainment"].ControlRev
	unkAdmin := &unknownAdminUpstream{}
	execUnkAdmin := commands.NewExecutor(cfg, st, eng, unkAdmin)
	if _, err := execUnkAdmin.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.entertainment", ActionID: "pc_power_off",
		ExpectedControlRev: entRev, IdempotencyKey: "idem-pc-off-unk-admin",
	}); err == nil {
		t.Fatal("expected pc_power_off to fail closed when HA admin status is unknown")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 || ae.Code != "ha_admin_unknown" {
		t.Fatalf("expected 403 ha_admin_unknown, got %+v", ae)
	}
	if len(unkAdmin.calls) != 0 {
		t.Fatalf("expected 0 upstream calls when HA admin unknown, got %v", unkAdmin.calls)
	}

	// 4. Sleeping EV with Parked=true MUST still fail closed without fresh MeasuredAt
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: false, Parked: boolPtr(true), MoveStatus: intPtr(0), MoveStatusKnown: true,
		SpeedKmh: floatPtr(0), SpeedKnown: true,
		MeasuredAt: nil, ReceivedAt: now,
	})
	vehRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_off",
		ExpectedControlRev: vehRev, IdempotencyKey: "idem-sleep-no-meas",
	}); err == nil {
		t.Fatal("expected sleeping EV with nil MeasuredAt to fail closed")
	} else if ae := err.(*commands.ActionError); ae.Code != "vehicle_state_stale" {
		t.Fatalf("expected vehicle_state_stale, got %+v", ae)
	}

	// 5. Charger start/stop requires non-empty PlugCycleID and known plugged/charging, and unrelated HA delta must not freshen ObservedAt
	staleChgTS := now - 200
	eng.OnDirectCharger(charger.Snapshot{
		Connected: true, ObservedAt: staleChgTS, Plugged: boolPtr(true), Charging: boolPtr(false), PlugCycleID: "cyc_stale",
	})
	// Unrelated HA update should keep charger ObservedAt == staleChgTS!
	eng.OnEntityDelta(map[string]ha.EntityState{}, nil, nil)
	eng.OnUpstreamStatus(true)
	chgMod := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if chgMod.ObservedAt != staleChgTS {
		t.Fatalf("unrelated update overwrote charger ObservedAt: got %d want %d", chgMod.ObservedAt, staleChgTS)
	}
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "start",
		ExpectedControlRev: chgMod.ControlRev, PlugCycleID: "cyc_stale", IdempotencyKey: "idem-chg-stale-obs",
	}); err == nil {
		t.Fatal("expected stale charger ObservedAt to fail closed")
	}
	_ = entRev

	// 6. Direct vehicle param sanitization strips unexpected params and provider policy forces L4 for undeclared actions
	exec.SetProviderPolicy("vehicle.primary", func(actionID string) (provider.Capability, bool) {
		if actionID == "ac_on" {
			return provider.Capability{
				ActionID: "ac_on", Label: "AC", Level: "L2", Confirm: "slide", RequiresPrecondition: true,
				ParamsSchema: map[string]any{
					"type": "object", "additionalProperties": false,
					"properties": map[string]any{"tempC": map[string]any{"type": "number", "minimum": 16, "maximum": 31}},
				},
			}, true
		}
		return provider.Capability{}, false
	})
	measNow := time.Now().Unix()
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, Parked: boolPtr(true), MoveStatus: intPtr(0), MoveStatusKnown: true,
		SpeedKmh: floatPtr(0), SpeedKnown: true, StateRev: "vrev_1", MeasuredAt: &measNow, ReceivedAt: measNow,
	})
	vehRev = eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_on", Params: map[string]any{"tempC": 22.0, "evil": "x"},
		ExpectedControlRev: vehRev, IdempotencyKey: "idem-schema-extra",
	}); err == nil {
		t.Fatal("expected manifest additionalProperties=false to reject extra param")
	}
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_off",
		ExpectedControlRev: vehRev, IdempotencyKey: "idem-undeclared-l4",
	}); err == nil {
		t.Fatal("expected undeclared provider action to fail closed as L4")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 || ae.Code != "l4_forbidden" {
		t.Fatalf("expected 403 l4_forbidden for undeclared action, got %+v", ae)
	}

	// 6b. Unsupported paramsSchema constraint forces L4, empty additionalProperties=false rejects params, enum type-safe
	exec.SetProviderPolicy("vehicle.primary", func(actionID string) (provider.Capability, bool) {
		switch actionID {
		case "ac_on":
			return provider.Capability{
				ActionID: "ac_on", Label: "AC", Level: "L2", Confirm: "slide", RequiresPrecondition: true,
				ParamsSchema: map[string]any{
					"type":       "object",
					"properties": map[string]any{"tempC": map[string]any{"type": "number", "exclusiveMinimum": 15}},
				},
			}, true
		case "refresh":
			return provider.Capability{
				ActionID: "refresh", Label: "Refresh", Level: "L1", Confirm: "none",
				ParamsSchema: map[string]any{"type": "object", "additionalProperties": false},
			}, true
		case "ac_off":
			return provider.Capability{
				ActionID: "ac_off", Label: "AC Off", Level: "L2", Confirm: "slide",
				ParamsSchema: map[string]any{
					"type":       "object",
					"properties": map[string]any{"tempC": map[string]any{"enum": []any{"22"}}},
				},
			}, true
		default:
			return provider.Capability{}, false
		}
	})
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_on", Params: map[string]any{"tempC": 22.0},
		ExpectedControlRev: vehRev, IdempotencyKey: "idem-schema-unsupported-l4",
	}); err == nil {
		t.Fatal("expected capability with unsupported paramsSchema keyword to fail closed as L4")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 || ae.Code != "l4_forbidden" {
		t.Fatalf("expected 403 l4_forbidden for unsupported paramsSchema, got %+v", ae)
	}
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "refresh", Params: map[string]any{"extra": true},
		ExpectedControlRev: vehRev, IdempotencyKey: "idem-schema-addl-no-props",
	}); err == nil {
		t.Fatal("expected additionalProperties=false without properties to reject extra params")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 400 {
		t.Fatalf("expected 400 invalid params for additionalProperties=false without properties, got %+v", ae)
	}
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_off", Params: map[string]any{"tempC": 22},
		ExpectedControlRev: vehRev, IdempotencyKey: "idem-schema-enum-type",
	}); err == nil {
		t.Fatal("expected enum type mismatch (22 vs \"22\") to reject param")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 400 {
		t.Fatalf("expected 400 for enum type mismatch, got %+v", ae)
	}
	// Negative speed must be rejected as vehicle_moving (412)
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, Parked: boolPtr(true), MoveStatus: intPtr(0), MoveStatusKnown: true,
		SpeedKmh: floatPtr(-5.0), SpeedKnown: true, MeasuredAt: &measNow, ReceivedAt: measNow,
	})
	negSpdRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_off",
		ExpectedControlRev: negSpdRev, IdempotencyKey: "idem-neg-speed",
	}); err == nil {
		t.Fatal("expected negative speed to fail closed")
	}

	// 7. Direct charger enabled with HA-only snapshot fails closed (source mismatch) & omitted ObservedAt fails closed
	nowISO := time.Now().UTC().Format(time.RFC3339)
	eng.OnUpstreamStatus(true)
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_ha_only"}, LastUpdated: nowISO},
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
	})
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "start",
		ExpectedControlRev: eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev,
		PlugCycleID:        "cyc_ha_only", IdempotencyKey: "idem-chg-ha-src-mismatch",
	}); err == nil {
		t.Fatal("expected direct charger command against HA snapshot to fail closed")
	}
	eng.OnDirectCharger(charger.Snapshot{
		Connected: true, ObservedAt: 0, MeasuredAt: &measNow, Plugged: boolPtr(true), Charging: boolPtr(false), PlugCycleID: "cyc_no_obs",
	})
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "start",
		ExpectedControlRev: eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev,
		PlugCycleID:        "cyc_no_obs", IdempotencyKey: "idem-chg-no-obs",
	}); err == nil {
		t.Fatal("expected direct charger missing ObservedAt to fail closed")
	}

	// 8. Migration of legacy DB with self-asserted biometric_v2 MUST NOT grant bio_approved and must downgrade policy
	dbPath := filepath.Join(t.TempDir(), "legacy.db")
	rawDB, err := sql.Open("sqlite", dbPath)
	if err != nil {
		t.Fatal(err)
	}
	_, err = rawDB.Exec(`CREATE TABLE devices (
		id TEXT PRIMARY KEY, name TEXT NOT NULL, platform TEXT NOT NULL,
		session_pub TEXT NOT NULL, action_pub TEXT NOT NULL,
		action_key_version INTEGER NOT NULL DEFAULT 1, action_key_policy TEXT NOT NULL DEFAULT 'legacy',
		session_jkt TEXT NOT NULL, created_at INTEGER NOT NULL, last_seen_at INTEGER NOT NULL, revoked_at INTEGER NOT NULL DEFAULT 0
	)`)
	if err != nil {
		t.Fatal(err)
	}
	_, sessPub2, jkt2 := newKeypair(t)
	_, actPub2, _ := newKeypair(t)
	_, err = rawDB.Exec(
		`INSERT INTO devices (id, name, platform, session_pub, action_pub, action_key_version, action_key_policy, session_jkt, created_at, last_seen_at, revoked_at)
		 VALUES ('dev_legacy_mig', 'OldPhone', 'ios', ?, ?, 2, 'biometric_v2', ?, ?, ?, 0)`,
		sessPub2, actPub2, jkt2, now, now,
	)
	_ = rawDB.Close()
	if err != nil {
		t.Fatal(err)
	}
	migStore, err := store.Open(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	defer migStore.Close()
	migDev, err := migStore.GetActiveDevice("dev_legacy_mig")
	if err != nil {
		t.Fatal(err)
	}
	if migDev.BiometricApproved || migDev.ActionKeyPolicy != "legacy" {
		t.Fatalf("migrated unverified biometric_v2 device must fail closed: %+v", migDev)
	}
	migExec := commands.NewExecutor(cfg, migStore, eng, nil)
	migExec.SetDirectProviders(vehCmd, chgCmd)
	if _, err := migExec.CreateChallenge(migDev, commands.ChallengeRequest{
		ResourceID: "vehicle.primary", ActionID: "sentry_off", ExpectedControlRev: vehRev, IdempotencyKey: "idem-mig-deny-chg",
	}); err == nil {
		t.Fatal("expected unapproved migrated device CreateChallenge to fail closed")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 || (ae.Code != "biometric_not_approved" && ae.Code != "action_key_upgrade_required") {
		t.Fatalf("expected 403 biometric/upgrade rejection, got %+v", ae)
	}
	if _, err := migStore.RotateActionKey(migDev.ID, "akc_none", actPub2, "biometric_v2", now, func(store.Device, store.ActionKeyChallengeRecord) error { return nil }); err != store.ErrBiometricNotApproved {
		t.Fatalf("expected ErrBiometricNotApproved on migrated unapproved device, got %v", err)
	}
}

func TestProviderL3EscalationEnforcesPreconditionOnChallengeAndExecute(t *testing.T) {
	cfg := config.Config{
		DirectCharger: config.DirectChargerConfig{Enabled: true, BaseURL: "http://127.0.0.1:8092"},
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{ID: "charger.primary"},
		},
	}
	if err := cfg.NormalizeAndValidate(); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	now := time.Now().Unix()
	eng.OnDirectCharger(charger.Snapshot{
		Connected:   true,
		ObservedAt:  now,
		MeasuredAt:  &now,
		Plugged:     boolPtr(true),
		Charging:    boolPtr(false),
		PlugCycleID: "cyc_l3_prov",
		Mode:        "仅手动",
	})
	rev1 := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev

	exec := commands.NewExecutor(cfg, st, eng, nil)
	chgCmd := &fakeDirectCmd{}
	exec.SetDirectProviders(nil, chgCmd)
	exec.SetProviderPolicy("charger.primary", func(actionID string) (provider.Capability, bool) {
		if actionID == "set_mode" {
			return provider.Capability{
				ActionID:             "set_mode",
				Level:                "L3",
				Confirm:              "slide",
				RequiresPrecondition: false,
			}, true
		}
		return provider.Capability{}, false
	})

	code, _, err := st.CreatePairingCodeWithOptions("PhoneL3", time.Minute, true, now)
	if err != nil {
		t.Fatal(err)
	}
	_, sessPub, jkt := newKeypair(t)
	actPriv, actPub, _ := newKeypair(t)
	dev, err := st.RedeemPairingCodeWithPolicy(code, "ios", "PhoneL3", sessPub, actPub, jkt, "biometric_v2", now)
	if err != nil {
		t.Fatal(err)
	}

	params := map[string]any{"mode": "插枪立即充"}
	// 1. Missing or stale ExpectedControlRev must fail closed during CreateChallenge even though provider omitted RequiresPrecondition
	if _, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "set_mode", Params: params,
		ExpectedControlRev: 0, IdempotencyKey: "idem-l3-zero-rev",
	}); err == nil {
		t.Fatal("expected CreateChallenge with zero rev to fail closed on L3")
	} else if ae := err.(*commands.ActionError); ae.Code != "missing_control_rev" {
		t.Fatalf("expected missing_control_rev, got %+v", ae)
	}
	if _, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "set_mode", Params: params,
		ExpectedControlRev: rev1 + 99, IdempotencyKey: "idem-l3-stale-rev",
	}); err == nil {
		t.Fatal("expected CreateChallenge with stale rev to fail closed on L3")
	} else if ae := err.(*commands.ActionError); ae.Code != "stale_control_rev" {
		t.Fatalf("expected stale_control_rev, got %+v", ae)
	}

	// 2. Mint challenge on rev1, then bump telemetry so rev1 becomes stale before Execute
	ch, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "set_mode", Params: params,
		ExpectedControlRev: rev1, IdempotencyKey: "idem-l3-race-rev",
	})
	if err != nil {
		t.Fatalf("CreateChallenge on current rev failed: %v", err)
	}
	eng.OnDirectCharger(charger.Snapshot{
		Connected:   true,
		ObservedAt:  now + 1,
		MeasuredAt:  &now,
		Plugged:     boolPtr(true),
		Charging:    boolPtr(true),
		PlugCycleID: "cyc_l3_prov",
		Mode:        "仅手动",
	})
	sigStale := signP256(t, actPriv, auth.CanonicalChallengeBytes(ch.ID, dev.ID, "charger.primary", "set_mode", ch.ParamsHash, ch.ExpectedControlRev, ch.PlugCycleID, "idem-l3-race-rev", ch.Nonce))
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_mode", Params: params,
		ExpectedControlRev: rev1, IdempotencyKey: "idem-l3-race-rev",
		ChallengeID: ch.ID, Signature: sigStale,
	}); err == nil {
		t.Fatal("expected Execute with stale controlRev to fail closed on provider-escalated L3")
	} else if ae := err.(*commands.ActionError); ae.Code != "stale_control_rev" {
		t.Fatalf("expected stale_control_rev on Execute, got %+v", ae)
	}
	if len(chgCmd.calls) != 0 {
		t.Fatalf("expected 0 provider calls after stale rev rejection, got %d", len(chgCmd.calls))
	}

	// 3. Matching current ControlRev succeeds cleanly
	rev2 := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	ch2, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "set_mode", Params: params,
		ExpectedControlRev: rev2, IdempotencyKey: "idem-l3-ok-rev",
	})
	if err != nil {
		t.Fatalf("CreateChallenge on rev2 failed: %v", err)
	}
	sig2 := signP256(t, actPriv, auth.CanonicalChallengeBytes(ch2.ID, dev.ID, "charger.primary", "set_mode", ch2.ParamsHash, ch2.ExpectedControlRev, ch2.PlugCycleID, "idem-l3-ok-rev", ch2.Nonce))
	res, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_mode", Params: params,
		ExpectedControlRev: rev2, IdempotencyKey: "idem-l3-ok-rev",
		ChallengeID: ch2.ID, Signature: sig2,
	})
	if err != nil || res.Status != "confirmed" || res.SecurityLevel != "L3" {
		t.Fatalf("expected confirmed L3 execution, err=%v res=%+v", err, res)
	}
}

func TestGenericRoomStaleEntityEscalatesWhileHAConnected(t *testing.T) {
	cfg := config.Config{
		Rooms: []config.RoomConfig{
			{
				ID: "living_room", Name: "Living Room",
				Cards: []config.CardConfig{
					{
						ID: "front_door_cover", Type: "control.cover", Entity: "cover.front_door",
						Rules: []config.RuleConfig{
							{When: config.RuleWhen{State: "open"}, Then: config.RuleThen{EscalateTo: "L3"}},
						},
					},
					{
						ID: "garage_door", Type: "control.cover", Entity: "cover.garage_door",
						Rules: []config.RuleConfig{
							{When: config.RuleWhen{State: "open"}, Then: config.RuleThen{EscalateTo: "L4"}},
						},
					},
				},
			},
		},
	}
	if err := cfg.NormalizeAndValidate(); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	up := &fakeUpstream{}
	exec := commands.NewExecutor(cfg, st, eng, up)

	now := time.Now().Unix()
	code, _, err := st.CreatePairingCodeWithOptions("PhoneRoom", time.Minute, true, now)
	if err != nil {
		t.Fatal(err)
	}
	_, sessPub, jkt := newKeypair(t)
	_, actPub, _ := newKeypair(t)
	dev, err := st.RedeemPairingCodeWithPolicy(code, "ios", "PhoneRoom", sessPub, actPub, jkt, "biometric_v2", now)
	if err != nil {
		t.Fatal(err)
	}

	eng.OnUpstreamStatus(true)

	// 1. Stale permissive entity while HA connected -> escalates to L3 / L4
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"cover.front_door":  {EntityID: "cover.front_door", State: "closed", LastUpdated: time.Unix(now-600, 0).UTC().Format(time.RFC3339)},
		"cover.garage_door": {EntityID: "cover.garage_door", State: "closed", LastUpdated: time.Unix(now-600, 0).UTC().Format(time.RFC3339)},
	})
	rev := eng.Snapshot([]string{"room.living_room"}).Modules["room.living_room"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.living_room", ActionID: "cover_open",
		Params: map[string]any{"cardId": "front_door_cover"}, ExpectedControlRev: rev, IdempotencyKey: "idem-room-stale-front",
	}); err == nil {
		t.Fatal("expected stale front_door_cover without L3 signature to fail closed")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 || ae.Code != "challenge_invalid" {
		t.Fatalf("expected 403 challenge_invalid L3 challenge rejection on stale front_door_cover, got %+v", ae)
	}
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.living_room", ActionID: "cover_open",
		Params: map[string]any{"cardId": "garage_door"}, ExpectedControlRev: rev, IdempotencyKey: "idem-room-stale-garage",
	}); err == nil {
		t.Fatal("expected stale garage_door to escalate to L4 and fail closed")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != 403 || ae.Code != "l4_forbidden" {
		t.Fatalf("expected 403 l4_forbidden on stale garage_door, got %+v", ae)
	}

	// 2. Missing timestamp -> escalates to L3
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"cover.front_door": {EntityID: "cover.front_door", State: "closed"},
	})
	rev = eng.Snapshot([]string{"room.living_room"}).Modules["room.living_room"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.living_room", ActionID: "cover_open",
		Params: map[string]any{"cardId": "front_door_cover"}, ExpectedControlRev: rev, IdempotencyKey: "idem-room-missing-ts",
	}); err == nil {
		t.Fatal("expected missing timestamp on front_door_cover to escalate to L3")
	}

	// 3. Future timestamp -> escalates to L3
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"cover.front_door": {EntityID: "cover.front_door", State: "closed", LastUpdated: time.Unix(now+3600, 0).UTC().Format(time.RFC3339)},
	})
	rev = eng.Snapshot([]string{"room.living_room"}).Modules["room.living_room"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.living_room", ActionID: "cover_open",
		Params: map[string]any{"cardId": "front_door_cover"}, ExpectedControlRev: rev, IdempotencyKey: "idem-room-future-ts",
	}); err == nil {
		t.Fatal("expected future timestamp on front_door_cover to escalate to L3")
	}

	// 4. Fresh permissive entity -> executes at base L1 cleanly
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"cover.front_door": {EntityID: "cover.front_door", State: "closed", LastUpdated: time.Unix(now-5, 0).UTC().Format(time.RFC3339)},
	})
	rev = eng.Snapshot([]string{"room.living_room"}).Modules["room.living_room"].ControlRev
	res, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "room.living_room", ActionID: "cover_open",
		Params: map[string]any{"cardId": "front_door_cover"}, ExpectedControlRev: rev, IdempotencyKey: "idem-room-fresh-ok",
	})
	if err != nil || res.Status != "confirmed" || res.SecurityLevel != "L1" {
		t.Fatalf("expected fresh front_door_cover cover_open to succeed at L1, err=%v res=%+v", err, res)
	}
}

func TestQueuedCommandRejectedAfterSessionFamilyRevoked(t *testing.T) {
	cfg := config.Config{
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged", Charging: "switch.chg_charging", Mode: "select.chg_mode",
			},
		},
	}
	if err := cfg.NormalizeAndValidate(); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	up := &fakeUpstream{}
	exec := commands.NewExecutor(cfg, st, eng, up)

	now := time.Now().Unix()
	nowISO := time.Now().UTC().Format(time.RFC3339)
	eng.OnUpstreamStatus(true)
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_fam"}, LastUpdated: nowISO},
	})

	code, _, err := st.CreatePairingCodeWithOptions("PhoneFam", time.Minute, true, now)
	if err != nil {
		t.Fatal(err)
	}
	_, sessPub, jkt := newKeypair(t)
	_, actPub, _ := newKeypair(t)
	dev, err := st.RedeemPairingCodeWithPolicy(code, "ios", "PhoneFam", sessPub, actPub, jkt, "biometric_v2", now)
	if err != nil {
		t.Fatal(err)
	}
	rt1, famID, _, err := st.IssueRefreshToken(dev.ID, "", 24*time.Hour, now)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, _, err := st.RotateRefreshToken(rt1, 24*time.Hour, now+1, nil); err != nil {
		t.Fatalf("expected clean rotation: %v", err)
	}
	// Replay consumed rt1 to revoke the family while keeping the device record active
	if _, _, _, err := st.RotateRefreshToken(rt1, 24*time.Hour, now+2, nil); err != store.ErrTokenReuse {
		t.Fatalf("expected ErrTokenReuse on replay, got %v", err)
	}

	rev := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	if _, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "guest_allow",
		ExpectedControlRev: rev, PlugCycleID: "cyc_fam", IdempotencyKey: "idem-fam-chg", SessionFamilyID: famID,
	}); err == nil {
		t.Fatal("expected CreateChallenge after family revocation to fail")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusUnauthorized || ae.Code != "session_revoked" {
		t.Fatalf("expected 401 session_revoked on CreateChallenge, got %+v", ae)
	}

	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "start",
		ExpectedControlRev: rev, PlugCycleID: "cyc_fam", IdempotencyKey: "idem-fam-exec", SessionFamilyID: famID,
	}); err == nil {
		t.Fatal("expected Execute after family revocation to fail")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusUnauthorized || ae.Code != "session_revoked" {
		t.Fatalf("expected 401 session_revoked on Execute, got %+v", ae)
	}
	if len(up.calls) != 0 {
		t.Fatalf("expected 0 upstream calls after family revocation, got %v", up.calls)
	}
}

func TestConflictingHAChargerReadingsFailClosed(t *testing.T) {
	cfg := config.Config{
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged", Charging: "switch.chg_charging",
			},
		},
	}
	if err := cfg.NormalizeAndValidate(); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	up := &fakeUpstream{}
	exec := commands.NewExecutor(cfg, st, eng, up)

	now := time.Now().Unix()
	nowISO := time.Now().UTC().Format(time.RFC3339)
	code, _, _ := st.CreatePairingCodeWithOptions("PhoneConflict", time.Minute, false, now)
	_, sessPub, jkt := newKeypair(t)
	_, actPub, _ := newKeypair(t)
	dev, _ := st.RedeemPairingCodeWithPolicy(code, "ios", "PhoneConflict", sessPub, actPub, jkt, "legacy", now)

	eng.OnUpstreamStatus(true)

	// 1. plugged=off contradicts status_code=102 (standby plugged)
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "off", LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_conflict_1"}, LastUpdated: nowISO},
	})
	mod := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if known, _ := mod.Data["pluggedKnown"].(bool); known {
		t.Fatalf("expected conflicting plugged=off + status_code=102 to clear pluggedKnown, got %+v", mod.Data)
	}
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "start",
		ExpectedControlRev: mod.ControlRev, PlugCycleID: "cyc_conflict_1", IdempotencyKey: "idem-chg-conflict-1",
	}); err == nil {
		t.Fatal("expected start to fail closed on conflicting plugged sensor vs status_code")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "charger_state_unknown" {
		t.Fatalf("expected 412 charger_state_unknown, got %+v", ae)
	}

	// 2. charging=on contradicts status_code=102 (standby not charging)
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "on", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_conflict_2"}, LastUpdated: nowISO},
	})
	mod2 := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if known, _ := mod2.Data["chargingKnown"].(bool); known {
		t.Fatalf("expected conflicting charging=on + status_code=102 to clear chargingKnown, got %+v", mod2.Data)
	}
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "start",
		ExpectedControlRev: mod2.ControlRev, PlugCycleID: "cyc_conflict_2", IdempotencyKey: "idem-chg-conflict-2",
	}); err == nil {
		t.Fatal("expected start to fail closed on conflicting charging switch vs status_code")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "charger_state_unknown" {
		t.Fatalf("expected 412 charger_state_unknown, got %+v", ae)
	}

	// 3. plugged=off contradicts charging=on when status_code is absent
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "off", LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "on", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "异常", Attributes: map[string]any{"plug_cycle_id": "cyc_conflict_3"}, LastUpdated: nowISO},
	})
	mod3 := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if pk, _ := mod3.Data["pluggedKnown"].(bool); pk {
		t.Fatalf("expected plugged=off + charging=on contradiction to clear pluggedKnown, got %+v", mod3.Data)
	}
	if ck, _ := mod3.Data["chargingKnown"].(bool); ck {
		t.Fatalf("expected plugged=off + charging=on contradiction to clear chargingKnown, got %+v", mod3.Data)
	}
	if len(up.calls) != 0 {
		t.Fatalf("expected 0 upstream calls on conflicting charger readings, got %v", up.calls)
	}
}

func TestConflictingHAPlugCycleIDsFailClosed(t *testing.T) {
	cfg := config.Config{
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged", Charging: "switch.chg_charging",
				GuestAllow: "switch.chg_guest_allow", GuestLimit: "number.chg_guest_limit", StartScript: "script.chg_start",
			},
		},
	}
	if err := cfg.NormalizeAndValidate(); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	up := &fakeUpstream{}
	exec := commands.NewExecutor(cfg, st, eng, up)

	now := time.Now().Unix()
	nowISO := time.Now().UTC().Format(time.RFC3339)
	code, _, _ := st.CreatePairingCodeWithOptions("PhoneCycle", time.Minute, true, now)
	_, sessPub, jkt := newKeypair(t)
	_, actPub, _ := newKeypair(t)
	dev, _ := st.RedeemPairingCodeWithPolicy(code, "ios", "PhoneCycle", sessPub, actPub, jkt, "biometric_v2", now)

	eng.OnUpstreamStatus(true)
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", Attributes: map[string]any{"plug_cycle_id": "cyc_new"}, LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_old"}, LastUpdated: nowISO},
	})
	mod := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if mod.Data["plugCycleId"] != nil && mod.Data["plugCycleId"] != "" {
		t.Fatalf("expected conflicting HA plug_cycle_id attributes to project empty/nil plugCycleId, got %v", mod.Data["plugCycleId"])
	}

	for _, cid := range []string{"cyc_old", "cyc_new"} {
		if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
			ResourceID: "charger.primary", ActionID: "start",
			ExpectedControlRev: mod.ControlRev, PlugCycleID: cid, IdempotencyKey: "idem-cycle-conflict-" + cid,
		}); err == nil {
			t.Fatalf("expected start with %q during cycle conflict to fail closed", cid)
		} else if ae := err.(*commands.ActionError); ae.Code != "plug_cycle_changed" {
			t.Fatalf("expected plug_cycle_changed, got %+v", ae)
		}
	}
	if _, err := exec.CreateChallenge(dev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "guest_allow",
		ExpectedControlRev: mod.ControlRev, PlugCycleID: "cyc_old", IdempotencyKey: "idem-cycle-guest-old",
	}); err == nil {
		t.Fatal("expected CreateChallenge with conflicted cyc_old to fail closed")
	} else if ae := err.(*commands.ActionError); ae.Code != "plug_cycle_changed" {
		t.Fatalf("expected plug_cycle_changed on CreateChallenge, got %+v", ae)
	}
	if len(up.calls) != 0 {
		t.Fatalf("expected 0 upstream calls during cycle conflict, got %v", up.calls)
	}

	// Once both entities agree on cyc_new, start succeeds
	eng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", Attributes: map[string]any{"plug_cycle_id": "cyc_new"}, LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_new"}, LastUpdated: nowISO},
	})
	mod2 := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	res, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "start",
		ExpectedControlRev: mod2.ControlRev, PlugCycleID: "cyc_new", IdempotencyKey: "idem-cycle-agreed-ok",
	})
	if err != nil || res.Status != "confirmed" {
		t.Fatalf("expected agreed cyc_new start to succeed, err=%v res=%+v", err, res)
	}
	if len(up.calls) != 1 || !strings.HasPrefix(up.calls[0], "script.chg_start:") || !strings.Contains(up.calls[0], `"plug_cycle_id":"cyc_new"`) {
		t.Fatalf("expected single atomic script.chg_start call for cyc_new, got %v", up.calls)
	}
}

func TestHASessionChargerActionsRequireAtomicScripts(t *testing.T) {
	now := time.Now().Unix()
	nowISO := time.Now().UTC().Format(time.RFC3339)

	newEnv := func(chCfg config.ChargerMapping, chargingState string) (*store.Store, *projection.Engine, *fakeUpstream, *commands.Executor, store.Device) {
		cfg := config.Config{Resources: config.ResourcesConfig{Charger: chCfg}}
		_ = cfg.NormalizeAndValidate()
		st, err := store.Open(":memory:")
		if err != nil {
			t.Fatal(err)
		}
		eng := projection.NewEngine(cfg, st)
		eng.OnUpstreamStatus(true)
		statusCode := 102
		if chargingState == "on" {
			statusCode = 104
		}
		eng.OnEntitySnapshot(map[string]ha.EntityState{
			"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
			"switch.chg_charging":       {EntityID: "switch.chg_charging", State: chargingState, LastUpdated: nowISO},
			"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "on", LastUpdated: nowISO},
			"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": statusCode, "plug_cycle_id": "cyc_sess"}, LastUpdated: nowISO},
		})
		up := &fakeUpstream{}
		exec := commands.NewExecutor(cfg, st, eng, up)
		code, _, _ := st.CreatePairingCodeWithOptions("PhoneSession", time.Minute, false, now)
		_, sessPub, jkt := newKeypair(t)
		_, actPub, _ := newKeypair(t)
		dev, _ := st.RedeemPairingCodeWithPolicy(code, "ios", "PhoneSession", sessPub, actPub, jkt, "legacy", now)
		return st, eng, up, exec, dev
	}

	// Missing or invalid scripts fail closed with 412 charger_session_script_required and 0 HA calls
	for _, bad := range []string{"", "switch.chg_charging"} {
		st1, eng1, up1, exec1, dev1 := newEnv(config.ChargerMapping{
			ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged", Charging: "switch.chg_charging",
			GuestAllow: "switch.chg_guest_allow", StartScript: bad, GuestDenyScript: bad,
		}, "off")
		rev1 := eng1.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
		for _, act := range []string{"start", "guest_deny"} {
			_, err := exec1.Execute(context.Background(), dev1, commands.ExecuteRequest{
				ResourceID: "charger.primary", ActionID: act,
				ExpectedControlRev: rev1, PlugCycleID: "cyc_sess", IdempotencyKey: "idem-bad-" + act + "-" + bad,
			})
			ae, ok := err.(*commands.ActionError)
			if !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "charger_session_script_required" {
				t.Fatalf("bad=%q action=%s expected 412 charger_session_script_required, got %v", bad, act, err)
			}
		}
		if _, err := exec1.ExecuteAutomated(context.Background(), dev1.ID, "charger.primary", "start", nil, false); err == nil {
			t.Fatalf("bad=%q expected ExecuteAutomated start without start_script to fail closed", bad)
		}
		if len(up1.calls) != 0 {
			t.Fatalf("must not call HA switch when session scripts missing/invalid, got %v", up1.calls)
		}
		_ = st1.Close()

		st2, eng2, up2, exec2, dev2 := newEnv(config.ChargerMapping{
			ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged", Charging: "switch.chg_charging",
			StopScript: bad,
		}, "on")
		rev2 := eng2.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
		_, err := exec2.Execute(context.Background(), dev2, commands.ExecuteRequest{
			ResourceID: "charger.primary", ActionID: "stop",
			ExpectedControlRev: rev2, PlugCycleID: "cyc_sess", IdempotencyKey: "idem-bad-stop-" + bad,
		})
		ae, ok := err.(*commands.ActionError)
		if !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "charger_session_script_required" {
			t.Fatalf("bad=%q action=stop expected 412 charger_session_script_required, got %v", bad, err)
		}
		if len(up2.calls) != 0 {
			t.Fatalf("must not call HA switch on stop without valid stop_script, got %v", up2.calls)
		}
		_ = st2.Close()
	}

	// Valid StartScript / GuestDenyScript / StopScript each emit one script call carrying plug_cycle_id + action
	stOK, engOK, upOK, execOK, devOK := newEnv(config.ChargerMapping{
		ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged", Charging: "switch.chg_charging",
		GuestAllow: "switch.chg_guest_allow", StartScript: "script.chg_start", StopScript: "script.chg_stop", GuestDenyScript: "script.chg_guest_deny",
	}, "off")
	defer stOK.Close()
	revOff := engOK.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	resStart, err := execOK.Execute(context.Background(), devOK, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "start", ExpectedControlRev: revOff, PlugCycleID: "cyc_sess", IdempotencyKey: "idem-ok-start",
	})
	if err != nil || resStart.Status != "confirmed" {
		t.Fatalf("start with valid script failed: err=%v res=%+v", err, resStart)
	}
	resDeny, err := execOK.Execute(context.Background(), devOK, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "guest_deny", ExpectedControlRev: revOff, PlugCycleID: "cyc_sess", IdempotencyKey: "idem-ok-deny",
	})
	if err != nil || resDeny.Status != "confirmed" {
		t.Fatalf("guest_deny with valid script failed: err=%v res=%+v", err, resDeny)
	}
	engOK.OnEntityDelta(map[string]ha.EntityState{
		"switch.chg_charging": {EntityID: "switch.chg_charging", State: "on", LastUpdated: nowISO},
		"sensor.chg_status":   {EntityID: "sensor.chg_status", State: "充电中", Attributes: map[string]any{"status_code": 104, "plug_cycle_id": "cyc_sess"}, LastUpdated: nowISO},
	}, nil, nil)
	revOn := engOK.Snapshot([]string{"charger.primary"}).Modules["charger.primary"].ControlRev
	resStop, err := execOK.Execute(context.Background(), devOK, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "stop", ExpectedControlRev: revOn, PlugCycleID: "cyc_sess", IdempotencyKey: "idem-ok-stop",
	})
	if err != nil || resStop.Status != "confirmed" {
		t.Fatalf("stop with valid script failed: err=%v res=%+v", err, resStop)
	}
	if len(upOK.calls) != 3 {
		t.Fatalf("expected 3 atomic script calls, got %d: %v", len(upOK.calls), upOK.calls)
	}
	for idx, want := range []struct {
		prefix string
		action string
		cmdID  string
	}{
		{"script.chg_start:", "start", resStart.CommandID},
		{"script.chg_guest_deny:", "guest_deny", resDeny.CommandID},
		{"script.chg_stop:", "stop", resStop.CommandID},
	} {
		got := upOK.calls[idx]
		if !strings.HasPrefix(got, want.prefix) ||
			!strings.Contains(got, `"action":"`+want.action+`"`) ||
			!strings.Contains(got, `"plug_cycle_id":"cyc_sess"`) ||
			!strings.Contains(got, `"idempotency_key":"`+want.cmdID+`"`) {
			t.Fatalf("call[%d] mismatch: want prefix=%s action=%s cmd=%s, got=%s", idx, want.prefix, want.action, want.cmdID, got)
		}
	}
}

type recordingDirectCharger struct {
	calls []string
}

func (r *recordingDirectCharger) ExecuteAction(_ context.Context, action string, _ map[string]any) error {
	r.calls = append(r.calls, action)
	return nil
}

func TestGuestAllowRequiresConfirmedPluggedConnection(t *testing.T) {
	now := time.Now()
	nowUnix := now.Unix()
	nowISO := now.UTC().Format(time.RFC3339)

	// 1. DirectCharger mode
	dcCfg := config.Config{
		DirectCharger: config.DirectChargerConfig{Enabled: true, BaseURL: "http://127.0.0.1:8092"},
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID:         "charger.primary",
				GuestAllow: "switch.chg_guest_allow",
				GuestLimit: "number.chg_guest_limit",
			},
		},
	}
	_ = dcCfg.NormalizeAndValidate()
	dcStore, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer dcStore.Close()
	dcEng := projection.NewEngine(dcCfg, dcStore)
	dcExec := commands.NewExecutor(dcCfg, dcStore, dcEng, nil)
	dcRec := &recordingDirectCharger{}
	dcExec.SetDirectProviders(nil, dcRec)

	dcCode, _, _ := dcStore.CreatePairingCodeWithOptions("DCPhone", time.Minute, true, nowUnix)
	_, dcSessPub, dcJkt := newKeypair(t)
	dcActPriv, dcActPub, _ := newKeypair(t)
	dcDev, _ := dcStore.RedeemPairingCodeWithPolicy(dcCode, "ios", "DCPhone", dcSessPub, dcActPub, dcJkt, "biometric_v2", nowUnix)

	dcCases := []struct {
		name     string
		snap     charger.Snapshot
		wantCode string
	}{
		{
			name:     "missing_plugged",
			snap:     charger.Snapshot{Connected: true, ObservedAt: nowUnix, MeasuredAt: &nowUnix, Plugged: nil, StatusCode: 0, PlugCycleID: "cyc_stale"},
			wantCode: "charger_state_unknown",
		},
		{
			name:     "conflicting_plugged_and_status_code",
			snap:     charger.Snapshot{Connected: true, ObservedAt: nowUnix, MeasuredAt: &nowUnix, Plugged: boolPtr(true), StatusCode: 101, PlugCycleID: "cyc_stale"},
			wantCode: "charger_state_unknown",
		},
		{
			name:     "confirmed_unplugged",
			snap:     charger.Snapshot{Connected: true, ObservedAt: nowUnix, MeasuredAt: &nowUnix, Plugged: boolPtr(false), StatusCode: 101, PlugCycleID: "cyc_stale"},
			wantCode: "invalid_charger_state",
		},
	}
	for _, tc := range dcCases {
		dcEng.OnDirectCharger(tc.snap)
		mod := dcEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
		if mod.Data["plugCycleId"] != nil {
			t.Fatalf("%s: expected nil plugCycleId when not confirmed plugged, got %v", tc.name, mod.Data["plugCycleId"])
		}
		if _, err := dcExec.CreateChallenge(dcDev, commands.ChallengeRequest{
			ResourceID: "charger.primary", ActionID: "guest_allow",
			ExpectedControlRev: mod.ControlRev, PlugCycleID: "cyc_stale", IdempotencyKey: "idem-dc-ch-" + tc.name,
		}); err == nil {
			t.Fatalf("%s: expected CreateChallenge to fail closed with %s", tc.name, tc.wantCode)
		} else if ae, ok := err.(*commands.ActionError); !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != tc.wantCode {
			t.Fatalf("%s: CreateChallenge expected 412 %s, got %v", tc.name, tc.wantCode, err)
		}
		_, err := dcExec.Execute(context.Background(), dcDev, commands.ExecuteRequest{
			ResourceID: "charger.primary", ActionID: "guest_allow",
			ExpectedControlRev: mod.ControlRev, PlugCycleID: "cyc_stale", IdempotencyKey: "idem-dc-" + tc.name,
		})
		ae, ok := err.(*commands.ActionError)
		if !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != tc.wantCode {
			t.Fatalf("%s: expected 412 %s, got %v", tc.name, tc.wantCode, err)
		}
		if len(dcRec.calls) != 0 {
			t.Fatalf("%s: expected 0 direct charger calls, got %v", tc.name, dcRec.calls)
		}
	}

	dcEng.OnDirectCharger(charger.Snapshot{Connected: true, ObservedAt: nowUnix, MeasuredAt: &nowUnix, Plugged: boolPtr(true), StatusCode: 102, PlugCycleID: "cyc_dc_ok"})
	modDCOK := dcEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if modDCOK.Data["plugCycleId"] != "cyc_dc_ok" {
		t.Fatalf("expected plugCycleId=cyc_dc_ok when confirmed plugged, got %v", modDCOK.Data["plugCycleId"])
	}
	chDC, err := dcExec.CreateChallenge(dcDev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "guest_allow",
		ExpectedControlRev: modDCOK.ControlRev, PlugCycleID: "cyc_dc_ok", IdempotencyKey: "idem-dc-ok",
	})
	if err != nil {
		t.Fatalf("DirectCharger CreateChallenge guest_allow failed: %v", err)
	}
	sigDC := signP256(t, dcActPriv, auth.CanonicalChallengeBytes(chDC.ID, dcDev.ID, "charger.primary", "guest_allow", chDC.ParamsHash, chDC.ExpectedControlRev, chDC.PlugCycleID, "idem-dc-ok", chDC.Nonce))
	resDCOK, err := dcExec.Execute(context.Background(), dcDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "guest_allow",
		ExpectedControlRev: modDCOK.ControlRev, PlugCycleID: "cyc_dc_ok", IdempotencyKey: "idem-dc-ok", ChallengeID: chDC.ID, Signature: sigDC,
	})
	if err != nil || resDCOK.Status != "confirmed" || len(dcRec.calls) != 1 || dcRec.calls[0] != "guest_allow" {
		t.Fatalf("expected DirectCharger guest_allow to succeed when plugged, err=%v res=%+v calls=%v", err, resDCOK, dcRec.calls)
	}

	// 2. HA mode
	haCfg := config.Config{
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID:               "charger.primary",
				Status:           "sensor.chg_status",
				Plugged:          "binary_sensor.chg_plugged",
				Charging:         "switch.chg_charging",
				GuestAllow:       "switch.chg_guest_allow",
				GuestLimit:       "number.chg_guest_limit",
				GuestAllowScript: "script.chg_guest_allow",
			},
		},
	}
	_ = haCfg.NormalizeAndValidate()
	haStore, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer haStore.Close()
	haEng := projection.NewEngine(haCfg, haStore)
	haEng.OnUpstreamStatus(true)
	haUp := &fakeUpstream{}
	haExec := commands.NewExecutor(haCfg, haStore, haEng, haUp)
	haCode, _, _ := haStore.CreatePairingCodeWithOptions("HAPhone", time.Minute, true, nowUnix)
	_, haSessPub, haJkt := newKeypair(t)
	haActPriv, haActPub, _ := newKeypair(t)
	haDev, _ := haStore.RedeemPairingCodeWithPolicy(haCode, "ios", "HAPhone", haSessPub, haActPub, haJkt, "biometric_v2", nowUnix)

	haCases := []struct {
		name     string
		plugged  string
		status   any
		wantCode string
	}{
		{name: "ha_unplugged", plugged: "off", status: 101, wantCode: "invalid_charger_state"},
		{name: "ha_conflicting_plugged", plugged: "on", status: 101, wantCode: "charger_state_unknown"},
		{name: "ha_fractional_status_code", plugged: "unavailable", status: 102.5, wantCode: "charger_state_unknown"},
	}
	for _, tc := range haCases {
		haEng.OnEntitySnapshot(map[string]ha.EntityState{
			"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: tc.plugged, Attributes: map[string]any{"plug_cycle_id": "cyc_stale"}, LastUpdated: nowISO},
			"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: nowISO},
			"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "off", LastUpdated: nowISO},
			"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "空闲", Attributes: map[string]any{"status_code": tc.status, "plug_cycle_id": "cyc_stale"}, LastUpdated: nowISO},
		})
		mod := haEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
		if mod.Data["plugCycleId"] != nil {
			t.Fatalf("%s: expected nil plugCycleId, got %v", tc.name, mod.Data["plugCycleId"])
		}
		if _, err := haExec.CreateChallenge(haDev, commands.ChallengeRequest{
			ResourceID: "charger.primary", ActionID: "guest_allow",
			ExpectedControlRev: mod.ControlRev, PlugCycleID: "cyc_stale", IdempotencyKey: "idem-ch-" + tc.name,
		}); err == nil {
			t.Fatalf("%s: expected CreateChallenge to fail closed with %s", tc.name, tc.wantCode)
		} else if ae, ok := err.(*commands.ActionError); !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != tc.wantCode {
			t.Fatalf("%s: CreateChallenge expected 412 %s, got %v", tc.name, tc.wantCode, err)
		}
		_, err := haExec.Execute(context.Background(), haDev, commands.ExecuteRequest{
			ResourceID: "charger.primary", ActionID: "guest_allow",
			ExpectedControlRev: mod.ControlRev, PlugCycleID: "cyc_stale", IdempotencyKey: "idem-" + tc.name,
		})
		ae, ok := err.(*commands.ActionError)
		if !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != tc.wantCode {
			t.Fatalf("%s: expected 412 %s, got %v", tc.name, tc.wantCode, err)
		}
		if len(haUp.calls) != 0 {
			t.Fatalf("%s: expected 0 HA calls, got %v", tc.name, haUp.calls)
		}
	}

	haEng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", Attributes: map[string]any{"plug_cycle_id": "cyc_ha_ok"}, LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: nowISO},
		"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "off", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_ha_ok"}, LastUpdated: nowISO},
	})
	modHAOK := haEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if modHAOK.Data["plugCycleId"] != "cyc_ha_ok" {
		t.Fatalf("expected plugCycleId=cyc_ha_ok, got %v", modHAOK.Data["plugCycleId"])
	}
	chHA, err := haExec.CreateChallenge(haDev, commands.ChallengeRequest{
		ResourceID: "charger.primary", ActionID: "guest_allow",
		ExpectedControlRev: modHAOK.ControlRev, PlugCycleID: "cyc_ha_ok", IdempotencyKey: "idem-ha-ok",
	})
	if err != nil {
		t.Fatalf("HA CreateChallenge guest_allow failed: %v", err)
	}
	sigHA := signP256(t, haActPriv, auth.CanonicalChallengeBytes(chHA.ID, haDev.ID, "charger.primary", "guest_allow", chHA.ParamsHash, chHA.ExpectedControlRev, chHA.PlugCycleID, "idem-ha-ok", chHA.Nonce))
	resHAOK, err := haExec.Execute(context.Background(), haDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "guest_allow",
		ExpectedControlRev: modHAOK.ControlRev, PlugCycleID: "cyc_ha_ok", IdempotencyKey: "idem-ha-ok", ChallengeID: chHA.ID, Signature: sigHA,
	})
	if err != nil || resHAOK.Status != "confirmed" || len(haUp.calls) != 1 || !strings.HasPrefix(haUp.calls[0], "script.chg_guest_allow:") {
		t.Fatalf("expected HA guest_allow to dispatch script when plugged, err=%v res=%+v calls=%v", err, resHAOK, haUp.calls)
	}
}

func TestHACompressedAttributeRemovalRejectsChargerPreconditions(t *testing.T) {
	cfg := config.Config{
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID:               "charger.primary",
				Status:           "sensor.chg_status",
				Plugged:          "binary_sensor.chg_plugged",
				Charging:         "switch.chg_charging",
				GuestAllow:       "switch.chg_guest_allow",
				GuestLimit:       "number.chg_guest_limit",
				StartScript:      "script.chg_start",
				GuestAllowScript: "script.chg_guest_allow",
			},
		},
	}
	_ = cfg.NormalizeAndValidate()
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	up := &fakeUpstream{}
	exec := commands.NewExecutor(cfg, st, eng, up)

	nowUnix := time.Now().Unix()
	code, _, _ := st.CreatePairingCodeWithOptions("WSPhone", time.Minute, true, nowUnix)
	_, sessPub, jkt := newKeypair(t)
	_, actPub, _ := newKeypair(t)
	dev, _ := st.RedeemPairingCodeWithPolicy(code, "ios", "WSPhone", sessPub, actPub, jkt, "biometric_v2", nowUnix)

	deltaCh := make(chan map[string]any, 4)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		conn, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		defer conn.CloseNow()

		ctx := r.Context()
		if err := wsjson.Write(ctx, conn, map[string]any{"type": "auth_required"}); err != nil {
			return
		}
		var authReq map[string]any
		if err := wsjson.Read(ctx, conn, &authReq); err != nil {
			return
		}
		if err := wsjson.Write(ctx, conn, map[string]any{"type": "auth_ok"}); err != nil {
			return
		}

		subID := int64(1)
		for i := 0; i < 2; i++ {
			var req struct {
				ID   int64  `json:"id"`
				Type string `json:"type"`
			}
			if err := wsjson.Read(ctx, conn, &req); err != nil {
				return
			}
			if req.Type == "subscribe_entities" {
				subID = req.ID
				_ = wsjson.Write(ctx, conn, map[string]any{"id": req.ID, "type": "result", "success": true, "result": nil})
			} else {
				_ = wsjson.Write(ctx, conn, map[string]any{"id": req.ID, "type": "result", "success": true, "result": map[string]any{"is_admin": true}})
			}
		}

		lu := float64(time.Now().Unix())
		initEv := map[string]any{
			"id":   subID,
			"type": "event",
			"event": map[string]any{
				"a": map[string]any{
					"sensor.chg_status":         map[string]any{"s": "待机", "a": map[string]any{"status_code": 102, "plug_cycle_id": "cyc_ws1"}, "lu": lu},
					"binary_sensor.chg_plugged": map[string]any{"s": "unavailable", "lu": lu},
					"switch.chg_charging":       map[string]any{"s": "off", "lu": lu},
					"switch.chg_guest_allow":    map[string]any{"s": "off", "lu": lu},
				},
			},
		}
		if err := wsjson.Write(ctx, conn, initEv); err != nil {
			return
		}

		for {
			select {
			case <-ctx.Done():
				return
			case ev, ok := <-deltaCh:
				if !ok {
					return
				}
				if err := wsjson.Write(ctx, conn, map[string]any{"id": subID, "type": "event", "event": ev}); err != nil {
					return
				}
			}
		}
	}))
	wsURL := "ws" + strings.TrimPrefix(srv.URL, "http")
	cli := ha.NewClient(wsURL, "", "tok", cfg.AllowlistedEntities(), eng)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		defer close(done)
		cli.Run(ctx)
	}()
	defer func() {
		cancel()
		srv.CloseClientConnections()
		srv.Close()
		<-done
	}()

	waitForModule := func(desc string, cond func(mod projection.ModuleSnapshot) bool) projection.ModuleSnapshot {
		t.Helper()
		deadline := time.Now().Add(2 * time.Second)
		for time.Now().Before(deadline) {
			mod := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
			if cond(mod) {
				return mod
			}
			time.Sleep(15 * time.Millisecond)
		}
		mod := eng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
		t.Fatalf("timed out waiting for %s; last data=%+v", desc, mod.Data)
		return mod
	}

	waitForModule("initial plugged cycle cyc_ws1", func(mod projection.ModuleSnapshot) bool {
		pk, _ := mod.Data["pluggedKnown"].(bool)
		pl, _ := mod.Data["plugged"].(bool)
		return pk && pl && mod.Data["plugCycleId"] == "cyc_ws1"
	})

	// Delta 1: remove plug_cycle_id via HA compressed "-" attribute diff
	deltaCh <- map[string]any{
		"c": map[string]any{
			"sensor.chg_status": map[string]any{
				"+": map[string]any{"lu": float64(time.Now().Unix())},
				"-": map[string]any{"a": []string{"plug_cycle_id"}},
			},
		},
	}
	modNoCycle := waitForModule("plugCycleId cleared after '-' attr removal", func(mod projection.ModuleSnapshot) bool {
		return mod.Data["plugCycleId"] == nil
	})
	for _, act := range []string{"start", "guest_allow"} {
		_, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
			ResourceID: "charger.primary", ActionID: act,
			ExpectedControlRev: modNoCycle.ControlRev, PlugCycleID: "cyc_ws1", IdempotencyKey: "idem-rm-cyc-" + act,
		})
		ae, ok := err.(*commands.ActionError)
		if !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "plug_cycle_changed" {
			t.Fatalf("after plug_cycle_id removal action=%s expected 412 plug_cycle_changed, got %v", act, err)
		}
	}

	// Delta 2: restore plug_cycle_id = cyc_ws2
	deltaCh <- map[string]any{
		"c": map[string]any{
			"sensor.chg_status": map[string]any{
				"+": map[string]any{"a": map[string]any{"plug_cycle_id": "cyc_ws2"}, "lu": float64(time.Now().Unix())},
			},
		},
	}
	waitForModule("plugCycleId restored to cyc_ws2", func(mod projection.ModuleSnapshot) bool {
		return mod.Data["plugCycleId"] == "cyc_ws2"
	})

	// Delta 3: remove status_code via HA compressed "-" attribute diff -> pluggedKnown=false & plugCycleId=nil
	deltaCh <- map[string]any{
		"c": map[string]any{
			"sensor.chg_status": map[string]any{
				"+": map[string]any{"lu": float64(time.Now().Unix())},
				"-": map[string]any{"a": []string{"status_code"}},
			},
		},
	}
	modNoStatus := waitForModule("pluggedKnown=false after status_code removal", func(mod projection.ModuleSnapshot) bool {
		pk, _ := mod.Data["pluggedKnown"].(bool)
		return !pk && mod.Data["plugCycleId"] == nil
	})
	for _, act := range []string{"start", "guest_allow"} {
		_, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
			ResourceID: "charger.primary", ActionID: act,
			ExpectedControlRev: modNoStatus.ControlRev, PlugCycleID: "cyc_ws2", IdempotencyKey: "idem-rm-st-" + act,
		})
		ae, ok := err.(*commands.ActionError)
		if !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "charger_state_unknown" {
			t.Fatalf("after status_code removal action=%s expected 412 charger_state_unknown, got %v", act, err)
		}
	}
	if len(up.calls) != 0 {
		t.Fatalf("expected 0 HA upstream calls across attribute removal cases, got %v", up.calls)
	}
}

func TestSetTargetSOCRequiresFreshAuthoritativeVehicleLimit(t *testing.T) {
	now := time.Now()
	nowUnix := now.Unix()
	nowISO := now.UTC().Format(time.RFC3339)

	// 1. DirectVehicle enabled + DirectCharger enabled: HA limit must NEVER be used as fallback, and disconnected/stale DirectVehicle fails closed.
	dvCfg := config.Config{
		DirectVehicle: config.DirectVehicleConfig{Enabled: true, BaseURL: "http://127.0.0.1:8093"},
		DirectCharger: config.DirectChargerConfig{Enabled: true, BaseURL: "http://127.0.0.1:8092"},
		Resources: config.ResourcesConfig{
			Vehicle: config.VehicleMapping{ID: "vehicle.primary", LimitSOC: "sensor.ev_limit"},
			Charger: config.ChargerMapping{ID: "charger.primary", TargetSOC: "number.chg_target"},
		},
	}
	_ = dvCfg.NormalizeAndValidate()
	dvStore, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer dvStore.Close()
	dvEng := projection.NewEngine(dvCfg, dvStore)
	dvEng.OnUpstreamStatus(true)
	dvExec := commands.NewExecutor(dvCfg, dvStore, dvEng, nil)
	dvChgRec := &recordingDirectCharger{}
	dvExec.SetDirectProviders(nil, dvChgRec)

	dvCode, _, _ := dvStore.CreatePairingCodeWithOptions("DVPhone", time.Minute, true, nowUnix)
	_, dvSessPub, dvJkt := newKeypair(t)
	_, dvActPub, _ := newKeypair(t)
	dvDev, _ := dvStore.RedeemPairingCodeWithPolicy(dvCode, "ios", "DVPhone", dvSessPub, dvActPub, dvJkt, "legacy", nowUnix)

	// Populate HA sensor.ev_limit=95 + fresh DirectCharger, but NO fresh connected DirectVehicle limit
	dvEng.OnEntitySnapshot(map[string]ha.EntityState{
		"sensor.ev_limit": {EntityID: "sensor.ev_limit", State: "95", LastUpdated: nowISO},
	})
	dvEng.OnDirectCharger(charger.Snapshot{
		Connected: true, ObservedAt: nowUnix, MeasuredAt: &nowUnix, Plugged: boolPtr(true), StatusCode: 102, PlugCycleID: "cyc_soc_1",
	})

	staleTs := nowUnix - 300
	staleCases := []struct {
		name               string
		snap               *provider.VehicleSnapshot
		expectProjectedNil bool
	}{
		{name: "no_direct_vehicle_snapshot", snap: nil, expectProjectedNil: true},
		{name: "disconnected_direct_vehicle", snap: &provider.VehicleSnapshot{Connected: false, Online: false, LimitSOCPct: intPtr(85), ReceivedAt: nowUnix, MeasuredAt: &nowUnix}, expectProjectedNil: true},
		{name: "stale_received_direct_vehicle", snap: &provider.VehicleSnapshot{Connected: true, Online: true, LimitSOCPct: intPtr(85), ReceivedAt: staleTs, MeasuredAt: &nowUnix}, expectProjectedNil: false},
		{name: "stale_measured_direct_vehicle", snap: &provider.VehicleSnapshot{Connected: true, Online: true, LimitSOCPct: intPtr(85), ReceivedAt: nowUnix, MeasuredAt: &staleTs}, expectProjectedNil: false},
	}
	for _, tc := range staleCases {
		if tc.snap != nil {
			dvEng.OnDirectVehicle(*tc.snap)
		}
		mod := dvEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
		if tc.expectProjectedNil && (mod.Data["effectiveMaxSocPct"] != nil || mod.Data["effectiveMaxSocKnown"] != false) {
			t.Fatalf("%s: expected nil/false effectiveMaxSoc, got pct=%v known=%v", tc.name, mod.Data["effectiveMaxSocPct"], mod.Data["effectiveMaxSocKnown"])
		}
		_, err := dvExec.Execute(context.Background(), dvDev, commands.ExecuteRequest{
			ResourceID: "charger.primary", ActionID: "set_target_soc", Params: map[string]any{"soc": 70.0},
			ExpectedControlRev: mod.ControlRev, IdempotencyKey: "idem-dv-" + tc.name,
		})
		ae, ok := err.(*commands.ActionError)
		if !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "vehicle_limit_unavailable" {
			t.Fatalf("%s: expected 412 vehicle_limit_unavailable, got %v", tc.name, err)
		}
		if len(dvChgRec.calls) != 0 {
			t.Fatalf("%s: expected 0 charger calls, got %v", tc.name, dvChgRec.calls)
		}
	}

	// Fresh connected DirectVehicle limit=80 rejects 85 (409 above_vehicle_limit) and allows 80
	dvEng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, LimitSOCPct: intPtr(80), ReceivedAt: nowUnix, MeasuredAt: &nowUnix,
	})
	modDVOK := dvEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if _, err := dvExec.Execute(context.Background(), dvDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_target_soc", Params: map[string]any{"soc": 85.0},
		ExpectedControlRev: modDVOK.ControlRev, IdempotencyKey: "idem-dv-above",
	}); err == nil {
		t.Fatal("expected 409 above_vehicle_limit for 85 > 80")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusConflict || ae.Code != "above_vehicle_limit" {
		t.Fatalf("expected 409 above_vehicle_limit, got %+v", ae)
	}
	resDVOK, err := dvExec.Execute(context.Background(), dvDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_target_soc", Params: map[string]any{"soc": 80.0},
		ExpectedControlRev: modDVOK.ControlRev, IdempotencyKey: "idem-dv-ok",
	})
	if err != nil || resDVOK.Status != "confirmed" || len(dvChgRec.calls) != 1 || dvChgRec.calls[0] != "set_target_soc" {
		t.Fatalf("expected set_target_soc=80 to succeed, err=%v res=%+v calls=%v", err, resDVOK, dvChgRec.calls)
	}

	// 2. HA mode: missing or stale sensor.ev_limit fails closed (including ExecuteAutomated), fresh limit enforces ceiling.
	haCfg := config.Config{
		Resources: config.ResourcesConfig{
			Vehicle: config.VehicleMapping{ID: "vehicle.primary", LimitSOC: "sensor.ev_limit"},
			Charger: config.ChargerMapping{
				ID: "charger.primary", Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged",
				Charging: "switch.chg_charging", GuestAllow: "switch.chg_guest_allow", TargetSOC: "number.chg_target",
			},
		},
	}
	_ = haCfg.NormalizeAndValidate()
	haStore, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer haStore.Close()
	haEng := projection.NewEngine(haCfg, haStore)
	haEng.OnUpstreamStatus(true)
	haUp := &fakeUpstream{}
	haExec := commands.NewExecutor(haCfg, haStore, haEng, haUp)

	haCode, _, _ := haStore.CreatePairingCodeWithOptions("HAPhone", time.Minute, true, nowUnix)
	_, haSessPub, haJkt := newKeypair(t)
	_, haActPub, _ := newKeypair(t)
	haDev, _ := haStore.RedeemPairingCodeWithPolicy(haCode, "ios", "HAPhone", haSessPub, haActPub, haJkt, "legacy", nowUnix)

	haBase := map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: nowISO},
		"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "off", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102, "plug_cycle_id": "cyc_ha_soc"}, LastUpdated: nowISO},
	}
	// Missing sensor.ev_limit
	haEng.OnEntitySnapshot(haBase)
	modHAMiss := haEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if _, err := haExec.Execute(context.Background(), haDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_target_soc", Params: map[string]any{"soc": 70.0},
		ExpectedControlRev: modHAMiss.ControlRev, IdempotencyKey: "idem-ha-missing",
	}); err == nil {
		t.Fatal("expected HA missing ev_limit to fail closed")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "vehicle_limit_unavailable" {
		t.Fatalf("expected 412 vehicle_limit_unavailable, got %+v", ae)
	}
	if _, err := haExec.ExecuteAutomated(context.Background(), haDev.ID, "charger.primary", "set_target_soc", map[string]any{"soc": 70.0}, false); err == nil {
		t.Fatal("expected ExecuteAutomated set_target_soc to fail closed when ev_limit missing")
	}

	// Stale sensor.ev_limit LastUpdated
	haStaleISO := now.Add(-10 * time.Minute).UTC().Format(time.RFC3339)
	haBase["sensor.ev_limit"] = ha.EntityState{EntityID: "sensor.ev_limit", State: "85", LastUpdated: haStaleISO}
	haEng.OnEntitySnapshot(haBase)
	modHAStale := haEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if _, err := haExec.Execute(context.Background(), haDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_target_soc", Params: map[string]any{"soc": 70.0},
		ExpectedControlRev: modHAStale.ControlRev, IdempotencyKey: "idem-ha-stale",
	}); err == nil {
		t.Fatal("expected stale HA ev_limit to fail closed")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "vehicle_limit_unavailable" {
		t.Fatalf("expected 412 vehicle_limit_unavailable for stale ev_limit, got %+v", ae)
	}
	if len(haUp.calls) != 0 {
		t.Fatalf("expected 0 HA calls while limit unavailable/stale, got %v", haUp.calls)
	}

	// Fresh sensor.ev_limit=85 -> 90 fails (409), 80 succeeds
	haBase["sensor.ev_limit"] = ha.EntityState{EntityID: "sensor.ev_limit", State: "85", LastUpdated: nowISO}
	haEng.OnEntitySnapshot(haBase)
	modHAOK := haEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if _, err := haExec.Execute(context.Background(), haDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_target_soc", Params: map[string]any{"soc": 90.0},
		ExpectedControlRev: modHAOK.ControlRev, IdempotencyKey: "idem-ha-above",
	}); err == nil {
		t.Fatal("expected 409 above_vehicle_limit for 90 > 85")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusConflict || ae.Code != "above_vehicle_limit" {
		t.Fatalf("expected 409 above_vehicle_limit, got %+v", ae)
	}
	resHAOK, err := haExec.Execute(context.Background(), haDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_target_soc", Params: map[string]any{"soc": 80.0},
		ExpectedControlRev: modHAOK.ControlRev, IdempotencyKey: "idem-ha-ok",
	})
	if err != nil || resHAOK.Status != "confirmed" || len(haUp.calls) != 1 || !strings.HasPrefix(haUp.calls[0], "number.set_value:") {
		t.Fatalf("expected HA set_target_soc=80 to succeed, err=%v res=%+v calls=%v", err, resHAOK, haUp.calls)
	}

	// Fractional HA ev_limit="80.6" must floor to 80 (never round up to 81)
	haBase["sensor.ev_limit"] = ha.EntityState{EntityID: "sensor.ev_limit", State: "80.6", LastUpdated: nowISO}
	haEng.OnEntitySnapshot(haBase)
	modHAFrac := haEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if eff, _ := modHAFrac.Data["effectiveMaxSocPct"].(int); eff != 80 {
		t.Fatalf("expected floored effectiveMaxSocPct=80 for 80.6, got %v", modHAFrac.Data["effectiveMaxSocPct"])
	}
	if _, err := haExec.Execute(context.Background(), haDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_target_soc", Params: map[string]any{"soc": 81.0},
		ExpectedControlRev: modHAFrac.ControlRev, IdempotencyKey: "idem-ha-frac-above",
	}); err == nil {
		t.Fatal("expected 409 above_vehicle_limit for 81 > floor(80.6)")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusConflict || ae.Code != "above_vehicle_limit" {
		t.Fatalf("expected 409 above_vehicle_limit for 80.6 ceiling, got %+v", ae)
	}
}

func TestSetModeRequiresFreshChargerTelemetry(t *testing.T) {
	now := time.Now()
	nowUnix := now.Unix()
	nowISO := now.UTC().Format(time.RFC3339)

	// 1. DirectCharger mode
	dcCfg := config.Config{
		DirectCharger: config.DirectChargerConfig{Enabled: true, BaseURL: "http://127.0.0.1:8092"},
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID: "charger.primary", Mode: "select.chg_mode",
				Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged", Charging: "switch.chg_charging",
			},
		},
	}
	_ = dcCfg.NormalizeAndValidate()
	dcStore, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer dcStore.Close()
	dcEng := projection.NewEngine(dcCfg, dcStore)
	dcEng.OnUpstreamStatus(true)
	dcExec := commands.NewExecutor(dcCfg, dcStore, dcEng, nil)
	dcRec := &recordingDirectCharger{}
	dcExec.SetDirectProviders(nil, dcRec)

	dcCode, _, _ := dcStore.CreatePairingCodeWithOptions("DCModePhone", time.Minute, true, nowUnix)
	_, dcSessPub, dcJkt := newKeypair(t)
	_, dcActPub, _ := newKeypair(t)
	dcDev, _ := dcStore.RedeemPairingCodeWithPolicy(dcCode, "ios", "DCModePhone", dcSessPub, dcActPub, dcJkt, "legacy", nowUnix)

	dcEng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102}, LastUpdated: nowISO},
	})

	staleTs := nowUnix - 300
	dcBadCases := []struct {
		name string
		snap *charger.Snapshot
	}{
		{name: "no_direct_charger_snapshot", snap: nil},
		{name: "disconnected_direct_charger", snap: &charger.Snapshot{Connected: false, ObservedAt: nowUnix, MeasuredAt: &nowUnix, Plugged: boolPtr(true), StatusCode: 102}},
		{name: "stale_observed_direct_charger", snap: &charger.Snapshot{Connected: true, ObservedAt: staleTs, MeasuredAt: &nowUnix, Plugged: boolPtr(true), StatusCode: 102}},
		{name: "stale_measured_direct_charger", snap: &charger.Snapshot{Connected: true, ObservedAt: nowUnix, MeasuredAt: &staleTs, Plugged: boolPtr(true), StatusCode: 102}},
	}
	for _, tc := range dcBadCases {
		if tc.snap != nil {
			dcEng.OnDirectCharger(*tc.snap)
		}
		mod := dcEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
		_, err := dcExec.Execute(context.Background(), dcDev, commands.ExecuteRequest{
			ResourceID: "charger.primary", ActionID: "set_mode", Params: map[string]any{"mode": "插枪立即充"},
			ExpectedControlRev: mod.ControlRev, IdempotencyKey: "idem-dc-mode-" + tc.name,
		})
		ae, ok := err.(*commands.ActionError)
		if !ok || ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "upstream_stale" {
			t.Fatalf("%s: expected 412 upstream_stale, got %v", tc.name, err)
		}
		if _, err := dcExec.ExecuteAutomated(context.Background(), dcDev.ID, "charger.primary", "set_mode", map[string]any{"mode": "插枪立即充"}, false); err == nil {
			t.Fatalf("%s: expected ExecuteAutomated set_mode to fail closed", tc.name)
		}
		if len(dcRec.calls) != 0 {
			t.Fatalf("%s: expected 0 charger calls, got %v", tc.name, dcRec.calls)
		}
	}

	// Fresh DirectCharger snapshot: wrong rev rejected, valid rev succeeds
	dcEng.OnDirectCharger(charger.Snapshot{
		Connected: true, ObservedAt: nowUnix, MeasuredAt: &nowUnix, Plugged: boolPtr(true), StatusCode: 102, PlugCycleID: "cyc_m1",
	})
	modDCOK := dcEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if _, err := dcExec.Execute(context.Background(), dcDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_mode", Params: map[string]any{"mode": "插枪立即充"},
		ExpectedControlRev: modDCOK.ControlRev - 1, IdempotencyKey: "idem-dc-mode-badrev",
	}); err == nil {
		t.Fatal("expected stale_control_rev on set_mode with wrong rev")
	} else if ae := err.(*commands.ActionError); ae.Code != "stale_control_rev" {
		t.Fatalf("expected stale_control_rev, got %+v", ae)
	}
	resDCOK, err := dcExec.Execute(context.Background(), dcDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_mode", Params: map[string]any{"mode": "插枪立即充"},
		ExpectedControlRev: modDCOK.ControlRev, IdempotencyKey: "idem-dc-mode-ok",
	})
	if err != nil || resDCOK.Status != "confirmed" || len(dcRec.calls) != 1 || dcRec.calls[0] != "set_mode" {
		t.Fatalf("expected DirectCharger set_mode to succeed when fresh, err=%v res=%+v calls=%v", err, resDCOK, dcRec.calls)
	}

	// 2. HA mode
	haCfg := config.Config{
		Resources: config.ResourcesConfig{
			Charger: config.ChargerMapping{
				ID: "charger.primary", Mode: "select.chg_mode",
				Status: "sensor.chg_status", Plugged: "binary_sensor.chg_plugged", Charging: "switch.chg_charging", GuestAllow: "switch.chg_guest_allow",
			},
		},
	}
	_ = haCfg.NormalizeAndValidate()
	haStore, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer haStore.Close()
	haEng := projection.NewEngine(haCfg, haStore)
	haEng.OnUpstreamStatus(true)
	haUp := &fakeUpstream{}
	haExec := commands.NewExecutor(haCfg, haStore, haEng, haUp)

	haCode, _, _ := haStore.CreatePairingCodeWithOptions("HAModePhone", time.Minute, true, nowUnix)
	_, haSessPub, haJkt := newKeypair(t)
	_, haActPub, _ := newKeypair(t)
	haDev, _ := haStore.RedeemPairingCodeWithPolicy(haCode, "ios", "HAModePhone", haSessPub, haActPub, haJkt, "legacy", nowUnix)

	staleISO := now.Add(-10 * time.Minute).UTC().Format(time.RFC3339)
	haEng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: staleISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: staleISO},
		"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "off", LastUpdated: staleISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102}, LastUpdated: staleISO},
	})
	modHAStale := haEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	if _, err := haExec.Execute(context.Background(), haDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_mode", Params: map[string]any{"mode": "插枪立即充"},
		ExpectedControlRev: modHAStale.ControlRev, IdempotencyKey: "idem-ha-mode-stale",
	}); err == nil {
		t.Fatal("expected stale HA charger telemetry to fail closed on set_mode")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "upstream_stale" {
		t.Fatalf("expected 412 upstream_stale on stale HA set_mode, got %+v", ae)
	}
	if len(haUp.calls) != 0 {
		t.Fatalf("expected 0 HA calls when telemetry stale, got %v", haUp.calls)
	}

	haEng.OnEntitySnapshot(map[string]ha.EntityState{
		"binary_sensor.chg_plugged": {EntityID: "binary_sensor.chg_plugged", State: "on", LastUpdated: nowISO},
		"switch.chg_charging":       {EntityID: "switch.chg_charging", State: "off", LastUpdated: nowISO},
		"switch.chg_guest_allow":    {EntityID: "switch.chg_guest_allow", State: "off", LastUpdated: nowISO},
		"sensor.chg_status":         {EntityID: "sensor.chg_status", State: "待机", Attributes: map[string]any{"status_code": 102}, LastUpdated: nowISO},
	})
	modHAOK := haEng.Snapshot([]string{"charger.primary"}).Modules["charger.primary"]
	resHAOK, err := haExec.Execute(context.Background(), haDev, commands.ExecuteRequest{
		ResourceID: "charger.primary", ActionID: "set_mode", Params: map[string]any{"mode": "谷电定时(22:00)"},
		ExpectedControlRev: modHAOK.ControlRev, IdempotencyKey: "idem-ha-mode-ok",
	})
	if err != nil || resHAOK.Status != "confirmed" || len(haUp.calls) != 1 || !strings.HasPrefix(haUp.calls[0], "select.select_option:") {
		t.Fatalf("expected fresh HA set_mode to succeed, err=%v res=%+v calls=%v", err, resHAOK, haUp.calls)
	}
}

func TestDirectVehicleCommandRequiresAndForwardsProviderStateRev(t *testing.T) {
	cfg := config.Config{
		DirectVehicle: config.DirectVehicleConfig{Enabled: true},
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
	eng := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, eng, nil)
	vehCmd := &fakeDirectCmd{}
	exec.SetDirectProviders(vehCmd, nil)

	nowTS := time.Now().Unix()
	code, _, _ := st.CreatePairingCode("DirectStateRevPhone", time.Minute, nowTS)
	_, sessPub, jkt := newKeypair(t)
	_, actPub, _ := newKeypair(t)
	dev, _ := st.RedeemPairingCode(code, "ios", "DirectStateRevPhone", sessPub, actPub, jkt, nowTS)

	// Parked + fresh MeasuredAt WITHOUT stateRev must fail closed with 412 vehicle_state_rev_missing
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, Parked: boolPtr(true),
		MoveStatus: intPtr(0), MoveStatusKnown: true,
		SpeedKmh: floatPtr(0), SpeedKnown: true,
		MeasuredAt: &nowTS, ReceivedAt: nowTS,
	})
	revMissing := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	if _, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_off",
		ExpectedControlRev: revMissing, IdempotencyKey: "idem-vrev-missing",
	}); err == nil {
		t.Fatal("expected missing provider stateRev to fail closed")
	} else if ae := err.(*commands.ActionError); ae.HTTPStatus != http.StatusPreconditionFailed || ae.Code != "vehicle_state_rev_missing" {
		t.Fatalf("expected 412 vehicle_state_rev_missing, got %+v", ae)
	}
	if len(vehCmd.calls) != 0 {
		t.Fatalf("expected 0 direct vehicle calls when stateRev missing, got %v", vehCmd.calls)
	}

	// Populated stateRev succeeds and forwards _expectedStateRev to provider adapter
	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, Parked: boolPtr(true),
		MoveStatus: intPtr(0), MoveStatusKnown: true,
		SpeedKmh: floatPtr(0), SpeedKnown: true,
		StateRev:   "vrev-direct-42",
		MeasuredAt: &nowTS, ReceivedAt: nowTS,
	})
	revReady := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	res, err := exec.Execute(context.Background(), dev, commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_off",
		ExpectedControlRev: revReady, IdempotencyKey: "idem-vrev-ok",
	})
	if err != nil || res.Status != "confirmed" || len(vehCmd.calls) != 1 {
		t.Fatalf("expected direct vehicle call with stateRev to succeed, err=%v res=%+v calls=%v", err, res, vehCmd.calls)
	}
	if !strings.Contains(vehCmd.calls[0], `"_expectedStateRev":"vrev-direct-42"`) {
		t.Fatalf("expected forwarded _expectedStateRev vrev-direct-42, got %s", vehCmd.calls[0])
	}

	// Automation execution also forwards _expectedStateRev
	if _, err := exec.ExecuteAutomatedOwnedWithSession(context.Background(), "automation:rule_vrev", dev.ID, "", "vehicle.primary", "ac_off", nil, false); err != nil {
		t.Fatalf("expected automated direct vehicle execution to succeed, err=%v", err)
	}
	if len(vehCmd.calls) != 2 || !strings.Contains(vehCmd.calls[1], `"_expectedStateRev":"vrev-direct-42"`) {
		t.Fatalf("expected automated call to forward _expectedStateRev vrev-direct-42, got %v", vehCmd.calls)
	}
}

func TestDirectVehicleExecuteForwardsValidatedStateRevUnderConcurrentUpdates(t *testing.T) {
	cfg := config.Config{
		DirectVehicle: config.DirectVehicleConfig{Enabled: true},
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
	eng := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, eng, nil)
	vehCmd := &fakeDirectCmd{}
	exec.SetDirectProviders(vehCmd, nil)

	nowTS := time.Now().Unix()
	const attempts = 60
	devs := make([]store.Device, attempts+1)
	for i := range devs {
		code, _, _ := st.CreatePairingCode(fmt.Sprintf("RacePhone-%d", i), time.Minute, nowTS)
		_, sessPub, jkt := newKeypair(t)
		_, actPub, _ := newKeypair(t)
		devs[i], _ = st.RedeemPairingCode(code, "ios", fmt.Sprintf("RacePhone-%d", i), sessPub, actPub, jkt, nowTS)
	}

	eng.OnDirectVehicle(provider.VehicleSnapshot{
		Connected: true, Online: true, Parked: boolPtr(true), Moving: false,
		MoveStatus: intPtr(0), MoveStatusKnown: true,
		SpeedKmh: floatPtr(0), SpeedKnown: true,
		StateRev:   "vrev-parked-0",
		MeasuredAt: &nowTS, ReceivedAt: nowTS,
	})
	initRev := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"].ControlRev
	res, err := exec.Execute(context.Background(), devs[0], commands.ExecuteRequest{
		ResourceID: "vehicle.primary", ActionID: "ac_off",
		ExpectedControlRev: initRev, IdempotencyKey: "idem-race-init",
	})
	if err != nil || res.Status != "confirmed" || len(vehCmd.calls) != 1 || !strings.Contains(vehCmd.calls[0], `"_expectedStateRev":"vrev-parked-0"`) {
		t.Fatalf("expected initial parked call to succeed with vrev-parked-0, err=%v res=%+v calls=%v", err, res, vehCmd.calls)
	}

	stopCh := make(chan struct{})
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		for n := 1; ; n++ {
			select {
			case <-stopCh:
				return
			default:
			}
			ts := time.Now().Unix()
			if n%2 == 1 {
				eng.OnDirectVehicle(provider.VehicleSnapshot{
					Connected: true, Online: true, Parked: boolPtr(false), Moving: true,
					MoveStatus: intPtr(1), MoveStatusKnown: true,
					SpeedKmh: floatPtr(45), SpeedKnown: true,
					StateRev:   fmt.Sprintf("vrev-moving-%d", n),
					MeasuredAt: &ts, ReceivedAt: ts,
				})
			} else {
				eng.OnDirectVehicle(provider.VehicleSnapshot{
					Connected: true, Online: true, Parked: boolPtr(true), Moving: false,
					MoveStatus: intPtr(0), MoveStatusKnown: true,
					SpeedKmh: floatPtr(0), SpeedKnown: true,
					StateRev:   fmt.Sprintf("vrev-parked-%d", n),
					MeasuredAt: &ts, ReceivedAt: ts,
				})
			}
		}
	}()

	for i := 1; i <= attempts; i++ {
		m := eng.Snapshot([]string{"vehicle.primary"}).Modules["vehicle.primary"]
		_, _ = exec.Execute(context.Background(), devs[i], commands.ExecuteRequest{
			ResourceID: "vehicle.primary", ActionID: "ac_off",
			ExpectedControlRev: m.ControlRev, IdempotencyKey: fmt.Sprintf("idem-race-%d", i),
		})
	}
	close(stopCh)
	wg.Wait()

	if len(vehCmd.calls) < 1 {
		t.Fatalf("expected at least 1 executed vehicle call, got 0")
	}
	for idx, call := range vehCmd.calls {
		if strings.Contains(call, `"_expectedStateRev":"vrev-moving-`) {
			t.Fatalf("call %d forwarded moving stateRev after validation race: %s", idx, call)
		}
		if !strings.Contains(call, `"_expectedStateRev":"vrev-parked-`) {
			t.Fatalf("call %d missing validated parked stateRev: %s", idx, call)
		}
	}
}
