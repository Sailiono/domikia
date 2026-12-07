package httpapi_test

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/Sailiono/domikia/bff/internal/auth"
	"github.com/Sailiono/domikia/bff/internal/commands"
	"github.com/Sailiono/domikia/bff/internal/config"
	"github.com/Sailiono/domikia/bff/internal/httpapi"
	"github.com/Sailiono/domikia/bff/internal/models"
	"github.com/Sailiono/domikia/bff/internal/projection"
	"github.com/Sailiono/domikia/bff/internal/store"
)

func signES256JWT(t *testing.T, priv *ecdsa.PrivateKey, header, claims map[string]any) string {
	t.Helper()
	hb, _ := json.Marshal(header)
	cb, _ := json.Marshal(claims)
	input := base64.RawURLEncoding.EncodeToString(hb) + "." + base64.RawURLEncoding.EncodeToString(cb)
	sum := sha256.Sum256([]byte(input))
	r, s, err := ecdsa.Sign(rand.Reader, priv, sum[:])
	if err != nil {
		t.Fatalf("sign jwt: %v", err)
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	return input + "." + base64.RawURLEncoding.EncodeToString(sig)
}

func makeP256KeyAndJWK(t *testing.T) (*ecdsa.PrivateKey, map[string]any, string) {
	t.Helper()
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatalf("generate key: %v", err)
	}
	x := make([]byte, 32)
	y := make([]byte, 32)
	priv.X.FillBytes(x)
	priv.Y.FillBytes(y)
	pubUncompressed := make([]byte, 65)
	pubUncompressed[0] = 0x04
	copy(pubUncompressed[1:33], x)
	copy(pubUncompressed[33:65], y)
	jwk := map[string]any{
		"kty": "EC",
		"crv": "P-256",
		"x":   base64.RawURLEncoding.EncodeToString(x),
		"y":   base64.RawURLEncoding.EncodeToString(y),
	}
	return priv, jwk, base64.StdEncoding.EncodeToString(pubUncompressed)
}

func makeDPoPProof(t *testing.T, priv *ecdsa.PrivateKey, jwk map[string]any, method, rawURL, athToken string) string {
	t.Helper()
	claims := map[string]any{
		"jti": newRandHex(t),
		"htm": method,
		"htu": rawURL,
		"iat": time.Now().Unix(),
	}
	if athToken != "" {
		sum := sha256.Sum256([]byte(athToken))
		claims["ath"] = base64.RawURLEncoding.EncodeToString(sum[:])
	}
	return signES256JWT(t, priv, map[string]any{
		"typ": "dpop+jwt",
		"alg": "ES256",
		"jwk": jwk,
	}, claims)
}

func newRandHex(t *testing.T) string {
	t.Helper()
	var b [12]byte
	if _, err := rand.Read(b[:]); err != nil {
		t.Fatal(err)
	}
	return new(big.Int).SetBytes(b[:]).Text(16)
}

