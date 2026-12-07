package auth

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"strings"
	"sync"
)

const (
	AccessTokenTTLSeconds  = 300
	RefreshTokenTTLSeconds = 30 * 86400
	DPoPWindowSeconds      = 60
)

var (
	ErrInvalidKey        = errors.New("invalid P-256 public key")
	ErrInvalidToken      = errors.New("invalid or expired JWT")
	ErrInvalidDPoP       = errors.New("invalid DPoP proof")
	ErrDPoPReplay        = errors.New("replayed DPoP jti")
	ErrDPoPQuotaExceeded = errors.New("dpop jti quota exceeded")
	ErrInvalidSignature  = errors.New("invalid P-256 signature")
)

type ECJWK struct {
	Kty string `json:"kty"`
	Crv string `json:"crv"`
	X   string `json:"x"`
	Y   string `json:"y"`
}

type AccessClaims struct {
	Iss string `json:"iss"`
	Aud string `json:"aud"`
	Sub string `json:"sub"`
	Sid string `json:"sid"`
	JKT string `json:"jkt"`
	Iat int64  `json:"iat"`
	Exp int64  `json:"exp"`
}

const (
	dpopMaxEntriesPerKey = 256
	dpopMaxTrackedKeys   = 2048
)

type jtiEntry struct {
	jti string
	exp int64
}

type jtiKeyBucket struct {
	seen      map[string]int64
	queue     []jtiEntry
	lastTouch int64
}

type JTIReplayGuard struct {
	mu        sync.Mutex
	maxPerKey int
	maxKeys   int
	buckets   map[string]*jtiKeyBucket
}

func NewJTIReplayGuard() *JTIReplayGuard {
	return &JTIReplayGuard{
		maxPerKey: dpopMaxEntriesPerKey,
		maxKeys:   dpopMaxTrackedKeys,
		buckets:   make(map[string]*jtiKeyBucket),
	}
}

func pruneBucket(b *jtiKeyBucket, now, maxPerKey int64) {
	head := 0
	for head < len(b.queue) && b.queue[head].exp <= now {
		e := b.queue[head]
		if curExp, ok := b.seen[e.jti]; ok && curExp == e.exp {
			delete(b.seen, e.jti)
		}
		head++
	}
	if head > 0 {
		if head == len(b.queue) {
			b.queue = b.queue[:0]
		} else if cap(b.queue) > int(maxPerKey)*2 && len(b.queue)-head <= int(maxPerKey)/2 {
			copy(b.queue, b.queue[head:])
			b.queue = b.queue[:len(b.queue)-head]
		} else {
			b.queue = b.queue[head:]
		}
	}
}

// CheckAndMarkForKey records a single-use jti for a bounded per-key bucket with FIFO expiry pruning.
func (g *JTIReplayGuard) CheckAndMarkForKey(key, jti string, now, ttlSec int64) error {
	if key == "" || len(jti) < 8 || len(jti) > 128 {
		return ErrInvalidDPoP
	}
	g.mu.Lock()
	defer g.mu.Unlock()

	b, exists := g.buckets[key]
	if exists {
		pruneBucket(b, now, int64(g.maxPerKey))
		if len(b.seen) == 0 {
			delete(g.buckets, key)
			exists = false
		}
	}
	if exists {
		if exp, seen := b.seen[jti]; seen && exp > now {
			return ErrDPoPReplay
		}
		if len(b.seen) >= g.maxPerKey {
			return ErrDPoPQuotaExceeded
		}
	} else {
		if len(g.buckets) >= g.maxKeys {
			for k, bk := range g.buckets {
				pruneBucket(bk, now, int64(g.maxPerKey))
				if len(bk.seen) == 0 {
					delete(g.buckets, k)
				}
			}
			if len(g.buckets) >= g.maxKeys {
				return ErrDPoPQuotaExceeded
			}
		}
		b = &jtiKeyBucket{
			seen: make(map[string]int64),
		}
		g.buckets[key] = b
	}

	exp := now + ttlSec
	b.seen[jti] = exp
	b.queue = append(b.queue, jtiEntry{jti: jti, exp: exp})
	b.lastTouch = now
	return nil
}

