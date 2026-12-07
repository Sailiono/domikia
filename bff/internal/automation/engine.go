package automation

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"regexp"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/Sailiono/domikia/bff/internal/commands"
	"github.com/Sailiono/domikia/bff/internal/projection"
	"github.com/Sailiono/domikia/bff/internal/store"
)

const (
	MaxAutomationRules = 50
	MaxActionsPerRule  = 4
)

var (
	hhmmRe   = regexp.MustCompile(`^([01]\d|2[0-3]):[0-5]\d$`)
	ruleIDRe = regexp.MustCompile(`^[a-zA-Z0-9_-]{3,48}$`)
)

type TriggerSpec struct {
	Kind       string  `json:"kind"`
	TimeHHMM   string  `json:"timeHhmm,omitempty"`
	Weekdays   []int   `json:"weekdays,omitempty"` // 0=Sun..6=Sat
	ThresholdC float64 `json:"thresholdC,omitempty"`
	SocPct     float64 `json:"socPct,omitempty"`
	Zone       string  `json:"zone,omitempty"` // home | away
}

type ConditionSpec struct {
	Kind  string  `json:"kind"`
	Value float64 `json:"value,omitempty"`
}

type ActionSpec struct {
	ResourceID string         `json:"resourceId"`
	ActionID   string         `json:"actionId"`
	Params     map[string]any `json:"params,omitempty"`
	Label      string         `json:"label,omitempty"`
}

type RuleDTO struct {
	ID              string          `json:"id"`
	RuleUID         string          `json:"-"`
	OwnerDeviceID   string          `json:"ownerDeviceId,omitempty"`
	Name            string          `json:"name"`
	Description     string          `json:"description"`
	Category        string          `json:"category"`
	Enabled         bool            `json:"enabled"`
	Trigger         TriggerSpec     `json:"trigger"`
	Conditions      []ConditionSpec `json:"conditions"`
	Actions         []ActionSpec    `json:"actions"`
	CooldownSec     int64           `json:"cooldownSec"`
	LastTriggeredAt int64           `json:"lastTriggeredAt"`
	LastStatus      string          `json:"lastStatus"`
	LastMessage     string          `json:"lastMessage"`
	Version         int64           `json:"version"`
	CreatedAt       int64           `json:"createdAt"`
	UpdatedAt       int64           `json:"updatedAt"`
}

type RunResult struct {
	RuleID   string `json:"ruleId"`
	RuleName string `json:"ruleName"`
	DryRun   bool   `json:"dryRun"`
	Status   string `json:"status"`
	Summary  string `json:"summary"`
}

type Engine struct {
	store    *store.Store
	proj     *projection.Engine
	exec     *commands.Executor
	nowFn    func() int64
	loc      *time.Location
	mu       sync.Mutex
	inFlight map[string]bool

	prevInitialized bool
	prevHome        bool
	hasPrevHome     bool
	prevPlugged     bool
	hasPrevPlugged  bool
	prevInValley    bool
	prevOutTemp     float64
	hasPrevOutTemp  bool
	prevCabTemp     float64
	hasPrevCabTemp  bool
	prevSoc         float64
	hasPrevSoc      bool
	firedMinute     map[string]string
}

func NewEngine(st *store.Store, proj *projection.Engine, exec *commands.Executor) *Engine {
	return &Engine{
		store:       st,
		proj:        proj,
		exec:        exec,
		nowFn:       func() int64 { return time.Now().Unix() },
		loc:         time.Local,
		inFlight:    make(map[string]bool),
		firedMinute: make(map[string]string),
	}
}

// SetLocation configures the timezone used by schedule, valley-TOU, and evening-window evaluations.
func (e *Engine) SetLocation(loc *time.Location) {
	if loc != nil {
		e.loc = loc
	}
}

