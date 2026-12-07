package store

import (
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

var (
	ErrNotFound                  = errors.New("not found")
	ErrPairingInvalid            = errors.New("pairing code invalid or expired")
	ErrDeviceRevoked             = errors.New("device revoked")
	ErrSessionRevoked            = errors.New("session revoked")
	ErrTokenInvalid              = errors.New("refresh token invalid or expired")
	ErrTokenReuse                = errors.New("refresh token reuse detected")
	ErrChallengeInvalid          = errors.New("challenge invalid, expired, or mismatched")
	ErrIdempotencyConflict       = errors.New("idempotency key reused with different payload")
	ErrActionKeyConflict         = errors.New("action key version conflict")
	ErrActionKeyChallengeInvalid = errors.New("action key rotation challenge invalid, expired, or mismatched")
	ErrBiometricNotApproved      = errors.New("biometric_v2 not approved by admin")
	ErrForbidden                 = errors.New("forbidden")
	ErrRuleConflict              = errors.New("automation rule conflict")
	ErrRuleLimit                 = errors.New("automation rule limit reached")
	ErrRuleExists                = errors.New("automation rule already exists")
	ErrTooManyChallenges         = errors.New("too many pending challenges for device")
)

type Device struct {
	ID                string `json:"deviceId"`
	Name              string `json:"name"`
	Platform          string `json:"platform"`
	SessionPubB64     string `json:"-"`
	ActionPubB64      string `json:"-"`
	ActionKeyVersion  int    `json:"actionKeyVersion"`
	ActionKeyPolicy   string `json:"actionKeyPolicy"`
	BiometricApproved bool   `json:"biometricApproved"`
	SessionJKT        string `json:"sessionJkt"`
	CreatedAt         int64  `json:"createdAt"`
	LastSeenAt        int64  `json:"lastSeenAt"`
	RevokedAt         int64  `json:"revokedAt,omitempty"`
}

type ActionKeyChallengeRecord struct {
	ID            string
	DeviceID      string
	NewActionPub  string
	NewPubHash    string
	OldKeyVersion int
	Nonce         string
	ExpiresAt     int64
}

type CommandRecord struct {
	CommandID      string `json:"commandId"`
	DeviceID       string `json:"-"`
	IdempotencyKey string `json:"-"`
	PayloadHash    string `json:"-"`
	ResourceID     string `json:"resourceId"`
	ActionID       string `json:"actionId"`
	ParamsJSON     string `json:"-"`
	SecurityLevel  string `json:"securityLevel"`
	Status         string `json:"status"`
	Message        string `json:"message"`
	ControlRev     int64  `json:"controlRev"`
	CreatedAt      int64  `json:"createdAt"`
	UpdatedAt      int64  `json:"updatedAt"`
}

type ChallengeRecord struct {
	ID                 string
	DeviceID           string
	ResourceID         string
	ActionID           string
	ParamsHash         string
	ExpectedControlRev int64
	PlugCycleID        string
	IdempotencyKey     string
	Nonce              string
	ExpiresAt          int64
}

type MeterMonthRecord struct {
	Alias       string  `json:"alias"`
	Month       string  `json:"month"`
	MeterWh     int64   `json:"meterWh"`
	ChargerWh   int64   `json:"chargerWh"`
	ExternalWh  int64   `json:"externalWh"`
	CostCents   int64   `json:"costCents"`
	Adjusted    bool    `json:"adjusted"`
	UpdatedAt   int64   `json:"updatedAt"`
	LossWh      int64   `json:"lossWh"`
	PendingWh   int64   `json:"pendingWh"`
	StatusKind  string  `json:"statusKind"`
	HomeSharePc float64 `json:"homeSharePct"`
}

type AutomationRule struct {
	ID              string `json:"id"`
	RuleUID         string `json:"-"`
	OwnerDeviceID   string `json:"ownerDeviceId,omitempty"`
	Name            string `json:"name"`
	Description     string `json:"description"`
	Category        string `json:"category"`
	Enabled         bool   `json:"enabled"`
	TriggerJSON     string `json:"triggerJson"`
	ConditionsJSON  string `json:"conditionsJson"`
	ActionsJSON     string `json:"actionsJson"`
	CooldownSec     int64  `json:"cooldownSec"`
	LastTriggeredAt int64  `json:"lastTriggeredAt"`
	LastStatus      string `json:"lastStatus"`
	LastMessage     string `json:"lastMessage"`
	Version         int64  `json:"version"`
	CreatedAt       int64  `json:"createdAt"`
	UpdatedAt       int64  `json:"updatedAt"`
}

type AutomationRun struct {
	ID            int64  `json:"id"`
	RuleID        string `json:"ruleId"`
	RuleName      string `json:"ruleName"`
	TriggerSource string `json:"triggerSource"`
	Status        string `json:"status"`
	Summary       string `json:"summary"`
	ExecutedAt    int64  `json:"executedAt"`
}

// Store encapsulates WAL SQLite persistence with atomic transactions.
type Store struct {
	db *sql.DB
}

// Open initializes SQLite with WAL mode, strict permissions, and required schema.
func Open(path string) (*Store, error) {
	if path != ":memory:" {
		if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
			return nil, fmt.Errorf("mkdir db dir: %w", err)
		}
		f, err := os.OpenFile(path, os.O_RDWR|os.O_CREATE, 0o600)
		if err != nil {
			return nil, fmt.Errorf("create sqlite file: %w", err)
		}
		_ = f.Close()
		if err := os.Chmod(path, 0o600); err != nil {
			return nil, fmt.Errorf("chmod sqlite file: %w", err)
		}
	}
	dsn := path
	if path != ":memory:" {
		dsn = path + "?_pragma=journal_mode(WAL)&_pragma=busy_timeout(5000)&_pragma=foreign_keys(ON)&_pragma=synchronous(NORMAL)"
	} else {
		dsn = "file::memory:?cache=shared&_pragma=busy_timeout(5000)&_pragma=foreign_keys(ON)"
	}
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, fmt.Errorf("open sqlite: %w", err)
	}
	db.SetMaxOpenConns(1)
	st := &Store{db: db}
	if err := st.migrate(); err != nil {
		_ = db.Close()
		return nil, err
	}
	if path != ":memory:" {
		_ = os.Chmod(path, 0o600)
	}
	return st, nil
}

func (s *Store) Close() error {
	return s.db.Close()
}

