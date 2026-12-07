package commands

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/Sailiono/domikia/bff/internal/auth"
	"github.com/Sailiono/domikia/bff/internal/config"
	"github.com/Sailiono/domikia/bff/internal/ha"
	"github.com/Sailiono/domikia/bff/internal/projection"
	"github.com/Sailiono/domikia/bff/internal/provider"
	"github.com/Sailiono/domikia/bff/internal/store"
)

type adminAwareUpstream interface {
	IsAdminKnown() (bool, bool)
}

type adminRefresherUpstream interface {
	RefreshAdminStatus(ctx context.Context) (bool, bool)
}

// DirectCommander executes validated actions directly against vehicle or wallbox gateways (bypassing HA).
type DirectCommander interface {
	ExecuteAction(ctx context.Context, action string, params map[string]any) error
}

var (
	ErrUnknownAction      = errors.New("unknown resource or action")
	ErrPreconditionFailed = errors.New("precondition failed: state changed or stale")
	ErrRateLimited        = errors.New("rate limit exceeded")
	ErrInvalidParams      = errors.New("invalid action parameters")
)

type ActionError struct {
	HTTPStatus int
	Code       string
	Message    string
}

func (e *ActionError) Error() string { return e.Message }

type ActionSpec struct {
	Level         string
	Precondition  bool
	ConfirmStyle  string
	UndoWindowSec int
	RateBucket    string
	RateLimit     int
	RateWindow    time.Duration
}

// VehicleActionCapability describes read/write verification state for each vehicle control displayed in the app catalog.
type VehicleActionCapability struct {
	ActionID           string `json:"actionId"`
	WriteVerified      bool   `json:"writeVerified"`
	TelemetryAvailable bool   `json:"telemetryAvailable"`
	Level              string `json:"level"`
	Confirm            string `json:"confirm"`
	Reason             string `json:"reason"`
}

var vehicleCapabilitiesTable = []VehicleActionCapability{
	{ActionID: "refresh", WriteVerified: true, TelemetryAvailable: true, Level: "L1", Confirm: "none", Reason: "standard"},
	{ActionID: "ac_on", WriteVerified: true, TelemetryAvailable: true, Level: "L2", Confirm: "slide", Reason: "standard"},
	{ActionID: "ac_off", WriteVerified: true, TelemetryAvailable: true, Level: "L2", Confirm: "slide", Reason: "standard"},
	{ActionID: "ac_rapid_cool", WriteVerified: true, TelemetryAvailable: true, Level: "L2", Confirm: "slide", Reason: "standard"},
	{ActionID: "ac_rapid_heat", WriteVerified: true, TelemetryAvailable: true, Level: "L2", Confirm: "slide", Reason: "standard"},
	{ActionID: "defrost_set", WriteVerified: true, TelemetryAvailable: true, Level: "L2", Confirm: "slide", Reason: "standard"},
	{ActionID: "prepare_on", WriteVerified: true, TelemetryAvailable: true, Level: "L2", Confirm: "longPress", Reason: "standard"},
	{ActionID: "prepare_off", WriteVerified: true, TelemetryAvailable: true, Level: "L2", Confirm: "longPress", Reason: "standard"},
	{ActionID: "sentry_on", WriteVerified: true, TelemetryAvailable: true, Level: "L2", Confirm: "slide", Reason: "standard"},
	{ActionID: "sentry_off", WriteVerified: true, TelemetryAvailable: true, Level: "L3", Confirm: "page", Reason: "standard"},
	{ActionID: "seat_vent", WriteVerified: false, TelemetryAvailable: true, Level: "L2", Confirm: "none", Reason: "control_unverified"},
	{ActionID: "seat_heat", WriteVerified: false, TelemetryAvailable: true, Level: "L2", Confirm: "none", Reason: "control_unverified"},
	{ActionID: "steering_heat", WriteVerified: false, TelemetryAvailable: true, Level: "L2", Confirm: "none", Reason: "control_unverified"},
	{ActionID: "fridge_set", WriteVerified: false, TelemetryAvailable: true, Level: "L2", Confirm: "none", Reason: "control_unverified"},
	{ActionID: "sunshade_set", WriteVerified: false, TelemetryAvailable: true, Level: "L2", Confirm: "none", Reason: "control_unverified"},
}

// VehicleCapabilities returns a copy of the single-source-of-truth vehicle capability catalog.
func VehicleCapabilities() []VehicleActionCapability {
	out := make([]VehicleActionCapability, len(vehicleCapabilitiesTable))
	copy(out, vehicleCapabilitiesTable)
	return out
}

type ChallengeRequest struct {
	ResourceID         string         `json:"resourceId"`
	ActionID           string         `json:"actionId"`
	Params             map[string]any `json:"params"`
	ExpectedControlRev int64          `json:"expectedControlRev"`
	PlugCycleID        string         `json:"plugCycleId"`
	IdempotencyKey     string         `json:"idempotencyKey"`
	SessionFamilyID    string         `json:"-"`
}

type ExecuteRequest struct {
	ResourceID         string         `json:"resourceId"`
	ActionID           string         `json:"actionId"`
	Params             map[string]any `json:"params"`
	ExpectedControlRev int64          `json:"expectedControlRev"`
	PlugCycleID        string         `json:"plugCycleId"`
	IdempotencyKey     string         `json:"idempotencyKey"`
	ChallengeID        string         `json:"challengeId"`
	Signature          string         `json:"signature"`
	SessionFamilyID    string         `json:"-"`
}

type haCall struct {
	domain  string
	service string
	data    map[string]any
}

type ProviderPolicyFunc func(actionID string) (provider.Capability, bool)

// Executor validates action safety levels, preconditions, idempotency, challenges, and rate limits.
type Executor struct {
	cfg            config.Config
	store          *store.Store
	engine         *projection.Engine
	upstream       ha.Upstream
	vehicleCmd     DirectCommander
	chargerCmd     DirectCommander
	vehicleLevelFn func(actionID string) string
	providerPols   map[string]ProviderPolicyFunc
	nowFn          func() int64

	resLocksMu sync.Mutex
	resLocks   map[string]*sync.Mutex

	rateMu sync.Mutex
	rates  map[string][]int64
}

func NewExecutor(cfg config.Config, st *store.Store, eng *projection.Engine, up ha.Upstream) *Executor {
	return &Executor{
		cfg:          cfg,
		store:        st,
		engine:       eng,
		upstream:     up,
		providerPols: make(map[string]ProviderPolicyFunc),
		nowFn:        func() int64 { return time.Now().Unix() },
		resLocks:     make(map[string]*sync.Mutex),
		rates:        make(map[string][]int64),
	}
}

// SetDirectProviders configures direct vehicle & charger commanders so their actions bypass HA.
func (e *Executor) SetDirectProviders(vehicle, charger DirectCommander) {
	e.vehicleCmd = vehicle
	e.chargerCmd = charger
}

// SetVehicleLevelOverride lets an external vehicle provider enforce stricter (never weaker) security levels.
func (e *Executor) SetVehicleLevelOverride(fn func(actionID string) string) {
	e.vehicleLevelFn = fn
}

// SetProviderPolicy registers an external Provider Protocol v1 capability resolver for a resource.
func (e *Executor) SetProviderPolicy(resourceID string, fn ProviderPolicyFunc) {
	if fn == nil {
		delete(e.providerPols, resourceID)
		return
	}
	e.providerPols[resourceID] = fn
}

func (e *Executor) isKnownResource(resourceID string) bool {
	if resourceID == e.cfg.Resources.Vehicle.ID || resourceID == e.cfg.Resources.Charger.ID || resourceID == "room.entertainment" {
		return true
	}
	if !strings.HasPrefix(resourceID, "room.") {
		return false
	}
	roomID := strings.TrimPrefix(resourceID, "room.")
	for i := range e.cfg.Rooms {
		if e.cfg.Rooms[i].ID == roomID {
			return true
		}
	}
	return false
}

func (e *Executor) hasUpstreamFor(resourceID string) bool {
	if resourceID == e.cfg.Resources.Vehicle.ID {
		if e.cfg.DirectVehicle.Enabled {
			return e.vehicleCmd != nil
		}
		if e.vehicleCmd != nil {
			return true
		}
	}
	if resourceID == e.cfg.Resources.Charger.ID {
		if e.cfg.DirectCharger.Enabled {
			return e.chargerCmd != nil
		}
		if e.chargerCmd != nil {
			return true
		}
	}
	return e.upstream != nil
}

func (e *Executor) resourceLock(resourceID string) *sync.Mutex {
	e.resLocksMu.Lock()
	defer e.resLocksMu.Unlock()
	lk, ok := e.resLocks[resourceID]
	if !ok {
		lk = &sync.Mutex{}
		e.resLocks[resourceID] = lk
	}
	return lk
}

// EscalateLevel enforces monotonic upward-only security escalation (L0 < L1 < L2 < L3 < L4).
func EscalateLevel(base, ruleLevel string) string {
	rank := map[string]int{"L0": 0, "L1": 1, "L2": 2, "L3": 3, "L4": 4}
	rb, okB := rank[base]
	if !okB {
		return "L4"
	}
	if ruleLevel == "" {
		return base
	}
	rr, okR := rank[ruleLevel]
	if !okR {
		return "L4"
	}
	if rr <= rb {
		return base
	}
	return ruleLevel
}

