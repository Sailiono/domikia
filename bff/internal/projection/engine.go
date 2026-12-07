package projection

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/Sailiono/domikia/bff/internal/charger"
	"github.com/Sailiono/domikia/bff/internal/config"
	"github.com/Sailiono/domikia/bff/internal/ha"
	"github.com/Sailiono/domikia/bff/internal/provider"
	"github.com/Sailiono/domikia/bff/internal/store"
)

const (
	ringCapacity     = 256
	coalesceInterval = 150 * time.Millisecond
)

type ModuleSnapshot struct {
	Module     string         `json:"module"`
	Epoch      string         `json:"epoch"`
	Rev        int64          `json:"rev"`
	ControlRev int64          `json:"controlRev"`
	ObservedAt int64          `json:"observedAt"`
	MeasuredAt *int64         `json:"measuredAt"`
	Stale      bool           `json:"stale"`
	Data       map[string]any `json:"data"`
}

type SnapshotEnvelope struct {
	Epoch             string                    `json:"epoch"`
	GeneratedAt       int64                     `json:"generatedAt"`
	UpstreamConnected bool                      `json:"upstreamConnected"`
	Modules           map[string]ModuleSnapshot `json:"modules"`
}

type PatchRecord struct {
	Module     string         `json:"module"`
	BaseRev    int64          `json:"baseRev"`
	Rev        int64          `json:"rev"`
	ControlRev int64          `json:"controlRev"`
	Changed    map[string]any `json:"changed"`
	Removed    []string       `json:"removed,omitempty"`
	Urgent     bool           `json:"-"`
}

type StreamFrame struct {
	Type    string         `json:"type"`
	TS      int64          `json:"ts"`
	Epoch   string         `json:"epoch,omitempty"`
	Module  string         `json:"module,omitempty"`
	BaseRev int64          `json:"baseRev,omitempty"`
	Rev     int64          `json:"rev,omitempty"`
	CtrlRev int64          `json:"controlRev,omitempty"`
	Changed map[string]any `json:"changed,omitempty"`
	Removed []string       `json:"removed,omitempty"`
	Reason  string         `json:"reason,omitempty"`
	Command any            `json:"command,omitempty"`
}

type Subscriber struct {
	ID       string
	DeviceID string
	Modules  map[string]bool
	Ch       chan StreamFrame
	Done     chan struct{}
}

// Engine holds trimmed entity state, projects strong-typed DTO modules, and emits coalesced patches.
type Engine struct {
	cfg        config.Config
	epoch      string
	allowSet   map[string]struct{}
	energyIDs  map[string]struct{}
	chargerIDs map[string]struct{}
	store      *store.Store
	nowFn      func() int64

	mu                  sync.RWMutex
	upstreamConnected   bool
	haChargerObservedAt int64
	haTrackerObservedAt int64
	directVehicle       *provider.VehicleSnapshot
	directCharger       *charger.Snapshot
	raw                 map[string]ha.EntityState
	rawObservedAt       map[string]int64
	modules             map[string]ModuleSnapshot
	history             map[string][]PatchRecord
	subs                map[string]*Subscriber
	pending             map[string]PatchRecord
	flushScheduled      bool
	meterRecomputes     int64
}

func NewEngine(cfg config.Config, st *store.Store) *Engine {
	buf := make([]byte, 6)
	_, _ = rand.Read(buf)
	allow := make(map[string]struct{})
	for _, eid := range cfg.AllowlistedEntities() {
		allow[eid] = struct{}{}
	}
	eIDs := make(map[string]struct{})
	m := cfg.Resources.Meters
	for _, eid := range []string{
		m.HomeYearEnergy, m.HomeYearCost, m.ChargerMonthEnergy,
		m.ChargerYearEnergy, m.ChargerYearCost, m.ChargerLastedDate,
		m.ChargerMonthlyList, m.HomeMonthlyList,
		cfg.Resources.Charger.MonthEnergy, cfg.Resources.Charger.TotalEnergy,
	} {
		if eid != "" {
			eIDs[eid] = struct{}{}
		}
	}
	cIDs := make(map[string]struct{})
	ch := cfg.Resources.Charger
	for _, eid := range []string{
		ch.Status, ch.Plugged, ch.Charging, ch.Mode, ch.TargetSOC,
		ch.Power, ch.Voltage, ch.Current, ch.SessionEnergy,
		ch.Efficiency, ch.MonthEnergy, ch.TotalEnergy,
		ch.GuestAllow, ch.GuestAlert, ch.GuestLimit, ch.TokenDays,
	} {
		if eid != "" {
			cIDs[eid] = struct{}{}
		}
	}
	e := &Engine{
		cfg:           cfg,
		epoch:         "ep_" + hex.EncodeToString(buf),
		allowSet:      allow,
		energyIDs:     eIDs,
		chargerIDs:    cIDs,
		store:         st,
		nowFn:         func() int64 { return time.Now().Unix() },
		raw:           make(map[string]ha.EntityState),
		rawObservedAt: make(map[string]int64),
		modules:       make(map[string]ModuleSnapshot),
		history:       make(map[string][]PatchRecord),
		subs:          make(map[string]*Subscriber),
		pending:       make(map[string]PatchRecord),
	}
	e.reprojectAllLocked(e.nowFn(), false, true)
	return e
}

func (e *Engine) Epoch() string {
	return e.epoch
}

func (e *Engine) MeterRecomputeCount() int64 {
	e.mu.RLock()
	defer e.mu.RUnlock()
	return e.meterRecomputes
}

func (e *Engine) OnUpstreamStatus(connected bool) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.upstreamConnected == connected {
		return
	}
	e.upstreamConnected = connected
	e.reprojectAllLocked(e.nowFn(), false, true)
}

var vehicleControlKeys = []string{
	"online", "home", "socPct", "limitSocPct", "chargingState", "prepareActive", "sentryActive",
	"acActive", "targetTempC", "rapidCool", "rapidHeat", "defrostActive", "moving", "parked", "parkedKnown",
	"moveStatus", "moveStatusKnown", "speedKmh", "speedKnown", "chargePortOpen", "trunkOpen", "sunshadeOpen", "fridgeActive", "stateRev",
}

var chargerControlKeys = []string{
	"statusCode", "plugged", "pluggedKnown", "charging", "chargingKnown", "mode", "targetSocPct",
	"effectiveMaxSocPct", "effectiveMaxSocKnown", "guestAllow", "guestAllowKnown", "guestAlert", "guestLimitKwh", "plugCycleId",
}

func (e *Engine) OnDirectVehicle(snap provider.VehicleSnapshot) {
	e.mu.Lock()
	defer e.mu.Unlock()
	cp := snap
	e.directVehicle = &cp
	vehObservedAt := cp.ReceivedAt
	veh := e.projectVehicleLocked()
	e.applyModuleUpdateLocked(e.cfg.Resources.Vehicle.ID, vehObservedAt, veh.data, veh.measuredAt, !snap.Connected, vehicleControlKeys)
	// Re-project charger effectiveMaxSocPct since vehicle limitSocPct may have changed without advancing charger ObservedAt.
	chg := e.projectChargerLocked()
	chgStale := !e.upstreamConnected || e.haChargerObservedAt <= 0
	chgObservedAt := e.haChargerObservedAt
	if e.directCharger != nil {
		chgStale = !e.directCharger.Connected
		chgObservedAt = e.directCharger.ObservedAt
	} else if e.cfg.DirectCharger.Enabled {
		chgStale = true
		chgObservedAt = 0
	}
	e.applyModuleUpdateLocked(e.cfg.Resources.Charger.ID, chgObservedAt, chg.data, chg.measuredAt, chgStale, chargerControlKeys)
}