func (s *Store) migrate() error {
	const ddl = `
CREATE TABLE IF NOT EXISTS pairing_codes (
	code_hash TEXT PRIMARY KEY,
	device_name TEXT NOT NULL,
	allow_biometric_v2 INTEGER NOT NULL DEFAULT 0,
	expires_at INTEGER NOT NULL,
	used_at INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS devices (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	platform TEXT NOT NULL,
	session_pub TEXT NOT NULL,
	action_pub TEXT NOT NULL,
	action_key_version INTEGER NOT NULL DEFAULT 1,
	action_key_policy TEXT NOT NULL DEFAULT 'legacy',
	bio_approved INTEGER NOT NULL DEFAULT 0,
	session_jkt TEXT NOT NULL,
	created_at INTEGER NOT NULL,
	last_seen_at INTEGER NOT NULL,
	revoked_at INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS action_key_challenges (
	id TEXT PRIMARY KEY,
	device_id TEXT NOT NULL REFERENCES devices(id),
	new_action_pub TEXT NOT NULL,
	new_pub_hash TEXT NOT NULL,
	old_key_version INTEGER NOT NULL,
	nonce TEXT NOT NULL,
	expires_at INTEGER NOT NULL,
	consumed_at INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS refresh_tokens (
	token_hash TEXT PRIMARY KEY,
	family_id TEXT NOT NULL,
	device_id TEXT NOT NULL REFERENCES devices(id),
	expires_at INTEGER NOT NULL,
	consumed_at INTEGER NOT NULL DEFAULT 0,
	revoked_at INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_refresh_family ON refresh_tokens(family_id);
CREATE TABLE IF NOT EXISTS challenges (
	id TEXT PRIMARY KEY,
	device_id TEXT NOT NULL REFERENCES devices(id),
	resource_id TEXT NOT NULL,
	action_id TEXT NOT NULL,
	params_hash TEXT NOT NULL,
	expected_control_rev INTEGER NOT NULL,
	plug_cycle_id TEXT NOT NULL,
	idempotency_key TEXT NOT NULL,
	nonce TEXT NOT NULL,
	expires_at INTEGER NOT NULL,
	consumed_at INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS commands (
	command_id TEXT PRIMARY KEY,
	device_id TEXT NOT NULL REFERENCES devices(id),
	idempotency_key TEXT NOT NULL,
	payload_hash TEXT NOT NULL,
	resource_id TEXT NOT NULL,
	action_id TEXT NOT NULL,
	params_json TEXT NOT NULL,
	security_level TEXT NOT NULL,
	status TEXT NOT NULL,
	message TEXT NOT NULL,
	control_rev INTEGER NOT NULL,
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL,
	UNIQUE(device_id, idempotency_key)
);
CREATE TABLE IF NOT EXISTS audit_log (
	id INTEGER PRIMARY KEY AUTOINCREMENT,
	ts INTEGER NOT NULL,
	device_id TEXT NOT NULL,
	resource_id TEXT NOT NULL,
	action_id TEXT NOT NULL,
	security_level TEXT NOT NULL,
	decision TEXT NOT NULL,
	reason TEXT NOT NULL,
	command_id TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS meter_monthly (
	meter_alias TEXT NOT NULL,
	month TEXT NOT NULL,
	meter_wh INTEGER NOT NULL,
	charger_wh INTEGER NOT NULL,
	external_wh INTEGER NOT NULL,
	cost_cents INTEGER NOT NULL,
	adjusted INTEGER NOT NULL DEFAULT 0,
	loss_wh INTEGER NOT NULL DEFAULT 0,
	pending_wh INTEGER NOT NULL DEFAULT 0,
	status_kind TEXT NOT NULL DEFAULT 'normal',
	home_share_pct REAL NOT NULL DEFAULT 0,
	updated_at INTEGER NOT NULL,
	PRIMARY KEY (meter_alias, month)
);
CREATE TABLE IF NOT EXISTS automations (
	id TEXT PRIMARY KEY,
	rule_uid TEXT NOT NULL DEFAULT '',
	owner_device_id TEXT NOT NULL DEFAULT '',
	name TEXT NOT NULL,
	description TEXT NOT NULL DEFAULT '',
	category TEXT NOT NULL DEFAULT 'linkage',
	enabled INTEGER NOT NULL DEFAULT 0,
	trigger_json TEXT NOT NULL,
	conditions_json TEXT NOT NULL DEFAULT '[]',
	actions_json TEXT NOT NULL,
	cooldown_sec INTEGER NOT NULL DEFAULT 1800,
	last_triggered_at INTEGER NOT NULL DEFAULT 0,
	last_status TEXT NOT NULL DEFAULT '',
	last_message TEXT NOT NULL DEFAULT '',
	version INTEGER NOT NULL DEFAULT 1,
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS automation_runs (
	id INTEGER PRIMARY KEY AUTOINCREMENT,
	rule_id TEXT NOT NULL REFERENCES automations(id) ON DELETE CASCADE,
	rule_name TEXT NOT NULL,
	trigger_source TEXT NOT NULL,
	status TEXT NOT NULL,
	summary TEXT NOT NULL,
	executed_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_automation_runs_ts ON automation_runs(executed_at DESC);`
	if _, err := s.db.Exec(ddl); err != nil {
		return fmt.Errorf("migrate sqlite: %w", err)
	}
	if err := s.ensureDeviceActionKeyColumns(); err != nil {
		return err
	}
	if err := s.ensureAutomationsVersionColumn(); err != nil {
		return err
	}
	return s.ensurePairingCodePolicyColumn()
}

func (s *Store) ensurePairingCodePolicyColumn() error {
	rows, err := s.db.Query(`PRAGMA table_info(pairing_codes)`)
	if err != nil {
		return fmt.Errorf("inspect pairing_codes schema: %w", err)
	}
	cols := make(map[string]bool)
	for rows.Next() {
		var cid int
		var name, ctype string
		var notnull, pk int
		var dflt sql.NullString
		if err := rows.Scan(&cid, &name, &ctype, &notnull, &dflt, &pk); err == nil {
			cols[name] = true
		}
	}
	_ = rows.Close()
	if !cols["allow_biometric_v2"] {
		if _, err := s.db.Exec(`ALTER TABLE pairing_codes ADD COLUMN allow_biometric_v2 INTEGER NOT NULL DEFAULT 0`); err != nil {
			return fmt.Errorf("add pairing_codes.allow_biometric_v2: %w", err)
		}
	}
	return nil
}

func (s *Store) ensureAutomationsVersionColumn() error {
	rows, err := s.db.Query(`PRAGMA table_info(automations)`)
	if err != nil {
		return err
	}
	cols := make(map[string]bool)
	for rows.Next() {
		var cid int
		var name, ctype string
		var notnull, pk int
		var dflt sql.NullString
		if err := rows.Scan(&cid, &name, &ctype, &notnull, &dflt, &pk); err == nil {
			cols[name] = true
		}
	}
	_ = rows.Close()
	if !cols["version"] {
		if _, err := s.db.Exec(`ALTER TABLE automations ADD COLUMN version INTEGER NOT NULL DEFAULT 1`); err != nil {
			return fmt.Errorf("add automations.version: %w", err)
		}
	}
	if !cols["owner_device_id"] {
		if _, err := s.db.Exec(`ALTER TABLE automations ADD COLUMN owner_device_id TEXT NOT NULL DEFAULT ''`); err != nil {
			return fmt.Errorf("add automations.owner_device_id: %w", err)
		}
	}
	if !cols["rule_uid"] {
		if _, err := s.db.Exec(`ALTER TABLE automations ADD COLUMN rule_uid TEXT NOT NULL DEFAULT ''`); err != nil {
			return fmt.Errorf("add automations.rule_uid: %w", err)
		}
	}
	missingRows, err := s.db.Query(`SELECT id FROM automations WHERE rule_uid = ''`)
	if err != nil {
		return fmt.Errorf("query missing rule_uid: %w", err)
	}
	var missingIDs []string
	for missingRows.Next() {
		var rid string
		if err := missingRows.Scan(&rid); err == nil {
			missingIDs = append(missingIDs, rid)
		}
	}
	_ = missingRows.Close()
	for _, rid := range missingIDs {
		if _, err := s.db.Exec(`UPDATE automations SET rule_uid = ? WHERE id = ? AND rule_uid = ''`, "ruid_"+randomHex(12), rid); err != nil {
			return fmt.Errorf("backfill automations.rule_uid: %w", err)
		}
	}
	return nil
}

func (s *Store) ensureDeviceActionKeyColumns() error {
	rows, err := s.db.Query(`PRAGMA table_info(devices)`)
	if err != nil {
		return fmt.Errorf("inspect devices schema: %w", err)
	}
	cols := make(map[string]bool)
	for rows.Next() {
		var cid int
		var name, ctype string
		var notnull, pk int
		var dflt sql.NullString
		if err := rows.Scan(&cid, &name, &ctype, &notnull, &dflt, &pk); err != nil {
			_ = rows.Close()
			return fmt.Errorf("scan devices pragma: %w", err)
		}
		cols[name] = true
	}
	if err := rows.Err(); err != nil {
		_ = rows.Close()
		return err
	}
	_ = rows.Close()

	if !cols["action_key_version"] {
		if _, err := s.db.Exec(`ALTER TABLE devices ADD COLUMN action_key_version INTEGER NOT NULL DEFAULT 1`); err != nil {
			return fmt.Errorf("add action_key_version: %w", err)
		}
	}
	if !cols["action_key_policy"] {
		if _, err := s.db.Exec(`ALTER TABLE devices ADD COLUMN action_key_policy TEXT NOT NULL DEFAULT 'legacy'`); err != nil {
			return fmt.Errorf("add action_key_policy: %w", err)
		}
	}
	if !cols["bio_approved"] {
		if _, err := s.db.Exec(`ALTER TABLE devices ADD COLUMN bio_approved INTEGER NOT NULL DEFAULT 0`); err != nil {
			return fmt.Errorf("add bio_approved: %w", err)
		}
		if _, err := s.db.Exec(`UPDATE devices SET action_key_policy = 'legacy' WHERE bio_approved = 0 AND action_key_policy != 'legacy'`); err != nil {
			return fmt.Errorf("downgrade unverified bio_approved rows: %w", err)
		}
	}
	return nil
}

func randomHex(nBytes int) string {
	b := make([]byte, nBytes)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func sha256Hex(s string) string {
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:])
}

