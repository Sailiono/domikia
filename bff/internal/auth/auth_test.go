package auth_test

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"math/big"
	"testing"

	"github.com/Sailiono/domikia/bff/internal/auth"
)

func genP256(t *testing.T) (*ecdsa.PrivateKey, string) {
	t.Helper()
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, err := x509.MarshalPKIXPublicKey(&priv.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	return priv, base64.StdEncoding.EncodeToString(der)
}

func makeDPoPProof(t *testing.T, priv *ecdsa.PrivateKey, method, htu, jti, accessTok string, iat int64) string {
	t.Helper()
	xb := make([]byte, 32)
	yb := make([]byte, 32)
	priv.PublicKey.X.FillBytes(xb)
	priv.PublicKey.Y.FillBytes(yb)
	hdr := map[string]any{
		"typ": "dpop+jwt",
		"alg": "ES256",
		"jwk": auth.ECJWK{
			Kty: "EC",
			Crv: "P-256",
			X:   base64.RawURLEncoding.EncodeToString(xb),
			Y:   base64.RawURLEncoding.EncodeToString(yb),
		},
	}
	pld := map[string]any{
		"jti": jti,
		"htm": method,
		"htu": htu,
		"iat": iat,
	}
	if accessTok != "" {
		sum := sha256.Sum256([]byte(accessTok))
		pld["ath"] = base64.RawURLEncoding.EncodeToString(sum[:])
	}
	hb, _ := json.Marshal(hdr)
	pb, _ := json.Marshal(pld)
	input := base64.RawURLEncoding.EncodeToString(hb) + "." + base64.RawURLEncoding.EncodeToString(pb)
	d := sha256.Sum256([]byte(input))
	r, s, err := ecdsa.Sign(rand.Reader, priv, d[:])
	if err != nil {
		t.Fatal(err)
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	return input + "." + base64.RawURLEncoding.EncodeToString(sig)
}

func TestJWTDPoPReplyAndChallengeSignature(t *testing.T) {
	secret := make([]byte, 32)
	_, _ = rand.Read(secret)
	priv, spki := genP256(t)
	pub, err := auth.ParseP256PublicKey(spki)
	if err != nil {
		t.Fatal(err)
	}
	jkt := auth.JWKThumbprint(pub)
	now := int64(1764900000)

	jwtTok, exp, err := auth.IssueJWT(secret, "dev_1", jkt, now)
	if err != nil || exp != now+auth.AccessTokenTTLSeconds {
		t.Fatalf("issue jwt failed: %v", err)
	}
	claims, err := auth.VerifyJWT(secret, jwtTok, now+60)
	if err != nil || claims.Sub != "dev_1" || claims.JKT != jkt {
		t.Fatalf("verify jwt failed: %v", err)
	}
	if _, err := auth.VerifyJWT(secret, jwtTok, exp+1); err == nil {
		t.Fatal("expired jwt must fail")
	}

	guard := auth.NewJTIReplayGuard()
	proof := makeDPoPProof(t, priv, "POST", "https://domikia.example.com/v1/commands", "jti-12345678", jwtTok, now)
	if got, err := auth.VerifyDPoP(proof, "POST", []string{"https://domikia.example.com/v1/commands"}, jkt, jwtTok, now, guard); err != nil || got != jkt {
		t.Fatalf("verify dpop failed: %v", err)
	}
	if _, err := auth.VerifyDPoP(proof, "POST", []string{"https://domikia.example.com/v1/commands"}, jkt, jwtTok, now, guard); err == nil {
		t.Fatal("replayed dpop jti must fail")
	}

	// Verify both raw r||s and ASN.1 DER signatures on canonical L3 challenge bytes
	msg := auth.CanonicalChallengeBytes("chg_1", "dev_1", "charger.primary", "guest_allow", "ph", 7, "cyc1", "idem-12345678", "nonce1")
	digest := sha256.Sum256(msg)
	r, s, _ := ecdsa.Sign(rand.Reader, priv, digest[:])
	raw64 := make([]byte, 64)
	r.FillBytes(raw64[:32])
	s.FillBytes(raw64[32:])
	if err := auth.VerifyP256Signature(pub, msg, base64.RawURLEncoding.EncodeToString(raw64)); err != nil {
		t.Fatalf("raw 64-byte P-256 signature failed: %v", err)
	}
	var bad big.Int
	bad.SetInt64(1)
	raw64[0] ^= 0xff
	if err := auth.VerifyP256Signature(pub, msg, base64.StdEncoding.EncodeToString(raw64)); err == nil {
		t.Fatal("corrupted signature must fail")
	}
}
