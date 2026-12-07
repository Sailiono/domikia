package httpapi

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	_ "embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/Sailiono/domikia/bff/internal/auth"
	"github.com/Sailiono/domikia/bff/internal/automation"
	"github.com/Sailiono/domikia/bff/internal/commands"
	"github.com/Sailiono/domikia/bff/internal/config"
	"github.com/Sailiono/domikia/bff/internal/models"
	"github.com/Sailiono/domikia/bff/internal/projection"
	"github.com/Sailiono/domikia/bff/internal/provider"
	"github.com/Sailiono/domikia/bff/internal/store"
)

//go:embed admin_ui.html
var adminUIHTML []byte

const (
	maxBodyBytes     = 32 * 1024
	refreshFailLimit = 20
	refreshWindowSec = 60
)

// Server hosts separate App & Admin HTTP routers over the shared Domikia core.
type Server struct {
	cfg               config.Config
	store             *store.Store
	engine            *projection.Engine
	executor          *commands.Executor
	auto              *automation.Engine
	models            *models.Registry
	demoMode          bool
	providerStatusFn  func() []provider.ProviderStatus
	vehicleManifestFn func() *provider.Manifest
	jwtSecret         []byte
	jtiGuard          *auth.JTIReplayGuard
	pairJTIGuard      *auth.JTIReplayGuard
	nowFn             func() int64

	ipRateMu               sync.Mutex
	ipRates                map[string][]int64
	warnUntrustedProxyOnce sync.Once
}

func NewServer(cfg config.Config, st *store.Store, eng *projection.Engine, exec *commands.Executor, jwtSecret []byte) *Server {
	return &Server{
		cfg:          cfg,
		store:        st,
		engine:       eng,
		executor:     exec,
		jwtSecret:    jwtSecret,
		jtiGuard:     auth.NewJTIReplayGuard(),
		pairJTIGuard: auth.NewJTIReplayGuard(),
		nowFn:        func() int64 { return time.Now().Unix() },
		ipRates:      make(map[string][]int64),
	}
}

func (s *Server) SetAutomationEngine(auto *automation.Engine) {
	s.auto = auto
}

func (s *Server) SetModelRegistry(reg *models.Registry) {
	s.models = reg
}

func (s *Server) SetRuntimeStatus(demoMode bool, statusFn func() []provider.ProviderStatus, manifestFn func() *provider.Manifest) {
	s.demoMode = demoMode
	s.providerStatusFn = statusFn
	s.vehicleManifestFn = manifestFn
}

func (s *Server) AppHandler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/healthz", s.handleHealthz)
	mux.HandleFunc("POST /v1/pair", s.handlePair)
	mux.HandleFunc("POST /v1/session/refresh", s.handleRefresh)
	mux.HandleFunc("GET /v1/catalog", s.withAuth(s.handleCatalog))
	mux.HandleFunc("GET /v1/snapshot", s.withAuth(s.handleSnapshot))
	mux.HandleFunc("GET /v1/meters/{alias}/series", s.withAuth(s.handleMeterSeries))
	mux.HandleFunc("GET /v1/stream", s.withAuth(s.handleStream))
	mux.HandleFunc("GET /v1/device/action-key", s.withAuth(s.handleGetActionKey))
	mux.HandleFunc("POST /v1/device/action-key/challenge", s.withAuth(s.handleActionKeyChallenge))
	mux.HandleFunc("POST /v1/device/action-key", s.withAuth(s.handleRotateActionKey))
	mux.HandleFunc("POST /v1/commands/challenge", s.withAuth(s.handleChallenge))
	mux.HandleFunc("POST /v1/commands", s.withAuth(s.handleCommand))
	mux.HandleFunc("GET /v1/commands/{id}", s.withAuth(s.handleGetCommand))
	mux.HandleFunc("GET /v1/automations", s.withAuth(s.handleListAutomations))
	mux.HandleFunc("POST /v1/automations", s.withAuth(s.handleCreateAutomation))
	mux.HandleFunc("PUT /v1/automations/{id}", s.withAuth(s.handleUpdateAutomation))
	mux.HandleFunc("DELETE /v1/automations/{id}", s.withAuth(s.handleDeleteAutomation))
	mux.HandleFunc("POST /v1/automations/{id}/toggle", s.withAuth(s.handleToggleAutomation))
	mux.HandleFunc("POST /v1/automations/{id}/run", s.withAuth(s.handleRunAutomation))
	mux.HandleFunc("GET /v1/models", s.withAuth(s.handleListModels))
	mux.HandleFunc("GET /v1/models/{id}", s.withAuth(s.handleGetModel))
	mux.HandleFunc("GET /v1/models/{id}/asset", s.withAuth(s.handleGetModelAsset))
	return s.securityMiddleware(mux)
}

func (s *Server) AdminHandler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /", s.handleAdminUI)
	mux.HandleFunc("GET /admin/v1/status", s.handleAdminStatus)
	mux.HandleFunc("POST /admin/v1/pairing-codes", s.handleAdminCreatePairing)
	mux.HandleFunc("GET /admin/v1/devices", s.handleAdminListDevices)
	mux.HandleFunc("POST /admin/v1/devices/{id}/approve-biometric", s.handleAdminApproveBiometric)
	mux.HandleFunc("POST /admin/v1/devices/{id}/revoke", s.handleAdminRevokeDevice)
	mux.HandleFunc("GET /admin/v1/models", s.handleAdminListModels)
	mux.HandleFunc("POST /admin/v1/models", s.handleAdminImportModel)
	mux.HandleFunc("DELETE /admin/v1/models/{id}", s.handleAdminDeleteModel)
	mux.HandleFunc("GET /internal/v1/vehicle", s.handleInternalVehicle)
	return s.securityMiddleware(s.adminCSRFMiddleware(mux))
}

func isLoopbackHostHeader(hostHdr string) bool {
	if hostHdr == "" {
		return true
	}
	host := hostHdr
	if h, _, err := net.SplitHostPort(hostHdr); err == nil {
		host = h
	} else if strings.HasPrefix(hostHdr, "[") && strings.HasSuffix(hostHdr, "]") {
		host = hostHdr[1 : len(hostHdr)-1]
	}
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

func (s *Server) adminCSRFMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !isLoopbackHostHeader(r.Host) {
			writeErr(w, http.StatusForbidden, "host_forbidden", "non-loopback admin host rejected")
			return
		}
		if r.Method != http.MethodGet && r.Method != http.MethodHead && r.Method != http.MethodOptions {
			sfs := strings.TrimSpace(r.Header.Get("Sec-Fetch-Site"))
			if sfs != "" && sfs != "same-origin" && sfs != "none" {
				writeErr(w, http.StatusForbidden, "csrf_forbidden", "cross-site admin request rejected")
				return
			}
			if origin := strings.TrimSpace(r.Header.Get("Origin")); origin != "" {
				u, err := url.Parse(origin)
				if err != nil || u.Scheme != "http" || (r.Host != "" && !strings.EqualFold(u.Host, r.Host)) {
					writeErr(w, http.StatusForbidden, "csrf_forbidden", "untrusted origin rejected")
					return
				}
				if !isLoopbackHostHeader(u.Host) {
					writeErr(w, http.StatusForbidden, "csrf_forbidden", "non-loopback admin origin rejected")
					return
				}
			}
		}
		if strings.HasPrefix(r.URL.Path, "/admin/v1/") || strings.HasPrefix(r.URL.Path, "/internal/v1/") {
			adminTok := s.cfg.ResolveAdminToken()
			authHdr := strings.TrimSpace(r.Header.Get("Authorization"))
			const prefix = "Bearer "
			if adminTok == "" || !strings.HasPrefix(authHdr, prefix) || subtle.ConstantTimeCompare([]byte(strings.TrimSpace(authHdr[len(prefix):])), []byte(adminTok)) != 1 {
				writeErr(w, http.StatusUnauthorized, "admin_unauthorized", "admin bearer token required")
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

func (s *Server) securityMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Referrer-Policy", "no-referrer")
		if r.URL.Path != "/v1/stream" {
			rc := http.NewResponseController(w)
			_ = rc.SetReadDeadline(time.Now().Add(15 * time.Second))
		}
		next.ServeHTTP(w, r)
	})
}