func (e *Engine) OnDirectCharger(snap charger.Snapshot) {
	e.mu.Lock()
	defer e.mu.Unlock()
	prev := e.directCharger
	cp := snap
	e.directCharger = &cp
	now := e.nowFn()
	chgObservedAt := cp.ObservedAt

	chg := e.projectChargerLocked()
	e.applyModuleUpdateLocked(e.cfg.Resources.Charger.ID, chgObservedAt, chg.data, chg.measuredAt, !snap.Connected, chargerControlKeys)

	recompute := prev == nil || prev.CurrentMonth != snap.CurrentMonth || !jsonEqual(prev.MonthChargerKwh, snap.MonthChargerKwh) || !jsonEqual(prev.MonthlyHistory, snap.MonthlyHistory) || !jsonEqual(prev.ExternalMonthly, snap.ExternalMonthly)
	if recompute {
		e.meterRecomputes++
		en := e.projectEnergyLocked(now)
		e.applyModuleUpdateLocked("energy.summary", now, en.data, en.measuredAt, !e.upstreamConnected, []string{"settledMeterKwh"})
	}
}

func (e *Engine) OnEntitySnapshot(states map[string]ha.EntityState) {
	e.mu.Lock()
	defer e.mu.Unlock()
	now := e.nowFn()
	nextRaw := make(map[string]ha.EntityState, len(states))
	nextObs := make(map[string]int64, len(states))
	hasCharger := false
	hasTracker := false
	trackerID := e.cfg.Resources.Vehicle.Tracker
	for eid, st := range states {
		if _, ok := e.allowSet[eid]; !ok {
			continue
		}
		nextRaw[eid] = st
		nextObs[eid] = now
		if _, isC := e.chargerIDs[eid]; isC {
			hasCharger = true
		}
		if trackerID != "" && eid == trackerID {
			hasTracker = true
		}
	}
	if hasCharger {
		e.haChargerObservedAt = now
	} else {
		e.haChargerObservedAt = 0
	}
	if hasTracker {
		e.haTrackerObservedAt = now
	} else {
		e.haTrackerObservedAt = 0
	}
	e.raw = nextRaw
	e.rawObservedAt = nextObs
	e.reprojectAllLocked(now, true, true)
}

func (e *Engine) OnEntityDelta(changed map[string]ha.EntityState, removedAttrs map[string][]string, removed []string) {
	e.mu.Lock()
	defer e.mu.Unlock()
	now := e.nowFn()
	touched := false
	touchedEnergy := false
	touchedCharger := false
	touchedTracker := false
	trackerID := e.cfg.Resources.Vehicle.Tracker
	for eid, st := range changed {
		if _, ok := e.allowSet[eid]; !ok {
			continue
		}
		prev := e.raw[eid]
		merged := st
		if merged.Attributes == nil && len(prev.Attributes) > 0 {
			merged.Attributes = cloneMap(prev.Attributes)
		} else if merged.Attributes != nil {
			cp := cloneMap(prev.Attributes)
			for k, v := range merged.Attributes {
				cp[k] = v
			}
			merged.Attributes = cp
		}
		if merged.State == "" && prev.State != "" {
			merged.State = prev.State
		}
		if merged.LastChanged == "" {
			merged.LastChanged = prev.LastChanged
		}
		if merged.LastUpdated == "" {
			merged.LastUpdated = prev.LastUpdated
		}
		if merged.LastReported == "" {
			merged.LastReported = prev.LastReported
		}
		e.raw[eid] = merged
		e.rawObservedAt[eid] = now
		touched = true
		if _, isE := e.energyIDs[eid]; isE {
			touchedEnergy = true
		}
		if _, isC := e.chargerIDs[eid]; isC {
			touchedCharger = true
		}
		if trackerID != "" && eid == trackerID {
			touchedTracker = true
		}
	}
	for eid, keys := range removedAttrs {
		if _, ok := e.allowSet[eid]; !ok {
			continue
		}
		st, exists := e.raw[eid]
		if !exists || len(st.Attributes) == 0 {
			continue
		}
		cp := cloneMap(st.Attributes)
		for _, k := range keys {
			delete(cp, k)
		}
		st.Attributes = cp
		e.raw[eid] = st
		touched = true
		if _, isE := e.energyIDs[eid]; isE {
			touchedEnergy = true
		}
		if _, isC := e.chargerIDs[eid]; isC {
			touchedCharger = true
		}
		if trackerID != "" && eid == trackerID {
			touchedTracker = true
		}
	}
	for _, eid := range removed {
		if _, ok := e.allowSet[eid]; !ok {
			continue
		}
		delete(e.raw, eid)
		delete(e.rawObservedAt, eid)
		touched = true
		if _, isE := e.energyIDs[eid]; isE {
			touchedEnergy = true
		}
		if _, isC := e.chargerIDs[eid]; isC {
			touchedCharger = true
		}
		if trackerID != "" && eid == trackerID {
			touchedTracker = true
		}
	}
	if !touched {
		return
	}
	if touchedCharger {
		e.haChargerObservedAt = now
	}
	if touchedTracker {
		e.haTrackerObservedAt = now
	}
	e.reprojectAllLocked(now, touchedEnergy, false)
}

func (e *Engine) Snapshot(filter []string) SnapshotEnvelope {
	e.mu.RLock()
	defer e.mu.RUnlock()
	mods := make(map[string]ModuleSnapshot)
	if len(filter) == 0 {
		for k, v := range e.modules {
			mods[k] = cloneModuleSnapshot(v)
		}
	} else {
		for _, k := range filter {
			if m, ok := e.modules[k]; ok {
				mods[k] = cloneModuleSnapshot(m)
			}
		}
	}
	return SnapshotEnvelope{
		Epoch:             e.epoch,
		GeneratedAt:       e.nowFn(),
		UpstreamConnected: e.upstreamConnected,
		Modules:           mods,
	}
}

func (e *Engine) Module(id string) (ModuleSnapshot, bool) {
	e.mu.RLock()
	defer e.mu.RUnlock()
	m, ok := e.modules[id]
	if !ok {
		return ModuleSnapshot{}, false
	}
	return cloneModuleSnapshot(m), true
}

// Subscribe registers a stream subscriber without blocking under Engine mutex, returning initial hello/catch-up frames separately.
func (e *Engine) Subscribe(id, deviceID string, modules []string, cursors map[string]int64) (*Subscriber, []StreamFrame) {
	modSet := make(map[string]bool)
	for _, m := range modules {
		if m != "" {
			modSet[m] = true
		}
	}
	sub := &Subscriber{
		ID:       id,
		DeviceID: deviceID,
		Modules:  modSet,
		Ch:       make(chan StreamFrame, 64),
		Done:     make(chan struct{}),
	}

	e.mu.Lock()
	defer e.mu.Unlock()
	e.subs[id] = sub

	now := e.nowFn()
	catchup := make([]StreamFrame, 0, 16)
	catchup = append(catchup, StreamFrame{Type: "hello", TS: now, Epoch: e.epoch})

	for modID, curRev := range cursors {
		if len(modSet) > 0 && !modSet[modID] {
			continue
		}
		curSnap, ok := e.modules[modID]
		if !ok || curRev == curSnap.Rev {
			continue
		}
		patches := e.patchesSinceLocked(modID, curRev)
		if patches == nil {
			catchup = append(catchup, StreamFrame{Type: "resync_required", TS: now, Epoch: e.epoch, Module: modID, Reason: "cursor_out_of_window"})
			continue
		}
		for _, p := range patches {
			catchup = append(catchup, frameFromPatch(now, e.epoch, p))
		}
	}
	return sub, catchup
}

func (e *Engine) Unsubscribe(id string) {
	e.mu.Lock()
	sub, ok := e.subs[id]
	if ok {
		delete(e.subs, id)
		close(sub.Done)
		close(sub.Ch)
	}
	e.mu.Unlock()
}

func (e *Engine) EvictDevice(deviceID string) {
	e.mu.Lock()
	defer e.mu.Unlock()
	for id, sub := range e.subs {
		if sub.DeviceID == deviceID {
			delete(e.subs, id)
			close(sub.Done)
			close(sub.Ch)
		}
	}
}

func (e *Engine) CloseAllStreams() {
	e.mu.Lock()
	defer e.mu.Unlock()
	for id, sub := range e.subs {
		delete(e.subs, id)
		close(sub.Done)
		close(sub.Ch)
	}
}