func TestAdminImportAndAppResolveModelPack(t *testing.T) {
	t.Setenv("DOMIKIA_ADMIN_TOKEN", "test-admin-secret-token-0123456789")
	cfg := config.Config{
		Server: config.ServerConfig{
			AppListen:      "127.0.0.1:8090",
			AdminListen:    "127.0.0.1:8091",
			PublicBaseURLs: []string{"https://domikia.example.com"},
			SQLitePath:     ":memory:",
			ModelsDir:      t.TempDir(),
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
	exec := commands.NewExecutor(cfg, st, eng, nil)
	secret := []byte("0123456789abcdef0123456789abcdef")
	srv := httpapi.NewServer(cfg, st, eng, exec, secret)
	reg, err := models.NewRegistry(cfg.Server.ModelsDir)
	if err != nil {
		t.Fatal(err)
	}
	srv.SetModelRegistry(reg)

	// 1. Import model pack via AdminHandler
	var zipBuf bytes.Buffer
	zw := zip.NewWriter(&zipBuf)
	for name, body := range map[string]string{
		"model.json": `{"schemaVersion":1,"id":"sedan-demo","name":"Sedan","version":"1.0.0","formats":{"glb":"car.glb","usdz":"car.usdz"}}`,
		"car.glb":    "GLB_DATA",
		"car.usdz":   "USDZ_DATA",
	} {
		w, _ := zw.Create(name)
		_, _ = w.Write([]byte(body))
	}
	_ = zw.Close()

	// Unauthenticated Admin requests must fail closed with 401
	unauthImport := httptest.NewRequest(http.MethodPost, "http://127.0.0.1:8091/admin/v1/models", bytes.NewReader(zipBuf.Bytes()))
	unauthImportRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(unauthImportRec, unauthImport)
	if unauthImportRec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on unauthenticated admin import, got %d", unauthImportRec.Code)
	}

	importReq := httptest.NewRequest(http.MethodPost, "http://127.0.0.1:8091/admin/v1/models", &zipBuf)
	importReq.Header.Set("Authorization", "Bearer test-admin-secret-token-0123456789")
	importRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(importRec, importReq)
	if importRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on admin import, got %d: %s", importRec.Code, importRec.Body.String())
	}

	// 2. Mint pairing code and pair device through real HTTP handlers
	codeReq := httptest.NewRequest(http.MethodPost, "http://127.0.0.1:8091/admin/v1/pairing-codes", strings.NewReader(`{"deviceName":"TestPhone"}`))
	codeReq.Header.Set("Authorization", "Bearer test-admin-secret-token-0123456789")
	codeRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(codeRec, codeReq)
	if codeRec.Code != http.StatusOK {
		t.Fatalf("pairing code failed: %d %s", codeRec.Code, codeRec.Body.String())
	}
	var codeOut struct {
		Code string `json:"code"`
	}
	_ = json.Unmarshal(codeRec.Body.Bytes(), &codeOut)

	priv, jwk, pubB64 := makeP256KeyAndJWK(t)
	_, _, actPub := makeP256KeyAndJWK(t)
	pairBody, _ := json.Marshal(map[string]string{
		"code":            codeOut.Code,
		"name":            "TestPhone",
		"platform":        "ios",
		"sessionPub":      pubB64,
		"actionPub":       actPub,
		"actionKeyPolicy": "biometric_v2",
	})
	pairReq := httptest.NewRequest(http.MethodPost, "https://domikia.example.com/v1/pair", bytes.NewReader(pairBody))
	pairReq.Header.Set("DPoP", makeDPoPProof(t, priv, jwk, http.MethodPost, "https://domikia.example.com/v1/pair", ""))
	pairRec := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(pairRec, pairReq)
	if pairRec.Code != http.StatusOK {
		t.Fatalf("pair failed: %d %s", pairRec.Code, pairRec.Body.String())
	}
	var pairOut struct {
		AccessToken string `json:"accessToken"`
	}
	_ = json.Unmarshal(pairRec.Body.Bytes(), &pairOut)

	// 3. Fetch iOS vs Harmony assets from the unified URL
	for _, tc := range []struct {
		platform string
		wantBody string
		wantMime string
	}{
		{platform: "ios", wantBody: "USDZ_DATA", wantMime: "model/vnd.usdz+zip"},
		{platform: "harmony", wantBody: "GLB_DATA", wantMime: "model/gltf-binary"},
	} {
		targetURL := "https://domikia.example.com/v1/models/sedan-demo/asset?platform=" + tc.platform
		req := httptest.NewRequest(http.MethodGet, targetURL, nil)
		req.Header.Set("Authorization", "DPoP "+pairOut.AccessToken)
		req.Header.Set("DPoP", makeDPoPProof(t, priv, jwk, http.MethodGet, "https://domikia.example.com/v1/models/sedan-demo/asset", pairOut.AccessToken))
		rec := httptest.NewRecorder()
		srv.AppHandler().ServeHTTP(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("platform %s expected 200, got %d: %s", tc.platform, rec.Code, rec.Body.String())
		}
		if rec.Body.String() != tc.wantBody {
			t.Fatalf("platform %s expected %q, got %q", tc.platform, tc.wantBody, rec.Body.String())
		}
		if gotMime := rec.Header().Get("Content-Type"); gotMime != tc.wantMime {
			t.Fatalf("platform %s expected mime %q, got %q", tc.platform, tc.wantMime, gotMime)
		}
	}
}