// HasActivePairingCode reports whether code matches an unconsumed, non-expired pairing secret.
func (s *Store) HasActivePairingCode(code string, now int64) (bool, error) {
	if strings.TrimSpace(code) == "" {
		return false, nil
	}
	var exp, used int64
	err := s.db.QueryRow(
		`SELECT expires_at, used_at FROM pairing_codes WHERE code_hash = ?`,
		sha256Hex(code),
	).Scan(&exp, &used)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return used == 0 && exp >= now, nil
}

// CreatePairingCode generates a short-lived one-time pairing secret defaulting to legacy action-key policy.
func (s *Store) CreatePairingCode(deviceName string, ttl time.Duration, now int64) (string, int64, error) {
	return s.CreatePairingCodeWithOptions(deviceName, ttl, false, now)
}

// CreatePairingCodeWithOptions generates a short-lived one-time pairing secret stored only as SHA-256 hash.
func (s *Store) CreatePairingCodeWithOptions(deviceName string, ttl time.Duration, allowBiometricV2 bool, now int64) (string, int64, error) {
	if ttl <= 0 {
		ttl = 5 * time.Minute
	}
	rawCode := randomHex(12)
	exp := now + int64(ttl.Seconds())
	allowBio := 0
	if allowBiometricV2 {
		allowBio = 1
	}
	_, err := s.db.Exec(
		`INSERT INTO pairing_codes (code_hash, device_name, allow_biometric_v2, expires_at, used_at) VALUES (?, ?, ?, ?, 0)`,
		sha256Hex(rawCode), deviceName, allowBio, exp,
	)
	if err != nil {
		return "", 0, err
	}
	return rawCode, exp, nil
}

// RedeemPairingCode consumes a pairing code and inserts a legacy-policy device atomically.
func (s *Store) RedeemPairingCode(code, platform, name, sessionPub, actionPub, sessionJKT string, now int64) (Device, error) {
	return s.RedeemPairingCodeWithPolicy(code, platform, name, sessionPub, actionPub, sessionJKT, "legacy", now)
}

// RedeemPairingCodeWithPolicy consumes a pairing code and enforces admin-approved biometric_v2 eligibility.
func (s *Store) RedeemPairingCodeWithPolicy(code, platform, name, sessionPub, actionPub, sessionJKT, actionKeyPolicy string, now int64) (Device, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return Device{}, err
	}
	defer func() { _ = tx.Rollback() }()

	codeHash := sha256Hex(code)
	var defName string
	var allowBio int
	var exp, used int64
	err = tx.QueryRow(
		`SELECT device_name, allow_biometric_v2, expires_at, used_at FROM pairing_codes WHERE code_hash = ?`,
		codeHash,
	).Scan(&defName, &allowBio, &exp, &used)
	if errors.Is(err, sql.ErrNoRows) || used > 0 || exp < now {
		return Device{}, ErrPairingInvalid
	}
	if err != nil {
		return Device{}, err
	}
	if actionKeyPolicy == "biometric_v2" && allowBio == 1 {
		actionKeyPolicy = "biometric_v2"
	} else {
		actionKeyPolicy = "legacy"
	}

	res, err := tx.Exec(
		`UPDATE pairing_codes SET used_at = ? WHERE code_hash = ? AND used_at = 0`,
		now, codeHash,
	)
	if err != nil {
		return Device{}, err
	}
	if rows, _ := res.RowsAffected(); rows != 1 {
		return Device{}, ErrPairingInvalid
	}

	if name == "" {
		name = defName
	}
	dev := Device{
		ID:                "dev_" + randomHex(8),
		Name:              name,
		Platform:          platform,
		SessionPubB64:     sessionPub,
		ActionPubB64:      actionPub,
		ActionKeyVersion:  1,
		ActionKeyPolicy:   actionKeyPolicy,
		BiometricApproved: allowBio == 1,
		SessionJKT:        sessionJKT,
		CreatedAt:         now,
		LastSeenAt:        now,
	}
	_, err = tx.Exec(
		`INSERT INTO devices (id, name, platform, session_pub, action_pub, action_key_version, action_key_policy, bio_approved, session_jkt, created_at, last_seen_at, revoked_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)`,
		dev.ID, dev.Name, dev.Platform, dev.SessionPubB64, dev.ActionPubB64, dev.ActionKeyVersion, dev.ActionKeyPolicy, allowBio, dev.SessionJKT, dev.CreatedAt, dev.LastSeenAt,
	)
	if err != nil {
		return Device{}, err
	}
	if err := tx.Commit(); err != nil {
		return Device{}, err
	}
	return dev, nil
}

func (s *Store) GetActiveDevice(deviceID string) (Device, error) {
	var dev Device
	var bioApproved int
	err := s.db.QueryRow(
		`SELECT id, name, platform, session_pub, action_pub, action_key_version, action_key_policy, bio_approved, session_jkt, created_at, last_seen_at, revoked_at
		 FROM devices WHERE id = ?`, deviceID,
	).Scan(&dev.ID, &dev.Name, &dev.Platform, &dev.SessionPubB64, &dev.ActionPubB64, &dev.ActionKeyVersion, &dev.ActionKeyPolicy, &bioApproved, &dev.SessionJKT, &dev.CreatedAt, &dev.LastSeenAt, &dev.RevokedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return Device{}, ErrNotFound
	}
	if err != nil {
		return Device{}, err
	}
	if dev.RevokedAt > 0 {
		return Device{}, ErrDeviceRevoked
	}
	dev.BiometricApproved = bioApproved == 1
	return dev, nil
}

func (s *Store) ListDevices() ([]Device, error) {
	rows, err := s.db.Query(
		`SELECT id, name, platform, action_key_version, action_key_policy, bio_approved, session_jkt, created_at, last_seen_at, revoked_at FROM devices ORDER BY created_at DESC`,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]Device, 0)
	for rows.Next() {
		var d Device
		var bioApproved int
		if err := rows.Scan(&d.ID, &d.Name, &d.Platform, &d.ActionKeyVersion, &d.ActionKeyPolicy, &bioApproved, &d.SessionJKT, &d.CreatedAt, &d.LastSeenAt, &d.RevokedAt); err != nil {
			return nil, err
		}
		d.BiometricApproved = bioApproved == 1
		out = append(out, d)
	}
	return out, rows.Err()
}

// ApproveDeviceBiometric grants explicit admin approval for a device to enroll/rotate to L3 biometric_v2 keys.
func (s *Store) ApproveDeviceBiometric(deviceID string, now int64) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	var revokedAt int64
	err = tx.QueryRow(`SELECT revoked_at FROM devices WHERE id = ?`, deviceID).Scan(&revokedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if revokedAt > 0 {
		return ErrDeviceRevoked
	}
	res, err := tx.Exec(`UPDATE devices SET bio_approved = 1, last_seen_at = ? WHERE id = ? AND revoked_at = 0`, now, deviceID)
	if err != nil {
		return err
	}
	if rows, _ := res.RowsAffected(); rows != 1 {
		return ErrNotFound
	}
	if _, err := tx.Exec(
		`INSERT INTO audit_log (ts, device_id, resource_id, action_id, security_level, decision, reason, command_id)
		 VALUES (?, ?, 'device.security', 'approve_biometric', 'L3', 'confirmed', 'admin_approved', '')`,
		now, deviceID,
	); err != nil {
		return err
	}
	return tx.Commit()
}

// RevokeDevice disables a device and invalidates all its refresh tokens atomically.
func (s *Store) RevokeDevice(deviceID string, now int64) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	res, err := tx.Exec(`UPDATE devices SET revoked_at = ? WHERE id = ?`, now, deviceID)
	if err != nil {
		return err
	}
	if rows, _ := res.RowsAffected(); rows == 0 {
		return ErrNotFound
	}
	if _, err := tx.Exec(`UPDATE refresh_tokens SET revoked_at = ? WHERE device_id = ? AND revoked_at = 0`, now, deviceID); err != nil {
		return err
	}
	if _, err := tx.Exec(`UPDATE automations SET enabled = 0, version = version + 1, updated_at = ? WHERE owner_device_id = ? AND enabled = 1`, now, deviceID); err != nil {
		return err
	}
	return tx.Commit()
}