func validateParamsAgainstSchema(params map[string]any, schema map[string]any) error {
	if len(schema) == 0 {
		return nil
	}
	if reqRaw, ok := schema["required"].([]any); ok {
		for _, item := range reqRaw {
			if field, ok := item.(string); ok {
				if _, exists := params[field]; !exists {
					return ErrInvalidParams
				}
			}
		}
	}
	props, hasProps := schema["properties"].(map[string]any)
	if addl, hasAddl := schema["additionalProperties"].(bool); hasAddl && !addl {
		for k := range params {
			if !hasProps {
				return ErrInvalidParams
			}
			if _, allowed := props[k]; !allowed {
				return ErrInvalidParams
			}
		}
	}
	if !hasProps {
		return nil
	}
	for k, v := range params {
		rawRule, exists := props[k]
		if !exists {
			continue
		}
		rule, ok := rawRule.(map[string]any)
		if !ok {
			continue
		}
		if err := validateSchemaValue(v, rule); err != nil {
			return err
		}
	}
	return nil
}

func validateSchemaValue(v any, rule map[string]any) error {
	if typ, ok := rule["type"].(string); ok {
		switch typ {
		case "boolean":
			if _, isBool := v.(bool); !isBool {
				return ErrInvalidParams
			}
		case "string":
			if _, isStr := v.(string); !isStr {
				return ErrInvalidParams
			}
		case "number", "integer":
			f, okNum := toFiniteFloat(v)
			if !okNum {
				return ErrInvalidParams
			}
			if typ == "integer" && f != math.Trunc(f) {
				return ErrInvalidParams
			}
			if minVal, okMin := toFiniteFloat(rule["minimum"]); okMin && f < minVal {
				return ErrInvalidParams
			}
			if maxVal, okMax := toFiniteFloat(rule["maximum"]); okMax && f > maxVal {
				return ErrInvalidParams
			}
		}
	}
	if enumList, ok := rule["enum"].([]any); ok {
		matched := false
		for _, candidate := range enumList {
			if jsonScalarEqual(candidate, v) {
				matched = true
				break
			}
		}
		if !matched {
			return ErrInvalidParams
		}
	}
	return nil
}

func jsonScalarEqual(a, b any) bool {
	if fa, okA := toFiniteFloat(a); okA {
		fb, okB := toFiniteFloat(b)
		return okB && fa == fb
	}
	if ba, okA := a.(bool); okA {
		bb, okB := b.(bool)
		return okB && ba == bb
	}
	if sa, okA := a.(string); okA {
		sb, okB := b.(string)
		return okB && sa == sb
	}
	return false
}

func (e *Executor) applyProviderPolicy(resourceID, actionID string, params map[string]any, spec *ActionSpec) error {
	polFn, hasPol := e.providerPols[resourceID]
	if !hasPol {
		return nil
	}
	cap, ok := polFn(actionID)
	if !ok {
		spec.Level = "L4"
		return nil
	}
	if err := provider.ValidateParamsSchema(cap.ParamsSchema); err != nil {
		spec.Level = "L4"
		return nil
	}
	spec.Level = EscalateLevel(spec.Level, cap.Level)
	if cap.RequiresPrecondition {
		spec.Precondition = true
	}
	return validateParamsAgainstSchema(params, cap.ParamsSchema)
}

func enforceLevelInvariants(spec *ActionSpec) {
	switch spec.Level {
	case "L3":
		spec.Precondition = true
		spec.ConfirmStyle = "page"
	case "L2":
		spec.Precondition = true
		if spec.ConfirmStyle == "" || spec.ConfirmStyle == "none" {
			spec.ConfirmStyle = "longPress"
		}
	}
}

func (e *Executor) resolveAction(resourceID, actionID string, params map[string]any) (ActionSpec, haCall, error) {
	if params == nil {
		params = map[string]any{}
	}
	var spec ActionSpec
	var call haCall
	var err error
	switch resourceID {
	case e.cfg.Resources.Charger.ID:
		spec, call, err = e.resolveChargerAction(actionID, params)
		if err != nil {
			return ActionSpec{}, haCall{}, err
		}
		if err := e.applyProviderPolicy(resourceID, actionID, params, &spec); err != nil {
			return ActionSpec{}, haCall{}, err
		}
	case e.cfg.Resources.Vehicle.ID:
		spec, call, err = e.resolveVehicleAction(actionID, params)
		if err != nil {
			return ActionSpec{}, haCall{}, err
		}
		if e.vehicleLevelFn != nil {
			spec.Level = EscalateLevel(spec.Level, e.vehicleLevelFn(actionID))
		}
		if err := e.applyProviderPolicy(resourceID, actionID, params, &spec); err != nil {
			return ActionSpec{}, haCall{}, err
		}
	case "room.entertainment":
		spec, call, err = e.resolveEntertainmentAction(actionID, params)
		if err != nil {
			return ActionSpec{}, haCall{}, err
		}
	default:
		if strings.HasPrefix(resourceID, "room.") {
			spec, call, err = e.resolveGenericRoomAction(strings.TrimPrefix(resourceID, "room."), actionID, params)
			if err != nil {
				return ActionSpec{}, haCall{}, err
			}
		} else {
			return ActionSpec{}, haCall{}, ErrUnknownAction
		}
	}
	enforceLevelInvariants(&spec)
	return spec, call, nil
}

func (e *Executor) resolveChargerAction(actionID string, params map[string]any) (ActionSpec, haCall, error) {
	ch := e.cfg.Resources.Charger
	switch actionID {
	case "start":
		return ActionSpec{Level: "L2", Precondition: true, ConfirmStyle: "slide", UndoWindowSec: 5, RateBucket: "charger_start", RateLimit: 4, RateWindow: time.Minute},
			haCall{}, nil
	case "stop":
		return ActionSpec{Level: "L2", Precondition: true, ConfirmStyle: "slide", RateBucket: "charger_stop", RateLimit: 12, RateWindow: time.Minute},
			haCall{}, nil
	case "set_mode":
		mode, _ := params["mode"].(string)
		switch mode {
		case "谷电定时(22:00)", "踩点充满(08:00)", "插枪立即充", "仅手动":
			return ActionSpec{Level: "L1", Precondition: true, RateBucket: "charger_cfg", RateLimit: 15, RateWindow: time.Minute},
				haCall{"select", "select_option", map[string]any{"entity_id": ch.Mode, "option": mode}}, nil
		default:
			return ActionSpec{}, haCall{}, ErrInvalidParams
		}
	case "set_target_soc":
		val, ok := toFiniteFloat(params["soc"])
		if !ok || val < 50 || val > 100 {
			return ActionSpec{}, haCall{}, ErrInvalidParams
		}
		return ActionSpec{Level: "L1", Precondition: true, RateBucket: "charger_cfg", RateLimit: 20, RateWindow: time.Minute},
			haCall{"number", "set_value", map[string]any{"entity_id": ch.TargetSOC, "value": int(math.Round(val))}}, nil
	case "guest_allow":
		if rawKwh, hasKwh := params["kwh"]; hasKwh {
			val, ok := toFiniteFloat(rawKwh)
			if !ok || val < 0 || val > 100 {
				return ActionSpec{}, haCall{}, ErrInvalidParams
			}
		}
		return ActionSpec{Level: "L3", Precondition: true, ConfirmStyle: "page", RateBucket: "charger_guest", RateLimit: 4, RateWindow: time.Minute},
			haCall{}, nil
	case "guest_deny":
		return ActionSpec{Level: "L2", Precondition: true, ConfirmStyle: "slide", RateBucket: "charger_guest", RateLimit: 10, RateWindow: time.Minute},
			haCall{}, nil
	case "set_guest_limit":
		val, ok := toFiniteFloat(params["kwh"])
		if !ok || val < 0 || val > 100 {
			return ActionSpec{}, haCall{}, ErrInvalidParams
		}
		return ActionSpec{Level: "L3", Precondition: true, ConfirmStyle: "page", RateBucket: "charger_cfg", RateLimit: 10, RateWindow: time.Minute},
			haCall{"number", "set_value", map[string]any{"entity_id": ch.GuestLimit, "value": math.Round(val*10) / 10}}, nil
	case "refresh":
		return ActionSpec{Level: "L1", RateBucket: "charger_refresh", RateLimit: 12, RateWindow: time.Minute},
			haCall{"button", "press", map[string]any{"entity_id": ch.RefreshButton}}, nil
	default:
		return ActionSpec{}, haCall{}, ErrUnknownAction
	}
}