func DefaultPresets() []RuleDTO {
	return []RuleDTO{
		{
			ID:          "preset_winter_commute",
			Name:        "冬季低温上班备车",
			Description: "工作日 07:40 若车外气温低于 8°C 且停在家中，自动一键备车并除霜",
			Category:    "comfort",
			Enabled:     false,
			Trigger:     TriggerSpec{Kind: "schedule", TimeHHMM: "07:40", Weekdays: []int{1, 2, 3, 4, 5}},
			Conditions:  []ConditionSpec{{Kind: "at_home"}, {Kind: "outside_temp_below", Value: 8}},
			Actions: []ActionSpec{
				{ResourceID: "vehicle.primary", ActionID: "prepare_on", Label: "一键备车预热"},
				{ResourceID: "vehicle.primary", ActionID: "defrost_set", Params: map[string]any{"enabled": true}, Label: "开启前窗除霜"},
			},
			CooldownSec: 3600,
		},
		{
			ID:          "preset_summer_cool",
			Name:        "高温暴晒自动降温",
			Description: "座舱温度升至 36°C 以上且已锁车停泊时，开启极速制冷",
			Category:    "climate",
			Enabled:     false,
			Trigger:     TriggerSpec{Kind: "temp_above", ThresholdC: 36},
			Conditions:  []ConditionSpec{{Kind: "locked"}},
			Actions: []ActionSpec{
				{ResourceID: "vehicle.primary", ActionID: "ac_rapid_cool", Params: map[string]any{"enabled": true}, Label: "开启极速制冷"},
			},
			CooldownSec: 3600,
		},
		{
			ID:          "preset_valley_charge",
			Name:        "22:00 谷电自动补能",
			Description: "进入谷电时段且已插枪、电量低于 85% 时切换谷电并开始充电",
			Category:    "energy",
			Enabled:     false,
			Trigger:     TriggerSpec{Kind: "tou_valley"},
			Conditions:  []ConditionSpec{{Kind: "plugged"}, {Kind: "soc_below", Value: 85}},
			Actions: []ActionSpec{
				{ResourceID: "charger.primary", ActionID: "set_mode", Params: map[string]any{"mode": "谷电定时(22:00)"}, Label: "切谷电定时"},
				{ResourceID: "charger.primary", ActionID: "start", Label: "启动家充供电"},
			},
			CooldownSec: 7200,
		},
		{
			ID:          "preset_away_sentry",
			Name:        "离家停泊开启哨兵",
			Description: "车辆离开家庭围栏并锁车后，自动开启哨兵守护",
			Category:    "security",
			Enabled:     false,
			Trigger:     TriggerSpec{Kind: "geofence", Zone: "away"},
			Conditions:  []ConditionSpec{{Kind: "locked"}},
			Actions: []ActionSpec{
				{ResourceID: "vehicle.primary", ActionID: "sentry_on", Label: "开启哨兵守护"},
			},
			CooldownSec: 1800,
		},
		{
			ID:          "preset_home_welcome",
			Name:        "夜间到家开灯迎宾",
			Description: "18:00 至 23:30 驾车回到家中围栏，自动切换娱乐室日常灯光",
			Category:    "home",
			Enabled:     false,
			Trigger:     TriggerSpec{Kind: "geofence", Zone: "home"},
			Conditions:  []ConditionSpec{{Kind: "evening_window"}},
			Actions: []ActionSpec{
				{ResourceID: "room.entertainment", ActionID: "mode_select", Params: map[string]any{"mode": "daily"}, Label: "娱乐室日常灯光"},
			},
			CooldownSec: 1800,
		},
	}
}

func (e *Engine) SeedPresetsIfEmpty() error {
	presets := DefaultPresets()
	records := make([]store.AutomationRule, 0, len(presets))
	for _, dto := range presets {
		rec, err := dtoToRecord(dto)
		if err != nil {
			return err
		}
		records = append(records, rec)
	}
	return e.store.SeedDefaultAutomationsIfEmpty(records, e.nowFn())
}

func (e *Engine) ListRules() ([]RuleDTO, error) {
	rows, err := e.store.ListAutomations()
	if err != nil {
		return nil, err
	}
	out := make([]RuleDTO, 0, len(rows))
	for _, r := range rows {
		dto, err := recordToDTO(r)
		if err != nil {
			continue
		}
		out = append(out, dto)
	}
	return out, nil
}

func (e *Engine) ListRuns(limit int) ([]store.AutomationRun, error) {
	return e.store.ListAutomationRuns(limit)
}

func (e *Engine) ValidateAndSave(actorDeviceID string, dto RuleDTO, isCreate bool) (RuleDTO, error) {
	return e.ValidateAndSaveWithSession(actorDeviceID, "", dto, isCreate)
}