// IssueRefreshToken inserts a fresh refresh token belonging to the given token family.
func (s *Store) IssueRefreshToken(deviceID, familyID string, ttl time.Duration, now int64) (string, string, int64, error) {
	if familyID == "" {
		familyID = "fam_" + randomHex(8)
	}
	if ttl <= 0 {
		ttl = 30 * 24 * time.Hour
	}
	raw := "rt_" + randomHex(24)
	exp := now + int64(ttl.Seconds())
	_, err := s.db.Exec(
		`INSERT INTO refresh_tokens (token_hash, family_id, device_id, expires_at, consumed_at, revoked_at) VALUES (?, ?, ?, ?, 0, 0)`,
		sha256Hex(raw), familyID, deviceID, exp,
	)
	if err != nil {
		return "", "", 0, err
	}
	return raw, familyID, exp, nil
}

// RotateRefreshToken enforces single-use token rotation, verifies DPoP key ownership BEFORE rotating, and returns device, next token, and family ID.
func (s *Store) RotateRefreshToken(rawToken string, ttl time.Duration, now int64, verifyDPoP func(dev Device) error) (Device, string, string, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return Device{}, "", "", err
	}
	defer func() { _ = tx.Rollback() }()

	h := sha256Hex(rawToken)
	var famID, devID string
	var exp, consumed, revoked int64
	err = tx.QueryRow(
		`SELECT family_id, device_id, expires_at, consumed_at, revoked_at FROM refresh_tokens WHERE token_hash = ?`,
		h,
	).Scan(&famID, &devID, &exp, &consumed, &revoked)
	if errors.Is(err, sql.ErrNoRows) {
		return Device{}, "", "", ErrTokenInvalid
	}
	if err != nil {
		return Device{}, "", "", err
	}
	var dev Device
	var bioApproved int
	err = tx.QueryRow(
		`SELECT id, name, platform, session_pub, action_pub, action_key_version, action_key_policy, bio_approved, session_jkt, created_at, last_seen_at, revoked_at FROM devices WHERE id = ?`,
		devID,
	).Scan(&dev.ID, &dev.Name, &dev.Platform, &dev.SessionPubB64, &dev.ActionPubB64, &dev.ActionKeyVersion, &dev.ActionKeyPolicy, &bioApproved, &dev.SessionJKT, &dev.CreatedAt, &dev.LastSeenAt, &dev.RevokedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return Device{}, "", "", ErrTokenInvalid
	}
	if err != nil {
		return Device{}, "", "", err
	}
	dev.BiometricApproved = bioApproved == 1
	if dev.RevokedAt > 0 {
		return dev, "", famID, ErrDeviceRevoked
	}
	if verifyDPoP != nil {
		if dpopErr := verifyDPoP(dev); dpopErr != nil {
			return Device{}, "", "", ErrTokenInvalid
		}
	}
	if consumed > 0 {
		if _, rErr := tx.Exec(`UPDATE refresh_tokens SET revoked_at = ? WHERE family_id = ? AND revoked_at = 0`, now, famID); rErr != nil {
			return dev, "", famID, rErr
		}
		if _, aErr := tx.Exec(`UPDATE automations SET enabled = 0, version = version + 1, updated_at = ? WHERE owner_device_id = ? AND enabled = 1`, now, dev.ID); aErr != nil {
			return dev, "", famID, aErr
		}
		if cErr := tx.Commit(); cErr != nil {
			return dev, "", famID, cErr
		}
		return dev, "", famID, ErrTokenReuse
	}
	if revoked > 0 || exp < now {
		return dev, "", famID, ErrTokenInvalid
	}

	res, err := tx.Exec(`UPDATE refresh_tokens SET consumed_at = ? WHERE token_hash = ? AND consumed_at = 0 AND revoked_at = 0`, now, h)
	if err != nil {
		return dev, "", famID, err
	}
	if rows, _ := res.RowsAffected(); rows != 1 {
		_, _ = tx.Exec(`UPDATE refresh_tokens SET revoked_at = ? WHERE family_id = ? AND revoked_at = 0`, now, famID)
		_, _ = tx.Exec(`UPDATE automations SET enabled = 0, version = version + 1, updated_at = ? WHERE owner_device_id = ? AND enabled = 1`, now, dev.ID)
		_ = tx.Commit()
		return dev, "", famID, ErrTokenReuse
	}

	nextRaw := "rt_" + randomHex(24)
	if ttl <= 0 {
		ttl = 30 * 24 * time.Hour
	}
	_, err = tx.Exec(
		`INSERT INTO refresh_tokens (token_hash, family_id, device_id, expires_at, consumed_at, revoked_at) VALUES (?, ?, ?, ?, 0, 0)`,
		sha256Hex(nextRaw), famID, dev.ID, now+int64(ttl.Seconds()),
	)
	if err != nil {
		return dev, "", famID, err
	}
	if _, err := tx.Exec(`UPDATE devices SET last_seen_at = ? WHERE id = ?`, now, dev.ID); err != nil {
		return dev, "", famID, err
	}
	if err := tx.Commit(); err != nil {
		return dev, "", famID, err
	}
	return dev, nextRaw, famID, nil
}

// HasUnrevokedRefreshToken checks whether rawToken matches an unrevoked, unexpired refresh token without starting a write transaction.
func (s *Store) HasUnrevokedRefreshToken(rawToken string, now int64) (bool, error) {
	if strings.TrimSpace(rawToken) == "" {
		return false, nil
	}
	var one int
	err := s.db.QueryRow(
		`SELECT 1 FROM refresh_tokens WHERE token_hash = ? AND revoked_at = 0 AND expires_at >= ? LIMIT 1`,
		sha256Hex(rawToken), now,
	).Scan(&one)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return true, nil
}

func verifyActiveSessionTx(tx *sql.Tx, deviceID, sessionFamilyID string, now int64) error {
	if sessionFamilyID == "" {
		return nil
	}
	if deviceID == "" {
		return ErrSessionRevoked
	}
	var devRevoked int64
	err := tx.QueryRow(`SELECT revoked_at FROM devices WHERE id = ?`, deviceID).Scan(&devRevoked)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && devRevoked > 0) {
		return ErrDeviceRevoked
	}
	if err != nil {
		return err
	}
	var revokedCount, activeCount int
	if err := tx.QueryRow(
		`SELECT
			COALESCE(SUM(CASE WHEN revoked_at > 0 THEN 1 ELSE 0 END), 0),
			COALESCE(SUM(CASE WHEN revoked_at = 0 AND consumed_at = 0 AND expires_at >= ? THEN 1 ELSE 0 END), 0)
		FROM refresh_tokens
		WHERE device_id = ? AND family_id = ?`,
		now, deviceID, sessionFamilyID,
	).Scan(&revokedCount, &activeCount); err != nil {
		return err
	}
	if revokedCount > 0 || activeCount == 0 {
		return ErrSessionRevoked
	}
	return nil
}

// IsSessionFamilyActive verifies that the device is active and its refresh-token family has not been revoked or expired.
func (s *Store) IsSessionFamilyActive(deviceID, familyID string, now int64) (bool, error) {
	if deviceID == "" || familyID == "" {
		return false, nil
	}
	var devRevoked int64
	err := s.db.QueryRow(`SELECT revoked_at FROM devices WHERE id = ?`, deviceID).Scan(&devRevoked)
	if errors.Is(err, sql.ErrNoRows) || (err == nil && devRevoked > 0) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	var revokedCount, activeCount int
	err = s.db.QueryRow(
		`SELECT
			COALESCE(SUM(CASE WHEN revoked_at > 0 THEN 1 ELSE 0 END), 0),
			COALESCE(SUM(CASE WHEN revoked_at = 0 AND consumed_at = 0 AND expires_at >= ? THEN 1 ELSE 0 END), 0)
		FROM refresh_tokens
		WHERE device_id = ? AND family_id = ?`,
		now, deviceID, familyID,
	).Scan(&revokedCount, &activeCount)
	if err != nil {
		return false, err
	}
	return revokedCount == 0 && activeCount > 0, nil
}