func TestAdminUIAndCSRFProtection(t *testing.T) {
	t.Setenv("DOMIKIA_ADMIN_TOKEN", "csrf-test-admin-secret-0123456789")
	cfg := config.Config{
		Server: config.ServerConfig{
			AppListen:      "127.0.0.1:8090",
			AdminListen:    "127.0.0.1:8091",
			PublicBaseURLs: []string{"https://domikia.example.com"},
			SQLitePath:     ":memory:",
			ModelsDir:      t.TempDir(),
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
	exec := commands.NewExecutor(cfg, st, eng, nil)
	srv := httpapi.NewServer(cfg, st, eng, exec, []byte("0123456789abcdef0123456789abcdef"))
	reg, err := models.NewRegistry(cfg.Server.ModelsDir)
	if err != nil {
		t.Fatal(err)
	}
	srv.SetModelRegistry(reg)
	srv.SetRuntimeStatus(true, nil, nil)

	uiReq := httptest.NewRequest(http.MethodGet, "http://127.0.0.1:8091/", nil)
	uiRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(uiRec, uiReq)
	if uiRec.Code != http.StatusOK || !strings.Contains(uiRec.Body.String(), "Domikia Admin Console") {
		t.Fatalf("expected embedded admin UI HTML, got %d", uiRec.Code)
	}
	if csp := uiRec.Header().Get("Content-Security-Policy"); !strings.Contains(csp, "frame-ancestors 'none'") {
		t.Fatalf("expected strict CSP header, got %q", csp)
	}

	// Unauthenticated admin API call must fail closed (401) even when no env/file set if omitted, and when wrong token
	unauthStReq := httptest.NewRequest(http.MethodGet, "http://127.0.0.1:8091/admin/v1/status", nil)
	unauthStRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(unauthStRec, unauthStReq)
	if unauthStRec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 for unauthenticated admin status, got %d", unauthStRec.Code)
	}

	stReq := httptest.NewRequest(http.MethodGet, "http://127.0.0.1:8091/admin/v1/status", nil)
	stReq.Header.Set("Authorization", "Bearer csrf-test-admin-secret-0123456789")
	stRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(stRec, stReq)
	if stRec.Code != http.StatusOK || !strings.Contains(stRec.Body.String(), `"demoMode":true`) {
		t.Fatalf("unexpected admin status: %d %s", stRec.Code, stRec.Body.String())
	}

	modReq := httptest.NewRequest(http.MethodGet, "http://127.0.0.1:8091/admin/v1/models", nil)
	modReq.Header.Set("Authorization", "Bearer csrf-test-admin-secret-0123456789")
	modRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(modRec, modReq)
	if modRec.Code != http.StatusOK {
		t.Fatalf("expected 200 on admin models list, got %d", modRec.Code)
	}

	// Cross-site Origin rejected
	evilOrigin := httptest.NewRequest(http.MethodPost, "http://127.0.0.1:8091/admin/v1/pairing-codes", strings.NewReader(`{"deviceName":"Evil"}`))
	evilOrigin.Header.Set("Origin", "https://evil.example")
	evilOrigin.Header.Set("Authorization", "Bearer csrf-test-admin-secret-0123456789")
	evilOriginRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(evilOriginRec, evilOrigin)
	if evilOriginRec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for cross-site Origin, got %d", evilOriginRec.Code)
	}

	// Cross-site Sec-Fetch-Site rejected
	evilFetch := httptest.NewRequest(http.MethodPost, "http://127.0.0.1:8091/admin/v1/pairing-codes", strings.NewReader(`{"deviceName":"Evil"}`))
	evilFetch.Header.Set("Sec-Fetch-Site", "cross-site")
	evilFetch.Header.Set("Authorization", "Bearer csrf-test-admin-secret-0123456789")
	evilFetchRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(evilFetchRec, evilFetch)
	if evilFetchRec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for Sec-Fetch-Site: cross-site, got %d", evilFetchRec.Code)
	}

	// Same-origin browser request allowed with valid bearer token
	sameReq := httptest.NewRequest(http.MethodPost, "http://127.0.0.1:8091/admin/v1/pairing-codes", strings.NewReader(`{"deviceName":"AdminBrowser"}`))
	sameReq.Header.Set("Origin", "http://127.0.0.1:8091")
	sameReq.Header.Set("Sec-Fetch-Site", "same-origin")
	sameReq.Header.Set("Authorization", "Bearer csrf-test-admin-secret-0123456789")
	sameRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(sameRec, sameReq)
	if sameRec.Code != http.StatusOK {
		t.Fatalf("expected 200 for same-origin browser request, got %d %s", sameRec.Code, sameRec.Body.String())
	}

	// DNS-rebinding non-loopback Host rejected on loopback-only Admin listener
	rebindReq := httptest.NewRequest(http.MethodPost, "http://evil.example:8091/admin/v1/pairing-codes", strings.NewReader(`{"deviceName":"Evil"}`))
	rebindReq.Header.Set("Origin", "http://evil.example:8091")
	rebindRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(rebindRec, rebindReq)
	if rebindRec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for non-loopback admin Host (DNS rebind protection), got %d", rebindRec.Code)
	}
}