func (e *Executor) resolveVehicleAction(actionID string, params map[string]any) (ActionSpec, haCall, error) {
	v := e.cfg.Resources.Vehicle
	switch actionID {
	case "refresh":
		return ActionSpec{Level: "L1", RateBucket: "veh_refresh", RateLimit: 10, RateWindow: time.Minute},
			haCall{}, nil
	case "prepare_on":
		return ActionSpec{Level: "L2", Precondition: true, ConfirmStyle: "longPress", UndoWindowSec: 5, RateBucket: "veh_ctl", RateLimit: 6, RateWindow: time.Minute},
			haCall{"switch", "turn_on", map[string]any{"entity_id": v.PrepareSwitch}}, nil
	case "prepare_off":
		return ActionSpec{Level: "L2", Precondition: true, ConfirmStyle: "longPress", RateBucket: "veh_ctl", RateLimit: 6, RateWindow: time.Minute},
			haCall{"switch", "turn_off", map[string]any{"entity_id": v.PrepareSwitch}}, nil
	case "sentry_on":
		return ActionSpec{Level: "L2", Precondition: true, ConfirmStyle: "slide", RateBucket: "veh_ctl", RateLimit: 6, RateWindow: time.Minute},
			haCall{"switch", "turn_on", map[string]any{"entity_id": v.SentrySwitch}}, nil
	case "sentry_off":
		return ActionSpec{Level: "L3", Precondition: true, ConfirmStyle: "page", RateBucket: "veh_ctl", RateLimit: 6, RateWindow: time.Minute},
			haCall{"switch", "turn_off", map[string]any{"entity_id": v.SentrySwitch}}, nil
	case "ac_on":
		if rawT, hasT := params["tempC"]; hasT {
			tVal, ok := toFiniteFloat(rawT)
			if !ok || tVal < 16 || tVal > 31 {
				return ActionSpec{}, haCall{}, ErrInvalidParams
			}
		}
		return ActionSpec{Level: "L2", Precondition: true, ConfirmStyle: "slide", RateBucket: "veh_hvac", RateLimit: 10, RateWindow: time.Minute},
			haCall{}, nil
	case "ac_off":
		return ActionSpec{Level: "L2", Precondition: true, ConfirmStyle: "slide", RateBucket: "veh_hvac", RateLimit: 10, RateWindow: time.Minute},
			haCall{}, nil
	case "ac_rapid_cool", "ac_rapid_heat", "defrost_set":
		rawEnabled, exists := params["enabled"]
		if !exists {
			return ActionSpec{}, haCall{}, &ActionError{HTTPStatus: http.StatusBadRequest, Code: "invalid_params", Message: "缺少有效布尔参数 enabled"}
		}
		if _, isBool := rawEnabled.(bool); !isBool {
			return ActionSpec{}, haCall{}, &ActionError{HTTPStatus: http.StatusBadRequest, Code: "invalid_params", Message: "参数 enabled 必须为布尔值"}
		}
		return ActionSpec{Level: "L2", Precondition: true, ConfirmStyle: "slide", RateBucket: "veh_hvac", RateLimit: 10, RateWindow: time.Minute},
			haCall{}, nil
	case "seat_heat", "seat_vent", "steering_heat", "fridge_set", "sunshade_set":
		return ActionSpec{}, haCall{}, &ActionError{
			HTTPStatus: http.StatusConflict,
			Code:       "control_unverified",
			Message:    "该舒适控制当前仅支持状态同步，未开放写入",
		}
	default:
		return ActionSpec{}, haCall{}, ErrUnknownAction
	}
}

func (e *Executor) resolveEntertainmentAction(actionID string, params map[string]any) (ActionSpec, haCall, error) {
	ent := e.cfg.Resources.Entertainment
	switch actionID {
	case "pc_power_on":
		return ActionSpec{Level: "L1", Precondition: true, RateBucket: "ent_pc", RateLimit: 4, RateWindow: time.Minute},
			haCall{"script", "turn_on", map[string]any{
				"entity_id": ent.PCScript,
				"variables": map[string]any{"confirmed": true, "requested_action": "on"},
			}}, nil
	case "pc_power_off":
		return ActionSpec{Level: "L2", Precondition: true, ConfirmStyle: "longPress", UndoWindowSec: 5, RateBucket: "ent_pc", RateLimit: 4, RateWindow: time.Minute},
			haCall{"script", "turn_on", map[string]any{
				"entity_id": ent.PCScript,
				"variables": map[string]any{"confirmed": true, "requested_action": "off"},
			}}, nil
	case "light_toggle":
		return ActionSpec{Level: "L1", RateBucket: "ent_light", RateLimit: 30, RateWindow: time.Minute},
			haCall{"light", "toggle", map[string]any{"entity_id": ent.Light}}, nil
	case "light_set":
		data := map[string]any{"entity_id": ent.Light}
		if b, ok := toFiniteFloat(params["brightnessPct"]); ok && b >= 0 && b <= 100 {
			data["brightness_pct"] = int(math.Round(b))
		}
		if k, ok := toFiniteFloat(params["colorTempK"]); ok && k >= 2000 && k <= 7000 {
			data["color_temp_kelvin"] = int(math.Round(k))
		}
		return ActionSpec{Level: "L1", RateBucket: "ent_light", RateLimit: 60, RateWindow: time.Minute},
			haCall{"light", "turn_on", data}, nil
	case "mode_select":
		mode, _ := params["mode"].(string)
		eid, ok := ent.ModeSwitches[mode]
		if !ok || eid == "" {
			return ActionSpec{}, haCall{}, ErrInvalidParams
		}
		return ActionSpec{Level: "L1", RateBucket: "ent_mode", RateLimit: 20, RateWindow: time.Minute},
			haCall{"switch", "turn_on", map[string]any{"entity_id": eid}}, nil
	case "scene_cinema":
		dom, svc := splitEntityService(ent.CinemaScript, "script")
		return ActionSpec{Level: "L1", RateBucket: "ent_mode", RateLimit: 12, RateWindow: time.Minute},
			haCall{dom, svc, map[string]any{}}, nil
	case "tv_power":
		on, _ := params["on"].(bool)
		svc := "turn_off"
		if on {
			svc = "turn_on"
		}
		return ActionSpec{Level: "L1", RateBucket: "ent_media", RateLimit: 20, RateWindow: time.Minute},
			haCall{"media_player", svc, map[string]any{"entity_id": ent.TVPlayer}}, nil
	case "tv_volume":
		dir, _ := params["dir"].(string)
		svc := "volume_mute"
		data := map[string]any{"entity_id": ent.TVPlayer}
		switch dir {
		case "up":
			svc = "volume_up"
		case "down":
			svc = "volume_down"
		case "mute":
			data["is_volume_muted"] = true
		case "unmute":
			data["is_volume_muted"] = false
		default:
			return ActionSpec{}, haCall{}, ErrInvalidParams
		}
		return ActionSpec{Level: "L1", RateBucket: "ent_media", RateLimit: 80, RateWindow: time.Minute},
			haCall{"media_player", svc, data}, nil
	case "tv_source":
		src, _ := params["source"].(string)
		if strings.TrimSpace(src) == "" {
			return ActionSpec{}, haCall{}, ErrInvalidParams
		}
		return ActionSpec{Level: "L1", RateBucket: "ent_media", RateLimit: 20, RateWindow: time.Minute},
			haCall{"media_player", "select_source", map[string]any{"entity_id": ent.TVPlayer, "source": src}}, nil
	case "atv_key":
		cmd, _ := params["command"].(string)
		switch cmd {
		case "up", "down", "left", "right", "select", "menu", "home", "play_pause":
			return ActionSpec{Level: "L1", RateBucket: "ent_media", RateLimit: 120, RateWindow: time.Minute},
				haCall{"remote", "send_command", map[string]any{"entity_id": ent.ATVRemote, "command": cmd}}, nil
		default:
			return ActionSpec{}, haCall{}, ErrInvalidParams
		}
	case "speaker_media":
		cmd, _ := params["command"].(string)
		if cmd != "media_play_pause" {
			return ActionSpec{}, haCall{}, ErrInvalidParams
		}
		return ActionSpec{Level: "L1", RateBucket: "ent_media", RateLimit: 30, RateWindow: time.Minute},
			haCall{"media_player", "media_play_pause", map[string]any{"entity_id": ent.SpeakerPlayer}}, nil
	default:
		return ActionSpec{}, haCall{}, ErrUnknownAction
	}
}