func (s *Server) handleHealthz(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handlePair(w http.ResponseWriter, r *http.Request) {
	if !s.allowIPRate(s.clientIP(r), "pair", 10, 60) {
		writeErr(w, http.StatusTooManyRequests, "rate_limited", "请求过于频繁")
		return
	}
	var body struct {
		Code            string `json:"code"`
		Name            string `json:"name"`
		Platform        string `json:"platform"`
		SessionPub      string `json:"sessionPub"`
		ActionPub       string `json:"actionPub"`
		ActionKeyPolicy string `json:"actionKeyPolicy"`
	}
	if !s.decodeJSON(w, r, &body) {
		return
	}
	if body.Code == "" || body.SessionPub == "" || body.ActionPub == "" {
		writeErr(w, http.StatusBadRequest, "missing_fields", "缺少配对参数或硬件公钥")
		return
	}
	sessPub, err := auth.ParseP256PublicKey(body.SessionPub)
	if err != nil {
		writeErr(w, http.StatusBadRequest, "invalid_session_pub", "无效会话公钥")
		return
	}
	actPub, err := auth.ParseP256PublicKey(body.ActionPub)
	if err != nil {
		writeErr(w, http.StatusBadRequest, "invalid_action_pub", "无效确认公钥")
		return
	}

	jkt := auth.JWKThumbprint(sessPub)
	if auth.JWKThumbprint(actPub) == jkt {
		writeErr(w, http.StatusBadRequest, "action_key_must_differ", "高危确认公钥不能与会话公钥相同")
		return
	}
	proof := strings.TrimSpace(r.Header.Get("DPoP"))
	if proof == "" {
		writeErr(w, http.StatusUnauthorized, "missing_dpop", "配对必须携带 DPoP 设备密钥证明")
		return
	}
	now := s.nowFn()
	hasCode, err := s.store.HasActivePairingCode(body.Code, now)
	if err != nil {
		writeErr(w, http.StatusServiceUnavailable, "store_unavailable", "配对校验暂时不可用")
		return
	}
	if !hasCode {
		writeErr(w, http.StatusUnauthorized, "pairing_failed", "配对码无效或已过期")
		return
	}
	gotJKT, err := auth.VerifyDPoP(proof, r.Method, s.candidateURIs(r), jkt, "", now, s.pairJTIGuard)
	if errors.Is(err, auth.ErrDPoPQuotaExceeded) {
		writeErr(w, http.StatusTooManyRequests, "rate_limited", "请求过于频繁")
		return
	}
	if err != nil || gotJKT != jkt {
		writeErr(w, http.StatusUnauthorized, "invalid_dpop", "设备密钥证明失败")
		return
	}

	dev, err := s.store.RedeemPairingCodeWithPolicy(body.Code, body.Platform, body.Name, body.SessionPub, body.ActionPub, jkt, body.ActionKeyPolicy, now)
	if err != nil {
		writeErr(w, http.StatusUnauthorized, "pairing_failed", "配对码无效或已过期")
		return
	}
	refreshTok, famID, refreshExp, err := s.store.IssueRefreshToken(dev.ID, "", auth.RefreshTokenTTLSeconds*time.Second, now)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "refresh_issue_failed", "签发刷新令牌失败")
		return
	}
	accessTok, exp, err := auth.IssueJWT(s.jwtSecret, dev.ID, dev.SessionJKT, famID, now)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "token_issue_failed", "签发令牌失败")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"device":           dev,
		"accessToken":      accessTok,
		"expiresAt":        exp,
		"refreshToken":     refreshTok,
		"refreshExpiresAt": refreshExp,
	})
}

func (s *Server) handleRefresh(w http.ResponseWriter, r *http.Request) {
	ip := s.clientIP(r)
	ipPenalized := s.isIPRateExceeded(ip, "refresh_fail", refreshFailLimit, refreshWindowSec)
	proof := strings.TrimSpace(r.Header.Get("DPoP"))
	if proof == "" {
		if ipPenalized {
			writeErr(w, http.StatusTooManyRequests, "rate_limited", "请求过于频繁")
			return
		}
		s.recordIPRate(ip, "refresh_fail", refreshFailLimit, refreshWindowSec)
		writeErr(w, http.StatusUnauthorized, "missing_dpop", "缺少 DPoP 证明")
		return
	}
	var body struct {
		RefreshToken string `json:"refreshToken"`
	}
	if !s.decodeJSON(w, r, &body) {
		if !ipPenalized {
			s.recordIPRate(ip, "refresh_fail", refreshFailLimit, refreshWindowSec)
		}
		return
	}
	if strings.TrimSpace(body.RefreshToken) == "" {
		if ipPenalized {
			writeErr(w, http.StatusTooManyRequests, "rate_limited", "请求过于频繁")
			return
		}
		s.recordIPRate(ip, "refresh_fail", refreshFailLimit, refreshWindowSec)
		writeErr(w, http.StatusBadRequest, "missing_refresh_token", "缺少刷新令牌")
		return
	}
	now := s.nowFn()
	if ipPenalized {
		known, err := s.store.HasUnrevokedRefreshToken(body.RefreshToken, now)
		if err != nil {
			writeErr(w, http.StatusServiceUnavailable, "store_unavailable", "会话存储暂时不可用，请稍后重试")
			return
		}
		if !known {
			writeErr(w, http.StatusTooManyRequests, "rate_limited", "请求过于频繁")
			return
		}
	}
	tokSum := sha256.Sum256([]byte(body.RefreshToken))
	tokKey := hex.EncodeToString(tokSum[:16])
	if !s.allowIPRate(tokKey, "refresh_tok", 10, refreshWindowSec) {
		writeErr(w, http.StatusTooManyRequests, "rate_limited", "请求过于频繁")
		return
	}
	cands := s.candidateURIs(r)
	dev, nextRT, famID, err := s.store.RotateRefreshToken(body.RefreshToken, auth.RefreshTokenTTLSeconds*time.Second, now, func(dev store.Device) error {
		_, err := auth.VerifyDPoP(proof, r.Method, cands, dev.SessionJKT, "", now, s.jtiGuard)
		return err
	})
	if err != nil {
		if errors.Is(err, store.ErrTokenReuse) {
			s.recordIPRate(ip, "refresh_fail", refreshFailLimit, refreshWindowSec)
			if dev.ID != "" {
				s.engine.EvictDevice(dev.ID)
			}
			writeErr(w, http.StatusUnauthorized, "token_reuse_revoked", "刷新会话失败，请重新配对")
			return
		}
		if errors.Is(err, store.ErrDeviceRevoked) {
			s.recordIPRate(ip, "refresh_fail", refreshFailLimit, refreshWindowSec)
			if dev.ID != "" {
				s.engine.EvictDevice(dev.ID)
			}
			writeErr(w, http.StatusUnauthorized, "device_revoked", "刷新会话失败，请重新配对")
			return
		}
		if errors.Is(err, store.ErrTokenInvalid) {
			s.recordIPRate(ip, "refresh_fail", refreshFailLimit, refreshWindowSec)
			writeErr(w, http.StatusUnauthorized, "refresh_failed", "刷新会话失败，请重新配对")
			return
		}
		writeErr(w, http.StatusServiceUnavailable, "store_unavailable", "会话存储暂时不可用，请稍后重试")
		return
	}
	accessTok, exp, err := auth.IssueJWT(s.jwtSecret, dev.ID, dev.SessionJKT, famID, now)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "token_issue_failed", "签发令牌失败")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"accessToken":  accessTok,
		"expiresAt":    exp,
		"refreshToken": nextRT,
	})
}