func TestSecurityPoliciesKeySeparationCIDRProxyAndAdminToken(t *testing.T) {
	t.Setenv("DOMIKIA_ADMIN_TOKEN", "short-tok")
	cfg := config.Config{
		Server: config.ServerConfig{
			AppListen:       "127.0.0.1:8090",
			AdminListen:     "127.0.0.1:8091",
			PublicBaseURLs:  []string{"https://domikia.example.com"},
			TrustedProxyIPs: []string{"10.20.0.0/16"},
			SQLitePath:      ":memory:",
			ModelsDir:       t.TempDir(),
		},
	}
	if err := cfg.NormalizeAndValidate(); err != nil {
		t.Fatal(err)
	}
	if cfg.ResolveAdminToken() != "" {
		t.Fatalf("expected env admin token shorter than 32 chars to fail closed")
	}
	t.Setenv("DOMIKIA_ADMIN_TOKEN", "top-secret-admin-token-0123456789")
	st, err := store.Open(":memory:")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	eng := projection.NewEngine(cfg, st)
	exec := commands.NewExecutor(cfg, st, eng, nil)
	srv := httpapi.NewServer(cfg, st, eng, exec, []byte("0123456789abcdef0123456789abcdef"))

	// Admin bearer token enforced when configured
	unauthAdmin := httptest.NewRequest(http.MethodGet, "http://127.0.0.1:8091/admin/v1/status", nil)
	unauthRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(unauthRec, unauthAdmin)
	if unauthRec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 when admin token configured and omitted, got %d", unauthRec.Code)
	}

	codeReq := httptest.NewRequest(http.MethodPost, "http://127.0.0.1:8091/admin/v1/pairing-codes", strings.NewReader(`{"deviceName":"Phone"}`))
	codeReq.Header.Set("Authorization", "Bearer top-secret-admin-token-0123456789")
	codeRec := httptest.NewRecorder()
	srv.AdminHandler().ServeHTTP(codeRec, codeReq)
	if codeRec.Code != http.StatusOK {
		t.Fatalf("expected 200 with valid admin bearer token, got %d", codeRec.Code)
	}
	var codeOut struct {
		Code string `json:"code"`
	}
	_ = json.Unmarshal(codeRec.Body.Bytes(), &codeOut)

	// Pairing with actionPub == sessionPub must be rejected
	priv, jwk, pubB64 := makeP256KeyAndJWK(t)
	sameKeyBody, _ := json.Marshal(map[string]string{
		"code":            codeOut.Code,
		"name":            "Phone",
		"platform":        "ios",
		"sessionPub":      pubB64,
		"actionPub":       pubB64,
		"actionKeyPolicy": "biometric_v2",
	})
	sameReq := httptest.NewRequest(http.MethodPost, "https://domikia.example.com/v1/pair", bytes.NewReader(sameKeyBody))
	sameReq.RemoteAddr = "198.51.100.42:12345"
	sameReq.Header.Set("DPoP", makeDPoPProof(t, priv, jwk, http.MethodPost, "https://domikia.example.com/v1/pair", ""))
	sameRec := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(sameRec, sameReq)
	if sameRec.Code != http.StatusBadRequest || !strings.Contains(sameRec.Body.String(), "action_key_must_differ") {
		t.Fatalf("expected 400 action_key_must_differ when actionPub==sessionPub, got %d: %s", sameRec.Code, sameRec.Body.String())
	}

	// Non-loopback remote Host fallback must NOT satisfy DPoP htu when PublicBaseURLs is configured
	_, _, actPub := makeP256KeyAndJWK(t)
	spoofBody, _ := json.Marshal(map[string]string{
		"code":       codeOut.Code,
		"name":       "Phone",
		"platform":   "ios",
		"sessionPub": pubB64,
		"actionPub":  actPub,
	})
	spoofReq := httptest.NewRequest(http.MethodPost, "http://evil.host.local/v1/pair", bytes.NewReader(spoofBody))
	spoofReq.RemoteAddr = "198.51.100.42:12345"
	spoofReq.Header.Set("DPoP", makeDPoPProof(t, priv, jwk, http.MethodPost, "http://evil.host.local/v1/pair", ""))
	spoofRec := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(spoofRec, spoofReq)
	if spoofRec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 when non-loopback request uses spoofed Host DPoP htu, got %d", spoofRec.Code)
	}
}