func (e *Executor) resolveGenericRoomAction(roomID, actionID string, params map[string]any) (ActionSpec, haCall, error) {
	var room *config.RoomConfig
	for i := range e.cfg.Rooms {
		if e.cfg.Rooms[i].ID == roomID {
			room = &e.cfg.Rooms[i]
			break
		}
	}
	if room == nil {
		return ActionSpec{}, haCall{}, ErrUnknownAction
	}
	cardID, _ := params["cardId"].(string)
	var card *config.CardConfig
	for i := range room.Cards {
		if room.Cards[i].ID == cardID {
			card = &room.Cards[i]
			break
		}
	}
	if card == nil {
		return ActionSpec{}, haCall{}, ErrUnknownAction
	}

	baseLevel := "L1"
	var call haCall
	confirm := "none"

	switch actionID {
	case "toggle":
		dom := strings.SplitN(card.Entity, ".", 2)[0]
		if dom != "light" && dom != "switch" && dom != "fan" {
			return ActionSpec{}, haCall{}, ErrUnknownAction
		}
		call = haCall{dom, "toggle", map[string]any{"entity_id": card.Entity}}
	case "set_temperature":
		if card.Type != "control.climate" {
			return ActionSpec{}, haCall{}, ErrUnknownAction
		}
		temp, ok := toFiniteFloat(params["temperature"])
		if !ok || temp < 16 || temp > 30 {
			return ActionSpec{}, haCall{}, ErrInvalidParams
		}
		call = haCall{"climate", "set_temperature", map[string]any{"entity_id": card.Entity, "temperature": temp}}
	case "cover_open":
		if card.Type != "control.cover" {
			return ActionSpec{}, haCall{}, ErrUnknownAction
		}
		call = haCall{"cover", "open_cover", map[string]any{"entity_id": card.Entity}}
	case "cover_close":
		if card.Type != "control.cover" {
			return ActionSpec{}, haCall{}, ErrUnknownAction
		}
		baseLevel = "L2"
		confirm = "longPress"
		call = haCall{"cover", "close_cover", map[string]any{"entity_id": card.Entity}}
	case "vacuum_start":
		if card.Type != "robot.vacuum" {
			return ActionSpec{}, haCall{}, ErrUnknownAction
		}
		call = haCall{"vacuum", "start", map[string]any{"entity_id": card.Entity}}
	case "vacuum_dock":
		if card.Type != "robot.vacuum" {
			return ActionSpec{}, haCall{}, ErrUnknownAction
		}
		call = haCall{"vacuum", "return_to_base", map[string]any{"entity_id": card.Entity}}
	default:
		return ActionSpec{}, haCall{}, ErrUnknownAction
	}

	// Apply monotonic upward-only security escalation from matching card rules (fail closed if state unknown/stale).
	snap, ok := e.engine.Module("room." + room.ID)
	curState := ""
	var cardMeas, cardObs float64
	var hasCardMeas, hasCardObs bool
	if ok {
		if cardsMap, okC := snap.Data["cards"].(map[string]any); okC {
			if cData, okD := cardsMap[card.ID].(map[string]any); okD {
				curState, _ = cData["state"].(string)
				cardMeas, hasCardMeas = toFiniteFloat(cData["measuredAt"])
				cardObs, hasCardObs = toFiniteFloat(cData["observedAt"])
			}
		}
	}
	now := e.nowFn()
	obsTS := int64(cardObs)
	measTS := int64(cardMeas)
	entityFresh := hasCardMeas && hasCardObs &&
		obsTS > 0 && now-obsTS <= 120 && obsTS-now <= 5 &&
		measTS > 0 && now-measTS <= 180 && measTS-now <= 15
	stateUnknown := !ok || snap.Stale || curState == "" || curState == "unknown" || curState == "unavailable" || !entityFresh
	for _, rule := range card.Rules {
		if rule.When.State == "" || rule.When.State == curState || stateUnknown {
			if rule.Then.EscalateTo != "" {
				baseLevel = EscalateLevel(baseLevel, rule.Then.EscalateTo)
			}
		}
	}
	precond := false
	if baseLevel == "L2" || baseLevel == "L3" {
		precond = true
		if baseLevel == "L3" {
			confirm = "page"
		} else if confirm == "none" {
			confirm = "longPress"
		}
	}
	return ActionSpec{Level: baseLevel, Precondition: precond, ConfirmStyle: confirm, RateBucket: "room_" + roomID, RateLimit: 30, RateWindow: time.Minute}, call, nil
}

func (e *Executor) checkRate(deviceID string, spec ActionSpec, now int64) bool {
	if spec.RateLimit <= 0 {
		return true
	}
	key := deviceID + ":" + spec.RateBucket
	winSec := int64(spec.RateWindow.Seconds())
	e.rateMu.Lock()
	defer e.rateMu.Unlock()
	kept := e.rates[key][:0]
	for _, ts := range e.rates[key] {
		if now-ts < winSec {
			kept = append(kept, ts)
		}
	}
	if len(kept) >= spec.RateLimit {
		e.rates[key] = kept
		return false
	}
	e.rates[key] = append(kept, now)
	return true
}

func (e *Executor) verifyPreconditionLocked(resourceID, actionID string, expectedRev int64, plugCycleID string, params map[string]any) (int64, string, error) {
	snap, ok := e.engine.Module(resourceID)
	return e.verifyPreconditionSnapshot(snap, ok, resourceID, actionID, expectedRev, plugCycleID, params)
}

func (e *Executor) verifyPreconditionSnapshot(snap projection.ModuleSnapshot, ok bool, resourceID, actionID string, expectedRev int64, plugCycleID string, params map[string]any) (int64, string, error) {
	if !ok || snap.Stale {
		return 0, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "设备状态陈旧或离线，拒绝执行"}
	}
	if expectedRev <= 0 {
		return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "missing_control_rev", Message: "缺少状态版本号，请刷新后再试"}
	}
	if snap.ControlRev != expectedRev {
		return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "stale_control_rev", Message: "状态已变化，请确认最新状态后再试"}
	}
	vehStateRev := ""
	if resourceID == e.cfg.Resources.Vehicle.ID {
		if e.vehicleCmd != nil || e.cfg.DirectVehicle.Enabled {
			if src, _ := snap.Data["source"].(string); src != "provider" {
				return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "直连车控遥测尚未就绪，拒绝以其他来源状态执行控制"}
			}
		}
		now := e.nowFn()
		if snap.ObservedAt <= 0 || now-snap.ObservedAt > 120 || snap.ObservedAt-now > 5 {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_state_stale", Message: "车辆状态已过期，请刷新后再试"}
		}
		freshMeas := snap.MeasuredAt != nil && now-*snap.MeasuredAt <= 180 && *snap.MeasuredAt-now <= 15
		if !freshMeas {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_state_stale", Message: "车辆遥测测量时间戳缺失或已过期，请先刷新"}
		}
		moving, _ := snap.Data["moving"].(bool)
		parkedKnown, _ := snap.Data["parkedKnown"].(bool)
		parked, _ := snap.Data["parked"].(bool)
		moveStatus, hasMove := toFiniteFloat(snap.Data["moveStatus"])
		speedKmh, hasSpeed := toFiniteFloat(snap.Data["speedKmh"])
		if moving || (parkedKnown && !parked) || (hasMove && moveStatus != 0) || (hasSpeed && (speedKmh < 0 || speedKmh > 0.1)) {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_moving", Message: "车辆处于行驶状态，已拦截远程控制"}
		}
		moveKnown, _ := snap.Data["moveStatusKnown"].(bool)
		speedKnown, _ := snap.Data["speedKnown"].(bool)
		if !moveKnown || !speedKnown || !hasMove || !hasSpeed {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_state_unknown", Message: "车辆运动状态未知，已拒绝远程写入"}
		}
		if !parkedKnown || !parked {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_not_parked", Message: "车辆未确认处于驻车(P)挡，已拦截远程控制"}
		}
		if e.vehicleCmd != nil || e.cfg.DirectVehicle.Enabled {
			stateRev, _ := snap.Data["stateRev"].(string)
			vehStateRev = strings.TrimSpace(stateRev)
			if vehStateRev == "" {
				return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_state_rev_missing", Message: "车端状态版本号缺失，请等待直连遥测同步后再试"}
			}
		}
	}
	if resourceID == e.cfg.Resources.Charger.ID {
		if e.chargerCmd != nil || e.cfg.DirectCharger.Enabled {
			if src, _ := snap.Data["source"].(string); src != "provider" {
				return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "直连充电桩遥测尚未就绪，拒绝以其他来源状态执行控制"}
			}
		}
		now := e.nowFn()
		if snap.ObservedAt <= 0 || now-snap.ObservedAt > 120 || snap.ObservedAt-now > 5 {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "充电桩状态已过期，请刷新后再试"}
		}
		if snap.MeasuredAt == nil || now-*snap.MeasuredAt > 180 || *snap.MeasuredAt-now > 15 {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "充电桩测量帧缺失或已过期，请刷新后再试"}
		}
		if actionID == "set_target_soc" {
			val, ok := toFiniteFloat(params["soc"])
			if !ok || val < 50 || val > 100 {
				return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusBadRequest, Code: "invalid_params", Message: ErrInvalidParams.Error()}
			}
			effMaxKnown, _ := snap.Data["effectiveMaxSocKnown"].(bool)
			effMax, hasEffMax := toFiniteFloat(snap.Data["effectiveMaxSocPct"])
			effSource, _ := snap.Data["effectiveMaxSocSource"].(string)
			effObs, hasEffObs := toFiniteFloat(snap.Data["effectiveMaxSocObservedAt"])
			effMeas, hasEffMeas := toFiniteFloat(snap.Data["effectiveMaxSocMeasuredAt"])
			if (e.vehicleCmd != nil || e.cfg.DirectVehicle.Enabled) && effSource != "provider" {
				return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_limit_unavailable", Message: "车端充电上限遥测来源未就绪，已拒绝修改桩端目标电量"}
			}
			if !effMaxKnown || !hasEffMax || effMax < 50 || effMax > 100 ||
				!hasEffObs || int64(effObs) <= 0 || now-int64(effObs) > 120 || int64(effObs)-now > 5 ||
				!hasEffMeas || int64(effMeas) <= 0 || now-int64(effMeas) > 180 || int64(effMeas)-now > 15 {
				return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_limit_unavailable", Message: "车端实时充电上限缺失或已过期，已拒绝修改桩端目标电量"}
			}
			if val > effMax {
				return snap.ControlRev, "", &ActionError{
					HTTPStatus: http.StatusConflict,
					Code:       "above_vehicle_limit",
					Message:    fmt.Sprintf("目标电量 %.0f%% 超过当前车端上限 %.0f%%", val, effMax),
				}
			}
		}
		plugged, _ := snap.Data["plugged"].(bool)
		pluggedKnown, _ := snap.Data["pluggedKnown"].(bool)
		charging, _ := snap.Data["charging"].(bool)
		chargingKnown, _ := snap.Data["chargingKnown"].(bool)
		curCycle, _ := snap.Data["plugCycleId"].(string)
		if ((actionID == "start" || actionID == "stop") && (!pluggedKnown || !chargingKnown)) || (actionID == "guest_allow" && !pluggedKnown) {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "charger_state_unknown", Message: "充电桩实时状态未知，已拒绝控制写入"}
		}
		if actionID == "start" && (!plugged || charging) {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "invalid_charger_state", Message: "当前非已插枪待机状态，无法启动充电"}
		}
		if actionID == "stop" && (!plugged || !charging) {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "invalid_charger_state", Message: "当前未在充电中，无需停止"}
		}
		if actionID == "guest_allow" && !plugged {
			return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "invalid_charger_state", Message: "当前未插枪，无法开启访客充电放行"}
		}
		if actionID == "start" || actionID == "stop" || actionID == "guest_allow" || actionID == "guest_deny" {
			if curCycle == "" || plugCycleID != curCycle {
				return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "plug_cycle_changed", Message: "当前插枪会话无效或已变更，操作已拦截"}
			}
		}
		if e.chargerCmd == nil && !e.cfg.DirectCharger.Enabled {
			if (actionID == "guest_allow" || actionID == "set_guest_limit") && strings.TrimSpace(e.cfg.Resources.Charger.GuestLimit) == "" {
				return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "guest_limit_missing", Message: "未配置访客限额实体 guest_limit，拒绝开启或修改访客限额"}
			}
			if scriptID, errCode := e.haChargerSessionScript(actionID); errCode != "" && !isValidHAScriptEntity(scriptID) {
				msg := "HA 通道执行插枪会话敏感动作必须配置原子校枪脚本（script.<name>），或改用直连充电桩适配器"
				if errCode == "guest_allow_script_required" {
					msg = "HA 通道执行访客放行必须配置原子核验插枪会话的 guest_allow_script（script.<name>），或改用直连充电桩适配器"
				}
				return snap.ControlRev, "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: errCode, Message: msg}
			}
		}
	}
	return snap.ControlRev, vehStateRev, nil
}