// CheckAndMark records a single-use jti, scoping per-key if prefixed with "<key>:<jti>".
func (g *JTIReplayGuard) CheckAndMark(jti string, now, ttlSec int64) error {
	if idx := strings.IndexByte(jti, ':'); idx > 0 {
		return g.CheckAndMarkForKey(jti[:idx], jti[idx+1:], now, ttlSec)
	}
	return g.CheckAndMarkForKey("_global", jti, now, ttlSec)
}

// LoadOrCreateSecret loads a 32-byte HMAC secret from path or creates it with 0600 permissions.
func LoadOrCreateSecret(path string) ([]byte, error) {
	if raw, err := os.ReadFile(path); err == nil {
		dec, err := base64.RawURLEncoding.DecodeString(strings.TrimSpace(string(raw)))
		if err == nil && len(dec) >= 32 {
			return dec[:32], nil
		}
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, err
	}
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return nil, err
	}
	enc := base64.RawURLEncoding.EncodeToString(buf)
	tmp := fmt.Sprintf("%s.%d.tmp", path, os.Getpid())
	if err := os.WriteFile(tmp, []byte(enc+"\n"), 0o600); err != nil {
		return nil, err
	}
	_ = os.Chmod(tmp, 0o600)
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return nil, err
	}
	return buf, nil
}

// LoadOrCreateAdminToken loads a >=32-byte admin bearer token from path or creates it with 0600 permissions.
func LoadOrCreateAdminToken(path string) (string, error) {
	if raw, err := os.ReadFile(path); err == nil {
		tok := strings.TrimSpace(string(raw))
		if len(tok) < 32 {
			return "", fmt.Errorf("admin token file %s must be at least 32 characters", path)
		}
		return tok, nil
	} else if !os.IsNotExist(err) {
		return "", err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return "", err
	}
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	tok := base64.RawURLEncoding.EncodeToString(buf)
	tmp := fmt.Sprintf("%s.%d.tmp", path, os.Getpid())
	if err := os.WriteFile(tmp, []byte(tok+"\n"), 0o600); err != nil {
		return "", err
	}
	_ = os.Chmod(tmp, 0o600)
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return "", err
	}
	return tok, nil
}

// ParseP256PublicKey decodes base64/base64url DER SPKI or raw uncompressed 65-byte SEC1 P-256 key.
func ParseP256PublicKey(encoded string) (*ecdsa.PublicKey, error) {
	clean := strings.TrimSpace(encoded)
	raw, err := decodeB64Flexible(clean)
	if err != nil {
		return nil, ErrInvalidKey
	}
	if len(raw) == 65 && raw[0] == 0x04 {
		x := new(big.Int).SetBytes(raw[1:33])
		y := new(big.Int).SetBytes(raw[33:65])
		if !elliptic.P256().IsOnCurve(x, y) {
			return nil, ErrInvalidKey
		}
		return &ecdsa.PublicKey{Curve: elliptic.P256(), X: x, Y: y}, nil
	}
	pubAny, err := x509.ParsePKIXPublicKey(raw)
	if err != nil {
		return nil, ErrInvalidKey
	}
	pub, ok := pubAny.(*ecdsa.PublicKey)
	if !ok || pub.Curve != elliptic.P256() {
		return nil, ErrInvalidKey
	}
	return pub, nil
}

// ParseECJWK validates an EC P-256 JWK and returns the Go public key plus RFC 7638 thumbprint.
func ParseECJWK(jwk ECJWK) (*ecdsa.PublicKey, string, error) {
	if jwk.Kty != "EC" || jwk.Crv != "P-256" {
		return nil, "", ErrInvalidKey
	}
	xb, err := base64.RawURLEncoding.DecodeString(jwk.X)
	if err != nil || len(xb) == 0 || len(xb) > 32 {
		return nil, "", ErrInvalidKey
	}
	yb, err := base64.RawURLEncoding.DecodeString(jwk.Y)
	if err != nil || len(yb) == 0 || len(yb) > 32 {
		return nil, "", ErrInvalidKey
	}
	x := new(big.Int).SetBytes(xb)
	y := new(big.Int).SetBytes(yb)
	if !elliptic.P256().IsOnCurve(x, y) {
		return nil, "", ErrInvalidKey
	}
	pub := &ecdsa.PublicKey{Curve: elliptic.P256(), X: x, Y: y}
	return pub, JWKThumbprint(pub), nil
}