func TestRevokedRefreshFamilyBlocksReconnectAndStreamExpiresOnJWTExp(t *testing.T) {
	t.Setenv("DOMIKIA_ADMIN_TOKEN", "stream-family-test-admin-secret-0123")
	secret := []byte("0123456789abcdef0123456789abcdef")
	ts := httptest.NewServer(http.NotFoundHandler())
	defer ts.Close()

	cfg := config.Config{
		Server: config.ServerConfig{
			AppListen:      "127.0.0.1:8090",
			AdminListen:    "127.0.0.1:8091",
			PublicBaseURLs: []string{ts.URL},
			SQLitePath:     ":memory:",
			ModelsDir:      t.TempDir(),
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
	exec := commands.NewExecutor(cfg, st, eng, nil)
	srv := httpapi.NewServer(cfg, st, eng, exec, secret)
	ts.Config.Handler = srv.AppHandler()

	// 1. Pair device 1
	code1, _, err := st.CreatePairingCodeWithOptions("Phone1", time.Minute, false, time.Now().Unix())
	if err != nil {
		t.Fatal(err)
	}
	priv1, jwk1, sessPub1 := makeP256KeyAndJWK(t)
	_, _, actPub1 := makeP256KeyAndJWK(t)
	pairBody1, _ := json.Marshal(map[string]string{
		"code": code1, "name": "Phone1", "platform": "ios", "sessionPub": sessPub1, "actionPub": actPub1,
	})
	pairReq1 := httptest.NewRequest(http.MethodPost, ts.URL+"/v1/pair", bytes.NewReader(pairBody1))
	pairReq1.Header.Set("DPoP", makeDPoPProof(t, priv1, jwk1, http.MethodPost, ts.URL+"/v1/pair", ""))
	pairRec1 := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(pairRec1, pairReq1)
	if pairRec1.Code != http.StatusOK {
		t.Fatalf("pair1 failed: %d %s", pairRec1.Code, pairRec1.Body.String())
	}
	var pair1 struct {
		AccessToken  string `json:"accessToken"`
		RefreshToken string `json:"refreshToken"`
	}
	_ = json.Unmarshal(pairRec1.Body.Bytes(), &pair1)

	// 2. Rotate rt1 -> rt2 / accessTok2
	refBody1, _ := json.Marshal(map[string]string{"refreshToken": pair1.RefreshToken})
	refReq1 := httptest.NewRequest(http.MethodPost, ts.URL+"/v1/session/refresh", bytes.NewReader(refBody1))
	refReq1.Header.Set("DPoP", makeDPoPProof(t, priv1, jwk1, http.MethodPost, ts.URL+"/v1/session/refresh", ""))
	refRec1 := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(refRec1, refReq1)
	if refRec1.Code != http.StatusOK {
		t.Fatalf("refresh1 failed: %d %s", refRec1.Code, refRec1.Body.String())
	}
	var ref1 struct {
		AccessToken  string `json:"accessToken"`
		RefreshToken string `json:"refreshToken"`
	}
	_ = json.Unmarshal(refRec1.Body.Bytes(), &ref1)

	// 3. Replay stale rt1 -> family revoked (401 token_reuse_revoked)
	replayReq := httptest.NewRequest(http.MethodPost, ts.URL+"/v1/session/refresh", bytes.NewReader(refBody1))
	replayReq.Header.Set("DPoP", makeDPoPProof(t, priv1, jwk1, http.MethodPost, ts.URL+"/v1/session/refresh", ""))
	replayRec := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(replayRec, replayReq)
	if replayRec.Code != http.StatusUnauthorized || !strings.Contains(replayRec.Body.String(), "token_reuse_revoked") {
		t.Fatalf("expected 401 token_reuse_revoked, got %d %s", replayRec.Code, replayRec.Body.String())
	}

	// 4. Unexpired accessTok2 from revoked family must be rejected on REST and WS reconnect
	snapReq := httptest.NewRequest(http.MethodGet, ts.URL+"/v1/snapshot", nil)
	snapReq.Header.Set("Authorization", "DPoP "+ref1.AccessToken)
	snapReq.Header.Set("DPoP", makeDPoPProof(t, priv1, jwk1, http.MethodGet, ts.URL+"/v1/snapshot", ref1.AccessToken))
	snapRec := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(snapRec, snapReq)
	if snapRec.Code != http.StatusUnauthorized || !strings.Contains(snapRec.Body.String(), "session_revoked") {
		t.Fatalf("expected 401 session_revoked for revoked family access token, got %d %s", snapRec.Code, snapRec.Body.String())
	}

	wsURL := "ws" + strings.TrimPrefix(ts.URL, "http") + "/v1/stream"
	hdr := http.Header{}
	hdr.Set("Authorization", "DPoP "+ref1.AccessToken)
	hdr.Set("DPoP", makeDPoPProof(t, priv1, jwk1, http.MethodGet, ts.URL+"/v1/stream", ref1.AccessToken))
	_, wsResp, wsErr := websocket.Dial(context.Background(), wsURL, &websocket.DialOptions{HTTPHeader: hdr})
	if wsErr == nil || wsResp == nil || wsResp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected WS reconnect rejection with 401 for revoked family, err=%v resp=%v", wsErr, wsResp)
	}

	// 5. Pair device 2 cleanly and verify an active WS stream closes when its JWT expires
	code2, _, err := st.CreatePairingCodeWithOptions("Phone2", time.Minute, false, time.Now().Unix())
	if err != nil {
		t.Fatal(err)
	}
	priv2, jwk2, sessPub2 := makeP256KeyAndJWK(t)
	_, _, actPub2 := makeP256KeyAndJWK(t)
	pairBody2, _ := json.Marshal(map[string]string{
		"code": code2, "name": "Phone2", "platform": "ios", "sessionPub": sessPub2, "actionPub": actPub2,
	})
	pairReq2 := httptest.NewRequest(http.MethodPost, ts.URL+"/v1/pair", bytes.NewReader(pairBody2))
	pairReq2.Header.Set("DPoP", makeDPoPProof(t, priv2, jwk2, http.MethodPost, ts.URL+"/v1/pair", ""))
	pairRec2 := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(pairRec2, pairReq2)
	if pairRec2.Code != http.StatusOK {
		t.Fatalf("pair2 failed: %d %s", pairRec2.Code, pairRec2.Body.String())
	}
	var pair2 struct {
		Device      store.Device `json:"device"`
		AccessToken string       `json:"accessToken"`
	}
	_ = json.Unmarshal(pairRec2.Body.Bytes(), &pair2)

	jwtParts := strings.Split(pair2.AccessToken, ".")
	if len(jwtParts) != 3 {
		t.Fatalf("malformed access token")
	}
	pldBytes, err := base64.RawURLEncoding.DecodeString(jwtParts[1])
	if err != nil {
		t.Fatal(err)
	}
	var claims auth.AccessClaims
	if err := json.Unmarshal(pldBytes, &claims); err != nil {
		t.Fatal(err)
	}
	shortJWT, _, err := auth.IssueJWT(secret, pair2.Device.ID, pair2.Device.SessionJKT, claims.Sid, time.Now().Unix()-auth.AccessTokenTTLSeconds+1)
	if err != nil {
		t.Fatal(err)
	}

	hdr2 := http.Header{}
	hdr2.Set("Authorization", "DPoP "+shortJWT)
	hdr2.Set("DPoP", makeDPoPProof(t, priv2, jwk2, http.MethodGet, ts.URL+"/v1/stream", shortJWT))
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	conn, _, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPHeader: hdr2})
	if err != nil {
		t.Fatalf("short-lived WS dial failed: %v", err)
	}
	defer conn.CloseNow()
	if _, _, err := conn.Read(ctx); err != nil {
		t.Fatalf("expected initial hello frame, got %v", err)
	}
	_, _, err = conn.Read(ctx)
	if status := websocket.CloseStatus(err); status != websocket.StatusPolicyViolation {
		t.Fatalf("expected WS server close with StatusPolicyViolation on JWT expiry, got status=%v err=%v", status, err)
	}
}