type authSessionCtxKey struct{}

type authSession struct {
	FamilyID  string
	ExpiresAt int64
}

func authSessionFromContext(ctx context.Context) (authSession, bool) {
	sess, ok := ctx.Value(authSessionCtxKey{}).(authSession)
	return sess, ok
}

type authedHandler func(w http.ResponseWriter, r *http.Request, dev store.Device)

func (s *Server) withAuth(next authedHandler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		authHdr := strings.TrimSpace(r.Header.Get("Authorization"))
		proof := strings.TrimSpace(r.Header.Get("DPoP"))
		var token string
		if strings.HasPrefix(strings.ToLower(authHdr), "dpop ") {
			token = strings.TrimSpace(authHdr[5:])
		} else if strings.HasPrefix(strings.ToLower(authHdr), "bearer ") {
			token = strings.TrimSpace(authHdr[7:])
		}
		if token == "" || proof == "" {
			writeErr(w, http.StatusUnauthorized, "unauthorized", "缺少认证凭证或 DPoP")
			return
		}
		now := s.nowFn()
		claims, err := auth.VerifyJWT(s.jwtSecret, token, now)
		if err != nil {
			writeErr(w, http.StatusUnauthorized, "invalid_token", "访问令牌无效或已过期")
			return
		}
		dev, err := s.store.GetActiveDevice(claims.Sub)
		if err != nil {
			if errors.Is(err, store.ErrNotFound) || errors.Is(err, store.ErrDeviceRevoked) {
				writeErr(w, http.StatusUnauthorized, "device_revoked", "设备未授权或已被撤销")
				return
			}
			writeErr(w, http.StatusServiceUnavailable, "store_unavailable", "设备状态校验暂时不可用")
			return
		}
		if dev.SessionJKT != claims.JKT {
			writeErr(w, http.StatusUnauthorized, "device_revoked", "设备未授权或已被撤销")
			return
		}
		active, err := s.store.IsSessionFamilyActive(dev.ID, claims.Sid, now)
		if err != nil {
			writeErr(w, http.StatusServiceUnavailable, "store_unavailable", "会话状态校验暂时不可用")
			return
		}
		if !active {
			writeErr(w, http.StatusUnauthorized, "session_revoked", "会话已失效或已被撤销，请重新配对")
			return
		}
		if !s.allowIPRate(dev.ID, "auth_req", 240, 60) {
			writeErr(w, http.StatusTooManyRequests, "rate_limited", "请求过于频繁")
			return
		}
		if _, err := auth.VerifyDPoP(proof, r.Method, s.candidateURIs(r), claims.JKT, token, now, s.jtiGuard); err != nil {
			if errors.Is(err, auth.ErrDPoPQuotaExceeded) {
				writeErr(w, http.StatusTooManyRequests, "rate_limited", "请求过于频繁")
				return
			}
			writeErr(w, http.StatusUnauthorized, "invalid_dpop", "DPoP 证明校验失败")
			return
		}
		ctx := context.WithValue(r.Context(), authSessionCtxKey{}, authSession{
			FamilyID:  claims.Sid,
			ExpiresAt: claims.Exp,
		})
		next(w, r.WithContext(ctx), dev)
	}
}

func (s *Server) handleCatalog(w http.ResponseWriter, r *http.Request, _ store.Device) {
	cat := s.buildCatalog()
	raw, _ := json.Marshal(cat)
	sum := sha256.Sum256(raw)
	etag := `"` + hex.EncodeToString(sum[:12]) + `"`
	w.Header().Set("ETag", etag)
	if r.Header.Get("If-None-Match") == etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(raw)
}

func (s *Server) handleSnapshot(w http.ResponseWriter, r *http.Request, _ store.Device) {
	var filter []string
	if raw := strings.TrimSpace(r.URL.Query().Get("modules")); raw != "" {
		for _, p := range strings.Split(raw, ",") {
			if t := strings.TrimSpace(p); t != "" {
				filter = append(filter, t)
			}
		}
	}
	writeJSON(w, http.StatusOK, s.engine.Snapshot(filter))
}

func (s *Server) handleMeterSeries(w http.ResponseWriter, r *http.Request, _ store.Device) {
	alias := r.PathValue("alias")
	if alias != "charger" && alias != "home" {
		writeErr(w, http.StatusNotFound, "unknown_meter", "未知电表别名")
		return
	}
	rows, err := s.store.ListMeterMonthly(alias)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "store_error", "读取账单失败")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"alias": alias,
		"rows":  rows,
	})
}