// JWKThumbprint computes RFC 7638 SHA-256 thumbprint for a P-256 public key.
func JWKThumbprint(pub *ecdsa.PublicKey) string {
	xb := make([]byte, 32)
	yb := make([]byte, 32)
	pub.X.FillBytes(xb)
	pub.Y.FillBytes(yb)
	canonical := fmt.Sprintf(
		`{"crv":"P-256","kty":"EC","x":"%s","y":"%s"}`,
		base64.RawURLEncoding.EncodeToString(xb),
		base64.RawURLEncoding.EncodeToString(yb),
	)
	sum := sha256.Sum256([]byte(canonical))
	return base64.RawURLEncoding.EncodeToString(sum[:])
}

// VerifyP256Signature verifies either ASN.1 DER or IEEE P1363 raw 64-byte (r||s) ES256 signature.
func VerifyP256Signature(pub *ecdsa.PublicKey, payload []byte, sigB64 string) error {
	sig, err := decodeB64Flexible(strings.TrimSpace(sigB64))
	if err != nil {
		return ErrInvalidSignature
	}
	digest := sha256.Sum256(payload)
	if len(sig) == 64 {
		r := new(big.Int).SetBytes(sig[:32])
		s := new(big.Int).SetBytes(sig[32:])
		if ecdsa.Verify(pub, digest[:], r, s) {
			return nil
		}
	}
	if ecdsa.VerifyASN1(pub, digest[:], sig) {
		return nil
	}
	return ErrInvalidSignature
}

func IssueJWT(secret []byte, deviceID, jkt, sessionID string, now int64) (string, int64, error) {
	if strings.TrimSpace(sessionID) == "" {
		return "", 0, ErrInvalidToken
	}
	exp := now + AccessTokenTTLSeconds
	claims := AccessClaims{
		Iss: "domikia-bff",
		Aud: "domikia-app",
		Sub: deviceID,
		Sid: sessionID,
		JKT: jkt,
		Iat: now,
		Exp: exp,
	}
	hdrB64 := base64.RawURLEncoding.EncodeToString([]byte(`{"alg":"HS256","typ":"JWT"}`))
	pldRaw, err := json.Marshal(claims)
	if err != nil {
		return "", 0, err
	}
	pldB64 := base64.RawURLEncoding.EncodeToString(pldRaw)
	signingInput := hdrB64 + "." + pldB64
	mac := hmac.New(sha256.New, secret)
	_, _ = mac.Write([]byte(signingInput))
	sigB64 := base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
	return signingInput + "." + sigB64, exp, nil
}

func VerifyJWT(secret []byte, token string, now int64) (AccessClaims, error) {
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return AccessClaims{}, ErrInvalidToken
	}
	var hdr struct {
		Alg string `json:"alg"`
		Typ string `json:"typ"`
	}
	hdrRaw, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil || json.Unmarshal(hdrRaw, &hdr) != nil || hdr.Alg != "HS256" || hdr.Typ != "JWT" {
		return AccessClaims{}, ErrInvalidToken
	}
	signingInput := parts[0] + "." + parts[1]
	mac := hmac.New(sha256.New, secret)
	_, _ = mac.Write([]byte(signingInput))
	expected := mac.Sum(nil)
	gotSig, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil || !hmac.Equal(expected, gotSig) {
		return AccessClaims{}, ErrInvalidToken
	}
	pldRaw, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return AccessClaims{}, ErrInvalidToken
	}
	var claims AccessClaims
	if err := json.Unmarshal(pldRaw, &claims); err != nil {
		return AccessClaims{}, ErrInvalidToken
	}
	if claims.Iss != "domikia-bff" || claims.Aud != "domikia-app" || claims.Sub == "" || claims.Sid == "" || claims.JKT == "" {
		return AccessClaims{}, ErrInvalidToken
	}
	if claims.Exp <= now || claims.Iat > now+30 {
		return AccessClaims{}, ErrInvalidToken
	}
	return claims, nil
}