func (e *Engine) BroadcastCommandUpdate(deviceID string, rec store.CommandRecord) {
	e.mu.Lock()
	defer e.mu.Unlock()
	now := e.nowFn()
	frame := StreamFrame{
		Type:    "command_update",
		TS:      now,
		Epoch:   e.epoch,
		Command: rec,
	}
	for id, sub := range e.subs {
		if sub.DeviceID != deviceID {
			continue
		}
		select {
		case sub.Ch <- frame:
		default:
			select {
			case sub.Ch <- StreamFrame{Type: "resync_required", TS: now, Epoch: e.epoch, Reason: "slow_consumer"}:
			default:
				delete(e.subs, id)
				close(sub.Done)
				close(sub.Ch)
			}
		}
	}
}

func (e *Engine) reprojectAllLocked(now int64, recomputeEnergy, forceAll bool) {
	veh := e.projectVehicleLocked()
	vehStale := !e.upstreamConnected
	vehObservedAt := int64(0)
	if veh.measuredAt != nil {
		vehObservedAt = *veh.measuredAt
	}
	if e.directVehicle != nil {
		vehStale = !e.directVehicle.Connected
		vehObservedAt = e.directVehicle.ReceivedAt
	} else if e.cfg.DirectVehicle.Enabled {
		vehStale = true
		vehObservedAt = 0
	}
	e.applyModuleUpdateLocked(e.cfg.Resources.Vehicle.ID, vehObservedAt, veh.data, veh.measuredAt, vehStale, vehicleControlKeys)

	chg := e.projectChargerLocked()
	chgStale := !e.upstreamConnected || e.haChargerObservedAt <= 0
	chgObservedAt := e.haChargerObservedAt
	if e.directCharger != nil {
		chgStale = !e.directCharger.Connected
		chgObservedAt = e.directCharger.ObservedAt
	} else if e.cfg.DirectCharger.Enabled {
		chgStale = true
		chgObservedAt = 0
	}
	e.applyModuleUpdateLocked(e.cfg.Resources.Charger.ID, chgObservedAt, chg.data, chg.measuredAt, chgStale, chargerControlKeys)

	if recomputeEnergy || forceAll {
		e.meterRecomputes++
		en := e.projectEnergyLocked(now)
		e.applyModuleUpdateLocked("energy.summary", now, en.data, en.measuredAt, !e.upstreamConnected, []string{"settledMeterKwh"})
	}

	ent := e.projectEntertainmentLocked()
	e.applyModuleUpdateLocked("room.entertainment", now, ent.data, ent.measuredAt, !e.upstreamConnected, []string{
		"pcOnline", "pcStage", "lightOn", "activeMode", "tvState", "atvState", "atvKeyboardFocus",
	})

	for _, room := range e.cfg.Rooms {
		if room.ID == "entertainment" {
			continue
		}
		rm, rmObs := e.projectGenericRoomLocked(room, now)
		e.applyModuleUpdateLocked("room."+room.ID, rmObs, rm.data, rm.measuredAt, !e.upstreamConnected, []string{"cards"})
	}
}

type projectedModule struct {
	data       map[string]any
	measuredAt *int64
}

func (e *Engine) haHomeWithMeasuredAtLocked(trackerID string) (any, any) {
	if trackerID == "" || !e.upstreamConnected {
		return nil, nil
	}
	trEnt, ok := e.raw[trackerID]
	if !ok {
		return nil, nil
	}
	var home any = nil
	if trEnt.State == "home" {
		home = true
	} else if trEnt.State != "" && trEnt.State != "unknown" && trEnt.State != "unavailable" {
		home = false
	}
	if home == nil {
		return nil, nil
	}
	now := e.nowFn()
	ts := parseTimestamp(trEnt.LastUpdated)
	if ts == nil {
		ts = parseTimestamp(trEnt.LastChanged)
	}
	if ts == nil || *ts-now > 15 {
		return home, nil
	}
	t := *ts
	if e.haTrackerObservedAt > 0 && e.haTrackerObservedAt < t {
		t = e.haTrackerObservedAt
	}
	return home, t
}

