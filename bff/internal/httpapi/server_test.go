package httpapi_test

import (
	"archive/zip"
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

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