func (e *Engine) ValidateAndSaveWithSession(actorDeviceID, sessionFamilyID string, dto RuleDTO, isCreate bool) (RuleDTO, error) {
	dto.Name = strings.TrimSpace(dto.Name)
	dto.Description = strings.TrimSpace(dto.Description)
	if dto.Name == "" || utf8.RuneCountInString(dto.Name) > 48 {
		return RuleDTO{}, &commands.ActionError{HTTPStatus: 400, Code: "invalid_rule_name", Message: "规则名称需为 1–48 字"}
	}
	if utf8.RuneCountInString(dto.Description) > 160 {
		return RuleDTO{}, &commands.ActionError{HTTPStatus: 400, Code: "invalid_rule_desc", Message: "规则描述不能超过 160 字"}
	}
	if dto.Category == "" {
		dto.Category = "linkage"
	}
	switch dto.Category {
	case "comfort", "climate", "energy", "security", "home", "linkage":
	default:
		return RuleDTO{}, &commands.ActionError{HTTPStatus: 400, Code: "invalid_category", Message: "无效规则分类"}
	}
	if err := validateTrigger(dto.Trigger); err != nil {
		return RuleDTO{}, err
	}
	for _, c := range dto.Conditions {
		if err := validateCondition(c); err != nil {
			return RuleDTO{}, err
		}
	}
	if len(dto.Actions) == 0 || len(dto.Actions) > MaxActionsPerRule {
		return RuleDTO{}, &commands.ActionError{HTTPStatus: 400, Code: "invalid_actions_count", Message: "每条规则需包含 1–4 个安全动作"}
	}
	for _, a := range dto.Actions {
		if err := e.exec.ValidateAutomationAction(a.ResourceID, a.ActionID, a.Params); err != nil {
			return RuleDTO{}, err
		}
	}
	if dto.CooldownSec <= 0 {
		dto.CooldownSec = 1800
	}
	if dto.CooldownSec < 60 {
		dto.CooldownSec = 60
	}
	if dto.CooldownSec > 86400 {
		dto.CooldownSec = 86400
	}

	now := e.nowFn()
	dto.OwnerDeviceID = strings.TrimSpace(actorDeviceID)
	if isCreate {
		if dto.ID == "" {
			dto.ID = fmt.Sprintf("auto_%d", time.Now().UnixNano())
		}
		if !ruleIDRe.MatchString(dto.ID) {
			return RuleDTO{}, &commands.ActionError{HTTPStatus: 400, Code: "invalid_rule_id", Message: "规则 ID 格式非法"}
		}
		dto.CreatedAt = now
		dto.UpdatedAt = now
		dto.LastTriggeredAt = 0
		dto.LastStatus = ""
		dto.LastMessage = ""
		rec, err := dtoToRecord(dto)
		if err != nil {
			return RuleDTO{}, err
		}
		if err := e.store.CreateAutomationAtomicWithSession(rec, MaxAutomationRules, sessionFamilyID, now); err != nil {
			if errors.Is(err, store.ErrRuleLimit) {
				return RuleDTO{}, &commands.ActionError{HTTPStatus: 400, Code: "too_many_rules", Message: "最多保存 50 条自动化规则"}
			}
			if errors.Is(err, store.ErrRuleExists) {
				return RuleDTO{}, &commands.ActionError{HTTPStatus: 409, Code: "rule_exists", Message: "规则 ID 已存在"}
			}
			return RuleDTO{}, mapStoreErr(err)
		}
		saved, err := e.store.GetAutomation(dto.ID)
		if err != nil {
			return RuleDTO{}, err
		}
		return recordToDTO(saved)
	}
	if !ruleIDRe.MatchString(dto.ID) {
		return RuleDTO{}, &commands.ActionError{HTTPStatus: 400, Code: "invalid_rule_id", Message: "规则 ID 格式非法"}
	}
	prev, err := e.store.GetAutomation(dto.ID)
	if err != nil {
		return RuleDTO{}, err
	}
	actor := strings.TrimSpace(actorDeviceID)
	if prev.OwnerDeviceID != "" && prev.OwnerDeviceID != actor {
		return RuleDTO{}, &commands.ActionError{HTTPStatus: 403, Code: "forbidden", Message: "无权修改其他设备创建的自动化规则"}
	}
	if prev.OwnerDeviceID != "" {
		dto.OwnerDeviceID = prev.OwnerDeviceID
	} else if actor != "" {
		dto.OwnerDeviceID = actor
	}
	dto.CreatedAt = prev.CreatedAt
	dto.LastTriggeredAt = prev.LastTriggeredAt
	dto.LastStatus = prev.LastStatus
	dto.LastMessage = prev.LastMessage
	dto.UpdatedAt = now

	rec, err := dtoToRecord(dto)
	if err != nil {
		return RuleDTO{}, err
	}
	if err := e.store.UpdateAutomationOwnedWithSession(rec, actor, sessionFamilyID, prev.Version, now); err != nil {
		return RuleDTO{}, mapStoreErr(err)
	}
	saved, err := e.store.GetAutomation(dto.ID)
	if err != nil {
		return RuleDTO{}, err
	}
	return recordToDTO(saved)
}

func mapStoreErr(err error) error {
	if errors.Is(err, store.ErrSessionRevoked) {
		return &commands.ActionError{HTTPStatus: 401, Code: "session_revoked", Message: "会话已失效或已被撤销，请重新配对"}
	}
	if errors.Is(err, store.ErrDeviceRevoked) {
		return &commands.ActionError{HTTPStatus: 401, Code: "device_revoked", Message: "设备未授权或已被撤销"}
	}
	if errors.Is(err, store.ErrForbidden) {
		return &commands.ActionError{HTTPStatus: 403, Code: "forbidden", Message: "无权修改其他设备创建的自动化规则"}
	}
	if errors.Is(err, store.ErrRuleConflict) {
		return &commands.ActionError{HTTPStatus: 409, Code: "rule_conflict", Message: "自动化规则已被并发修改，请刷新后再试"}
	}
	return err
}