func (s *Server) handleStream(w http.ResponseWriter, r *http.Request, dev store.Device) {
	if origin := strings.TrimSpace(r.Header.Get("Origin")); origin != "" && !s.isOriginAllowed(origin) {
		writeErr(w, http.StatusForbidden, "forbidden_origin", "拒绝非允许来源的连接")
		return
	}
	sess, ok := authSessionFromContext(r.Context())
	if !ok || sess.FamilyID == "" || sess.ExpiresAt <= s.nowFn() {
		writeErr(w, http.StatusUnauthorized, "invalid_token", "访问令牌无效或已过期")
		return
	}
	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
	if err != nil {
		return
	}
	defer conn.CloseNow()

	var mods []string
	if raw := strings.TrimSpace(r.URL.Query().Get("modules")); raw != "" {
		for _, p := range strings.Split(raw, ",") {
			if t := strings.TrimSpace(p); t != "" {
				mods = append(mods, t)
			}
		}
	}
	cursors := parseCursors(r.URL.Query().Get("cursors"))
	subID := "sub_" + strconv.FormatInt(time.Now().UnixNano(), 36)
	sub, catchup := s.engine.Subscribe(subID, dev.ID, mods, cursors)
	defer s.engine.Unsubscribe(subID)

	// Re-check device and session family status right after registering subscription to prevent revocation race.
	now := s.nowFn()
	if _, err := s.store.GetActiveDevice(dev.ID); err != nil {
		_ = conn.Close(websocket.StatusPolicyViolation, "device revoked")
		return
	}
	if active, err := s.store.IsSessionFamilyActive(dev.ID, sess.FamilyID, now); err != nil || !active {
		_ = conn.Close(websocket.StatusPolicyViolation, "session revoked")
		return
	}
	remaining := sess.ExpiresAt - now
	if remaining <= 0 {
		_ = conn.Close(websocket.StatusPolicyViolation, "token expired")
		return
	}
	expTimer := time.NewTimer(time.Duration(remaining) * time.Second)
	defer expTimer.Stop()

	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()
	go func() {
		select {
		case <-sub.Done:
			cancel()
		case <-ctx.Done():
		}
	}()
	for _, frame := range catchup {
		select {
		case <-sub.Done:
			_ = conn.CloseNow()
			return
		default:
		}
		if s.nowFn() >= sess.ExpiresAt {
			_ = conn.Close(websocket.StatusPolicyViolation, "token expired")
			return
		}
		wCtx, wCancel := context.WithTimeout(ctx, 5*time.Second)
		err := wsjson.Write(wCtx, conn, frame)
		wCancel()
		if err != nil {
			return
		}
	}

	go func() {
		defer cancel()
		for {
			var msg map[string]any
			if err := wsjson.Read(ctx, conn, &msg); err != nil {
				return
			}
			if msg["type"] == "ping" {
				_ = wsjson.Write(ctx, conn, projection.StreamFrame{Type: "pong", TS: s.nowFn()})
			}
		}
	}()

	for {
		select {
		case <-ctx.Done():
			return
		case <-sub.Done:
			_ = conn.CloseNow()
			return
		case <-expTimer.C:
			_ = conn.Close(websocket.StatusPolicyViolation, "token expired")
			return
		case frame, ok := <-sub.Ch:
			if !ok {
				_ = conn.CloseNow()
				return
			}
			select {
			case <-sub.Done:
				_ = conn.CloseNow()
				return
			default:
			}
			if s.nowFn() >= sess.ExpiresAt {
				_ = conn.Close(websocket.StatusPolicyViolation, "token expired")
				return
			}
			wCtx, wCancel := context.WithTimeout(ctx, 5*time.Second)
			err := wsjson.Write(wCtx, conn, frame)
			wCancel()
			if err != nil {
				return
			}
		}
	}
}

func (s *Server) handleChallenge(w http.ResponseWriter, r *http.Request, dev store.Device) {
	sess, ok := authSessionFromContext(r.Context())
	if !ok || sess.FamilyID == "" {
		writeErr(w, http.StatusUnauthorized, "invalid_token", "访问令牌无效或已过期")
		return
	}
	var req commands.ChallengeRequest
	if !s.decodeJSON(w, r, &req) {
		return
	}
	req.SessionFamilyID = sess.FamilyID
	ch, err := s.executor.CreateChallenge(dev, req)
	if err != nil {
		s.writeCmdErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"challengeId":        ch.ID,
		"nonce":              ch.Nonce,
		"expiresAt":          ch.ExpiresAt,
		"expectedControlRev": ch.ExpectedControlRev,
		"plugCycleId":        ch.PlugCycleID,
		"paramsHash":         ch.ParamsHash,
	})
}

func (s *Server) handleCommand(w http.ResponseWriter, r *http.Request, dev store.Device) {
	sess, ok := authSessionFromContext(r.Context())
	if !ok || sess.FamilyID == "" {
		writeErr(w, http.StatusUnauthorized, "invalid_token", "访问令牌无效或已过期")
		return
	}
	var req commands.ExecuteRequest
	if !s.decodeJSON(w, r, &req) {
		return
	}
	req.SessionFamilyID = sess.FamilyID
	rec, err := s.executor.Execute(r.Context(), dev, req)
	if err != nil {
		s.writeCmdErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, rec)
}

func (s *Server) handleGetCommand(w http.ResponseWriter, r *http.Request, dev store.Device) {
	rec, err := s.store.GetCommand(dev.ID, r.PathValue("id"))
	if err != nil {
		writeErr(w, http.StatusNotFound, "not_found", "未找到指令记录")
		return
	}
	writeJSON(w, http.StatusOK, rec)
}

func (s *Server) handleListAutomations(w http.ResponseWriter, _ *http.Request, _ store.Device) {
	if s.auto == nil {
		writeErr(w, http.StatusServiceUnavailable, "automation_unavailable", "自动化引擎未启用")
		return
	}
	rules, err := s.auto.ListRules()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "store_error", "读取自动化规则失败")
		return
	}
	runs, err := s.auto.ListRuns(30)
	if err != nil {
		runs = []store.AutomationRun{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"rules": rules,
		"runs":  runs,
	})
}

func (s *Server) handleCreateAutomation(w http.ResponseWriter, r *http.Request, dev store.Device) {
	if s.auto == nil {
		writeErr(w, http.StatusServiceUnavailable, "automation_unavailable", "自动化引擎未启用")
		return
	}
	sess, ok := authSessionFromContext(r.Context())
	if !ok || sess.FamilyID == "" {
		writeErr(w, http.StatusUnauthorized, "invalid_token", "访问令牌无效或已过期")
		return
	}
	var req automation.RuleDTO
	if !s.decodeJSON(w, r, &req) {
		return
	}
	saved, err := s.auto.ValidateAndSaveWithSession(dev.ID, sess.FamilyID, req, true)
	if err != nil {
		s.writeCmdErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"rule": saved})
}

func (s *Server) handleUpdateAutomation(w http.ResponseWriter, r *http.Request, dev store.Device) {
	if s.auto == nil {
		writeErr(w, http.StatusServiceUnavailable, "automation_unavailable", "自动化引擎未启用")
		return
	}
	sess, ok := authSessionFromContext(r.Context())
	if !ok || sess.FamilyID == "" {
		writeErr(w, http.StatusUnauthorized, "invalid_token", "访问令牌无效或已过期")
		return
	}
	var req automation.RuleDTO
	if !s.decodeJSON(w, r, &req) {
		return
	}
	req.ID = r.PathValue("id")
	saved, err := s.auto.ValidateAndSaveWithSession(dev.ID, sess.FamilyID, req, false)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeErr(w, http.StatusNotFound, "not_found", "规则不存在")
			return
		}
		s.writeCmdErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"rule": saved})
}