// CreateChallenge mints a 60s single-use signing challenge for L3 actions.
func (e *Executor) CreateChallenge(dev store.Device, req ChallengeRequest) (store.ChallengeRecord, error) {
	if !e.isKnownResource(req.ResourceID) {
		return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusBadRequest, Code: "invalid_action", Message: ErrUnknownAction.Error()}
	}
	if !e.hasUpstreamFor(req.ResourceID) {
		return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "控制通道未就绪，处于只读待命状态"}
	}
	if len(req.IdempotencyKey) < 8 || len(req.IdempotencyKey) > 128 {
		return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusBadRequest, Code: "bad_idempotency_key", Message: "无效幂等键"}
	}
	lk := e.resourceLock(req.ResourceID)
	lk.Lock()
	defer lk.Unlock()

	spec, _, err := e.resolveAction(req.ResourceID, req.ActionID, req.Params)
	if err != nil {
		var actErr *ActionError
		if errors.As(err, &actErr) {
			return store.ChallengeRecord{}, actErr
		}
		return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusBadRequest, Code: "invalid_action", Message: err.Error()}
	}
	if spec.Level == "L4" {
		return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusForbidden, Code: "l4_forbidden", Message: "高危 L4 操作已永久禁用"}
	}
	if spec.Level != "L3" {
		return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusBadRequest, Code: "challenge_not_required", Message: "该操作无需高危挑战签名"}
	}
	activeDev, err := e.store.GetActiveDevice(dev.ID)
	if err != nil {
		return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusUnauthorized, Code: "device_revoked", Message: "设备未授权或已被撤销"}
	}
	if req.SessionFamilyID != "" {
		active, sErr := e.store.IsSessionFamilyActive(activeDev.ID, req.SessionFamilyID, e.nowFn())
		if sErr != nil {
			return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusServiceUnavailable, Code: "store_unavailable", Message: "会话状态校验暂时不可用"}
		}
		if !active {
			return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusUnauthorized, Code: "session_revoked", Message: "会话已失效或已被撤销，请重新配对"}
		}
	}
	if activeDev.ActionKeyPolicy != "biometric_v2" {
		return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusForbidden, Code: "action_key_upgrade_required", Message: "高危操作需先升级为系统人脸/指纹硬件密钥"}
	}
	if !activeDev.BiometricApproved {
		return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusForbidden, Code: "biometric_not_approved", Message: "管理员尚未授权该设备执行生物识别高危操作"}
	}
	if spec.Precondition || spec.Level == "L3" {
		if _, _, err := e.verifyPreconditionLocked(req.ResourceID, req.ActionID, req.ExpectedControlRev, req.PlugCycleID, req.Params); err != nil {
			return store.ChallengeRecord{}, err
		}
	}
	paramsHash, _ := canonicalParamsHash(req.Params)
	ch, err := e.store.CreateChallenge(activeDev.ID, req.ResourceID, req.ActionID, paramsHash, req.ExpectedControlRev, req.PlugCycleID, req.IdempotencyKey, e.nowFn())
	if errors.Is(err, store.ErrTooManyChallenges) {
		return store.ChallengeRecord{}, &ActionError{HTTPStatus: http.StatusTooManyRequests, Code: "rate_limited", Message: "待签名挑战过多，请稍后再试"}
	}
	return ch, err
}