func (e *Engine) ToggleRule(actorDeviceID, id string, enabled bool) (RuleDTO, error) {
	return e.ToggleRuleWithSession(actorDeviceID, "", id, enabled)
}

func (e *Engine) ToggleRuleWithSession(actorDeviceID, sessionFamilyID, id string, enabled bool) (RuleDTO, error) {
	actor := strings.TrimSpace(actorDeviceID)
	rec, err := e.store.SetAutomationEnabledWithSession(id, actor, sessionFamilyID, enabled, e.nowFn())
	if err != nil {
		return RuleDTO{}, mapStoreErr(err)
	}
	return recordToDTO(rec)
}

func (e *Engine) DeleteRule(actorDeviceID, id string) error {
	return e.DeleteRuleWithSession(actorDeviceID, "", id)
}

func (e *Engine) DeleteRuleWithSession(actorDeviceID, sessionFamilyID, id string) error {
	return mapStoreErr(e.store.DeleteAutomationOwnedWithSession(id, strings.TrimSpace(actorDeviceID), sessionFamilyID, e.nowFn()))
}

func (e *Engine) RunRuleNow(ctx context.Context, actorDeviceID, id string, dryRun bool) (RunResult, error) {
	return e.RunRuleNowWithSession(ctx, actorDeviceID, "", id, dryRun)
}

func (e *Engine) RunRuleNowWithSession(ctx context.Context, actorDeviceID, sessionFamilyID, id string, dryRun bool) (RunResult, error) {
	actor := strings.TrimSpace(actorDeviceID)
	if sessionFamilyID != "" && actor != "" && !strings.HasPrefix(actor, "automation:") {
		active, sErr := e.store.IsSessionFamilyActive(actor, sessionFamilyID, e.nowFn())
		if sErr != nil {
			return RunResult{}, &commands.ActionError{HTTPStatus: 503, Code: "store_unavailable", Message: "会话状态校验暂时不可用"}
		}
		if !active {
			return RunResult{}, &commands.ActionError{HTTPStatus: 401, Code: "session_revoked", Message: "会话已失效或已被撤销，请重新配对"}
		}
	}
	rec, err := e.store.GetAutomation(id)
	if err != nil {
		return RunResult{}, err
	}
	if !strings.HasPrefix(actor, "automation:") && rec.OwnerDeviceID != "" && rec.OwnerDeviceID != actor {
		return RunResult{}, &commands.ActionError{HTTPStatus: 403, Code: "forbidden", Message: "无权触发其他设备创建的自动化规则"}
	}
	dto, err := recordToDTO(rec)
	if err != nil {
		return RunResult{}, err
	}
	if !e.tryEnterRule(dto.ID) {
		return RunResult{}, &commands.ActionError{HTTPStatus: 409, Code: "rule_busy", Message: "该规则正在执行中，请勿重复触发"}
	}
	defer e.leaveRule(dto.ID)

	now := e.nowFn()
	if len(dto.Conditions) > 0 {
		if ok, reason := e.checkConditions(dto.Conditions, now); !ok {
			summary := fmt.Sprintf("%s未满足条件：%s", dryPrefix(dryRun), reason)
			_ = e.store.RecordAutomationRun(dto.ID, dto.Name, runSourceLabel(dryRun), "skipped", summary, false, now)
			return RunResult{RuleID: dto.ID, RuleName: dto.Name, DryRun: dryRun, Status: "skipped", Summary: summary}, nil
		}
	}

	return e.executeRuleActions(ctx, actorDeviceID, sessionFamilyID, dto, dryRun, runSourceLabel(dryRun), now, false)
}

func (e *Engine) Run(ctx context.Context) {
	ticker := time.NewTicker(15 * time.Second)
	defer ticker.Stop()

	e.EvaluateTick(ctx, e.nowFn())
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			e.EvaluateTick(ctx, e.nowFn())
		}
	}
}