func (s *Server) handleDeleteAutomation(w http.ResponseWriter, r *http.Request, dev store.Device) {
	if s.auto == nil {
		writeErr(w, http.StatusServiceUnavailable, "automation_unavailable", "自动化引擎未启用")
		return
	}
	sess, ok := authSessionFromContext(r.Context())
	if !ok || sess.FamilyID == "" {
		writeErr(w, http.StatusUnauthorized, "invalid_token", "访问令牌无效或已过期")
		return
	}
	if err := s.auto.DeleteRuleWithSession(dev.ID, sess.FamilyID, r.PathValue("id")); err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeErr(w, http.StatusNotFound, "not_found", "规则不存在")
			return
		}
		s.writeCmdErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Server) handleToggleAutomation(w http.ResponseWriter, r *http.Request, dev store.Device) {
	if s.auto == nil {
		writeErr(w, http.StatusServiceUnavailable, "automation_unavailable", "自动化引擎未启用")
		return
	}
	sess, ok := authSessionFromContext(r.Context())
	if !ok || sess.FamilyID == "" {
		writeErr(w, http.StatusUnauthorized, "invalid_token", "访问令牌无效或已过期")
		return
	}
	var body struct {
		Enabled bool `json:"enabled"`
	}
	if !s.decodeJSON(w, r, &body) {
		return
	}
	updated, err := s.auto.ToggleRuleWithSession(dev.ID, sess.FamilyID, r.PathValue("id"), body.Enabled)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeErr(w, http.StatusNotFound, "not_found", "规则不存在")
			return
		}
		s.writeCmdErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"rule": updated})
}

func (s *Server) handleRunAutomation(w http.ResponseWriter, r *http.Request, dev store.Device) {
	if s.auto == nil {
		writeErr(w, http.StatusServiceUnavailable, "automation_unavailable", "自动化引擎未启用")
		return
	}
	var body struct {
		DryRun *bool `json:"dryRun"`
	}
	if !s.decodeJSON(w, r, &body) {
		return
	}
	if body.DryRun == nil {
		writeErr(w, http.StatusBadRequest, "missing_dry_run", "必须明确指定 dryRun 布尔值")
		return
	}
	sess, ok := authSessionFromContext(r.Context())
	if !ok || sess.FamilyID == "" {
		writeErr(w, http.StatusUnauthorized, "invalid_token", "访问令牌无效或已过期")
		return
	}
	res, err := s.auto.RunRuleNowWithSession(r.Context(), dev.ID, sess.FamilyID, r.PathValue("id"), *body.DryRun)
	if err != nil {
		if errors.Is(err, store.ErrNotFound) {
			writeErr(w, http.StatusNotFound, "not_found", "规则不存在")
			return
		}
		s.writeCmdErr(w, err)
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func (s *Server) handleGetActionKey(w http.ResponseWriter, _ *http.Request, dev store.Device) {
	pubHash, _ := auth.PublicKeyHash(dev.ActionPubB64)
	writeJSON(w, http.StatusOK, map[string]any{
		"deviceId":         dev.ID,
		"actionKeyVersion": dev.ActionKeyVersion,
		"actionKeyPolicy":  dev.ActionKeyPolicy,
		"actionPubHash":    pubHash,
	})
}

func (s *Server) handleActionKeyChallenge(w http.ResponseWriter, r *http.Request, dev store.Device) {
	if !dev.BiometricApproved {
		writeErr(w, http.StatusForbidden, "biometric_not_approved", "管理员尚未授权该设备升级生物识别高危密钥")
		return
	}
	var body struct {
		NewActionPub string `json:"newActionPub"`
	}
	if !s.decodeJSON(w, r, &body) {
		return
	}
	if strings.TrimSpace(body.NewActionPub) == "" {
		writeErr(w, http.StatusBadRequest, "missing_fields", "缺少新的硬件确认公钥")
		return
	}
	newPub, err := auth.ParseP256PublicKey(body.NewActionPub)
	if err != nil {
		writeErr(w, http.StatusBadRequest, "invalid_action_pub", "无效确认公钥")
		return
	}
	if auth.JWKThumbprint(newPub) == dev.SessionJKT {
		writeErr(w, http.StatusBadRequest, "action_key_must_differ", "高危确认公钥不能与会话公钥相同")
		return
	}
	newPubHash, err := auth.PublicKeyHash(body.NewActionPub)
	if err != nil {
		writeErr(w, http.StatusBadRequest, "invalid_action_pub", "无效确认公钥")
		return
	}
	ch, err := s.store.CreateActionKeyChallenge(dev.ID, strings.TrimSpace(body.NewActionPub), newPubHash, dev.ActionKeyVersion, s.nowFn())
	if errors.Is(err, store.ErrTooManyChallenges) {
		writeErr(w, http.StatusTooManyRequests, "rate_limited", "待处理换键挑战过多，请稍后再试")
		return
	}
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "store_error", "生成换键挑战失败")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"challengeId":   ch.ID,
		"nonce":         ch.Nonce,
		"expiresAt":     ch.ExpiresAt,
		"oldKeyVersion": ch.OldKeyVersion,
		"newPubHash":    ch.NewPubHash,
	})
}

func (s *Server) handleRotateActionKey(w http.ResponseWriter, r *http.Request, dev store.Device) {
	if !dev.BiometricApproved {
		writeErr(w, http.StatusForbidden, "biometric_not_approved", "管理员尚未授权该设备升级生物识别高危密钥")
		return
	}
	var body struct {
		ChallengeID     string `json:"challengeId"`
		NewActionPub    string `json:"newActionPub"`
		ActionKeyPolicy string `json:"actionKeyPolicy"`
		OldSignature    string `json:"oldSignature"`
		NewSignature    string `json:"newSignature"`
	}
	if !s.decodeJSON(w, r, &body) {
		return
	}
	if body.ChallengeID == "" || strings.TrimSpace(body.NewActionPub) == "" || body.OldSignature == "" || body.NewSignature == "" {
		writeErr(w, http.StatusBadRequest, "missing_fields", "缺少换键签名或参数")
		return
	}
	if body.ActionKeyPolicy != "biometric_v2" {
		writeErr(w, http.StatusBadRequest, "invalid_action_key_policy", "仅支持升级至生物识别硬件密钥策略")
		return
	}
	newPub, err := auth.ParseP256PublicKey(body.NewActionPub)
	if err != nil {
		writeErr(w, http.StatusBadRequest, "invalid_action_pub", "无效确认公钥")
		return
	}
	sess, ok := authSessionFromContext(r.Context())
	if !ok || sess.FamilyID == "" {
		writeErr(w, http.StatusUnauthorized, "invalid_token", "访问令牌无效或已过期")
		return
	}
	if auth.JWKThumbprint(newPub) == dev.SessionJKT {
		writeErr(w, http.StatusBadRequest, "action_key_must_differ", "高危确认公钥不能与会话公钥相同")
		return
	}
	updated, err := s.store.RotateActionKeyWithSession(dev.ID, sess.FamilyID, body.ChallengeID, strings.TrimSpace(body.NewActionPub), body.ActionKeyPolicy, s.nowFn(), func(curDev store.Device, ch store.ActionKeyChallengeRecord) error {
		oldPub, err := auth.ParseP256PublicKey(curDev.ActionPubB64)
		if err != nil {
			return err
		}
		payload := auth.CanonicalActionKeyRotateBytes("rotate", ch.ID, curDev.ID, ch.NewPubHash, ch.OldKeyVersion, ch.Nonce, ch.ExpiresAt)
		if err := auth.VerifyP256Signature(oldPub, payload, body.OldSignature); err != nil {
			return err
		}
		return auth.VerifyP256Signature(newPub, payload, body.NewSignature)
	})
	if err != nil {
		if errors.Is(err, store.ErrSessionRevoked) {
			writeErr(w, http.StatusUnauthorized, "session_revoked", "会话已失效或已被撤销，请重新配对")
			return
		}
		if errors.Is(err, store.ErrDeviceRevoked) {
			writeErr(w, http.StatusUnauthorized, "device_revoked", "设备未授权或已被撤销")
			return
		}
		if errors.Is(err, store.ErrBiometricNotApproved) {
			writeErr(w, http.StatusForbidden, "biometric_not_approved", "管理员尚未授权该设备升级生物识别高危密钥")
			return
		}
		if errors.Is(err, store.ErrActionKeyConflict) {
			writeErr(w, http.StatusConflict, "action_key_conflict", "密钥版本或状态冲突，请重试")
			return
		}
		writeErr(w, http.StatusForbidden, "challenge_invalid", "换键双签校验失败或挑战已失效")
		return
	}
	pubHash, _ := auth.PublicKeyHash(updated.ActionPubB64)
	writeJSON(w, http.StatusOK, map[string]any{
		"deviceId":         updated.ID,
		"actionKeyVersion": updated.ActionKeyVersion,
		"actionKeyPolicy":  updated.ActionKeyPolicy,
		"actionPubHash":    pubHash,
	})
}