// Execute validates idempotency FIRST, then resolves rules inside resource lock, checks revocation/preconditions/signatures, and dispatches.
func (e *Executor) Execute(ctx context.Context, dev store.Device, req ExecuteRequest) (store.CommandRecord, error) {
	if !e.isKnownResource(req.ResourceID) {
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusBadRequest, Code: "invalid_action", Message: ErrUnknownAction.Error()}
	}
	if len(req.IdempotencyKey) < 8 || len(req.IdempotencyKey) > 128 {
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusBadRequest, Code: "bad_idempotency_key", Message: "无效幂等键"}
	}
	paramsHash, paramsJSON := canonicalParamsHash(req.Params)
	payloadHash := sha256Str(fmt.Sprintf("%s|%s|%s|%d|%s", req.ResourceID, req.ActionID, paramsHash, req.ExpectedControlRev, req.PlugCycleID))

	// Check existing command receipt BEFORE rate-limits or precondition checks so retries stay idempotent.
	if existing, found, err := e.store.LookupCommandByIdempotencyKey(dev.ID, req.IdempotencyKey); err != nil {
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusInternalServerError, Code: "store_error", Message: "查询指令记录失败"}
	} else if found {
		if existing.PayloadHash != payloadHash {
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusConflict, Code: "idempotency_conflict", Message: "相同幂等键参数不一致"}
		}
		return existing, nil
	}
	if !e.hasUpstreamFor(req.ResourceID) {
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "控制通道未就绪，处于只读待命状态"}
	}

	lk := e.resourceLock(req.ResourceID)
	lk.Lock()
	defer lk.Unlock()

	// Re-check device active status and session family inside the lock so revoked devices/sessions cannot dispatch queued actions.
	if activeDev, err := e.store.GetActiveDevice(dev.ID); err != nil {
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusUnauthorized, Code: "device_revoked", Message: "设备未授权或已被撤销"}
	} else {
		dev = activeDev
	}
	if req.SessionFamilyID != "" {
		active, sErr := e.store.IsSessionFamilyActive(dev.ID, req.SessionFamilyID, e.nowFn())
		if sErr != nil {
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusServiceUnavailable, Code: "store_unavailable", Message: "会话状态校验暂时不可用"}
		}
		if !active {
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusUnauthorized, Code: "session_revoked", Message: "会话已失效或已被撤销，请重新配对"}
		}
	}

	now := e.nowFn()
	spec, call, err := e.resolveAction(req.ResourceID, req.ActionID, req.Params)
	if err != nil {
		var actErr *ActionError
		if errors.As(err, &actErr) {
			return store.CommandRecord{}, actErr
		}
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusBadRequest, Code: "invalid_action", Message: err.Error()}
	}

	if spec.Level == "L4" {
		e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, "l4_forbidden", now)
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusForbidden, Code: "l4_forbidden", Message: "高危 L4 操作已永久禁用"}
	}
	if !e.checkRate(dev.ID, spec, now) {
		e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, "rate_limited", now)
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusTooManyRequests, Code: "rate_limited", Message: "操作过于频繁，请稍后再试"}
	}

	curRev := int64(0)
	vehStateRev := ""
	if spec.Precondition || spec.Level == "L3" {
		curRev, vehStateRev, err = e.verifyPreconditionLocked(req.ResourceID, req.ActionID, req.ExpectedControlRev, req.PlugCycleID, req.Params)
		if err != nil {
			e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, err.Error(), now)
			return store.CommandRecord{}, err
		}
	} else {
		snap, ok := e.engine.Module(req.ResourceID)
		if ok {
			curRev = snap.ControlRev
		}
		if req.ResourceID == e.cfg.Resources.Vehicle.ID && (e.vehicleCmd != nil || e.cfg.DirectVehicle.Enabled) {
			if !ok || snap.Stale {
				e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, "upstream_stale", now)
				return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "直连车控遥测尚未就绪，拒绝以其他来源状态执行控制"}
			}
			if src, _ := snap.Data["source"].(string); src != "provider" {
				e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, "upstream_stale", now)
				return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "直连车控遥测尚未就绪，拒绝以其他来源状态执行控制"}
			}
			rawRev, _ := snap.Data["stateRev"].(string)
			vehStateRev = strings.TrimSpace(rawRev)
			if vehStateRev == "" {
				e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, "vehicle_state_rev_missing", now)
				return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_state_rev_missing", Message: "车端状态版本号缺失，请等待直连遥测同步后再试"}
			}
		}
	}
	if req.ResourceID == "room.entertainment" && req.ActionID == "pc_power_off" {
		if au, ok := e.upstream.(adminAwareUpstream); ok {
			var known, isAdmin bool
			if ref, okRef := e.upstream.(adminRefresherUpstream); okRef {
				known, isAdmin = ref.RefreshAdminStatus(ctx)
			} else {
				known, isAdmin = au.IsAdminKnown()
			}
			if !known || !isAdmin {
				reason := "ha_admin_required"
				msg := "HA 中 Domikia 账号未开启管理员权限，无法执行关机（请在 HA 设置 → 人员 → Domikia 开启管理员）"
				if !known {
					reason = "ha_admin_unknown"
					msg = "无法核实 HA 管理员权限，已按安全原则拦截关机"
				}
				e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, reason, now)
				return store.CommandRecord{}, &ActionError{
					HTTPStatus: http.StatusForbidden,
					Code:       reason,
					Message:    msg,
				}
			}
		}
	}

	var verifySig func(store.ChallengeRecord) error
	if spec.Level == "L3" {
		if dev.ActionKeyPolicy != "biometric_v2" {
			e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, "action_key_upgrade_required", now)
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusForbidden, Code: "action_key_upgrade_required", Message: "高危操作需先升级为系统人脸/指纹硬件密钥"}
		}
		if !dev.BiometricApproved {
			e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, "biometric_not_approved", now)
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusForbidden, Code: "biometric_not_approved", Message: "管理员尚未授权该设备执行生物识别高危操作"}
		}
		pub, err := auth.ParseP256PublicKey(dev.ActionPubB64)
		if err != nil {
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusForbidden, Code: "no_action_key", Message: "设备未绑定硬件高危确认密钥"}
		}
		verifySig = func(ch store.ChallengeRecord) error {
			if ch.ParamsHash != paramsHash || ch.ExpectedControlRev != req.ExpectedControlRev || ch.PlugCycleID != req.PlugCycleID {
				return auth.ErrInvalidSignature
			}
			msg := auth.CanonicalChallengeBytes(ch.ID, ch.DeviceID, ch.ResourceID, ch.ActionID, ch.ParamsHash, ch.ExpectedControlRev, ch.PlugCycleID, ch.IdempotencyKey, ch.Nonce)
			return auth.VerifyP256Signature(pub, msg, req.Signature)
		}
	}

	now = e.nowFn()
	rec := store.CommandRecord{
		CommandID:      "cmd_" + randomHex(10),
		DeviceID:       dev.ID,
		IdempotencyKey: req.IdempotencyKey,
		PayloadHash:    payloadHash,
		ResourceID:     req.ResourceID,
		ActionID:       req.ActionID,
		ParamsJSON:     paramsJSON,
		SecurityLevel:  spec.Level,
		Status:         "accepted",
		Message:        "已受理",
		ControlRev:     curRev,
		CreatedAt:      now,
		UpdatedAt:      now,
	}

	saved, replayed, err := e.store.ConsumeChallengeAndReserveCommand(rec, req.ChallengeID, req.SessionFamilyID, verifySig)
	if err != nil {
		if errors.Is(err, store.ErrIdempotencyConflict) {
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusConflict, Code: "idempotency_conflict", Message: "相同幂等键参数不一致"}
		}
		if errors.Is(err, store.ErrActionKeyConflict) {
			e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, "action_key_upgrade_required", now)
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusForbidden, Code: "action_key_upgrade_required", Message: "高危操作需先升级为系统人脸/指纹硬件密钥"}
		}
		if errors.Is(err, store.ErrChallengeInvalid) {
			e.store.RecordRejectedAudit(dev.ID, req.ResourceID, req.ActionID, spec.Level, "challenge_invalid", now)
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusForbidden, Code: "challenge_invalid", Message: "高危签名验证失败或挑战已失效"}
		}
		if errors.Is(err, store.ErrDeviceRevoked) {
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusUnauthorized, Code: "device_revoked", Message: "设备未授权或已被撤销"}
		}
		if errors.Is(err, store.ErrSessionRevoked) {
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusUnauthorized, Code: "session_revoked", Message: "会话已失效或已被撤销，请重新配对"}
		}
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusInternalServerError, Code: "store_error", Message: "指令入账失败"}
	}
	if replayed {
		return saved, nil
	}

	if err := e.store.UpdateCommandStatus(saved.CommandID, dev.ID, req.ResourceID, req.ActionID, spec.Level, "dispatched", "正在下发设备", curRev, e.nowFn()); err != nil {
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusInternalServerError, Code: "store_error", Message: "更新下发状态失败"}
	}
	timeout := 10 * time.Second
	useDirectVehicle := req.ResourceID == e.cfg.Resources.Vehicle.ID && e.vehicleCmd != nil
	useDirectCharger := req.ResourceID == e.cfg.Resources.Charger.ID && e.chargerCmd != nil
	if useDirectVehicle || useDirectCharger {
		timeout = 28 * time.Second
	}
	callCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	var callErr error
	switch {
	case useDirectVehicle:
		fwdParams := sanitizeDirectVehicleParams(req.ActionID, req.Params)
		fwdParams["_idempotencyKey"] = saved.CommandID
		fwdParams["_expectedStateRev"] = vehStateRev
		callErr = e.vehicleCmd.ExecuteAction(callCtx, req.ActionID, fwdParams)
	case useDirectCharger:
		fwdParams := map[string]any{
			"_idempotencyKey": saved.CommandID,
		}
		if req.PlugCycleID != "" {
			fwdParams["_expectedCycleId"] = req.PlugCycleID
		}
		switch req.ActionID {
		case "set_mode":
			if mode, ok := req.Params["mode"].(string); ok {
				fwdParams["mode"] = mode
			}
		case "set_target_soc":
			if soc, ok := toFiniteFloat(req.Params["soc"]); ok {
				fwdParams["soc"] = int(math.Round(soc))
			}
		case "set_guest_limit":
			if kwh, ok := toFiniteFloat(req.Params["kwh"]); ok {
				fwdParams["kwh"] = math.Round(kwh*10) / 10
			}
		case "guest_allow":
			if kwh, ok := toFiniteFloat(req.Params["kwh"]); ok {
				fwdParams["kwh"] = math.Round(kwh*10) / 10
			}
		}
		callErr = e.chargerCmd.ExecuteAction(callCtx, req.ActionID, fwdParams)
	case req.ResourceID == e.cfg.Resources.Vehicle.ID && e.cfg.DirectVehicle.Enabled:
		callErr = errors.New("直连车控通道未就绪，禁止回退 HA")
	case req.ResourceID == e.cfg.Resources.Charger.ID && e.cfg.DirectCharger.Enabled:
		callErr = errors.New("直连充电桩通道未就绪，禁止回退 HA")
	default:
		if req.ResourceID == e.cfg.Resources.Charger.ID && (req.ActionID == "start" || req.ActionID == "stop" || req.ActionID == "guest_allow" || req.ActionID == "guest_deny") {
			callErr = e.dispatchHAChargerSessionAction(callCtx, req.ActionID, req.PlugCycleID, saved.CommandID, req.Params)
		} else if call.domain == "" || call.service == "" {
			callErr = errors.New("该扩展控制需配置对应的外置 Provider 适配器")
		} else {
			callErr = e.upstream.CallService(callCtx, call.domain, call.service, call.data)
		}
	}
	doneTS := e.nowFn()
	if callErr != nil {
		status := "rejected"
		msg := "下发失败：" + callErr.Error()
		var upErr *ha.UpstreamError
		var indErr interface{ IsIndeterminate() bool }
		if errors.Is(callErr, context.DeadlineExceeded) || errors.Is(callErr, context.Canceled) || (errors.As(callErr, &upErr) && upErr.Indeterminate) || (errors.As(callErr, &indErr) && indErr.IsIndeterminate()) {
			status = "uncertain"
			msg = "指令网络超时或状态不明，结果待核实（不自动重发）"
		}
		if err := e.store.UpdateCommandStatus(saved.CommandID, dev.ID, req.ResourceID, req.ActionID, spec.Level, status, msg, curRev, doneTS); err != nil {
			return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusInternalServerError, Code: "store_error", Message: "持久化失败结果失败"}
		}
		saved.Status, saved.Message, saved.UpdatedAt = status, msg, doneTS
		e.engine.BroadcastCommandUpdate(dev.ID, saved)
		return saved, nil
	}

	if err := e.store.UpdateCommandStatus(saved.CommandID, dev.ID, req.ResourceID, req.ActionID, spec.Level, "confirmed", "已成功发送至设备", curRev, doneTS); err != nil {
		return store.CommandRecord{}, &ActionError{HTTPStatus: http.StatusInternalServerError, Code: "store_error", Message: "持久化成功回执失败"}
	}
	saved.Status, saved.Message, saved.UpdatedAt = "confirmed", "已成功发送至设备", doneTS
	e.engine.BroadcastCommandUpdate(dev.ID, saved)
	return saved, nil
}