func (e *Engine) EvaluateTick(ctx context.Context, nowUnix int64) int {
	vehSnap, hasVeh := e.proj.Module("vehicle.primary")
	chgSnap, hasChg := e.proj.Module("charger.primary")

	curHome, okHome := freshHomeBool(vehSnap, hasVeh, nowUnix)
	curPlugged, okPlugged := freshPluggedBool(chgSnap, hasChg, nowUnix)
	curOutTemp, okOutTemp := freshFloat(vehSnap, hasVeh, "outsideTempC", nowUnix, true)
	curCabTemp, okCabTemp := freshFloat(vehSnap, hasVeh, "cabinTempC", nowUnix, true)
	curSoc, okSoc := freshFloat(vehSnap, hasVeh, "socPct", nowUnix, true)

	localNow := time.Unix(nowUnix, 0).In(e.loc)
	curHHMM := localNow.Format("15:04")
	curDateMin := localNow.Format("2006-01-02 15:04")
	curWeekday := int(localNow.Weekday())
	inValley := isValleyWindow(localNow)

	e.mu.Lock()
	if !e.prevInitialized {
		e.prevInitialized = true
		e.prevHome, e.hasPrevHome = curHome, okHome
		e.prevPlugged, e.hasPrevPlugged = curPlugged, okPlugged
		e.prevInValley = inValley
		e.prevOutTemp, e.hasPrevOutTemp = curOutTemp, okOutTemp
		e.prevCabTemp, e.hasPrevCabTemp = curCabTemp, okCabTemp
		e.prevSoc, e.hasPrevSoc = curSoc, okSoc
		e.mu.Unlock()
		return 0
	}

	prevHome, hadHome := e.prevHome, e.hasPrevHome
	prevPlugged, hadPlugged := e.prevPlugged, e.hasPrevPlugged
	prevValley := e.prevInValley
	prevOutTemp, hadOutTemp := e.prevOutTemp, e.hasPrevOutTemp
	prevCabTemp, hadCabTemp := e.prevCabTemp, e.hasPrevCabTemp
	prevSoc, hadSoc := e.prevSoc, e.hasPrevSoc

	if okHome {
		e.prevHome, e.hasPrevHome = curHome, true
	}
	if okPlugged {
		e.prevPlugged, e.hasPrevPlugged = curPlugged, true
	}
	e.prevInValley = inValley
	if okOutTemp {
		e.prevOutTemp, e.hasPrevOutTemp = curOutTemp, true
	}
	if okCabTemp {
		e.prevCabTemp, e.hasPrevCabTemp = curCabTemp, true
	}
	if okSoc {
		e.prevSoc, e.hasPrevSoc = curSoc, true
	}
	e.mu.Unlock()

	records, err := e.store.ListAutomations()
	if err != nil {
		return 0
	}

	fired := 0
	for _, rec := range records {
		if !rec.Enabled {
			continue
		}
		if rec.OwnerDeviceID != "" {
			if _, devErr := e.store.GetActiveDevice(rec.OwnerDeviceID); devErr != nil {
				_, _ = e.store.SetAutomationEnabled(rec.ID, false, nowUnix)
				continue
			}
		}
		dto, err := recordToDTO(rec)
		if err != nil {
			continue
		}
		if dto.LastTriggeredAt > 0 && nowUnix-dto.LastTriggeredAt < dto.CooldownSec {
			continue
		}

		matched := false
		switch dto.Trigger.Kind {
		case "schedule":
			if dto.Trigger.TimeHHMM == curHHMM && weekdayAllowed(dto.Trigger.Weekdays, curWeekday) {
				if !e.alreadyFiredMinute(dto.ID, curDateMin) {
					matched = true
				}
			}
		case "tou_valley":
			if !prevValley && inValley {
				matched = true
			}
		case "geofence":
			if hadHome && okHome {
				if dto.Trigger.Zone == "home" && !prevHome && curHome {
					matched = true
				} else if dto.Trigger.Zone == "away" && prevHome && !curHome {
					matched = true
				}
			}
		case "charger_plugged":
			if hadPlugged && okPlugged && !prevPlugged && curPlugged {
				matched = true
			}
		case "temp_below":
			if hadOutTemp && okOutTemp && prevOutTemp > dto.Trigger.ThresholdC && curOutTemp <= dto.Trigger.ThresholdC {
				matched = true
			}
		case "temp_above":
			if hadCabTemp && okCabTemp && prevCabTemp < dto.Trigger.ThresholdC && curCabTemp >= dto.Trigger.ThresholdC {
				matched = true
			}
		case "vehicle_soc_below":
			if hadSoc && okSoc && prevSoc > dto.Trigger.SocPct && curSoc <= dto.Trigger.SocPct {
				matched = true
			}
		case "manual":
			matched = false
		}
		if !matched {
			continue
		}

		if okCond, _ := e.checkConditions(dto.Conditions, nowUnix); !okCond {
			continue
		}
		if !e.tryEnterRule(dto.ID) {
			continue
		}
		reserved, rErr := e.store.TryReserveAutomationExecution(dto.ID, nowUnix, nowUnix-dto.CooldownSec, dto.Version)
		if rErr != nil || !reserved {
			e.leaveRule(dto.ID)
			continue
		}
		if dto.Trigger.Kind == "schedule" {
			e.markFiredMinute(dto.ID, curDateMin)
		}
		res, _ := e.executeRuleActions(ctx, "automation:"+dto.ID, "", dto, false, "trigger:"+dto.Trigger.Kind, nowUnix, true)
		e.leaveRule(dto.ID)
		if res.Status == "ok" || res.Status == "partial" {
			fired++
		}
	}
	return fired
}