func (s *Server) handleAdminUI(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Content-Security-Policy", "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(adminUIHTML)
}

func (s *Server) handleAdminStatus(w http.ResponseWriter, _ *http.Request) {
	snap := s.engine.Snapshot(nil)
	providers := []provider.ProviderStatus{}
	if s.providerStatusFn != nil {
		providers = s.providerStatusFn()
	}
	modelsCount := 0
	if s.models != nil {
		if items, err := s.models.List(); err == nil {
			modelsCount = len(items)
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"demoMode":          s.demoMode,
		"upstreamConnected": snap.UpstreamConnected,
		"providers":         providers,
		"modelsCount":       modelsCount,
	})
}

func (s *Server) handleAdminListModels(w http.ResponseWriter, _ *http.Request) {
	if s.models == nil {
		writeJSON(w, http.StatusOK, map[string]any{"models": []any{}})
		return
	}
	items, err := s.models.List()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "models_error", "读取模型列表失败")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"models": items})
}

func (s *Server) handleAdminCreatePairing(w http.ResponseWriter, r *http.Request) {
	var body struct {
		DeviceName       string `json:"deviceName"`
		TTLSeconds       int    `json:"ttlSeconds"`
		AllowBiometricV2 bool   `json:"allowBiometricV2"`
	}
	if !s.decodeJSON(w, r, &body) {
		return
	}
	ttl := 5 * time.Minute
	if body.TTLSeconds > 0 && body.TTLSeconds <= 900 {
		ttl = time.Duration(body.TTLSeconds) * time.Second
	}
	code, exp, err := s.store.CreatePairingCodeWithOptions(body.DeviceName, ttl, body.AllowBiometricV2, s.nowFn())
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "store_error", "创建配对码失败")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"code": code, "expiresAt": exp})
}

func (s *Server) handleAdminListDevices(w http.ResponseWriter, _ *http.Request) {
	devs, err := s.store.ListDevices()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "store_error", "读取设备失败")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"devices": devs})
}

func (s *Server) handleAdminApproveBiometric(w http.ResponseWriter, r *http.Request) {
	devID := r.PathValue("id")
	if err := s.store.ApproveDeviceBiometric(devID, s.nowFn()); err != nil {
		if errors.Is(err, store.ErrDeviceRevoked) {
			writeErr(w, http.StatusConflict, "device_revoked", "设备已被撤销，无法授权生物密钥")
			return
		}
		writeErr(w, http.StatusNotFound, "not_found", "设备不存在")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "deviceId": devID, "biometricApproved": true})
}

func (s *Server) handleAdminRevokeDevice(w http.ResponseWriter, r *http.Request) {
	devID := r.PathValue("id")
	if err := s.store.RevokeDevice(devID, s.nowFn()); err != nil {
		writeErr(w, http.StatusNotFound, "not_found", "设备不存在")
		return
	}
	s.engine.EvictDevice(devID)
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "deviceId": devID})
}

func (s *Server) handleListModels(w http.ResponseWriter, _ *http.Request, _ store.Device) {
	if s.models == nil {
		writeJSON(w, http.StatusOK, map[string]any{"models": []any{}})
		return
	}
	items, err := s.models.List()
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "models_error", "读取模型列表失败")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"models": items})
}

func (s *Server) handleGetModel(w http.ResponseWriter, r *http.Request, _ store.Device) {
	if s.models == nil {
		writeErr(w, http.StatusNotFound, "not_found", "模型未安装")
		return
	}
	item, err := s.models.Get(r.PathValue("id"))
	if err != nil {
		writeErr(w, http.StatusNotFound, "not_found", "模型未安装")
		return
	}
	writeJSON(w, http.StatusOK, item)
}

func (s *Server) handleGetModelAsset(w http.ResponseWriter, r *http.Request, _ store.Device) {
	if s.models == nil {
		writeErr(w, http.StatusNotFound, "not_found", "模型未安装")
		return
	}
	platform := strings.TrimSpace(r.URL.Query().Get("platform"))
	kind := strings.TrimSpace(r.URL.Query().Get("kind"))
	assetPath, contentType, etag, err := s.models.ResolveAsset(r.PathValue("id"), platform, kind)
	if err != nil {
		if errors.Is(err, models.ErrNoFormat) {
			writeErr(w, http.StatusNotFound, "format_unavailable", "该平台格式不可用")
			return
		}
		writeErr(w, http.StatusNotFound, "not_found", "模型资源不存在")
		return
	}
	w.Header().Set("ETag", etag)
	w.Header().Set("Content-Type", contentType)
	if r.Header.Get("If-None-Match") == etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}
	http.ServeFile(w, r, assetPath)
}

func (s *Server) handleAdminImportModel(w http.ResponseWriter, r *http.Request) {
	if s.models == nil {
		writeErr(w, http.StatusServiceUnavailable, "models_disabled", "未启用模型仓库")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, models.MaxZipBytes)
	raw, err := io.ReadAll(r.Body)
	if err != nil {
		writeErr(w, http.StatusRequestEntityTooLarge, "payload_too_large", "模型包过大")
		return
	}
	summary, err := s.models.ImportZip(raw)
	if err != nil {
		writeErr(w, http.StatusBadRequest, "invalid_model_pack", err.Error())
		return
	}
	writeJSON(w, http.StatusOK, summary)
}

func (s *Server) handleAdminDeleteModel(w http.ResponseWriter, r *http.Request) {
	if s.models == nil {
		writeErr(w, http.StatusNotFound, "not_found", "模型未安装")
		return
	}
	id := r.PathValue("id")
	if err := s.models.Delete(id); err != nil {
		writeErr(w, http.StatusNotFound, "not_found", "模型不存在")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "id": id})
}