// IsAutomationActionAllowed strictly restricts background/scene rules to verified L1/L2 actions (zero L3/L4/unverified writes).
func IsAutomationActionAllowed(resourceID, actionID string) bool {
	switch resourceID {
	case "vehicle.primary":
		switch actionID {
		case "ac_on", "ac_off", "ac_rapid_cool", "ac_rapid_heat", "defrost_set", "prepare_on", "prepare_off", "sentry_on", "refresh":
			return true
		}
	case "charger.primary":
		switch actionID {
		case "start", "stop", "set_mode", "set_target_soc", "refresh":
			return true
		}
	case "room.entertainment":
		switch actionID {
		case "light_toggle", "light_set", "mode_select", "scene_cinema", "tv_power":
			return true
		}
	case "room.living_room":
		switch actionID {
		case "toggle", "set_temperature":
			return true
		}
	}
	return false
}

// ValidateAutomationAction verifies that an automation rule action is both allowlisted and has valid typed params.
func (e *Executor) ValidateAutomationAction(resourceID, actionID string, params map[string]any) error {
	if !IsAutomationActionAllowed(resourceID, actionID) {
		return &ActionError{
			HTTPStatus: http.StatusBadRequest,
			Code:       "automation_action_forbidden",
			Message:    fmt.Sprintf("自动化安全护栏已禁用高危或未验操作: %s.%s", resourceID, actionID),
		}
	}
	if strings.HasPrefix(resourceID, "room.") {
		cardID, _ := params["cardId"].(string)
		roomID := strings.TrimPrefix(resourceID, "room.")
		for i := range e.cfg.Rooms {
			if e.cfg.Rooms[i].ID == roomID {
				for j := range e.cfg.Rooms[i].Cards {
					if e.cfg.Rooms[i].Cards[j].ID == cardID {
						for _, rule := range e.cfg.Rooms[i].Cards[j].Rules {
							switch rule.Then.EscalateTo {
							case "", "L0", "L1", "L2":
							default:
								return &ActionError{HTTPStatus: http.StatusBadRequest, Code: "automation_level_forbidden", Message: "包含 L3/L4 升级规则的设备禁止加入自动化"}
							}
						}
					}
				}
			}
		}
	}
	spec, _, err := e.resolveAction(resourceID, actionID, params)
	if err != nil {
		return err
	}
	if spec.Level != "L0" && spec.Level != "L1" && spec.Level != "L2" {
		return &ActionError{
			HTTPStatus: http.StatusBadRequest,
			Code:       "automation_level_forbidden",
			Message:    "自动化禁止执行 L3/L4 敏感指令",
		}
	}
	return nil
}

// sanitizeDirectVehicleParams keeps only explicit typed allowlisted keys for vehicle provider dispatch.
func sanitizeDirectVehicleParams(actionID string, raw map[string]any) map[string]any {
	clean := map[string]any{}
	if len(raw) == 0 {
		return clean
	}
	switch actionID {
	case "ac_on":
		if t, ok := toFiniteFloat(raw["tempC"]); ok {
			clean["tempC"] = t
		}
	case "ac_rapid_cool", "ac_rapid_heat", "defrost_set":
		if b, ok := raw["enabled"].(bool); ok {
			clean["enabled"] = b
		}
	}
	return clean
}

// sanitizeAutomationParams builds a fresh map containing only explicit typed parameters allowed for dispatch.
func sanitizeAutomationParams(resourceID, actionID string, raw map[string]any) map[string]any {
	clean := map[string]any{}
	if len(raw) == 0 {
		return clean
	}
	if resourceID == "vehicle.primary" && actionID == "ac_on" {
		if t, ok := toFiniteFloat(raw["tempC"]); ok {
			clean["tempC"] = t
		}
	} else if resourceID == "vehicle.primary" && (actionID == "ac_rapid_cool" || actionID == "ac_rapid_heat" || actionID == "defrost_set") {
		if b, ok := raw["enabled"].(bool); ok {
			clean["enabled"] = b
		}
	} else if resourceID == "charger.primary" && actionID == "set_mode" {
		if m, ok := raw["mode"].(string); ok {
			clean["mode"] = m
		}
	} else if resourceID == "charger.primary" && actionID == "set_target_soc" {
		if s, ok := toFiniteFloat(raw["soc"]); ok {
			clean["soc"] = s
		}
	} else if strings.HasPrefix(resourceID, "room.") {
		if cid, ok := raw["cardId"].(string); ok && cid != "" {
			clean["cardId"] = cid
		}
		if m, ok := raw["mode"].(string); ok && m != "" {
			clean["mode"] = m
		}
		if b, ok := toFiniteFloat(raw["brightnessPct"]); ok {
			clean["brightnessPct"] = b
		}
		if k, ok := toFiniteFloat(raw["colorTempK"]); ok {
			clean["colorTempK"] = k
		}
		if on, ok := raw["on"].(bool); ok {
			clean["on"] = on
		}
		if temp, ok := toFiniteFloat(raw["temperature"]); ok {
			clean["temperature"] = temp
		}
	}
	return clean
}

// ExecuteAutomated validates allowlist, device revocation, strict parking/freshness preconditions, rate limits, and dispatches under resourceLock.
func (e *Executor) ExecuteAutomated(ctx context.Context, actorID, resourceID, actionID string, params map[string]any, dryRun bool) (string, error) {
	return e.ExecuteAutomatedOwned(ctx, actorID, "", resourceID, actionID, params, dryRun)
}

type AutomatedGuardOpts struct {
	RuleID              string
	RuleUID             string
	ExpectedRuleVersion int64
	RequireRuleEnabled  bool
	CheckConditions     func(now int64) (bool, string)
}

func (e *Executor) ExecuteAutomatedOwned(ctx context.Context, actorID, ownerDeviceID, resourceID, actionID string, params map[string]any, dryRun bool) (string, error) {
	return e.ExecuteAutomatedOwnedWithSession(ctx, actorID, ownerDeviceID, "", resourceID, actionID, params, dryRun)
}

func (e *Executor) ExecuteAutomatedOwnedWithSession(ctx context.Context, actorID, ownerDeviceID, sessionFamilyID, resourceID, actionID string, params map[string]any, dryRun bool) (string, error) {
	return e.ExecuteAutomatedWithGuards(ctx, actorID, ownerDeviceID, sessionFamilyID, AutomatedGuardOpts{}, resourceID, actionID, params, dryRun)
}