// VerifyDPoP validates an RFC 9449 ES256 DPoP proof against HTTP method, target URI(s), bound key thumbprint, and access token hash.
func VerifyDPoP(proof, method string, candidateURIs []string, expectedJKT, accessToken string, now int64, guard *JTIReplayGuard) (string, error) {
	parts := strings.Split(proof, ".")
	if len(parts) != 3 {
		return "", ErrInvalidDPoP
	}
	var hdr struct {
		Typ string `json:"typ"`
		Alg string `json:"alg"`
		JWK ECJWK  `json:"jwk"`
	}
	hdrRaw, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil || json.Unmarshal(hdrRaw, &hdr) != nil {
		return "", ErrInvalidDPoP
	}
	if !strings.EqualFold(hdr.Typ, "dpop+jwt") || hdr.Alg != "ES256" {
		return "", ErrInvalidDPoP
	}
	pub, jkt, err := ParseECJWK(hdr.JWK)
	if err != nil {
		return "", ErrInvalidDPoP
	}
	if expectedJKT != "" && jkt != expectedJKT {
		return "", ErrInvalidDPoP
	}

	if err := VerifyP256Signature(pub, []byte(parts[0]+"."+parts[1]), parts[2]); err != nil {
		return "", ErrInvalidDPoP
	}

	var pld struct {
		JTI string `json:"jti"`
		HTM string `json:"htm"`
		HTU string `json:"htu"`
		IAT int64  `json:"iat"`
		ATH string `json:"ath"`
	}
	pldRaw, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil || json.Unmarshal(pldRaw, &pld) != nil {
		return "", ErrInvalidDPoP
	}
	if len(pld.JTI) < 8 || len(pld.JTI) > 128 {
		return "", ErrInvalidDPoP
	}
	if !strings.EqualFold(pld.HTM, method) {
		return "", ErrInvalidDPoP
	}
	if pld.IAT < now-DPoPWindowSeconds || pld.IAT > now+DPoPWindowSeconds {
		return "", ErrInvalidDPoP
	}
	if accessToken != "" {
		sum := sha256.Sum256([]byte(accessToken))
		wantATH := base64.RawURLEncoding.EncodeToString(sum[:])
		if pld.ATH != wantATH {
			return "", ErrInvalidDPoP
		}
	}
	uriMatched := false
	for _, cand := range candidateURIs {
		if cand == pld.HTU {
			uriMatched = true
			break
		}
	}
	if !uriMatched {
		return "", ErrInvalidDPoP
	}
	if guard != nil {
		if err := guard.CheckAndMarkForKey(jkt, pld.JTI, now, DPoPWindowSeconds*2+1); err != nil {
			return "", err
		}
	}
	return jkt, nil
}

// CanonicalChallengeBytes returns the exact byte string signed by the device hardware action key for L3 commands.
func CanonicalChallengeBytes(challengeID, deviceID, resourceID, actionID, paramsHash string, expectedControlRev int64, plugCycleID, idemKey, nonce string) []byte {
	s := fmt.Sprintf(
		"domikia-l3-v1\n%s\n%s\n%s\n%s\n%s\n%d\n%s\n%s\n%s",
		challengeID, deviceID, resourceID, actionID, paramsHash, expectedControlRev, plugCycleID, idemKey, nonce,
	)
	return []byte(s)
}

// PublicKeyHash normalizes a P-256 public key into uncompressed SEC1 bytes and returns its hex SHA-256 digest.
func PublicKeyHash(encoded string) (string, error) {
	pub, err := ParseP256PublicKey(encoded)
	if err != nil {
		return "", err
	}
	raw := make([]byte, 65)
	raw[0] = 0x04
	pub.X.FillBytes(raw[1:33])
	pub.Y.FillBytes(raw[33:65])
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:]), nil
}

// CanonicalActionKeyRotateBytes returns the exact domain-separated payload signed by both old and new action keys.
func CanonicalActionKeyRotateBytes(purpose, challengeID, deviceID, newPubHash string, oldKeyVersion int, nonce string, expiresAt int64) []byte {
	s := fmt.Sprintf(
		"domikia-action-key-rotate-v1\n%s\n%s\n%s\n%s\n%d\n%s\n%d",
		purpose, challengeID, deviceID, newPubHash, oldKeyVersion, nonce, expiresAt,
	)
	return []byte(s)
}

func decodeB64Flexible(s string) ([]byte, error) {
	if b, err := base64.RawURLEncoding.DecodeString(s); err == nil {
		return b, nil
	}
	if b, err := base64.URLEncoding.DecodeString(s); err == nil {
		return b, nil
	}
	return base64.StdEncoding.DecodeString(s)
}