func (s *Server) handleInternalVehicle(w http.ResponseWriter, _ *http.Request) {
	m, ok := s.engine.Module(s.ModVehicleID())
	if !ok {
		writeJSON(w, http.StatusOK, map[string]any{"stale": true})
		return
	}
	cs, _ := m.Data["chargingState"].(string)
	charging := cs == "charging" || cs == "preheating" || cs == "充电中"
	writeJSON(w, http.StatusOK, map[string]any{
		"stale":    m.Stale,
		"source":   m.Data["source"],
		"online":   m.Data["online"],
		"home":     m.Data["home"],
		"soc":      m.Data["socPct"],
		"limitSoc": m.Data["limitSocPct"],
		"charging": charging,
		"powerKw":  m.Data["chargePowerKw"],
		"moving":   m.Data["moving"],
	})
}

func (s *Server) buildCatalog() map[string]any {
	rooms := []map[string]any{
		{
			"id":     "entertainment",
			"name":   "娱乐室",
			"icon":   "icon.room.entertainment",
			"pinned": true,
			"order":  0,
			"cards": []map[string]any{
				{
					"id": "ent_pc", "type": "control.toggle", "fallbackType": "generic.actions",
					"resourceId": "room.entertainment", "title": "台式电脑",
					"actions": []map[string]any{
						{"actionId": "pc_power_on", "resourceId": "room.entertainment", "label": "开机", "level": "L1", "confirm": "none"},
						{"actionId": "pc_power_off", "resourceId": "room.entertainment", "label": "长按关机", "level": "L2", "confirm": "longPress", "undoWindowSec": 5},
					},
					"surfaces": []string{"app", "widget", "voice"},
				},
				{
					"id": "ent_light", "type": "control.light", "fallbackType": "generic.actions",
					"resourceId": "room.entertainment", "title": "娱乐室主灯与氛围",
					"props": map[string]any{"modes": []string{"auto", "daily", "pc", "game", "movie", "music", "night"}},
					"actions": []map[string]any{
						{"actionId": "light_toggle", "resourceId": "room.entertainment", "label": "主灯开关", "level": "L1", "confirm": "none"},
						{"actionId": "mode_select", "resourceId": "room.entertainment", "label": "氛围模式", "level": "L1", "confirm": "none"},
						{"actionId": "scene_cinema", "resourceId": "room.entertainment", "label": "观影电竞场景", "level": "L1", "confirm": "none"},
					},
					"surfaces": []string{"app", "widget", "control", "voice", "nfc"},
				},
				{
					"id": "ent_media", "type": "media.remote", "fallbackType": "generic.actions",
					"resourceId": "room.entertainment", "title": "Smart TV & Media Box",
					"actions": []map[string]any{
						{"actionId": "tv_power", "resourceId": "room.entertainment", "label": "电视电源", "level": "L1", "confirm": "none"},
						{"actionId": "tv_volume", "resourceId": "room.entertainment", "label": "音量", "level": "L1", "confirm": "none"},
						{"actionId": "atv_key", "resourceId": "room.entertainment", "label": "遥控导航", "level": "L1", "confirm": "none"},
					},
					"surfaces": []string{"app"},
				},
			},
		},
	}
	for _, rm := range s.cfg.Rooms {
		if rm.ID == "entertainment" {
			continue
		}
		cards := make([]map[string]any, 0, len(rm.Cards))
		for _, c := range rm.Cards {
			cards = append(cards, map[string]any{
				"id":           c.ID,
				"type":         c.Type,
				"fallbackType": "generic.actions",
				"resourceId":   "room." + rm.ID,
				"title":        c.Title,
				"props":        c.Props,
				"surfaces":     c.Surfaces,
			})
		}
		rooms = append(rooms, map[string]any{
			"id":     rm.ID,
			"name":   rm.Name,
			"icon":   rm.Icon,
			"pinned": rm.Pinned,
			"order":  rm.Order,
			"cards":  cards,
		})
	}
	vehTitle := strings.TrimSpace(s.cfg.Resources.Vehicle.Title)
	if vehTitle == "" {
		vehTitle = "My EV"
	}
	chgTitle := strings.TrimSpace(s.cfg.Resources.Charger.Title)
	if chgTitle == "" {
		chgTitle = "Home EVSE"
	}
	vehCaps := commands.VehicleCapabilities()
	if s.vehicleManifestFn != nil {
		if m := s.vehicleManifestFn(); m != nil && len(m.Capabilities) > 0 {
			byID := make(map[string]provider.Capability, len(m.Capabilities))
			for _, c := range m.Capabilities {
				byID[c.ActionID] = c
			}
			intersected := make([]commands.VehicleActionCapability, 0, len(vehCaps))
			for _, baseCap := range vehCaps {
				if !baseCap.WriteVerified {
					intersected = append(intersected, baseCap)
					continue
				}
				provCap, ok := byID[baseCap.ActionID]
				if !ok {
					baseCap.WriteVerified = false
					baseCap.Reason = "provider_unsupported"
					intersected = append(intersected, baseCap)
					continue
				}
				stricter := commands.EscalateLevel(baseCap.Level, provCap.Level)
				if stricter != baseCap.Level {
					baseCap.Level = stricter
					if stricter == "L3" {
						baseCap.Confirm = "page"
					} else if stricter == "L2" && baseCap.Confirm == "none" {
						baseCap.Confirm = "slide"
					}
				}
				intersected = append(intersected, baseCap)
			}
			vehCaps = intersected
		} else if s.cfg.DirectVehicle.Enabled {
			intersected := make([]commands.VehicleActionCapability, 0, len(vehCaps))
			for _, baseCap := range vehCaps {
				if baseCap.WriteVerified {
					baseCap.WriteVerified = false
					baseCap.Level = "L4"
					baseCap.Reason = "provider_manifest_unavailable"
				}
				intersected = append(intersected, baseCap)
			}
			vehCaps = intersected
		}
	}
	return map[string]any{
		"schemaVersion":    1,
		"minClientVersion": s.cfg.Server.MinClientVer,
		"tabs": []map[string]any{
			{"id": "home", "title": "主页", "icon": "icon.tab.home"},
			{"id": "energy", "title": "能源", "icon": "icon.tab.energy"},
			{"id": "billing", "title": "账单", "icon": "icon.tab.billing"},
			{"id": "rooms", "title": "空间", "icon": "icon.tab.rooms"},
		},
		"modules": []map[string]any{
			{"id": s.ModVehicleID(), "title": vehTitle, "resourceId": s.ModVehicleID()},
			{"id": s.ModChargerID(), "title": chgTitle, "resourceId": s.ModChargerID()},
			{"id": "energy.summary", "title": "电费与补能", "resourceId": "energy.summary"},
			{"id": "room.entertainment", "title": "娱乐室", "resourceId": "room.entertainment"},
		},
		"vehicleCapabilities": vehCaps,
		"rooms":               rooms,
	}
}

func (s *Server) ModVehicleID() string { return s.cfg.Resources.Vehicle.ID }
func (s *Server) ModChargerID() string { return s.cfg.Resources.Charger.ID }