func (e *Engine) projectVehicleLocked() projectedModule {
	v := e.cfg.Resources.Vehicle

	pers := e.raw[v.PersonalizedRange]
	ls := e.raw[v.LearningStatus]
	published := false
	if b, ok := pers.Attributes["predictions_published"].(bool); ok {
		published = b
	} else if b, ok := ls.Attributes["predictions_published"].(bool); ok {
		published = b
	} else if numAttrOrState(pers) != nil {
		published = true
	}
	var persRange any = nil
	if published {
		persRange = derefFloat(numAttrOrState(pers))
	}

	if e.directVehicle != nil {
		dv := e.directVehicle
		var home any = nil
		var homeMeasuredAt any = nil
		if dv.Home != nil {
			home = *dv.Home
			if dv.MeasuredAt != nil {
				homeMeasuredAt = *dv.MeasuredAt
			}
		} else {
			home, homeMeasuredAt = e.haHomeWithMeasuredAtLocked(v.Tracker)
		}
		var limitSoc any = nil
		if dv.LimitSOCPct != nil {
			limitSoc = *dv.LimitSOCPct
		}
		var lockedAny any = nil
		if dv.Locked != nil {
			lockedAny = *dv.Locked
		}
		return projectedModule{
			measuredAt: dv.MeasuredAt,
			data: map[string]any{
				"source":               "provider",
				"name":                 nonEmptyOrDefault(v.Title, "My EV"),
				"online":               dv.Online,
				"home":                 home,
				"homeMeasuredAt":       homeMeasuredAt,
				"socPct":               derefFloat(dv.SOCPct),
				"limitSocPct":          limitSoc,
				"chargingState":        nonEmptyOrNil(dv.ChargingState),
				"cltcRangeKm":          derefFloat(dv.CLTCRangeKm),
				"comprehensiveRangeKm": derefFloat(dv.ComprehensiveRangeKm),
				"personalizedRangeKm":  persRange,
				"fullRangeMonthKm":     derefFloat(numAttrOrState(e.raw[v.FullRangeMonth])),
				"cautiousRangeKm":      derefFloat(numAttrOrState(e.raw[v.CautiousRange])),
				"learningStatus":       nonEmptyOrNil(ls.State),
				"predictionsPublished": published,
				"odometerKm":           derefFloat(dv.OdometerKm),
				"cabinTempC":           derefFloat(dv.CabinTempC),
				"targetTempC":          derefFloat(dv.TargetTempC),
				"outsideTempC":         derefFloat(dv.OutsideTempC),
				"insidePm25":           derefInt(dv.InsidePM25),
				"tiresBar": map[string]any{
					"fl": optMapFloat(dv.TiresBar, "fl"),
					"fr": optMapFloat(dv.TiresBar, "fr"),
					"rl": optMapFloat(dv.TiresBar, "rl"),
					"rr": optMapFloat(dv.TiresBar, "rr"),
				},
				"tireTempsC": map[string]any{
					"fl": optMapFloat(dv.TireTempsC, "fl"),
					"fr": optMapFloat(dv.TireTempsC, "fr"),
					"rl": optMapFloat(dv.TireTempsC, "rl"),
					"rr": optMapFloat(dv.TireTempsC, "rr"),
				},
				"prepareActive":          dv.PrepareActive,
				"sentryActive":           dv.SentryActive,
				"stateRev":               strings.TrimSpace(dv.StateRev),
				"moving":                 dv.Moving,
				"parked":                 derefBoolPtr(dv.Parked),
				"parkedKnown":            dv.Parked != nil,
				"moveStatus":             derefInt(dv.MoveStatus),
				"moveStatusKnown":        dv.MoveStatus != nil && dv.MoveStatusKnown,
				"speedKmh":               derefFloat(dv.SpeedKmh),
				"speedKnown":             dv.SpeedKnown && dv.SpeedKmh != nil,
				"gear":                   derefInt(dv.Gear),
				"gearKnown":              dv.GearKnown && dv.Gear != nil,
				"chargePowerKw":          derefFloat(dv.ChargePowerKw),
				"chargeVoltageV":         derefFloat(dv.ChargeVoltageV),
				"chargeCurrentA":         derefFloat(dv.ChargeCurrentA),
				"remainChargeMin":        derefInt(dv.RemainChargeMin),
				"acPortOpen":             dv.ACPortOpen,
				"dcPortOpen":             dv.DCPortOpen,
				"chargePortOpen":         dv.ChargePortOpen,
				"acPlugged":              dv.ACPlugged,
				"dcPlugged":              dv.DCPlugged,
				"acActive":               dv.ACActive,
				"hvacKnown":              dv.HvacKnown,
				"rapidCool":              dv.RapidCool,
				"rapidHeat":              dv.RapidHeat,
				"defrostActive":          dv.DefrostActive,
				"steeringHeat":           dv.SteeringHeat,
				"steeringHeatLevel":      derefInt(dv.SteeringHeatLevel),
				"locked":                 lockedAny,
				"trunkOpen":              dv.TrunkOpen,
				"doorsOpen":              dv.DoorsOpen,
				"windowsOpen":            dv.WindowsOpen,
				"sunshadeOpen":           derefBoolPtr(dv.SunshadeOpen),
				"sunshadePosPct":         derefInt(dv.SunshadePosPct),
				"fridgeActive":           dv.FridgeActive,
				"fridgeMode":             nonEmptyOrNil(dv.FridgeMode),
				"fridgeTempC":            derefFloat(dv.FridgeTempC),
				"fridgeTargetTempC":      derefFloat(dv.FridgeTargetTempC),
				"avgConsumptionKwh":      derefFloat(dv.AvgConsumptionKwh),
				"totalAvgConsumptionKwh": derefFloat(dv.TotalAvgConsumptionKwh),
				"batteryTempC":           derefFloat(dv.BatteryTempC),
				"sohPct":                 derefFloat(dv.SohPct),
				"insideHumidity":         derefInt(dv.InsideHumidity),
				"insideCo2":              derefInt(dv.InsideCO2),
				"fragranceActive":        derefBoolPtr(dv.FragranceActive),
				"seatHeat":               dv.SeatHeat,
				"seatVent":               dv.SeatVent,
				"supportedControls":      dv.SupportedControls,
			},
		}
	}

	soc := numAttrOrState(e.raw[v.SOC])
	rawLimit := numAttrOrState(e.raw[v.LimitSOC])
	var limitSoc any = nil
	if rawLimit != nil && *rawLimit >= 50 && *rawLimit <= 100 {
		limitSoc = int(math.Round(*rawLimit))
	}
	home, homeMeasuredAt := e.haHomeWithMeasuredAtLocked(v.Tracker)

	var measuredAt *int64
	if ts := parseTimestamp(e.raw[v.Updated].State); ts != nil {
		measuredAt = ts
	} else if ts := parseTimestamp(e.raw[v.SOC].LastUpdated); ts != nil {
		measuredAt = ts
	}

	return projectedModule{
		measuredAt: measuredAt,
		data: map[string]any{
			"source":               "ha",
			"name":                 nonEmptyOrDefault(v.Title, "My EV"),
			"online":               stateBool(e.raw[v.Online].State),
			"home":                 home,
			"homeMeasuredAt":       homeMeasuredAt,
			"socPct":               derefFloat(soc),
			"limitSocPct":          limitSoc,
			"chargingState":        nonEmptyOrNil(e.raw[v.ChargeState].State),
			"cltcRangeKm":          derefFloat(numAttrOrState(e.raw[v.CLTCRange])),
			"comprehensiveRangeKm": derefFloat(numAttrOrState(e.raw[v.ComprehensiveRange])),
			"personalizedRangeKm":  persRange,
			"fullRangeMonthKm":     derefFloat(numAttrOrState(e.raw[v.FullRangeMonth])),
			"cautiousRangeKm":      derefFloat(numAttrOrState(e.raw[v.CautiousRange])),
			"learningStatus":       nonEmptyOrNil(ls.State),
			"predictionsPublished": published,
			"odometerKm":           derefFloat(numAttrOrState(e.raw[v.Odometer])),
			"cabinTempC":           derefFloat(numAttrOrState(e.raw[v.CabinTemp])),
			"targetTempC":          derefFloat(numAttrOrState(e.raw[v.TargetTemp])),
			"tiresBar": map[string]any{
				"fl": derefFloat(numAttrOrState(e.raw[v.TireFL])),
				"fr": derefFloat(numAttrOrState(e.raw[v.TireFR])),
				"rl": derefFloat(numAttrOrState(e.raw[v.TireRL])),
				"rr": derefFloat(numAttrOrState(e.raw[v.TireRR])),
			},
			"prepareActive":     stateBool(e.raw[v.PrepareSwitch].State),
			"sentryActive":      stateBool(e.raw[v.SentrySwitch].State),
			"supportedControls": []string{"prepare", "sentry"},
		},
	}
}

func derefInt64OrNil(p *int64) any {
	if p == nil {
		return nil
	}
	return *p
}

func (e *Engine) effectiveVehicleLimitLocked() (any, bool, string, any, any) {
	v := e.cfg.Resources.Vehicle
	if e.cfg.DirectVehicle.Enabled || e.directVehicle != nil {
		if e.directVehicle != nil && e.directVehicle.Connected && e.directVehicle.LimitSOCPct != nil && *e.directVehicle.LimitSOCPct >= 50 && *e.directVehicle.LimitSOCPct <= 100 {
			return *e.directVehicle.LimitSOCPct, true, "provider", e.directVehicle.ReceivedAt, derefInt64OrNil(e.directVehicle.MeasuredAt)
		}
		return nil, false, "provider", nil, nil
	}
	if e.upstreamConnected && v.LimitSOC != "" {
		if rawLimit := numAttrOrState(e.raw[v.LimitSOC]); rawLimit != nil && *rawLimit >= 50 && *rawLimit <= 100 {
			if obs := e.rawObservedAt[v.LimitSOC]; obs > 0 {
				meas := parseTimestamp(e.raw[v.LimitSOC].LastUpdated)
				if meas == nil {
					meas = parseTimestamp(e.raw[v.LimitSOC].LastChanged)
				}
				return int(math.Floor(*rawLimit)), true, "ha", obs, derefInt64OrNil(meas)
			}
		}
	}
	return nil, false, "ha", nil, nil
}