// CreateChallenge persists a single-use L3 signing challenge bound to payload & precondition.
func (s *Store) CreateChallenge(deviceID, resourceID, actionID, paramsHash string, expectedControlRev int64, plugCycleID, idemKey string, now int64) (ChallengeRecord, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return ChallengeRecord{}, err
	}
	defer func() { _ = tx.Rollback() }()

	_, _ = tx.Exec(`DELETE FROM challenges WHERE expires_at < ? OR (consumed_at > 0 AND consumed_at < ?)`, now-300, now-3600)
	var pending int
	if err := tx.QueryRow(`SELECT COUNT(*) FROM challenges WHERE device_id = ? AND consumed_at = 0 AND expires_at >= ?`, deviceID, now).Scan(&pending); err != nil {
		return ChallengeRecord{}, err
	}
	if pending >= 16 {
		return ChallengeRecord{}, ErrTooManyChallenges
	}

	ch := ChallengeRecord{
		ID:                 "chg_" + randomHex(12),
		DeviceID:           deviceID,
		ResourceID:         resourceID,
		ActionID:           actionID,
		ParamsHash:         paramsHash,
		ExpectedControlRev: expectedControlRev,
		PlugCycleID:        plugCycleID,
		IdempotencyKey:     idemKey,
		Nonce:              randomHex(16),
		ExpiresAt:          now + 60,
	}
	if _, err := tx.Exec(
		`INSERT INTO challenges (id, device_id, resource_id, action_id, params_hash, expected_control_rev, plug_cycle_id, idempotency_key, nonce, expires_at, consumed_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)`,
		ch.ID, ch.DeviceID, ch.ResourceID, ch.ActionID, ch.ParamsHash, ch.ExpectedControlRev, ch.PlugCycleID, ch.IdempotencyKey, ch.Nonce, ch.ExpiresAt,
	); err != nil {
		return ChallengeRecord{}, err
	}
	if err := tx.Commit(); err != nil {
		return ChallengeRecord{}, err
	}
	return ch, nil
}

// CreateActionKeyChallenge persists a single-use action-key rotation challenge isolated from L3 command challenges.
func (s *Store) CreateActionKeyChallenge(deviceID, newActionPub, newPubHash string, oldKeyVersion int, now int64) (ActionKeyChallengeRecord, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return ActionKeyChallengeRecord{}, err
	}
	defer func() { _ = tx.Rollback() }()

	_, _ = tx.Exec(`DELETE FROM action_key_challenges WHERE expires_at < ? OR (consumed_at > 0 AND consumed_at < ?)`, now-300, now-3600)
	var pending int
	if err := tx.QueryRow(`SELECT COUNT(*) FROM action_key_challenges WHERE device_id = ? AND consumed_at = 0 AND expires_at >= ?`, deviceID, now).Scan(&pending); err != nil {
		return ActionKeyChallengeRecord{}, err
	}
	if pending >= 16 {
		return ActionKeyChallengeRecord{}, ErrTooManyChallenges
	}

	ch := ActionKeyChallengeRecord{
		ID:            "akc_" + randomHex(12),
		DeviceID:      deviceID,
		NewActionPub:  newActionPub,
		NewPubHash:    newPubHash,
		OldKeyVersion: oldKeyVersion,
		Nonce:         randomHex(16),
		ExpiresAt:     now + 60,
	}
	if _, err := tx.Exec(
		`INSERT INTO action_key_challenges (id, device_id, new_action_pub, new_pub_hash, old_key_version, nonce, expires_at, consumed_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, 0)`,
		ch.ID, ch.DeviceID, ch.NewActionPub, ch.NewPubHash, ch.OldKeyVersion, ch.Nonce, ch.ExpiresAt,
	); err != nil {
		return ActionKeyChallengeRecord{}, err
	}
	if err := tx.Commit(); err != nil {
		return ActionKeyChallengeRecord{}, err
	}
	return ch, nil
}

// RotateActionKey consumes a rotation challenge, verifies dual-key signatures, CAS-updates the action key, invalidates pending L3 challenges, and writes an audit record.
func (s *Store) RotateActionKey(
	deviceID, challengeID, newActionPub, newPolicy string,
	now int64,
	verifySigs func(dev Device, ch ActionKeyChallengeRecord) error,
) (Device, error) {
	return s.RotateActionKeyWithSession(deviceID, "", challengeID, newActionPub, newPolicy, now, verifySigs)
}

func (s *Store) RotateActionKeyWithSession(
	deviceID, sessionFamilyID, challengeID, newActionPub, newPolicy string,
	now int64,
	verifySigs func(dev Device, ch ActionKeyChallengeRecord) error,
) (Device, error) {
	if newPolicy != "biometric_v2" {
		return Device{}, ErrActionKeyChallengeInvalid
	}
	tx, err := s.db.Begin()
	if err != nil {
		return Device{}, err
	}
	defer func() { _ = tx.Rollback() }()

	var dev Device
	var bioApproved int
	err = tx.QueryRow(
		`SELECT id, name, platform, session_pub, action_pub, action_key_version, action_key_policy, bio_approved, session_jkt, created_at, last_seen_at, revoked_at
		 FROM devices WHERE id = ?`, deviceID,
	).Scan(&dev.ID, &dev.Name, &dev.Platform, &dev.SessionPubB64, &dev.ActionPubB64, &dev.ActionKeyVersion, &dev.ActionKeyPolicy, &bioApproved, &dev.SessionJKT, &dev.CreatedAt, &dev.LastSeenAt, &dev.RevokedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return Device{}, ErrNotFound
	}
	if err != nil {
		return Device{}, err
	}
	if dev.RevokedAt > 0 {
		return Device{}, ErrDeviceRevoked
	}
	if err := verifyActiveSessionTx(tx, deviceID, sessionFamilyID, now); err != nil {
		return Device{}, err
	}
	dev.BiometricApproved = bioApproved == 1
	if !dev.BiometricApproved {
		return Device{}, ErrBiometricNotApproved
	}

	var ch ActionKeyChallengeRecord
	var consumedAt int64
	err = tx.QueryRow(
		`SELECT id, device_id, new_action_pub, new_pub_hash, old_key_version, nonce, expires_at, consumed_at
		 FROM action_key_challenges WHERE id = ?`, challengeID,
	).Scan(&ch.ID, &ch.DeviceID, &ch.NewActionPub, &ch.NewPubHash, &ch.OldKeyVersion, &ch.Nonce, &ch.ExpiresAt, &consumedAt)
	if errors.Is(err, sql.ErrNoRows) || consumedAt > 0 || ch.ExpiresAt < now {
		return Device{}, ErrActionKeyChallengeInvalid
	}
	if err != nil {
		return Device{}, err
	}
	if ch.DeviceID != dev.ID || ch.NewActionPub != newActionPub || ch.OldKeyVersion != dev.ActionKeyVersion {
		return Device{}, ErrActionKeyConflict
	}

	if verifySigs == nil {
		return Device{}, ErrActionKeyChallengeInvalid
	}
	if err := verifySigs(dev, ch); err != nil {
		return Device{}, ErrActionKeyChallengeInvalid
	}

	resCh, err := tx.Exec(`UPDATE action_key_challenges SET consumed_at = ? WHERE id = ? AND consumed_at = 0 AND expires_at >= ?`, now, ch.ID, now)
	if err != nil {
		return Device{}, err
	}
	if rows, _ := resCh.RowsAffected(); rows != 1 {
		return Device{}, ErrActionKeyChallengeInvalid
	}

	resDev, err := tx.Exec(
		`UPDATE devices SET action_pub = ?, action_key_version = action_key_version + 1, action_key_policy = ?, last_seen_at = ?
		 WHERE id = ? AND action_key_version = ? AND revoked_at = 0 AND bio_approved = 1`,
		newActionPub, newPolicy, now, dev.ID, dev.ActionKeyVersion,
	)
	if err != nil {
		return Device{}, err
	}
	if rows, _ := resDev.RowsAffected(); rows != 1 {
		return Device{}, ErrActionKeyConflict
	}

	if _, err := tx.Exec(`UPDATE challenges SET consumed_at = ? WHERE device_id = ? AND consumed_at = 0`, now, dev.ID); err != nil {
		return Device{}, err
	}
	if _, err := tx.Exec(
		`INSERT INTO audit_log (ts, device_id, resource_id, action_id, security_level, decision, reason, command_id)
		 VALUES (?, ?, 'device.security', 'action_key_rotate', 'L3', 'confirmed', ?, ?)`,
		now, dev.ID, fmt.Sprintf("v%d->v%d:%s", dev.ActionKeyVersion, dev.ActionKeyVersion+1, newPolicy), ch.ID,
	); err != nil {
		return Device{}, err
	}
	if err := tx.Commit(); err != nil {
		return Device{}, err
	}

	dev.ActionPubB64 = newActionPub
	dev.ActionKeyVersion++
	dev.ActionKeyPolicy = newPolicy
	dev.LastSeenAt = now
	return dev, nil
}