func (s *Server) candidateURIs(r *http.Request) []string {
	cands := make([]string, 0, len(s.cfg.Server.PublicBaseURLs)+1)
	path := r.URL.Path
	for _, base := range s.cfg.Server.PublicBaseURLs {
		cands = append(cands, strings.TrimRight(base, "/")+path)
	}
	remoteIP := net.ParseIP(remoteHost(r.RemoteAddr))
	allowHostFallback := len(s.cfg.Server.PublicBaseURLs) == 0 || (remoteIP != nil && remoteIP.IsLoopback())
	if allowHostFallback && !s.isTrustedProxy(r) && r.Host != "" {
		scheme := "http"
		if r.TLS != nil {
			scheme = "https"
		}
		cands = append(cands, scheme+"://"+r.Host+path)
	}
	return cands
}

func (s *Server) isTrustedProxy(r *http.Request) bool {
	ipStr := remoteHost(r.RemoteAddr)
	ip := net.ParseIP(ipStr)
	for _, allowed := range s.cfg.Server.TrustedProxyIPs {
		entry := strings.TrimSpace(allowed)
		if entry == "" {
			continue
		}
		if ip != nil {
			if _, cidr, err := net.ParseCIDR(entry); err == nil {
				if cidr.Contains(ip) {
					return true
				}
				continue
			}
			if parsed := net.ParseIP(entry); parsed != nil && parsed.Equal(ip) {
				return true
			}
		} else if ipStr == entry {
			return true
		}
	}
	return false
}

func (s *Server) clientIP(r *http.Request) string {
	xff := strings.TrimSpace(r.Header.Get("X-Forwarded-For"))
	if s.isTrustedProxy(r) {
		if xff != "" {
			parts := strings.Split(xff, ",")
			return strings.TrimSpace(parts[len(parts)-1])
		}
	} else if xff != "" {
		host := remoteHost(r.RemoteAddr)
		if rip := net.ParseIP(host); rip != nil && (rip.IsPrivate() || rip.IsLoopback()) {
			s.warnUntrustedProxyOnce.Do(func() {
				log.Printf("[httpapi] WARNING: received X-Forwarded-For from untrusted private address %s; add your reverse proxy IP/CIDR to server.trusted_proxy_ips", host)
			})
		}
	}
	return remoteHost(r.RemoteAddr)
}

func remoteHost(addr string) string {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return addr
	}
	return host
}

func (s *Server) isOriginAllowed(origin string) bool {
	for _, allowed := range s.cfg.Server.AllowedOrigins {
		if strings.EqualFold(allowed, origin) {
			return true
		}
	}
	return false
}

func (s *Server) pruneAndCapIPRatesLocked(now, windowSec int64) {
	if len(s.ipRates) < 4096 {
		return
	}
	for k, times := range s.ipRates {
		if len(times) == 0 || now-times[len(times)-1] >= windowSec {
			delete(s.ipRates, k)
		}
	}
	for len(s.ipRates) >= 4096 {
		oldestKey := ""
		oldestTS := int64(0)
		for k, times := range s.ipRates {
			last := int64(0)
			if len(times) > 0 {
				last = times[len(times)-1]
			}
			if oldestKey == "" || last < oldestTS {
				oldestKey = k
				oldestTS = last
			}
		}
		if oldestKey == "" {
			break
		}
		delete(s.ipRates, oldestKey)
	}
}

func (s *Server) isIPRateExceeded(ip, bucket string, limit int, windowSec int64) bool {
	now := s.nowFn()
	key := ip + ":" + bucket
	s.ipRateMu.Lock()
	defer s.ipRateMu.Unlock()
	kept := s.ipRates[key][:0]
	for _, ts := range s.ipRates[key] {
		if now-ts < windowSec {
			kept = append(kept, ts)
		}
	}
	if len(kept) == 0 {
		delete(s.ipRates, key)
		return false
	}
	s.ipRates[key] = kept
	return len(kept) >= limit
}

func (s *Server) recordIPRate(ip, bucket string, limit int, windowSec int64) {
	if limit <= 0 {
		return
	}
	now := s.nowFn()
	key := ip + ":" + bucket
	s.ipRateMu.Lock()
	defer s.ipRateMu.Unlock()
	if _, exists := s.ipRates[key]; !exists {
		s.pruneAndCapIPRatesLocked(now, windowSec)
	}
	kept := s.ipRates[key][:0]
	for _, ts := range s.ipRates[key] {
		if now-ts < windowSec {
			kept = append(kept, ts)
		}
	}
	if len(kept) >= limit {
		s.ipRates[key] = kept[:limit]
		return
	}
	s.ipRates[key] = append(kept, now)
}

func (s *Server) allowIPRate(ip, bucket string, limit int, windowSec int64) bool {
	now := s.nowFn()
	key := ip + ":" + bucket
	s.ipRateMu.Lock()
	defer s.ipRateMu.Unlock()
	if _, exists := s.ipRates[key]; !exists {
		s.pruneAndCapIPRatesLocked(now, windowSec)
	}
	kept := s.ipRates[key][:0]
	for _, ts := range s.ipRates[key] {
		if now-ts < windowSec {
			kept = append(kept, ts)
		}
	}
	if len(kept) >= limit {
		s.ipRates[key] = kept
		return false
	}
	s.ipRates[key] = append(kept, now)
	return true
}

func (s *Server) decodeJSON(w http.ResponseWriter, r *http.Request, dst any) bool {
	rc := http.NewResponseController(w)
	_ = rc.SetReadDeadline(time.Now().Add(10 * time.Second))
	defer func() { _ = rc.SetReadDeadline(time.Time{}) }()
	r.Body = http.MaxBytesReader(w, r.Body, maxBodyBytes)
	raw, err := io.ReadAll(r.Body)
	if err != nil {
		writeErr(w, http.StatusRequestEntityTooLarge, "payload_too_large", "请求体过大")
		return false
	}
	if len(raw) == 0 {
		raw = []byte("{}")
	}
	dec := json.NewDecoder(strings.NewReader(string(raw)))
	dec.UseNumber()
	if err := dec.Decode(dst); err != nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "JSON 格式错误")
		return false
	}
	return true
}

func (s *Server) writeCmdErr(w http.ResponseWriter, err error) {
	var actErr *commands.ActionError
	if errors.As(err, &actErr) {
		writeErr(w, actErr.HTTPStatus, actErr.Code, actErr.Message)
		return
	}
	writeErr(w, http.StatusBadRequest, "command_error", err.Error())
}

func parseCursors(raw string) map[string]int64 {
	out := make(map[string]int64)
	if raw == "" {
		return out
	}
	for _, item := range strings.Split(raw, ",") {
		parts := strings.SplitN(strings.TrimSpace(item), ":", 2)
		if len(parts) != 2 {
			continue
		}
		if rev, err := strconv.ParseInt(parts[1], 10, 64); err == nil && rev >= 0 {
			out[parts[0]] = rev
		}
	}
	return out
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, code int, errCode, msg string) {
	writeJSON(w, code, map[string]any{"ok": false, "code": errCode, "error": msg})
}