func (e *Engine) projectChargerLocked() projectedModule {
	ch := e.cfg.Resources.Charger
	v := e.cfg.Resources.Vehicle

	effMax, effMaxKnown, effMaxSource, effMaxObs, effMaxMeas := e.effectiveVehicleLimitLocked()

	if e.directCharger != nil {
		dc := e.directCharger
		hasStatusCode := dc.StatusCode == 101 || dc.StatusCode == 102 || dc.StatusCode == 104 || dc.StatusCode == 201
		statusPlugged := dc.StatusCode != 101
		statusCharging := dc.StatusCode == 104

		pluggedKnown := dc.Connected && dc.Plugged != nil
		plugged := dc.Plugged != nil && *dc.Plugged
		if pluggedKnown && hasStatusCode && plugged != statusPlugged {
			pluggedKnown = false
			plugged = false
		}

		chargingKnown := dc.Connected && dc.Charging != nil
		charging := dc.Charging != nil && *dc.Charging
		if chargingKnown && hasStatusCode && charging != statusCharging {
			chargingKnown = false
			charging = false
		}

		if chargingKnown && charging && pluggedKnown && !plugged {
			pluggedKnown = false
			plugged = false
			chargingKnown = false
			charging = false
		}
		var powerW any = nil
		if dc.PowerKw != nil {
			powerW = int64(math.Round(*dc.PowerKw * 1000))
		}
		var sessionWh any = nil
		if dc.SessionKwh != nil {
			sessionWh = int64(math.Round(*dc.SessionKwh * 1000))
		}
		var cycleID any = nil
		if pluggedKnown && plugged && dc.PlugCycleID != "" {
			cycleID = dc.PlugCycleID
		}
		guestAllowVal := dc.GuestAllow != nil && *dc.GuestAllow
		guestAllowKnown := e.directCharger.Connected && dc.GuestAllow != nil
		return projectedModule{
			measuredAt: dc.MeasuredAt,
			data: map[string]any{
				"source":                    "provider",
				"statusCode":                dc.StatusCode,
				"statusDesc":                nonEmptyOrDefault(dc.StatusDesc, "未知"),
				"plugged":                   plugged,
				"pluggedKnown":              pluggedKnown,
				"charging":                  charging,
				"chargingKnown":             chargingKnown,
				"vehicleTag":                nonEmptyOrDefault(dc.Vehicle, "idle"),
				"vehicleLabel":              nonEmptyOrDefault(dc.VehicleLabel, "未插枪"),
				"mode":                      nonEmptyOrNil(dc.Mode),
				"targetSocPct":              float64(dc.TargetSOC),
				"effectiveMaxSocPct":        effMax,
				"effectiveMaxSocKnown":      effMaxKnown,
				"effectiveMaxSocSource":     effMaxSource,
				"effectiveMaxSocObservedAt": effMaxObs,
				"effectiveMaxSocMeasuredAt": effMaxMeas,
				"powerW":                    powerW,
				"voltageV":                  derefFloat(dc.VoltageV),
				"currentA":                  derefFloat(dc.CurrentA),
				"sessionWh":                 sessionWh,
				"efficiencyPct":             derefFloat(dc.EfficiencyPct),
				"monthKwh":                  derefFloat(dc.MonthChargerKwh),
				"totalKwh":                  derefFloat(dc.TotalChargerKwh),
				"guestAllow":                guestAllowVal,
				"guestAllowKnown":           guestAllowKnown,
				"guestAlert":                dc.GuestAlert,
				"guestLimitKwh":             dc.GuestLimitKwh,
				"tokenDays":                 derefFloat(dc.TokenRefreshDays),
				"plugCycleId":               cycleID,
			},
		}
	}

	st := e.raw[ch.Status]
	statusCodeVal := numAttrOrNil(st.Attributes["status_code"])
	isExactInt := statusCodeVal != nil && math.Trunc(*statusCodeVal) == *statusCodeVal
	statusCode := 0
	if isExactInt {
		statusCode = int(*statusCodeVal)
	}
	statusDesc := nonEmptyOrDefault(st.State, "未知")
	pluggedState := strings.TrimSpace(e.raw[ch.Plugged].State)
	chargingState := strings.TrimSpace(e.raw[ch.Charging].State)
	hasStatusCode := isExactInt && (statusCode == 101 || statusCode == 102 || statusCode == 104 || statusCode == 201)
	statusPlugged := statusCode != 101
	statusCharging := statusCode == 104

	hasPlugSensor := pluggedState == "on" || pluggedState == "off"
	sensorPlugged := pluggedState == "on"
	var plugged, pluggedKnown bool
	if hasPlugSensor && hasStatusCode {
		if sensorPlugged == statusPlugged {
			pluggedKnown = true
			plugged = sensorPlugged
		}
	} else if hasPlugSensor {
		pluggedKnown = true
		plugged = sensorPlugged
	} else if hasStatusCode {
		pluggedKnown = true
		plugged = statusPlugged
	}

	hasChargeSwitch := chargingState == "on" || chargingState == "off"
	switchCharging := chargingState == "on"
	var charging, chargingKnown bool
	if hasChargeSwitch && hasStatusCode {
		if switchCharging == statusCharging {
			chargingKnown = true
			charging = switchCharging
		}
	} else if hasChargeSwitch {
		chargingKnown = true
		charging = switchCharging
	} else if hasStatusCode {
		chargingKnown = true
		charging = statusCharging
	}

	if chargingKnown && charging && pluggedKnown && !plugged {
		pluggedKnown = false
		plugged = false
		chargingKnown = false
		charging = false
	}

	targetSoc := derefFloat(numAttrOrState(e.raw[ch.TargetSOC]))

	powerKw := numAttrOrState(e.raw[ch.Power])
	var powerW any = nil
	if powerKw != nil {
		powerW = int64(math.Round(*powerKw * 1000))
	}
	sessKwh := numAttrOrState(e.raw[ch.SessionEnergy])
	var sessionWh any = nil
	if sessKwh != nil {
		sessionWh = int64(math.Round(*sessKwh * 1000))
	}

	stCycleRaw, _ := st.Attributes["plug_cycle_id"].(string)
	plugCycleRaw, _ := e.raw[ch.Plugged].Attributes["plug_cycle_id"].(string)
	stCycle := strings.TrimSpace(stCycleRaw)
	plugCycle := strings.TrimSpace(plugCycleRaw)
	var cycleID any
	if pluggedKnown && plugged {
		switch {
		case stCycle != "" && plugCycle != "":
			if stCycle == plugCycle {
				cycleID = stCycle
			}
		case stCycle != "":
			cycleID = stCycle
		case plugCycle != "":
			cycleID = plugCycle
		}
	}

	vehicleTag := st.Attributes["vehicle"]
	vehicleLbl := st.Attributes["vehicle_label"]
	if vehicleTag == nil {
		if !plugged {
			vehicleTag, vehicleLbl = "idle", "未插枪"
		} else if e.raw[v.Tracker].State == "home" {
			vehicleTag, vehicleLbl = "self", "Primary Vehicle"
		}
	}

	guestAllowState := strings.TrimSpace(e.raw[ch.GuestAllow].State)
	guestAllowKnown := guestAllowState == "on" || guestAllowState == "off"

	var measuredAt *int64
	corePresent := false
	for _, eid := range []string{ch.Status, ch.Plugged, ch.Charging, ch.GuestAllow} {
		if eid == "" {
			continue
		}
		stEnt, exists := e.raw[eid]
		if !exists {
			continue
		}
		corePresent = true
		ts := parseTimestamp(stEnt.LastUpdated)
		if ts == nil {
			ts = parseTimestamp(stEnt.LastChanged)
		}
		if ts == nil {
			measuredAt = nil
			break
		}
		if measuredAt == nil || *ts < *measuredAt {
			tVal := *ts
			measuredAt = &tVal
		}
	}
	if !corePresent {
		measuredAt = nil
	}

	return projectedModule{
		measuredAt: measuredAt,
		data: map[string]any{
			"source":                    "ha",
			"statusCode":                statusCode,
			"statusDesc":                statusDesc,
			"plugged":                   plugged,
			"pluggedKnown":              pluggedKnown,
			"charging":                  charging,
			"chargingKnown":             chargingKnown,
			"vehicleTag":                vehicleTag,
			"vehicleLabel":              vehicleLbl,
			"mode":                      nonEmptyOrNil(e.raw[ch.Mode].State),
			"targetSocPct":              targetSoc,
			"effectiveMaxSocPct":        effMax,
			"effectiveMaxSocKnown":      effMaxKnown,
			"effectiveMaxSocSource":     effMaxSource,
			"effectiveMaxSocObservedAt": effMaxObs,
			"effectiveMaxSocMeasuredAt": effMaxMeas,
			"powerW":                    powerW,
			"voltageV":                  derefFloat(numAttrOrState(e.raw[ch.Voltage])),
			"currentA":                  derefFloat(numAttrOrState(e.raw[ch.Current])),
			"sessionWh":                 sessionWh,
			"efficiencyPct":             derefFloat(numAttrOrState(e.raw[ch.Efficiency])),
			"monthKwh":                  derefFloat(numAttrOrState(e.raw[ch.MonthEnergy])),
			"totalKwh":                  derefFloat(numAttrOrState(e.raw[ch.TotalEnergy])),
			"guestAllow":                guestAllowState == "on",
			"guestAllowKnown":           guestAllowKnown,
			"guestAlert":                e.raw[ch.GuestAlert].State == "on",
			"guestLimitKwh":             derefFloat(numAttrOrState(e.raw[ch.GuestLimit])),
			"tokenDays":                 derefFloat(numAttrOrState(e.raw[ch.TokenDays])),
			"plugCycleId":               cycleID,
		},
	}
}