func (e *Engine) executeRuleActions(ctx context.Context, actorID, sessionFamilyID string, dto RuleDTO, dryRun bool, source string, nowUnix int64, requireRuleEnabled bool) (RunResult, error) {
	parts := make([]string, 0, len(dto.Actions))
	okCount := 0
	var authErr error
	guardOpts := commands.AutomatedGuardOpts{
		RuleID:              dto.ID,
		RuleUID:             dto.RuleUID,
		ExpectedRuleVersion: dto.Version,
		RequireRuleEnabled:  requireRuleEnabled,
	}
	if len(dto.Conditions) > 0 {
		guardOpts.CheckConditions = func(now int64) (bool, string) {
			return e.checkConditions(dto.Conditions, now)
		}
	}
	for _, a := range dto.Actions {
		msg, err := e.exec.ExecuteAutomatedWithGuards(ctx, actorID, dto.OwnerDeviceID, sessionFamilyID, guardOpts, a.ResourceID, a.ActionID, a.Params, dryRun)
		label := a.Label
		if label == "" {
			label = a.ResourceID + "." + a.ActionID
		}
		if err != nil {
			parts = append(parts, fmt.Sprintf("%s 失败(%s)", label, err.Error()))
			if sessionFamilyID != "" {
				if actErr, ok := err.(*commands.ActionError); ok && (actErr.HTTPStatus == 401 || actErr.HTTPStatus == 503) {
					authErr = err
				}
			}
			break
		}
		okCount++
		if dryRun {
			parts = append(parts, msg)
		} else {
			parts = append(parts, label+" 已执行")
		}
	}

	status := "failed"
	if okCount == len(dto.Actions) {
		status = "ok"
	} else if okCount > 0 {
		status = "partial"
	}
	if dryRun && status == "ok" {
		status = "dry_ok"
	}
	summary := strings.Join(parts, "；")
	updateRuleTriggerTs := !dryRun && (authErr == nil || okCount > 0)
	_ = e.store.RecordAutomationRun(dto.ID, dto.Name, source, status, summary, updateRuleTriggerTs, nowUnix)
	res := RunResult{
		RuleID:   dto.ID,
		RuleName: dto.Name,
		DryRun:   dryRun,
		Status:   status,
		Summary:  summary,
	}
	if authErr != nil && okCount == 0 {
		return res, authErr
	}
	return res, nil
}

func dryPrefix(dryRun bool) string {
	if dryRun {
		return "演练"
	}
	return "执行"
}

func runSourceLabel(dryRun bool) string {
	if dryRun {
		return "dry_run"
	}
	return "manual"
}

func (e *Engine) checkConditions(conds []ConditionSpec, nowUnix int64) (bool, string) {
	if len(conds) == 0 {
		return true, ""
	}
	vehSnap, hasVeh := e.proj.Module("vehicle.primary")
	chgSnap, hasChg := e.proj.Module("charger.primary")
	localNow := time.Unix(nowUnix, 0).In(e.loc)

	for _, c := range conds {
		switch c.Kind {
		case "at_home":
			v, ok := freshHomeBool(vehSnap, hasVeh, nowUnix)
			if !ok || !v {
				return false, "车辆未停在家中围栏"
			}
		case "away_from_home":
			v, ok := freshHomeBool(vehSnap, hasVeh, nowUnix)
			if !ok || v {
				return false, "车辆当前在家中"
			}
		case "locked":
			v, ok := freshBool(vehSnap, hasVeh, "locked", nowUnix, true)
			if !ok || !v {
				return false, "车辆未处于落锁状态"
			}
		case "plugged":
			v, ok := freshPluggedBool(chgSnap, hasChg, nowUnix)
			if !ok || !v {
				return false, "家充桩未插枪"
			}
		case "in_valley":
			if !isValleyWindow(localNow) {
				return false, "当前非谷电时段 (22:00–08:00)"
			}
		case "evening_window":
			min := localNow.Hour()*60 + localNow.Minute()
			if min < 18*60 || min > 23*60+30 {
				return false, "当前不在夜间迎宾时段 (18:00–23:30)"
			}
		case "outside_temp_below":
			t, ok := freshFloat(vehSnap, hasVeh, "outsideTempC", nowUnix, true)
			if !ok || t > c.Value {
				return false, fmt.Sprintf("车外气温未降至 %.0f°C 以下", c.Value)
			}
		case "outside_temp_above":
			t, ok := freshFloat(vehSnap, hasVeh, "outsideTempC", nowUnix, true)
			if !ok || t < c.Value {
				return false, fmt.Sprintf("车外气温未达到 %.0f°C", c.Value)
			}
		case "cabin_temp_above":
			t, ok := freshFloat(vehSnap, hasVeh, "cabinTempC", nowUnix, true)
			if !ok || t < c.Value {
				return false, fmt.Sprintf("座舱温度未达到 %.0f°C", c.Value)
			}
		case "cabin_temp_below":
			t, ok := freshFloat(vehSnap, hasVeh, "cabinTempC", nowUnix, true)
			if !ok || t > c.Value {
				return false, fmt.Sprintf("座舱温度高于 %.0f°C", c.Value)
			}
		case "soc_below":
			s, ok := freshFloat(vehSnap, hasVeh, "socPct", nowUnix, true)
			if !ok || s >= c.Value {
				return false, fmt.Sprintf("当前电量不低于 %.0f%%", c.Value)
			}
		case "soc_above":
			s, ok := freshFloat(vehSnap, hasVeh, "socPct", nowUnix, true)
			if !ok || s <= c.Value {
				return false, fmt.Sprintf("当前电量未超过 %.0f%%", c.Value)
			}
		default:
			return false, "存在未知前置条件"
		}
	}
	return true, ""
}