// LookupCommandByIdempotencyKey fetches a pre-existing command record for idempotency check.
func (s *Store) LookupCommandByIdempotencyKey(deviceID, idemKey string) (CommandRecord, bool, error) {
	var existing CommandRecord
	err := s.db.QueryRow(
		`SELECT command_id, device_id, idempotency_key, payload_hash, resource_id, action_id, params_json, security_level, status, message, control_rev, created_at, updated_at
		 FROM commands WHERE device_id = ? AND idempotency_key = ?`,
		deviceID, idemKey,
	).Scan(
		&existing.CommandID, &existing.DeviceID, &existing.IdempotencyKey, &existing.PayloadHash,
		&existing.ResourceID, &existing.ActionID, &existing.ParamsJSON, &existing.SecurityLevel,
		&existing.Status, &existing.Message, &existing.ControlRev, &existing.CreatedAt, &existing.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return CommandRecord{}, false, nil
	}
	if err != nil {
		return CommandRecord{}, false, err
	}
	return existing, true, nil
}

// ConsumeChallengeAndReserveCommand handles idempotency lookup, active-device/family check, optional L3 challenge consumption, and initial command insertion inside one transaction.
func (s *Store) ConsumeChallengeAndReserveCommand(
	cmd CommandRecord,
	challengeID, sessionFamilyID string,
	verifySig func(ch ChallengeRecord) error,
) (CommandRecord, bool, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return CommandRecord{}, false, err
	}
	defer func() { _ = tx.Rollback() }()

	var revokedAt int64
	var actionKeyPolicy string
	if err := tx.QueryRow(`SELECT revoked_at, action_key_policy FROM devices WHERE id = ?`, cmd.DeviceID).Scan(&revokedAt, &actionKeyPolicy); err != nil || revokedAt > 0 {
		return CommandRecord{}, false, ErrDeviceRevoked
	}
	if sessionFamilyID != "" {
		var revokedCount, activeCount int
		if err := tx.QueryRow(
			`SELECT
				COALESCE(SUM(CASE WHEN revoked_at > 0 THEN 1 ELSE 0 END), 0),
				COALESCE(SUM(CASE WHEN revoked_at = 0 AND consumed_at = 0 AND expires_at >= ? THEN 1 ELSE 0 END), 0)
			 FROM refresh_tokens
			 WHERE device_id = ? AND family_id = ?`,
			cmd.CreatedAt, cmd.DeviceID, sessionFamilyID,
		).Scan(&revokedCount, &activeCount); err != nil {
			return CommandRecord{}, false, err
		}
		if revokedCount > 0 || activeCount == 0 {
			return CommandRecord{}, false, ErrSessionRevoked
		}
	}
	if verifySig != nil && actionKeyPolicy != "biometric_v2" {
		return CommandRecord{}, false, ErrActionKeyConflict
	}

	var existing CommandRecord
	err = tx.QueryRow(
		`SELECT command_id, device_id, idempotency_key, payload_hash, resource_id, action_id, params_json, security_level, status, message, control_rev, created_at, updated_at
		 FROM commands WHERE device_id = ? AND idempotency_key = ?`,
		cmd.DeviceID, cmd.IdempotencyKey,
	).Scan(
		&existing.CommandID, &existing.DeviceID, &existing.IdempotencyKey, &existing.PayloadHash,
		&existing.ResourceID, &existing.ActionID, &existing.ParamsJSON, &existing.SecurityLevel,
		&existing.Status, &existing.Message, &existing.ControlRev, &existing.CreatedAt, &existing.UpdatedAt,
	)
	if err == nil {
		if existing.PayloadHash != cmd.PayloadHash {
			return CommandRecord{}, false, ErrIdempotencyConflict
		}
		return existing, true, nil
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return CommandRecord{}, false, err
	}

	if verifySig != nil {
		if challengeID == "" {
			return CommandRecord{}, false, ErrChallengeInvalid
		}
		var ch ChallengeRecord
		var consumedAt int64
		err := tx.QueryRow(
			`SELECT id, device_id, resource_id, action_id, params_hash, expected_control_rev, plug_cycle_id, idempotency_key, nonce, expires_at, consumed_at
			 FROM challenges WHERE id = ?`, challengeID,
		).Scan(&ch.ID, &ch.DeviceID, &ch.ResourceID, &ch.ActionID, &ch.ParamsHash, &ch.ExpectedControlRev, &ch.PlugCycleID, &ch.IdempotencyKey, &ch.Nonce, &ch.ExpiresAt, &consumedAt)
		if errors.Is(err, sql.ErrNoRows) || consumedAt > 0 || ch.ExpiresAt < cmd.CreatedAt {
			return CommandRecord{}, false, ErrChallengeInvalid
		}
		if err != nil {
			return CommandRecord{}, false, err
		}
		if ch.DeviceID != cmd.DeviceID || ch.ResourceID != cmd.ResourceID || ch.ActionID != cmd.ActionID || ch.IdempotencyKey != cmd.IdempotencyKey {
			return CommandRecord{}, false, ErrChallengeInvalid
		}
		if err := verifySig(ch); err != nil {
			return CommandRecord{}, false, ErrChallengeInvalid
		}
		res, err := tx.Exec(`UPDATE challenges SET consumed_at = ? WHERE id = ? AND consumed_at = 0 AND expires_at >= ?`, cmd.CreatedAt, ch.ID, cmd.CreatedAt)
		if err != nil {
			return CommandRecord{}, false, err
		}
		if rows, _ := res.RowsAffected(); rows != 1 {
			return CommandRecord{}, false, ErrChallengeInvalid
		}
	}

	_, err = tx.Exec(
		`INSERT INTO commands (command_id, device_id, idempotency_key, payload_hash, resource_id, action_id, params_json, security_level, status, message, control_rev, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		cmd.CommandID, cmd.DeviceID, cmd.IdempotencyKey, cmd.PayloadHash, cmd.ResourceID, cmd.ActionID,
		cmd.ParamsJSON, cmd.SecurityLevel, cmd.Status, cmd.Message, cmd.ControlRev, cmd.CreatedAt, cmd.UpdatedAt,
	)
	if err != nil {
		return CommandRecord{}, false, err
	}
	if _, err := tx.Exec(
		`INSERT INTO audit_log (ts, device_id, resource_id, action_id, security_level, decision, reason, command_id)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
		cmd.CreatedAt, cmd.DeviceID, cmd.ResourceID, cmd.ActionID, cmd.SecurityLevel, "accepted", cmd.Message, cmd.CommandID,
	); err != nil {
		return CommandRecord{}, false, err
	}
	if err := tx.Commit(); err != nil {
		return CommandRecord{}, false, err
	}
	return cmd, false, nil
}