func (e *Engine) projectEnergyLocked(now int64) projectedModule {
	m := e.cfg.Resources.Meters
	chMonth := e.raw[e.cfg.Resources.Charger.MonthEnergy]
	gridMeterMonth := e.raw[m.ChargerMonthEnergy]
	gridList := toSlice(e.raw[m.ChargerMonthlyList].Attributes["graph"])
	chargerHist := toSlice(chMonth.Attributes["monthly_history"])
	extMonthly := toMap(chMonth.Attributes["external_monthly"])
	lastedDate := strings.TrimSpace(e.raw[m.ChargerLastedDate].State)
	meterCurKwh := derefFloatOrZero(numAttrOrState(gridMeterMonth))
	chargerCurKwh := derefFloatOrZero(numAttrOrState(chMonth))
	curMonthAttr, _ := chMonth.Attributes["current_month"].(string)

	if e.directCharger != nil {
		dc := e.directCharger
		if len(dc.MonthlyHistory) > 0 {
			conv := make([]any, 0, len(dc.MonthlyHistory))
			for _, item := range dc.MonthlyHistory {
				conv = append(conv, item)
			}
			chargerHist = conv
		}
		if dc.ExternalMonthly != nil {
			extMap := make(map[string]any, len(dc.ExternalMonthly))
			for k, v := range dc.ExternalMonthly {
				extMap[k] = v
			}
			extMonthly = extMap
		}
		if dc.MonthChargerKwh != nil {
			chargerCurKwh = *dc.MonthChargerKwh
		}
		if dc.CurrentMonth != "" {
			curMonthAttr = dc.CurrentMonth
		}
	}

	series, summary := computeDualMeterAndHomeExternal(
		gridList, chargerHist, extMonthly, lastedDate, meterCurKwh, chargerCurKwh, curMonthAttr,
		m.HomeFastChargePrice, m.HomeValleyPrice, now,
	)
	homeList := toSlice(e.raw[m.HomeMonthlyList].Attributes["graph"])
	homeRows := computeSingleMeterSeries("home", homeList, now)
	if e.store != nil {
		_ = e.store.UpsertMeterMonthlyBatch(series)
		_ = e.store.UpsertMeterMonthlyBatch(homeRows)
	}
	return projectedModule{
		data: map[string]any{
			"homeMeterYearKwh":     derefFloat(numAttrOrState(e.raw[m.HomeYearEnergy])),
			"homeMeterYearCostRmb": derefFloat(numAttrOrState(e.raw[m.HomeYearCost])),
			"chargerMeterYearKwh":  derefFloat(numAttrOrState(e.raw[m.ChargerYearEnergy])),
			"chargerMeterYearCost": derefFloat(numAttrOrState(e.raw[m.ChargerYearCost])),
			"chargerMeterMonthKwh": derefFloat(numAttrOrState(gridMeterMonth)),
			"lastedDate":           nonEmptyOrNil(lastedDate),
			"settledMeterKwh":      summary.SettledMeterKwh,
			"settledChargerKwh":    summary.SettledChargerKwh,
			"netLossKwh":           summary.NetLossKwh,
			"efficiencyPct":        summary.EfficiencyPct,
			"trackedHomeKwh":       summary.TrackedHomeKwh,
			"trackedExternalKwh":   summary.TrackedExternalKwh,
			"homeSharePct":         summary.HomeSharePct,
			"estimatedSavedRmb":    summary.EstimatedSavedRmb,
		},
	}
}

func (e *Engine) projectEntertainmentLocked() projectedModule {
	ent := e.cfg.Resources.Entertainment
	pcOnline := e.raw[ent.PCOnline].State == "on" || strings.TrimSpace(e.raw[ent.PCProbe].State) == "1"
	activeMode := ""
	for name, eid := range ent.ModeSwitches {
		if e.raw[eid].State == "on" {
			activeMode = name
			break
		}
	}
	tv := e.raw[ent.TVPlayer]
	light := e.raw[ent.Light]
	return projectedModule{
		data: map[string]any{
			"pcOnline":         pcOnline,
			"pcStage":          nonEmptyOrDefault(e.raw[ent.PCStage].State, "未知"),
			"lightOn":          light.State == "on",
			"lightingStatus":   nonEmptyOrNil(e.raw[ent.LightingStatus].State),
			"activeMode":       nonEmptyOrNil(activeMode),
			"brightnessPct":    brightnessPct(light.Attributes["brightness"]),
			"colorTempK":       light.Attributes["color_temp_kelvin"],
			"tvState":          nonEmptyOrDefault(tv.State, "unknown"),
			"tvSource":         tv.Attributes["source"],
			"tvVolume":         tv.Attributes["volume_level"],
			"atvState":         nonEmptyOrDefault(e.raw[ent.ATVPlayer].State, "unknown"),
			"atvKeyboardFocus": e.raw[ent.ATVFocus].State == "on",
			"speakerState":     nonEmptyOrDefault(e.raw[ent.SpeakerPlayer].State, "unknown"),
		},
	}
}

func (e *Engine) entityFreshnessLocked(eid string, now int64) (*int64, int64) {
	st, ok := e.raw[eid]
	if !ok {
		return nil, 0
	}
	obs := e.rawObservedAt[eid]
	var latest int64
	hasTS := false
	for _, rawTS := range []string{st.LastReported, st.LastUpdated, st.LastChanged} {
		if strings.TrimSpace(rawTS) == "" {
			continue
		}
		ts := parseTimestamp(rawTS)
		if ts == nil || *ts-now > 15 {
			return nil, obs
		}
		if !hasTS || *ts > latest {
			latest = *ts
			hasTS = true
		}
	}
	if !hasTS {
		return nil, obs
	}
	if obs > 0 && obs < latest {
		latest = obs
	}
	return &latest, obs
}

func (e *Engine) projectGenericRoomLocked(room config.RoomConfig, now int64) (projectedModule, int64) {
	cards := make(map[string]any, len(room.Cards))
	var roomObs int64
	var roomMeas *int64
	for _, card := range room.Cards {
		st, ok := e.raw[card.Entity]
		if !ok {
			cards[card.ID] = map[string]any{"state": "unknown"}
			continue
		}
		measPtr, obsAt := e.entityFreshnessLocked(card.Entity, now)
		if obsAt > roomObs {
			roomObs = obsAt
		}
		if measPtr != nil && (roomMeas == nil || *measPtr > *roomMeas) {
			m := *measPtr
			roomMeas = &m
		}
		cEntry := map[string]any{
			"state":       st.State,
			"temperature": st.Attributes["temperature"],
			"hvacMode":    st.Attributes["hvac_mode"],
			"brightness":  brightnessPct(st.Attributes["brightness"]),
		}
		if measPtr != nil {
			cEntry["measuredAt"] = *measPtr
		}
		if obsAt > 0 {
			cEntry["observedAt"] = obsAt
		}
		cards[card.ID] = cEntry
	}
	return projectedModule{
		data: map[string]any{
			"name":  room.Name,
			"cards": cards,
		},
		measuredAt: roomMeas,
	}, roomObs
}