func (e *Engine) tryEnterRule(id string) bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.inFlight[id] {
		return false
	}
	e.inFlight[id] = true
	return true
}

func (e *Engine) leaveRule(id string) {
	e.mu.Lock()
	delete(e.inFlight, id)
	e.mu.Unlock()
}

func (e *Engine) alreadyFiredMinute(id, minuteKey string) bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.firedMinute[id] == minuteKey
}

func (e *Engine) markFiredMinute(id, minuteKey string) {
	e.mu.Lock()
	if len(e.firedMinute) > 128 {
		e.firedMinute = make(map[string]string)
	}
	e.firedMinute[id] = minuteKey
	e.mu.Unlock()
}

func validateTrigger(t TriggerSpec) error {
	switch t.Kind {
	case "schedule":
		if !hhmmRe.MatchString(t.TimeHHMM) {
			return &commands.ActionError{HTTPStatus: 400, Code: "invalid_trigger", Message: "定时格式需为 HH:MM"}
		}
		for _, d := range t.Weekdays {
			if d < 0 || d > 6 {
				return &commands.ActionError{HTTPStatus: 400, Code: "invalid_trigger", Message: "星期参数越界"}
			}
		}
	case "tou_valley", "charger_plugged", "manual":
	case "geofence":
		if t.Zone != "home" && t.Zone != "away" {
			return &commands.ActionError{HTTPStatus: 400, Code: "invalid_trigger", Message: "围栏触发仅支持 home 或 away"}
		}
	case "temp_below", "temp_above":
		if math.IsNaN(t.ThresholdC) || math.IsInf(t.ThresholdC, 0) || t.ThresholdC < -40 || t.ThresholdC > 80 {
			return &commands.ActionError{HTTPStatus: 400, Code: "invalid_trigger", Message: "触发温度阈值需在 -40~80°C 之间"}
		}
	case "vehicle_soc_below":
		if math.IsNaN(t.SocPct) || math.IsInf(t.SocPct, 0) || t.SocPct < 5 || t.SocPct > 95 {
			return &commands.ActionError{HTTPStatus: 400, Code: "invalid_trigger", Message: "电量触发阈值需在 5~95% 之间"}
		}
	default:
		return &commands.ActionError{HTTPStatus: 400, Code: "invalid_trigger", Message: "不支持的触发器类型"}
	}
	return nil
}

func validateCondition(c ConditionSpec) error {
	switch c.Kind {
	case "at_home", "away_from_home", "plugged", "in_valley", "locked", "evening_window":
		return nil
	case "outside_temp_below", "outside_temp_above", "cabin_temp_above", "cabin_temp_below":
		if math.IsNaN(c.Value) || math.IsInf(c.Value, 0) || c.Value < -40 || c.Value > 80 {
			return &commands.ActionError{HTTPStatus: 400, Code: "invalid_condition", Message: "条件温度阈值超出范围"}
		}
		return nil
	case "soc_below", "soc_above":
		if math.IsNaN(c.Value) || math.IsInf(c.Value, 0) || c.Value < 1 || c.Value > 100 {
			return &commands.ActionError{HTTPStatus: 400, Code: "invalid_condition", Message: "条件电量阈值需在 1~100% 之间"}
		}
		return nil
	default:
		return &commands.ActionError{HTTPStatus: 400, Code: "invalid_condition", Message: "不支持的条件类型"}
	}
}

func dtoToRecord(dto RuleDTO) (store.AutomationRule, error) {
	trigB, err := json.Marshal(dto.Trigger)
	if err != nil {
		return store.AutomationRule{}, err
	}
	conds := dto.Conditions
	if conds == nil {
		conds = []ConditionSpec{}
	}
	condB, err := json.Marshal(conds)
	if err != nil {
		return store.AutomationRule{}, err
	}
	actB, err := json.Marshal(dto.Actions)
	if err != nil {
		return store.AutomationRule{}, err
	}
	return store.AutomationRule{
		ID:              dto.ID,
		RuleUID:         dto.RuleUID,
		OwnerDeviceID:   dto.OwnerDeviceID,
		Name:            dto.Name,
		Description:     dto.Description,
		Category:        dto.Category,
		Enabled:         dto.Enabled,
		TriggerJSON:     string(trigB),
		ConditionsJSON:  string(condB),
		ActionsJSON:     string(actB),
		CooldownSec:     dto.CooldownSec,
		LastTriggeredAt: dto.LastTriggeredAt,
		LastStatus:      dto.LastStatus,
		LastMessage:     dto.LastMessage,
		Version:         dto.Version,
		CreatedAt:       dto.CreatedAt,
		UpdatedAt:       dto.UpdatedAt,
	}, nil
}