func (s *Store) UpdateCommandStatus(commandID, deviceID, resourceID, actionID, level, status, message string, controlRev, now int64) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.Exec(
		`UPDATE commands SET status = ?, message = ?, control_rev = ?, updated_at = ? WHERE command_id = ?`,
		status, message, controlRev, now, commandID,
	); err != nil {
		return err
	}
	if _, err := tx.Exec(
		`INSERT INTO audit_log (ts, device_id, resource_id, action_id, security_level, decision, reason, command_id)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
		now, deviceID, resourceID, actionID, level, status, message, commandID,
	); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *Store) RecordRejectedAudit(deviceID, resourceID, actionID, level, reason string, now int64) {
	_, _ = s.db.Exec(
		`INSERT INTO audit_log (ts, device_id, resource_id, action_id, security_level, decision, reason, command_id)
		 VALUES (?, ?, ?, ?, ?, 'rejected', ?, '')`,
		now, deviceID, resourceID, actionID, level, reason,
	)
}

func (s *Store) GetCommand(deviceID, commandID string) (CommandRecord, error) {
	var rec CommandRecord
	err := s.db.QueryRow(
		`SELECT command_id, device_id, idempotency_key, payload_hash, resource_id, action_id, params_json, security_level, status, message, control_rev, created_at, updated_at
		 FROM commands WHERE command_id = ? AND device_id = ?`,
		commandID, deviceID,
	).Scan(
		&rec.CommandID, &rec.DeviceID, &rec.IdempotencyKey, &rec.PayloadHash,
		&rec.ResourceID, &rec.ActionID, &rec.ParamsJSON, &rec.SecurityLevel,
		&rec.Status, &rec.Message, &rec.ControlRev, &rec.CreatedAt, &rec.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return CommandRecord{}, ErrNotFound
	}
	return rec, err
}

// MarkInflightUncertain marks unfinished dispatched/accepted commands on boot as uncertain so they are never auto-replayed.
func (s *Store) MarkInflightUncertain(now int64) (int64, error) {
	res, err := s.db.Exec(
		`UPDATE commands SET status = 'uncertain', message = '服务重启中断，结果待核实（不自动重发）', updated_at = ?
		 WHERE status IN ('accepted', 'dispatched')`,
		now,
	)
	if err != nil {
		return 0, err
	}
	n, _ := res.RowsAffected()
	return n, nil
}

func (s *Store) UpsertMeterMonthlyBatch(rows []MeterMonthRecord) error {
	if len(rows) == 0 {
		return nil
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	stmt, err := tx.Prepare(
		`INSERT INTO meter_monthly (meter_alias, month, meter_wh, charger_wh, external_wh, cost_cents, adjusted, loss_wh, pending_wh, status_kind, home_share_pct, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		 ON CONFLICT(meter_alias, month) DO UPDATE SET
		   meter_wh=excluded.meter_wh,
		   charger_wh=excluded.charger_wh,
		   external_wh=excluded.external_wh,
		   cost_cents=excluded.cost_cents,
		   adjusted=excluded.adjusted,
		   loss_wh=excluded.loss_wh,
		   pending_wh=excluded.pending_wh,
		   status_kind=excluded.status_kind,
		   home_share_pct=excluded.home_share_pct,
		   updated_at=excluded.updated_at`,
	)
	if err != nil {
		return err
	}
	defer stmt.Close()

	for _, r := range rows {
		adj := 0
		if r.Adjusted {
			adj = 1
		}
		if _, err := stmt.Exec(r.Alias, r.Month, r.MeterWh, r.ChargerWh, r.ExternalWh, r.CostCents, adj, r.LossWh, r.PendingWh, r.StatusKind, r.HomeSharePc, r.UpdatedAt); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *Store) ListMeterMonthly(alias string) ([]MeterMonthRecord, error) {
	rows, err := s.db.Query(
		`SELECT meter_alias, month, meter_wh, charger_wh, external_wh, cost_cents, adjusted, loss_wh, pending_wh, status_kind, home_share_pct, updated_at
		 FROM meter_monthly WHERE meter_alias = ? ORDER BY month ASC`,
		alias,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]MeterMonthRecord, 0)
	for rows.Next() {
		var r MeterMonthRecord
		var adj int
		if err := rows.Scan(&r.Alias, &r.Month, &r.MeterWh, &r.ChargerWh, &r.ExternalWh, &r.CostCents, &adj, &r.LossWh, &r.PendingWh, &r.StatusKind, &r.HomeSharePc, &r.UpdatedAt); err != nil {
			return nil, err
		}
		r.Adjusted = adj == 1
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Store) RecordAudit(deviceID, resourceID, actionID, level, decision, reason, commandID string, now int64) {
	_, _ = s.db.Exec(
		`INSERT INTO audit_log (ts, device_id, resource_id, action_id, security_level, decision, reason, command_id)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
		now, deviceID, resourceID, actionID, level, decision, reason, commandID,
	)
}

func (s *Store) ListAutomations() ([]AutomationRule, error) {
	rows, err := s.db.Query(
		`SELECT id, rule_uid, owner_device_id, name, description, category, enabled, trigger_json, conditions_json, actions_json,
		        cooldown_sec, last_triggered_at, last_status, last_message, version, created_at, updated_at
		 FROM automations ORDER BY created_at ASC, id ASC`,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]AutomationRule, 0)
	for rows.Next() {
		var r AutomationRule
		var enabledInt int
		if err := rows.Scan(
			&r.ID, &r.RuleUID, &r.OwnerDeviceID, &r.Name, &r.Description, &r.Category, &enabledInt,
			&r.TriggerJSON, &r.ConditionsJSON, &r.ActionsJSON,
			&r.CooldownSec, &r.LastTriggeredAt, &r.LastStatus, &r.LastMessage,
			&r.Version, &r.CreatedAt, &r.UpdatedAt,
		); err != nil {
			return nil, err
		}
		r.Enabled = enabledInt == 1
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Store) GetAutomation(id string) (AutomationRule, error) {
	var r AutomationRule
	var enabledInt int
	err := s.db.QueryRow(
		`SELECT id, rule_uid, owner_device_id, name, description, category, enabled, trigger_json, conditions_json, actions_json,
		        cooldown_sec, last_triggered_at, last_status, last_message, version, created_at, updated_at
		 FROM automations WHERE id = ?`,
		id,
	).Scan(
		&r.ID, &r.RuleUID, &r.OwnerDeviceID, &r.Name, &r.Description, &r.Category, &enabledInt,
		&r.TriggerJSON, &r.ConditionsJSON, &r.ActionsJSON,
		&r.CooldownSec, &r.LastTriggeredAt, &r.LastStatus, &r.LastMessage,
		&r.Version, &r.CreatedAt, &r.UpdatedAt,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return AutomationRule{}, ErrNotFound
	}
	if err != nil {
		return AutomationRule{}, err
	}
	r.Enabled = enabledInt == 1
	return r, nil
}

func (s *Store) UpsertAutomation(rule AutomationRule) error {
	enabledInt := 0
	if rule.Enabled {
		enabledInt = 1
	}
	ruleUID := "ruid_" + randomHex(12)
	_, err := s.db.Exec(
		`INSERT INTO automations (id, rule_uid, owner_device_id, name, description, category, enabled, trigger_json, conditions_json, actions_json, cooldown_sec, last_triggered_at, last_status, last_message, version, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?)
		 ON CONFLICT(id) DO UPDATE SET
		   owner_device_id=CASE WHEN excluded.owner_device_id != '' THEN excluded.owner_device_id ELSE automations.owner_device_id END,
		   name=excluded.name,
		   description=excluded.description,
		   category=excluded.category,
		   enabled=excluded.enabled,
		   trigger_json=excluded.trigger_json,
		   conditions_json=excluded.conditions_json,
		   actions_json=excluded.actions_json,
		   cooldown_sec=excluded.cooldown_sec,
		   version=automations.version + 1,
		   updated_at=excluded.updated_at`,
		rule.ID, ruleUID, rule.OwnerDeviceID, rule.Name, rule.Description, rule.Category, enabledInt,
		rule.TriggerJSON, rule.ConditionsJSON, rule.ActionsJSON,
		rule.CooldownSec, rule.LastTriggeredAt, rule.LastStatus, rule.LastMessage,
		rule.CreatedAt, rule.UpdatedAt,
	)
	return err
}

func (s *Store) CreateAutomationAtomic(rule AutomationRule, maxRules int) error {
	return s.CreateAutomationAtomicWithSession(rule, maxRules, "", rule.UpdatedAt)
}

func (s *Store) CreateAutomationAtomicWithSession(rule AutomationRule, maxRules int, sessionFamilyID string, now int64) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	if err := verifyActiveSessionTx(tx, rule.OwnerDeviceID, sessionFamilyID, now); err != nil {
		return err
	}
	var cnt int
	if err := tx.QueryRow(`SELECT COUNT(*) FROM automations`).Scan(&cnt); err != nil {
		return err
	}
	if maxRules > 0 && cnt >= maxRules {
		return ErrRuleLimit
	}
	var exists int
	if err := tx.QueryRow(`SELECT COUNT(*) FROM automations WHERE id = ?`, rule.ID).Scan(&exists); err != nil {
		return err
	}
	if exists > 0 {
		return ErrRuleExists
	}
	enabledInt := 0
	if rule.Enabled {
		enabledInt = 1
	}
	ruleUID := "ruid_" + randomHex(12)
	if _, err := tx.Exec(
		`INSERT INTO automations (id, rule_uid, owner_device_id, name, description, category, enabled, trigger_json, conditions_json, actions_json, cooldown_sec, last_triggered_at, last_status, last_message, version, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, '', '', 1, ?, ?)`,
		rule.ID, ruleUID, rule.OwnerDeviceID, rule.Name, rule.Description, rule.Category, enabledInt,
		rule.TriggerJSON, rule.ConditionsJSON, rule.ActionsJSON,
		rule.CooldownSec, rule.CreatedAt, rule.UpdatedAt,
	); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *Store) UpdateAutomationOwned(rule AutomationRule, actorDeviceID string, expectedVersion int64) error {
	return s.UpdateAutomationOwnedWithSession(rule, actorDeviceID, "", expectedVersion, rule.UpdatedAt)
}