func (e *Engine) applyModuleUpdateLocked(modID string, now int64, nextData map[string]any, measuredAt *int64, stale bool, controlKeys []string) {
	prev, existed := e.modules[modID]
	if !existed {
		e.modules[modID] = ModuleSnapshot{
			Module:     modID,
			Epoch:      e.epoch,
			Rev:        1,
			ControlRev: 1,
			ObservedAt: now,
			MeasuredAt: measuredAt,
			Stale:      stale,
			Data:       nextData,
		}
		return
	}

	changed := make(map[string]any)
	removed := make([]string, 0)
	ctrlChanged := prev.Stale != stale
	ctrlSet := make(map[string]bool, len(controlKeys))
	for _, k := range controlKeys {
		ctrlSet[k] = true
	}

	for k, nv := range nextData {
		ov, ok := prev.Data[k]
		if !ok || !jsonEqual(ov, nv) {
			changed[k] = nv
			if ctrlSet[k] {
				ctrlChanged = true
			}
		}
	}
	for k := range prev.Data {
		if _, ok := nextData[k]; !ok {
			removed = append(removed, k)
			if ctrlSet[k] {
				ctrlChanged = true
			}
		}
	}
	if len(changed) == 0 && len(removed) == 0 && prev.Stale == stale {
		prev.ObservedAt = now
		prev.MeasuredAt = measuredAt
		e.modules[modID] = prev
		return
	}
	if prev.Stale != stale {
		changed["stale"] = stale
	}

	baseRev := prev.Rev
	nextRev := baseRev + 1
	nextCtrl := prev.ControlRev
	if ctrlChanged {
		nextCtrl++
	}
	e.modules[modID] = ModuleSnapshot{
		Module:     modID,
		Epoch:      e.epoch,
		Rev:        nextRev,
		ControlRev: nextCtrl,
		ObservedAt: now,
		MeasuredAt: measuredAt,
		Stale:      stale,
		Data:       nextData,
	}

	patch := PatchRecord{
		Module:     modID,
		BaseRev:    baseRev,
		Rev:        nextRev,
		ControlRev: nextCtrl,
		Changed:    cloneMap(changed),
		Removed:    append([]string(nil), removed...),
		Urgent:     ctrlChanged,
	}
	ring := append(e.history[modID], PatchRecord{
		Module:     patch.Module,
		BaseRev:    patch.BaseRev,
		Rev:        patch.Rev,
		ControlRev: patch.ControlRev,
		Changed:    cloneMap(patch.Changed),
		Removed:    append([]string(nil), patch.Removed...),
		Urgent:     patch.Urgent,
	})
	if len(ring) > ringCapacity {
		ring = ring[len(ring)-ringCapacity:]
	}
	e.history[modID] = ring

	if len(e.subs) == 0 {
		return
	}
	if ctrlChanged {
		if pend, hasPend := e.pending[modID]; hasPend {
			delete(e.pending, modID)
			e.dispatchPatchLocked(pend)
		}
		e.dispatchPatchLocked(patch)
		return
	}
	if prevPend, ok := e.pending[modID]; ok {
		mergedChanged := cloneMap(prevPend.Changed)
		for k, v := range patch.Changed {
			mergedChanged[k] = v
		}
		prevPend.Changed = mergedChanged
		prevPend.Rev = patch.Rev
		prevPend.ControlRev = patch.ControlRev
		e.pending[modID] = prevPend
	} else {
		e.pending[modID] = PatchRecord{
			Module:     patch.Module,
			BaseRev:    patch.BaseRev,
			Rev:        patch.Rev,
			ControlRev: patch.ControlRev,
			Changed:    cloneMap(patch.Changed),
			Removed:    append([]string(nil), patch.Removed...),
		}
	}
	if !e.flushScheduled {
		e.flushScheduled = true
		time.AfterFunc(coalesceInterval, e.flushPending)
	}
}

func (e *Engine) flushPending() {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.flushScheduled = false
	for modID, p := range e.pending {
		delete(e.pending, modID)
		e.dispatchPatchLocked(p)
	}
}

func (e *Engine) dispatchPatchLocked(p PatchRecord) {
	now := e.nowFn()
	frame := frameFromPatch(now, e.epoch, p)
	for id, sub := range e.subs {
		if len(sub.Modules) > 0 && !sub.Modules[p.Module] {
			continue
		}
		select {
		case sub.Ch <- frame:
		default:
			// Slow subscriber dropped from channel -> send resync notification or evict cleanly.
			select {
			case sub.Ch <- StreamFrame{Type: "resync_required", TS: now, Epoch: e.epoch, Module: p.Module, Reason: "slow_consumer"}:
			default:
				delete(e.subs, id)
				close(sub.Done)
				close(sub.Ch)
			}
		}
	}
}

func (e *Engine) patchesSinceLocked(modID string, sinceRev int64) []PatchRecord {
	ring := e.history[modID]
	if len(ring) == 0 || sinceRev < ring[0].BaseRev {
		return nil
	}
	out := make([]PatchRecord, 0, len(ring))
	for _, p := range ring {
		if p.Rev > sinceRev {
			out = append(out, p)
		}
	}
	return out
}

func frameFromPatch(ts int64, epoch string, p PatchRecord) StreamFrame {
	return StreamFrame{
		Type:    "patch",
		TS:      ts,
		Epoch:   epoch,
		Module:  p.Module,
		BaseRev: p.BaseRev,
		Rev:     p.Rev,
		CtrlRev: p.ControlRev,
		Changed: cloneMap(p.Changed),
		Removed: append([]string(nil), p.Removed...),
	}
}

func cloneMap(src map[string]any) map[string]any {
	if len(src) == 0 {
		return map[string]any{}
	}
	dst := make(map[string]any, len(src))
	for k, v := range src {
		dst[k] = v
	}
	return dst
}