func recordToDTO(rec store.AutomationRule) (RuleDTO, error) {
	var trig TriggerSpec
	if err := json.Unmarshal([]byte(rec.TriggerJSON), &trig); err != nil {
		return RuleDTO{}, err
	}
	var conds []ConditionSpec
	if rec.ConditionsJSON != "" {
		if err := json.Unmarshal([]byte(rec.ConditionsJSON), &conds); err != nil {
			return RuleDTO{}, err
		}
	}
	if conds == nil {
		conds = []ConditionSpec{}
	}
	var acts []ActionSpec
	if err := json.Unmarshal([]byte(rec.ActionsJSON), &acts); err != nil {
		return RuleDTO{}, err
	}
	if acts == nil {
		acts = []ActionSpec{}
	}
	return RuleDTO{
		ID:              rec.ID,
		RuleUID:         rec.RuleUID,
		OwnerDeviceID:   rec.OwnerDeviceID,
		Name:            rec.Name,
		Description:     rec.Description,
		Category:        rec.Category,
		Enabled:         rec.Enabled,
		Trigger:         trig,
		Conditions:      conds,
		Actions:         acts,
		CooldownSec:     rec.CooldownSec,
		LastTriggeredAt: rec.LastTriggeredAt,
		LastStatus:      rec.LastStatus,
		LastMessage:     rec.LastMessage,
		Version:         rec.Version,
		CreatedAt:       rec.CreatedAt,
		UpdatedAt:       rec.UpdatedAt,
	}, nil
}

func isValleyWindow(t time.Time) bool {
	h := t.Hour()
	return h >= 22 || h < 8
}

func weekdayAllowed(days []int, cur int) bool {
	if len(days) == 0 {
		return true
	}
	for _, d := range days {
		if d == cur {
			return true
		}
	}
	return false
}

func freshHomeBool(mod projection.ModuleSnapshot, hasMod bool, nowUnix int64) (bool, bool) {
	if !hasMod || mod.Stale || mod.ObservedAt <= 0 || nowUnix-mod.ObservedAt > 180 || mod.ObservedAt-nowUnix > 5 {
		return false, false
	}
	v, ok := mod.Data["home"].(bool)
	if !ok {
		return false, false
	}
	var meas int64
	switch raw := mod.Data["homeMeasuredAt"].(type) {
	case int64:
		meas = raw
	case int:
		meas = int64(raw)
	case float64:
		if !math.IsNaN(raw) && !math.IsInf(raw, 0) {
			meas = int64(raw)
		}
	}
	if meas <= 0 || nowUnix-meas > 300 || meas-nowUnix > 15 {
		return false, false
	}
	return v, true
}

func freshPluggedBool(mod projection.ModuleSnapshot, hasMod bool, nowUnix int64) (bool, bool) {
	known, _ := mod.Data["pluggedKnown"].(bool)
	if !known {
		return false, false
	}
	return freshBool(mod, hasMod, "plugged", nowUnix, true)
}

func freshBool(mod projection.ModuleSnapshot, hasMod bool, key string, nowUnix int64, requireMeasured bool) (bool, bool) {
	if !hasMod || mod.Stale || mod.ObservedAt <= 0 || nowUnix-mod.ObservedAt > 180 || mod.ObservedAt-nowUnix > 5 {
		return false, false
	}
	if requireMeasured && (mod.MeasuredAt == nil || nowUnix-*mod.MeasuredAt > 300 || *mod.MeasuredAt-nowUnix > 15) {
		return false, false
	}
	v, ok := mod.Data[key].(bool)
	return v, ok
}

func freshFloat(mod projection.ModuleSnapshot, hasMod bool, key string, nowUnix int64, requireMeasured bool) (float64, bool) {
	if !hasMod || mod.Stale || mod.ObservedAt <= 0 || nowUnix-mod.ObservedAt > 180 || mod.ObservedAt-nowUnix > 5 {
		return 0, false
	}
	if requireMeasured && (mod.MeasuredAt == nil || nowUnix-*mod.MeasuredAt > 300 || *mod.MeasuredAt-nowUnix > 15) {
		return 0, false
	}
	switch x := mod.Data[key].(type) {
	case float64:
		return x, !math.IsNaN(x) && !math.IsInf(x, 0)
	case int:
		return float64(x), true
	case int64:
		return float64(x), true
	}
	return 0, false
}

var _ = errors.Is