func (e *Executor) ExecuteAutomatedWithGuards(ctx context.Context, actorID, ownerDeviceID, sessionFamilyID string, opts AutomatedGuardOpts, resourceID, actionID string, params map[string]any, dryRun bool) (string, error) {
	if !e.isKnownResource(resourceID) {
		return "", &ActionError{
			HTTPStatus: http.StatusBadRequest,
			Code:       "invalid_action",
			Message:    ErrUnknownAction.Error(),
		}
	}
	if !IsAutomationActionAllowed(resourceID, actionID) {
		return "", &ActionError{
			HTTPStatus: http.StatusForbidden,
			Code:       "automation_action_forbidden",
			Message:    "自动化安全护栏已拦截该动作",
		}
	}
	cleanParams := sanitizeAutomationParams(resourceID, actionID, params)

	lk := e.resourceLock(resourceID)
	lk.Lock()
	defer lk.Unlock()

	now := e.nowFn()
	// Re-check device, rule-owner, and initiating session family status inside the lock before dispatch.
	if actorID != "" && !strings.HasPrefix(actorID, "automation:") {
		if _, err := e.store.GetActiveDevice(actorID); err != nil {
			return "", &ActionError{HTTPStatus: http.StatusUnauthorized, Code: "device_revoked", Message: "设备未授权或已被撤销"}
		}
		if sessionFamilyID != "" {
			active, sErr := e.store.IsSessionFamilyActive(actorID, sessionFamilyID, now)
			if sErr != nil {
				return "", &ActionError{HTTPStatus: http.StatusServiceUnavailable, Code: "store_unavailable", Message: "会话状态校验暂时不可用"}
			}
			if !active {
				return "", &ActionError{HTTPStatus: http.StatusUnauthorized, Code: "session_revoked", Message: "会话已失效或已被撤销，请重新配对"}
			}
		}
	}
	if ownerDeviceID != "" {
		if _, err := e.store.GetActiveDevice(ownerDeviceID); err != nil {
			return "", &ActionError{HTTPStatus: http.StatusUnauthorized, Code: "device_revoked", Message: "规则所属设备已被撤销，已拦截自动化执行"}
		}
	}
	if opts.RuleID != "" {
		valid, vErr := e.store.IsAutomationReservationValid(opts.RuleID, opts.RuleUID, opts.ExpectedRuleVersion, opts.RequireRuleEnabled)
		if vErr != nil {
			return "", &ActionError{HTTPStatus: http.StatusServiceUnavailable, Code: "store_unavailable", Message: "自动化规则状态校验暂时不可用"}
		}
		if !valid {
			return "", &ActionError{HTTPStatus: http.StatusConflict, Code: "rule_revoked", Message: "自动化规则已禁用、修改或被撤销，已拦截执行"}
		}
	}
	if opts.CheckConditions != nil {
		if okCond, reason := opts.CheckConditions(now); !okCond {
			return "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "condition_not_met", Message: "自动化前置条件在执行前不再满足：" + reason}
		}
	}

	if err := e.ValidateAutomationAction(resourceID, actionID, cleanParams); err != nil {
		return "", err
	}

	spec, call, err := e.resolveAction(resourceID, actionID, cleanParams)
	if err != nil {
		var actErr *ActionError
		if errors.As(err, &actErr) {
			return "", actErr
		}
		return "", &ActionError{HTTPStatus: http.StatusBadRequest, Code: "invalid_action", Message: err.Error()}
	}
	if spec.Level != "L0" && spec.Level != "L1" && spec.Level != "L2" {
		e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "rejected", "automation_level_forbidden", "", now)
		return "", &ActionError{HTTPStatus: http.StatusForbidden, Code: "automation_level_forbidden", Message: "自动化禁止执行 L3/L4 指令"}
	}

	upstreamReady := e.hasUpstreamFor(resourceID)
	if !dryRun && !upstreamReady {
		e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "rejected", "upstream_stale", "", now)
		return "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "控制通道未就绪，已跳过执行"}
	}

	plugCycleID := ""
	vehStateRev := ""
	var expectedRev int64
	snap, ok := e.engine.Module(resourceID)
	if ok {
		expectedRev = snap.ControlRev
		if resourceID == e.cfg.Resources.Charger.ID {
			plugCycleID, _ = snap.Data["plugCycleId"].(string)
		}
		if resourceID == e.cfg.Resources.Vehicle.ID {
			rawRev, _ := snap.Data["stateRev"].(string)
			vehStateRev = strings.TrimSpace(rawRev)
			if snap.MeasuredAt == nil || now-*snap.MeasuredAt > 300 || *snap.MeasuredAt-now > 15 {
				e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "rejected", "vehicle_measurement_stale", "", now)
				return "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_state_stale", Message: "车辆测量帧缺失或已过期，已拦截自动化写入"}
			}
		}
	}

	if spec.Precondition {
		_, validatedStateRev, err := e.verifyPreconditionSnapshot(snap, ok, resourceID, actionID, expectedRev, plugCycleID, params)
		if err != nil {
			if !dryRun {
				e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "rejected", err.Error(), "", now)
			}
			return "", err
		}
		if validatedStateRev != "" {
			vehStateRev = validatedStateRev
		}
	} else if resourceID == e.cfg.Resources.Vehicle.ID && (e.vehicleCmd != nil || e.cfg.DirectVehicle.Enabled) {
		if !ok || snap.Stale {
			if !dryRun {
				e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "rejected", "upstream_stale", "", now)
			}
			return "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "直连车控遥测尚未就绪，拒绝以其他来源状态执行自动化写入"}
		}
		if src, _ := snap.Data["source"].(string); src != "provider" {
			if !dryRun {
				e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "rejected", "upstream_stale", "", now)
			}
			return "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "upstream_stale", Message: "直连车控遥测尚未就绪，拒绝以其他来源状态执行自动化写入"}
		}
		if vehStateRev == "" {
			if !dryRun {
				e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "rejected", "vehicle_state_rev_missing", "", now)
			}
			return "", &ActionError{HTTPStatus: http.StatusPreconditionFailed, Code: "vehicle_state_rev_missing", Message: "车端状态版本号缺失，已拦截自动化写入"}
		}
	}

	if dryRun {
		note := fmt.Sprintf("演练通过：%s.%s（L%s 安全校验通过）", resourceID, actionID, strings.TrimPrefix(spec.Level, "L"))
		if !upstreamReady {
			note += " [注：当前通道待命]"
		}
		e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "dry_run", note, "", now)
		return note, nil
	}

	if !e.checkRate(actorID, spec, now) {
		e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "rejected", "rate_limited", "", now)
		return "", &ActionError{HTTPStatus: http.StatusTooManyRequests, Code: "rate_limited", Message: "自动化触发过于频繁，已限流"}
	}

	timeout := 10 * time.Second
	useDirectVehicle := resourceID == e.cfg.Resources.Vehicle.ID && e.vehicleCmd != nil
	useDirectCharger := resourceID == e.cfg.Resources.Charger.ID && e.chargerCmd != nil
	if useDirectVehicle || useDirectCharger {
		timeout = 28 * time.Second
	}
	callCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	var callErr error
	switch {
	case useDirectVehicle:
		fwdParams := sanitizeDirectVehicleParams(actionID, cleanParams)
		fwdParams["_idempotencyKey"] = "auto_" + randomHex(10)
		fwdParams["_expectedStateRev"] = vehStateRev
		callErr = e.vehicleCmd.ExecuteAction(callCtx, actionID, fwdParams)
	case useDirectCharger:
		fwdParams := make(map[string]any, len(cleanParams)+2)
		for k, v := range cleanParams {
			fwdParams[k] = v
		}
		fwdParams["_idempotencyKey"] = "auto_" + randomHex(10)
		if plugCycleID != "" {
			fwdParams["_expectedCycleId"] = plugCycleID
		}
		callErr = e.chargerCmd.ExecuteAction(callCtx, actionID, fwdParams)
	case resourceID == e.cfg.Resources.Vehicle.ID && e.cfg.DirectVehicle.Enabled:
		callErr = errors.New("直连车控通道未就绪，禁止回退 HA")
	case resourceID == e.cfg.Resources.Charger.ID && e.cfg.DirectCharger.Enabled:
		callErr = errors.New("直连充电桩通道未就绪，禁止回退 HA")
	default:
		if resourceID == e.cfg.Resources.Charger.ID && (actionID == "start" || actionID == "stop") {
			callErr = e.dispatchHAChargerSessionAction(callCtx, actionID, plugCycleID, "auto_"+randomHex(10), cleanParams)
		} else if call.domain == "" || call.service == "" {
			callErr = errors.New("该控制通道未启用")
		} else {
			callErr = e.upstream.CallService(callCtx, call.domain, call.service, call.data)
		}
	}

	doneTS := e.nowFn()
	if callErr != nil {
		reason := "下发失败：" + callErr.Error()
		e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "rejected", reason, "", doneTS)
		return "", callErr
	}
	e.store.RecordAudit(actorID, resourceID, actionID, spec.Level, "confirmed", "自动化已执行", "", doneTS)
	return "已成功执行", nil
}

func canonicalParamsHash(params map[string]any) (string, string) {
	if len(params) == 0 {
		return sha256Str("{}"), "{}"
	}
	b, _ := json.Marshal(params)
	return sha256Str(string(b)), string(b)
}

func sha256Str(s string) string {
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:])
}

func splitEntityService(entityID, defaultDomain string) (string, string) {
	if parts := strings.SplitN(strings.TrimSpace(entityID), ".", 2); len(parts) == 2 {
		return parts[0], parts[1]
	}
	return defaultDomain, entityID
}

func (e *Executor) haChargerSessionScript(actionID string) (string, string) {
	ch := e.cfg.Resources.Charger
	switch actionID {
	case "start":
		return ch.StartScript, "charger_session_script_required"
	case "stop":
		return ch.StopScript, "charger_session_script_required"
	case "guest_allow":
		return ch.GuestAllowScript, "guest_allow_script_required"
	case "guest_deny":
		return ch.GuestDenyScript, "charger_session_script_required"
	default:
		return "", ""
	}
}

func (e *Executor) dispatchHAChargerSessionAction(ctx context.Context, actionID, plugCycleID, commandID string, params map[string]any) error {
	scriptID, errCode := e.haChargerSessionScript(actionID)
	if errCode == "" || !isValidHAScriptEntity(scriptID) || plugCycleID == "" {
		return errors.New("HA 通道缺少原子校枪脚本或插枪会话标识")
	}
	vars := map[string]any{
		"action":          actionID,
		"plug_cycle_id":   plugCycleID,
		"idempotency_key": commandID,
	}
	if actionID == "guest_allow" {
		limitID := strings.TrimSpace(e.cfg.Resources.Charger.GuestLimit)
		if limitID == "" {
			return errors.New("未配置访客限额实体 guest_limit，拒绝开启访客授权")
		}
		vars["guest_limit_entity"] = limitID
		if kwh, ok := toFiniteFloat(params["kwh"]); ok {
			vars["kwh"] = math.Round(kwh*10) / 10
		}
	}
	return e.upstream.CallService(ctx, "script", strings.TrimPrefix(strings.TrimSpace(scriptID), "script."), vars)
}

func isValidHAScriptEntity(entityID string) bool {
	s := strings.TrimSpace(entityID)
	if !strings.HasPrefix(s, "script.") {
		return false
	}
	obj := s[len("script."):]
	if len(obj) == 0 {
		return false
	}
	for i := 0; i < len(obj); i++ {
		c := obj[i]
		isValid := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'
		if !isValid {
			return false
		}
	}
	return true
}

func toFiniteFloat(v any) (float64, bool) {
	switch x := v.(type) {
	case float64:
		return x, !math.IsNaN(x) && !math.IsInf(x, 0)
	case int:
		return float64(x), true
	case int64:
		return float64(x), true
	case json.Number:
		f, err := x.Float64()
		return f, err == nil && !math.IsNaN(f) && !math.IsInf(f, 0)
	}
	return 0, false
}

func randomHex(n int) string {
	b := make([]byte, n)
	_, _ = randRead(b)
	return hex.EncodeToString(b)
}