func computeSingleMeterSeries(alias string, gridList []any, now int64) []store.MeterMonthRecord {
	type mEntry struct {
		wh       int64
		cents    int64
		adjusted bool
		rows     int
	}
	mMap := map[string]mEntry{}
	for _, raw := range gridList {
		row, ok := raw.(map[string]any)
		if !ok {
			continue
		}
		key := normalizeMonthKey(fmt.Sprint(row["month"]))
		if key == "" {
			continue
		}
		eleWh := toWh(math.Max(0, toFloat(row["ele"])))
		costCents := int64(math.Round(toFloat(row["cost"]) * 100))
		prev := mMap[key]
		mMap[key] = mEntry{
			wh:       prev.wh + eleWh,
			cents:    prev.cents + costCents,
			adjusted: prev.adjusted || (eleWh == 0 && costCents < 0) || prev.rows >= 1,
			rows:     prev.rows + 1,
		}
	}
	keys := make([]string, 0, len(mMap))
	for k := range mMap {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	out := make([]store.MeterMonthRecord, 0, len(keys))
	for _, k := range keys {
		e := mMap[k]
		kind := "normal"
		if e.adjusted && e.wh == 0 {
			kind = "anomaly"
		}
		out = append(out, store.MeterMonthRecord{
			Alias:      alias,
			Month:      k,
			MeterWh:    e.wh,
			CostCents:  e.cents,
			Adjusted:   e.adjusted,
			StatusKind: kind,
			UpdatedAt:  now,
		})
	}
	return out
}

type EnergySummary struct {
	SettledMeterKwh    float64
	SettledChargerKwh  float64
	NetLossKwh         float64
	EfficiencyPct      *float64
	TrackedHomeKwh     float64
	TrackedExternalKwh float64
	HomeSharePct       *float64
	EstimatedSavedRmb  int64
}

// computeDualMeterAndHomeExternal reproduces cross-month net loss cancellation in integer Wh & cents.
func computeDualMeterAndHomeExternal(
	gridList []any,
	chargerHist []any,
	extMonthly map[string]any,
	lastedDate string,
	meterCurKwh float64,
	chargerCurKwh float64,
	curMonthAttr string,
	fastPriceRmb float64,
	valleyPriceRmb float64,
	now int64,
) ([]store.MeterMonthRecord, EnergySummary) {
	type mEntry struct {
		wh       int64
		cents    int64
		adjusted bool
		rows     int
	}
	meterMap := map[string]mEntry{}
	for _, raw := range gridList {
		row, ok := raw.(map[string]any)
		if !ok {
			continue
		}
		key := normalizeMonthKey(fmt.Sprint(row["month"]))
		if key == "" {
			continue
		}
		eleWh := toWh(math.Max(0, toFloat(row["ele"])))
		costCents := int64(math.Round(toFloat(row["cost"]) * 100))
		prev := meterMap[key]
		meterMap[key] = mEntry{
			wh:       prev.wh + eleWh,
			cents:    prev.cents + costCents,
			adjusted: prev.adjusted || (eleWh == 0 && costCents < 0) || prev.rows >= 1,
			rows:     prev.rows + 1,
		}
	}

	chargerMap := map[string]int64{}
	for _, raw := range chargerHist {
		row, ok := raw.(map[string]any)
		if !ok {
			continue
		}
		key := normalizeMonthKey(fmt.Sprint(row["month"]))
		if key == "" {
			continue
		}
		chargerMap[key] = toWh(math.Max(0, toFloat(row["kwh"])))
	}

	extMap := map[string]int64{}
	for k, v := range extMonthly {
		key := normalizeMonthKey(k)
		if key == "" {
			continue
		}
		extMap[key] = toWh(math.Max(0, toFloat(v)))
	}

	meterCurKey := normalizeMonthKey(lastedDate)
	if meterCurKey != "" && meterCurKwh > 0 {
		prev := meterMap[meterCurKey]
		prev.wh = toWh(math.Max(0, meterCurKwh))
		meterMap[meterCurKey] = prev
	}
	chargerCurKey := normalizeMonthKey(curMonthAttr)
	if chargerCurKey != "" {
		chargerMap[chargerCurKey] = toWh(math.Max(0, chargerCurKwh))
	}

	curMonthKey := meterCurKey
	if chargerCurKey > curMonthKey {
		curMonthKey = chargerCurKey
	}

	keySet := map[string]struct{}{}
	for k := range meterMap {
		keySet[k] = struct{}{}
	}
	for k := range chargerMap {
		keySet[k] = struct{}{}
	}
	for k := range extMap {
		keySet[k] = struct{}{}
	}
	keys := make([]string, 0, len(keySet))
	for k := range keySet {
		keys = append(keys, k)
	}
	sort.Strings(keys)

	var earliestExt string
	for _, k := range keys {
		if extMap[k] > 0 {
			earliestExt = k
			break
		}
	}

	var settledMeterWh, settledChargerWh int64
	var trackedHomeWh, trackedExtWh int64
	records := make([]store.MeterMonthRecord, 0, len(keys))

	for _, k := range keys {
		mInfo := meterMap[k]
		cWh := chargerMap[k]
		eWh := extMap[k]
		isCur := k == curMonthKey
		isAnomaly := mInfo.adjusted && mInfo.wh == 0 && cWh > 0

		var lossWh, pendWh int64
		if mInfo.wh >= cWh {
			lossWh = mInfo.wh - cWh
		} else {
			pendWh = cWh - mInfo.wh
		}

		statusKind := "normal"
		if isAnomaly {
			statusKind = "anomaly"
		} else if isCur && pendWh > 0 {
			statusKind = "current"
		} else if !isCur && pendWh > 0 {
			statusKind = "cross_month"
		}

		if !isCur && !isAnomaly && mInfo.wh > 0 && cWh > 0 {
			settledMeterWh += mInfo.wh
			settledChargerWh += cWh
		}
		if earliestExt == "" || k >= earliestExt {
			trackedHomeWh += cWh
			trackedExtWh += eWh
		}

		totEV := cWh + eWh
		share := 0.0
		if totEV > 0 {
			share = round1(float64(cWh) / float64(totEV) * 100)
		}

		records = append(records, store.MeterMonthRecord{
			Alias:       "charger",
			Month:       k,
			MeterWh:     mInfo.wh,
			ChargerWh:   cWh,
			ExternalWh:  eWh,
			CostCents:   mInfo.cents,
			Adjusted:    mInfo.adjusted,
			UpdatedAt:   now,
			LossWh:      lossWh,
			PendingWh:   pendWh,
			StatusKind:  statusKind,
			HomeSharePc: share,
		})
	}

	actualChargedWh := settledChargerWh
	if settledMeterWh < actualChargedWh {
		actualChargedWh = settledMeterWh
	}
	netLossWh := settledMeterWh - actualChargedWh
	if netLossWh < 0 {
		netLossWh = 0
	}

	var effPct *float64
	if settledMeterWh > 0 {
		v := round1(float64(actualChargedWh) / float64(settledMeterWh) * 100)
		effPct = &v
	}

	var homeShare *float64
	totTracked := trackedHomeWh + trackedExtWh
	if totTracked > 0 {
		v := round1(float64(trackedHomeWh) / float64(totTracked) * 100)
		homeShare = &v
	}

	savedRmb := int64(math.Round((float64(trackedHomeWh) / 1000.0) * (fastPriceRmb - valleyPriceRmb)))
	return records, EnergySummary{
		SettledMeterKwh:    round2(float64(settledMeterWh) / 1000.0),
		SettledChargerKwh:  round2(float64(actualChargedWh) / 1000.0),
		NetLossKwh:         round2(float64(netLossWh) / 1000.0),
		EfficiencyPct:      effPct,
		TrackedHomeKwh:     round2(float64(trackedHomeWh) / 1000.0),
		TrackedExternalKwh: round2(float64(trackedExtWh) / 1000.0),
		HomeSharePct:       homeShare,
		EstimatedSavedRmb:  savedRmb,
	}
}

func normalizeMonthKey(raw string) string {
	var b strings.Builder
	for _, r := range raw {
		if r >= '0' && r <= '9' {
			b.WriteRune(r)
		}
	}
	digits := b.String()
	if len(digits) >= 6 {
		return digits[:4] + "-" + digits[4:6]
	}
	return ""
}

func toWh(kwh float64) int64 {
	return int64(math.Round(kwh * 1000))
}

func round1(v float64) float64 {
	return math.Round(v*10) / 10
}

func round2(v float64) float64 {
	return math.Round(v*100) / 100
}

func toFloat(v any) float64 {
	switch x := v.(type) {
	case float64:
		if math.IsNaN(x) || math.IsInf(x, 0) {
			return 0
		}
		return x
	case int:
		return float64(x)
	case int64:
		return float64(x)
	case string:
		if f, err := strconv.ParseFloat(x, 64); err == nil && !math.IsNaN(f) && !math.IsInf(f, 0) {
			return f
		}
	}
	return 0
}

func numAttrOrNil(v any) *float64 {
	if v == nil {
		return nil
	}
	f := toFloat(v)
	return &f
}

func numAttrOrState(st ha.EntityState) *float64 {
	if st.State == "" || st.State == "unknown" || st.State == "unavailable" {
		return nil
	}
	f, err := strconv.ParseFloat(strings.TrimSpace(st.State), 64)
	if err != nil || math.IsNaN(f) || math.IsInf(f, 0) {
		return nil
	}
	return &f
}

func derefFloat(f *float64) any {
	if f == nil {
		return nil
	}
	return *f
}

func derefInt(i *int) any {
	if i == nil {
		return nil
	}
	return *i
}

func derefBoolPtr(b *bool) any {
	if b == nil {
		return nil
	}
	return *b
}

func optMapFloat(m map[string]float64, key string) any {
	if m == nil {
		return nil
	}
	if v, ok := m[key]; ok {
		return v
	}
	return nil
}

func derefFloatOrZero(f *float64) float64 {
	if f == nil {
		return 0
	}
	return *f
}

func stateBool(s string) bool {
	return s == "on" || s == "true" || s == "1"
}

func nonEmptyOrNil(s string) any {
	if s == "" || s == "unknown" || s == "unavailable" {
		return nil
	}
	return s
}

func nonEmptyOrDefault(s, d string) string {
	if s == "" || s == "unknown" || s == "unavailable" {
		return d
	}
	return s
}

func parseTimestamp(s string) *int64 {
	if s == "" || s == "unknown" || s == "unavailable" {
		return nil
	}
	if t, err := time.Parse(time.RFC3339, s); err == nil {
		u := t.Unix()
		return &u
	}
	return nil
}

func brightnessPct(raw any) any {
	if raw == nil {
		return nil
	}
	v := toFloat(raw)
	if v <= 0 {
		return 0
	}
	return int(math.Round((v / 255.0) * 100.0))
}

func toSlice(v any) []any {
	s, _ := v.([]any)
	return s
}

func toMap(v any) map[string]any {
	m, _ := v.(map[string]any)
	return m
}

func jsonEqual(a, b any) bool {
	ab, _ := json.Marshal(a)
	bb, _ := json.Marshal(b)
	return string(ab) == string(bb)
}

func cloneModuleSnapshot(m ModuleSnapshot) ModuleSnapshot {
	cp := m
	cp.Data = make(map[string]any, len(m.Data))
	for k, v := range m.Data {
		cp.Data[k] = v
	}
	return cp
}

// LoadDemoSnapshot seeds projection modules from a SnapshotEnvelope JSON fixture for standalone demo mode.
func (e *Engine) LoadDemoSnapshot(raw []byte) error {
	var env SnapshotEnvelope
	if err := json.Unmarshal(raw, &env); err != nil {
		return fmt.Errorf("parse demo snapshot: %w", err)
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	e.upstreamConnected = env.UpstreamConnected
	now := e.nowFn()
	for modID, mod := range env.Modules {
		data := mod.Data
		if data == nil {
			data = map[string]any{}
		}
		e.applyModuleUpdateLocked(modID, now, data, mod.MeasuredAt, mod.Stale, nil)
	}
	return nil
}