func TestRefreshRateLimitResistsSharedProxyFloodAndTrustsDockerBridge(t *testing.T) {
	cfg := config.Config{
		Server: config.ServerConfig{
			AppListen:       "127.0.0.1:8090",
			AdminListen:     "127.0.0.1:8091",
			PublicBaseURLs:  []string{"https://domikia.example.com"},
			TrustedProxyIPs: []string{"127.0.0.1", "172.16.0.0/12"},
			SQLitePath:      ":memory:",
			ModelsDir:       t.TempDir(),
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
	exec := commands.NewExecutor(cfg, st, eng, nil)
	srv := httpapi.NewServer(cfg, st, eng, exec, []byte("0123456789abcdef0123456789abcdef"))

	// 1. Traffic from Docker bridge gateway 172.18.0.1 is trusted, so XFF isolates buckets per real client IP
	for i := 0; i < 10; i++ {
		req := httptest.NewRequest(http.MethodPost, "https://domikia.example.com/v1/pair", strings.NewReader(`{"code":"bad"}`))
		req.RemoteAddr = "172.18.0.1:44321"
		req.Header.Set("X-Forwarded-For", "198.51.100.9")
		rec := httptest.NewRecorder()
		srv.AppHandler().ServeHTTP(rec, req)
		if rec.Code == http.StatusTooManyRequests {
			t.Fatalf("unexpected 429 on pair attempt %d before limit", i)
		}
	}
	reqBlocked := httptest.NewRequest(http.MethodPost, "https://domikia.example.com/v1/pair", strings.NewReader(`{"code":"bad"}`))
	reqBlocked.RemoteAddr = "172.18.0.1:44321"
	reqBlocked.Header.Set("X-Forwarded-For", "198.51.100.9")
	recBlocked := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(recBlocked, reqBlocked)
	if recBlocked.Code != http.StatusTooManyRequests {
		t.Fatalf("expected 429 on 11th /v1/pair from 198.51.100.9, got %d", recBlocked.Code)
	}

	reqOtherClient := httptest.NewRequest(http.MethodPost, "https://domikia.example.com/v1/pair", strings.NewReader(`{"code":"bad"}`))
	reqOtherClient.RemoteAddr = "172.18.0.1:44321"
	reqOtherClient.Header.Set("X-Forwarded-For", "198.51.100.10")
	recOther := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(recOther, reqOtherClient)
	if recOther.Code == http.StatusTooManyRequests {
		t.Fatalf("expected isolated bucket for 198.51.100.10 behind Docker bridge proxy, got 429")
	}

	// 2. Pair a real device and verify junk refresh flood from same untrusted IP cannot lock out valid token refresh
	code, _, err := st.CreatePairingCodeWithOptions("Phone", time.Minute, false, time.Now().Unix())
	if err != nil {
		t.Fatal(err)
	}
	priv, jwk, sessPub := makeP256KeyAndJWK(t)
	_, _, actPub := makeP256KeyAndJWK(t)
	pairBody, _ := json.Marshal(map[string]string{
		"code": code, "name": "Phone", "platform": "ios", "sessionPub": sessPub, "actionPub": actPub,
	})
	pairReq := httptest.NewRequest(http.MethodPost, "https://domikia.example.com/v1/pair", bytes.NewReader(pairBody))
	pairReq.RemoteAddr = "172.18.0.1:44321"
	pairReq.Header.Set("X-Forwarded-For", "198.51.100.11")
	pairReq.Header.Set("DPoP", makeDPoPProof(t, priv, jwk, http.MethodPost, "https://domikia.example.com/v1/pair", ""))
	pairRec := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(pairRec, pairReq)
	if pairRec.Code != http.StatusOK {
		t.Fatalf("pair failed: %d %s", pairRec.Code, pairRec.Body.String())
	}
	var pairOut struct {
		RefreshToken string `json:"refreshToken"`
	}
	_ = json.Unmarshal(pairRec.Body.Bytes(), &pairOut)

	sharedAttackerIP := "203.0.113.55:12345"
	for i := 0; i < 25; i++ {
		badBody := `{"refreshToken":"rt_bogus_flood_` + strconv.Itoa(i) + `"}`
		badReq := httptest.NewRequest(http.MethodPost, "https://domikia.example.com/v1/session/refresh", strings.NewReader(badBody))
		badReq.RemoteAddr = sharedAttackerIP
		badReq.Header.Set("DPoP", "invalid-proof")
		badRec := httptest.NewRecorder()
		srv.AppHandler().ServeHTTP(badRec, badReq)
		if i >= 20 && badRec.Code != http.StatusTooManyRequests {
			t.Fatalf("expected junk refresh flood attempt %d to return 429, got %d", i, badRec.Code)
		}
	}
	for i := 0; i < 150; i++ {
		noDPoPReq := httptest.NewRequest(http.MethodPost, "https://domikia.example.com/v1/session/refresh", strings.NewReader(`{"refreshToken":"rt_missing_dpop"}`))
		noDPoPReq.RemoteAddr = sharedAttackerIP
		noDPoPRec := httptest.NewRecorder()
		srv.AppHandler().ServeHTTP(noDPoPRec, noDPoPReq)
		if noDPoPRec.Code != http.StatusTooManyRequests {
			t.Fatalf("expected post-limit missing-DPoP burst[%d] to return 429, got %d", i, noDPoPRec.Code)
		}

		bogusReq := httptest.NewRequest(http.MethodPost, "https://domikia.example.com/v1/session/refresh", strings.NewReader(`{"refreshToken":"rt_bogus_burst"}`))
		bogusReq.RemoteAddr = sharedAttackerIP
		bogusReq.Header.Set("DPoP", "invalid-proof")
		bogusRec := httptest.NewRecorder()
		srv.AppHandler().ServeHTTP(bogusRec, bogusReq)
		if bogusRec.Code != http.StatusTooManyRequests {
			t.Fatalf("expected post-limit bogus-token burst[%d] to return 429, got %d", i, bogusRec.Code)
		}
	}

	validBody, _ := json.Marshal(map[string]string{"refreshToken": pairOut.RefreshToken})
	validReq := httptest.NewRequest(http.MethodPost, "https://domikia.example.com/v1/session/refresh", bytes.NewReader(validBody))
	validReq.RemoteAddr = sharedAttackerIP
	validReq.Header.Set("DPoP", makeDPoPProof(t, priv, jwk, http.MethodPost, "https://domikia.example.com/v1/session/refresh", ""))
	validRec := httptest.NewRecorder()
	srv.AppHandler().ServeHTTP(validRec, validReq)
	if validRec.Code != http.StatusOK {
		t.Fatalf("valid paired token refresh behind flooded IP must still succeed, got %d: %s", validRec.Code, validRec.Body.String())
	}
}