func (s *Store) UpdateAutomationOwnedWithSession(rule AutomationRule, actorDeviceID, sessionFamilyID string, expectedVersion, now int64) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	if err := verifyActiveSessionTx(tx, actorDeviceID, sessionFamilyID, now); err != nil {
		return err
	}
	enabledInt := 0
	if rule.Enabled {
		enabledInt = 1
	}
	res, err := tx.Exec(
		`UPDATE automations
		 SET owner_device_id = CASE WHEN owner_device_id = '' THEN ? ELSE owner_device_id END,
		     name = ?,
		     description = ?,
		     category = ?,
		     enabled = ?,
		     trigger_json = ?,
		     conditions_json = ?,
		     actions_json = ?,
		     cooldown_sec = ?,
		     version = version + 1,
		     updated_at = ?
		 WHERE id = ? AND version = ? AND (owner_device_id = '' OR owner_device_id = ?)`,
		actorDeviceID, rule.Name, rule.Description, rule.Category, enabledInt,
		rule.TriggerJSON, rule.ConditionsJSON, rule.ActionsJSON,
		rule.CooldownSec, rule.UpdatedAt,
		rule.ID, expectedVersion, actorDeviceID,
	)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 1 {
		return tx.Commit()
	}

	var curOwner string
	var curVer int64
	err = tx.QueryRow(`SELECT owner_device_id, version FROM automations WHERE id = ?`, rule.ID).Scan(&curOwner, &curVer)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if curOwner != "" && curOwner != actorDeviceID {
		return ErrForbidden
	}
	return ErrRuleConflict
}

func (s *Store) IsAutomationReservationValid(ruleID, ruleUID string, expectedVersion int64, requireEnabled bool) (bool, error) {
	if ruleID == "" || ruleUID == "" || expectedVersion <= 0 {
		return false, nil
	}
	var cnt int
	query := `SELECT COUNT(*) FROM automations
		 WHERE id = ? AND rule_uid = ? AND version = ?
		   AND (owner_device_id = '' OR EXISTS (SELECT 1 FROM devices d WHERE d.id = automations.owner_device_id AND d.revoked_at = 0))`
	if requireEnabled {
		query += ` AND enabled = 1`
	}
	err := s.db.QueryRow(query, ruleID, ruleUID, expectedVersion).Scan(&cnt)
	if err != nil {
		return false, err
	}
	return cnt == 1, nil
}

func (s *Store) TryReserveAutomationExecution(id string, now, minAllowedPrevTs, expectedVersion int64) (bool, error) {
	res, err := s.db.Exec(
		`UPDATE automations SET last_triggered_at = ?, last_status = 'running', last_message = '执行中', updated_at = ?
		 WHERE id = ? AND enabled = 1 AND last_triggered_at <= ? AND version = ?
		   AND (owner_device_id = '' OR EXISTS (SELECT 1 FROM devices d WHERE d.id = automations.owner_device_id AND d.revoked_at = 0))`,
		now, now, id, minAllowedPrevTs, expectedVersion,
	)
	if err != nil {
		return false, err
	}
	n, _ := res.RowsAffected()
	return n == 1, nil
}

func (s *Store) SetAutomationEnabled(id string, enabled bool, now int64) (AutomationRule, error) {
	return s.SetAutomationEnabledWithOwner(id, "", enabled, now)
}

func (s *Store) SetAutomationEnabledWithOwner(id, ownerDeviceID string, enabled bool, now int64) (AutomationRule, error) {
	return s.SetAutomationEnabledWithSession(id, ownerDeviceID, "", enabled, now)
}

func (s *Store) SetAutomationEnabledWithSession(id, ownerDeviceID, sessionFamilyID string, enabled bool, now int64) (AutomationRule, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return AutomationRule{}, err
	}
	defer func() { _ = tx.Rollback() }()

	if err := verifyActiveSessionTx(tx, ownerDeviceID, sessionFamilyID, now); err != nil {
		return AutomationRule{}, err
	}
	enabledInt := 0
	if enabled {
		enabledInt = 1
	}
	res, err := tx.Exec(
		`UPDATE automations
		 SET enabled = ?,
		     owner_device_id = CASE WHEN ? != '' AND owner_device_id = '' THEN ? ELSE owner_device_id END,
		     version = version + 1,
		     updated_at = ?
		 WHERE id = ? AND (? = '' OR owner_device_id = '' OR owner_device_id = ?)`,
		enabledInt, ownerDeviceID, ownerDeviceID, now, id, ownerDeviceID, ownerDeviceID,
	)
	if err != nil {
		return AutomationRule{}, err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		var curOwner string
		qErr := tx.QueryRow(`SELECT owner_device_id FROM automations WHERE id = ?`, id).Scan(&curOwner)
		if errors.Is(qErr, sql.ErrNoRows) {
			return AutomationRule{}, ErrNotFound
		}
		if qErr != nil {
			return AutomationRule{}, qErr
		}
		return AutomationRule{}, ErrForbidden
	}
	if err := tx.Commit(); err != nil {
		return AutomationRule{}, err
	}
	return s.GetAutomation(id)
}

func (s *Store) DeleteAutomation(id string) error {
	res, err := s.db.Exec(`DELETE FROM automations WHERE id = ?`, id)
	if err != nil {
		return err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Store) DeleteAutomationOwned(id, actorDeviceID string) error {
	return s.DeleteAutomationOwnedWithSession(id, actorDeviceID, "", 0)
}

func (s *Store) DeleteAutomationOwnedWithSession(id, actorDeviceID, sessionFamilyID string, now int64) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	if err := verifyActiveSessionTx(tx, actorDeviceID, sessionFamilyID, now); err != nil {
		return err
	}
	res, err := tx.Exec(
		`DELETE FROM automations WHERE id = ? AND (owner_device_id = '' OR owner_device_id = ?)`,
		id, actorDeviceID,
	)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 1 {
		return tx.Commit()
	}
	var curOwner string
	qErr := tx.QueryRow(`SELECT owner_device_id FROM automations WHERE id = ?`, id).Scan(&curOwner)
	if errors.Is(qErr, sql.ErrNoRows) {
		return ErrNotFound
	}
	if qErr != nil {
		return qErr
	}
	return ErrForbidden
}

func (s *Store) RecordAutomationRun(ruleID, ruleName, source, status, summary string, updateRuleTriggerTs bool, now int64) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.Exec(
		`INSERT INTO automation_runs (rule_id, rule_name, trigger_source, status, summary, executed_at)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		ruleID, ruleName, source, status, summary, now,
	); err != nil {
		return err
	}
	if updateRuleTriggerTs {
		if _, err := tx.Exec(
			`UPDATE automations SET last_triggered_at = ?, last_status = ?, last_message = ?, updated_at = ? WHERE id = ?`,
			now, status, summary, now, ruleID,
		); err != nil {
			return err
		}
	} else {
		if _, err := tx.Exec(
			`UPDATE automations SET last_status = ?, last_message = ?, updated_at = ? WHERE id = ?`,
			status, summary, now, ruleID,
		); err != nil {
			return err
		}
	}
	_, _ = tx.Exec(
		`DELETE FROM automation_runs WHERE id NOT IN (SELECT id FROM automation_runs ORDER BY id DESC LIMIT 200)`,
	)
	return tx.Commit()
}

func (s *Store) ListAutomationRuns(limit int) ([]AutomationRun, error) {
	if limit <= 0 || limit > 100 {
		limit = 30
	}
	rows, err := s.db.Query(
		`SELECT id, rule_id, rule_name, trigger_source, status, summary, executed_at
		 FROM automation_runs ORDER BY id DESC LIMIT ?`,
		limit,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]AutomationRun, 0)
	for rows.Next() {
		var r AutomationRun
		if err := rows.Scan(&r.ID, &r.RuleID, &r.RuleName, &r.TriggerSource, &r.Status, &r.Summary, &r.ExecutedAt); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Store) SeedDefaultAutomationsIfEmpty(presets []AutomationRule, now int64) error {
	if len(presets) == 0 {
		return nil
	}
	var cnt int
	if err := s.db.QueryRow(`SELECT COUNT(*) FROM automations`).Scan(&cnt); err != nil {
		return err
	}
	if cnt > 0 {
		return nil
	}
	for i, r := range presets {
		r.Enabled = false
		if r.CreatedAt == 0 {
			r.CreatedAt = now + int64(i)
		}
		if r.UpdatedAt == 0 {
			r.UpdatedAt = now + int64(i)
		}
		if err := s.UpsertAutomation(r); err != nil {
			return err
		}
	}
	return nil
}
