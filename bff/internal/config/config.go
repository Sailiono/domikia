package config

import (
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strings"
	"time"

	"gopkg.in/yaml.v3"
)

// Config defines sanitized runtime configuration for the Domikia BFF gateway.
type Config struct {
	Server        ServerConfig        `yaml:"server"`
	HomeAssistant HomeAssistantConfig `yaml:"home_assistant"`
	DirectVehicle DirectVehicleConfig `yaml:"direct_vehicle"`
	DirectCharger DirectChargerConfig `yaml:"direct_charger"`
	Resources     ResourcesConfig     `yaml:"resources"`
	Rooms         []RoomConfig        `yaml:"rooms"`
}

type DirectVehicleConfig struct {
	Enabled             bool   `yaml:"enabled"`
	BaseURL             string `yaml:"base_url"`
	TokenFile           string `yaml:"token_file"`
	PollIntervalSeconds int    `yaml:"poll_interval_seconds"`
}

type DirectChargerConfig struct {
	Enabled   bool   `yaml:"enabled"`
	BaseURL   string `yaml:"base_url"`
	TokenFile string `yaml:"token_file"`
}

type ServerConfig struct {
	AppListen       string   `yaml:"app_listen"`
	AdminListen     string   `yaml:"admin_listen"`
	AdminTokenEnv   string   `yaml:"admin_token_env"`
	AdminTokenFile  string   `yaml:"admin_token_file"`
	Timezone        string   `yaml:"timezone"`
	PublicBaseURLs  []string `yaml:"public_base_urls"`
	TrustedProxyIPs []string `yaml:"trusted_proxy_ips"`
	AllowedOrigins  []string `yaml:"allowed_origins"`
	SQLitePath      string   `yaml:"sqlite_path"`
	ModelsDir       string   `yaml:"models_dir"`
	JWTSecretFile   string   `yaml:"jwt_secret_file"`
	MinClientVer    string   `yaml:"min_client_version"`
}

type HomeAssistantConfig struct {
	WSURL     string `yaml:"ws_url"`
	RestURL   string `yaml:"rest_url"`
	TokenEnv  string `yaml:"token_env"`
	TokenFile string `yaml:"token_file"`
}

type ResourcesConfig struct {
	Vehicle       VehicleMapping       `yaml:"vehicle"`
	Charger       ChargerMapping       `yaml:"charger"`
	Meters        MetersMapping        `yaml:"meters"`
	Entertainment EntertainmentMapping `yaml:"entertainment"`
}

type VehicleMapping struct {
	ID                 string `yaml:"id"`
	Title              string `yaml:"title"`
	Online             string `yaml:"online"`
	Tracker            string `yaml:"tracker"`
	SOC                string `yaml:"soc"`
	LimitSOC           string `yaml:"limit_soc"`
	ChargeState        string `yaml:"charge_state"`
	CLTCRange          string `yaml:"cltc_range"`
	ComprehensiveRange string `yaml:"comprehensive_range"`
	PersonalizedRange  string `yaml:"personalized_range"`
	FullRangeMonth     string `yaml:"full_range_month"`
	CautiousRange      string `yaml:"cautious_range"`
	LearningStatus     string `yaml:"learning_status"`
	Updated            string `yaml:"updated"`
	Odometer           string `yaml:"odometer"`
	CabinTemp          string `yaml:"cabin_temp"`
	TargetTemp         string `yaml:"target_temp"`
	TireFL             string `yaml:"tire_fl"`
	TireFR             string `yaml:"tire_fr"`
	TireRL             string `yaml:"tire_rl"`
	TireRR             string `yaml:"tire_rr"`
	PrepareSwitch      string `yaml:"prepare_switch"`
	SentrySwitch       string `yaml:"sentry_switch"`
}

type ChargerMapping struct {
	ID               string `yaml:"id"`
	Title            string `yaml:"title"`
	Status           string `yaml:"status"`
	Plugged          string `yaml:"plugged"`
	Charging         string `yaml:"charging"`
	Mode             string `yaml:"mode"`
	TargetSOC        string `yaml:"target_soc"`
	Power            string `yaml:"power"`
	Voltage          string `yaml:"voltage"`
	Current          string `yaml:"current"`
	SessionEnergy    string `yaml:"session_energy"`
	Efficiency       string `yaml:"efficiency"`
	MonthEnergy      string `yaml:"month_energy"`
	TotalEnergy      string `yaml:"total_energy"`
	GuestAllow       string `yaml:"guest_allow"`
	GuestAlert       string `yaml:"guest_alert"`
	GuestLimit       string `yaml:"guest_limit"`
	StartScript      string `yaml:"start_script"`
	StopScript       string `yaml:"stop_script"`
	GuestAllowScript string `yaml:"guest_allow_script"`
	GuestDenyScript  string `yaml:"guest_deny_script"`
	TokenDays        string `yaml:"token_days"`
	RefreshButton    string `yaml:"refresh_button"`
}

type MetersMapping struct {
	HomeYearEnergy      string  `yaml:"home_year_energy"`
	HomeYearCost        string  `yaml:"home_year_cost"`
	ChargerMonthEnergy  string  `yaml:"charger_month_energy"`
	ChargerYearEnergy   string  `yaml:"charger_year_energy"`
	ChargerYearCost     string  `yaml:"charger_year_cost"`
	ChargerLastedDate   string  `yaml:"charger_lasted_date"`
	ChargerMonthlyList  string  `yaml:"charger_monthly_list"`
	HomeMonthlyList     string  `yaml:"home_monthly_list"`
	HomeFastChargePrice float64 `yaml:"home_fast_charge_ref_rmb"`
	HomeValleyPrice     float64 `yaml:"home_valley_price_rmb"`
}

type EntertainmentMapping struct {
	PCOnline       string            `yaml:"pc_online"`
	PCProbe        string            `yaml:"pc_probe"`
	PCStage        string            `yaml:"pc_stage"`
	PCScript       string            `yaml:"pc_script"`
	Light          string            `yaml:"light"`
	LightingStatus string            `yaml:"lighting_status"`
	CinemaScript   string            `yaml:"cinema_script"`
	ModeSwitches   map[string]string `yaml:"mode_switches"`
	TVPlayer       string            `yaml:"tv_player"`
	TVRemote       string            `yaml:"tv_remote"`
	ATVPlayer      string            `yaml:"atv_player"`
	ATVRemote      string            `yaml:"atv_remote"`
	ATVFocus       string            `yaml:"atv_keyboard_focus"`
	SpeakerPlayer  string            `yaml:"speaker_player"`
}

type RoomConfig struct {
	ID     string       `yaml:"id"`
	Name   string       `yaml:"name"`
	Icon   string       `yaml:"icon"`
	Pinned bool         `yaml:"pinned"`
	Order  int          `yaml:"order"`
	Cards  []CardConfig `yaml:"cards"`
}

type CardConfig struct {
	ID       string         `yaml:"id"`
	Type     string         `yaml:"type"`
	Title    string         `yaml:"title"`
	Entity   string         `yaml:"entity"`
	Props    map[string]any `yaml:"props"`
	Surfaces []string       `yaml:"surfaces"`
	Rules    []RuleConfig   `yaml:"rules"`
}

type RuleConfig struct {
	When RuleWhen `yaml:"when"`
	Then RuleThen `yaml:"then"`
}

type RuleWhen struct {
	State    string `yaml:"state"`
	Time     string `yaml:"time"`
	Presence string `yaml:"presence"`
	Weather  string `yaml:"weather"`
}

type RuleThen struct {
	Visible     *bool    `yaml:"visible"`
	Priority    *int     `yaml:"priority"`
	EscalateTo  string   `yaml:"escalate_to"`
	Badge       string   `yaml:"badge"`
	HideActions []string `yaml:"hide_actions"`
}

// Load reads YAML configuration and applies single-boundary validation & defaults.
func Load(path string) (Config, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return Config{}, fmt.Errorf("read config: %w", err)
	}
	var cfg Config
	if err := yaml.Unmarshal(raw, &cfg); err != nil {
		return Config{}, fmt.Errorf("parse config yaml: %w", err)
	}
	if err := cfg.NormalizeAndValidate(); err != nil {
		return Config{}, err
	}
	return cfg, nil
}

// NormalizeAndValidate applies safe defaults and rejects malformed config at startup.
func (c *Config) NormalizeAndValidate() error {
	if c.Server.AppListen == "" {
		c.Server.AppListen = "127.0.0.1:8090"
	}
	if c.Server.AdminListen == "" {
		c.Server.AdminListen = "127.0.0.1:8091"
	}
	if c.Server.AppListen == c.Server.AdminListen {
		return errors.New("app_listen and admin_listen must bind distinct addresses")
	}
	host, _, err := net.SplitHostPort(c.Server.AdminListen)
	if err != nil {
		return fmt.Errorf("invalid admin_listen %q: %w", c.Server.AdminListen, err)
	}
	ip := net.ParseIP(host)
	if host != "localhost" && (ip == nil || !ip.IsLoopback()) {
		return errors.New("admin_listen must bind a loopback address (127.0.0.1, ::1, or localhost)")
	}
	if c.Server.SQLitePath == "" {
		c.Server.SQLitePath = "./domikia.db"
	}
	if c.Server.ModelsDir == "" {
		c.Server.ModelsDir = filepath.Join(filepath.Dir(c.Server.SQLitePath), "models")
	}
	if c.Server.JWTSecretFile == "" {
		c.Server.JWTSecretFile = "./jwt.secret"
	}
	if c.Server.MinClientVer == "" {
		c.Server.MinClientVer = "1.0.0"
	}
	if c.Server.AdminTokenEnv == "" {
		c.Server.AdminTokenEnv = "DOMIKIA_ADMIN_TOKEN"
	}
	if c.Server.AdminTokenFile == "" {
		c.Server.AdminTokenFile = filepath.Join(filepath.Dir(c.Server.JWTSecretFile), "admin.token")
	}
	if tz := strings.TrimSpace(c.Server.Timezone); tz != "" {
		if _, err := time.LoadLocation(tz); err != nil {
			return fmt.Errorf("invalid server.timezone %q: %w", tz, err)
		}
	}
	for _, rawProxy := range c.Server.TrustedProxyIPs {
		p := strings.TrimSpace(rawProxy)
		if p == "" {
			continue
		}
		if net.ParseIP(p) != nil {
			continue
		}
		if _, _, err := net.ParseCIDR(p); err != nil {
			return fmt.Errorf("invalid trusted_proxy_ips entry %q: must be IP or CIDR", rawProxy)
		}
	}
	for _, room := range c.Rooms {
		for _, card := range room.Cards {
			for _, rule := range card.Rules {
				switch rule.Then.EscalateTo {
				case "", "L0", "L1", "L2", "L3", "L4":
				default:
					return fmt.Errorf("room %q card %q rule has invalid escalate_to %q", room.ID, card.ID, rule.Then.EscalateTo)
				}
			}
		}
	}
	if c.Resources.Vehicle.ID == "" {
		c.Resources.Vehicle.ID = "vehicle.primary"
	}
	if c.Resources.Charger.ID == "" {
		c.Resources.Charger.ID = "charger.primary"
	}
	if c.Resources.Meters.HomeFastChargePrice <= 0 {
		c.Resources.Meters.HomeFastChargePrice = 1.20
	}
	if c.Resources.Meters.HomeValleyPrice <= 0 {
		c.Resources.Meters.HomeValleyPrice = 0.30
	}
	if c.HomeAssistant.TokenEnv == "" {
		c.HomeAssistant.TokenEnv = "DOMIKIA_HA_TOKEN"
	}
	if c.DirectVehicle.Enabled {
		if c.DirectVehicle.BaseURL == "" {
			c.DirectVehicle.BaseURL = "http://127.0.0.1:8093"
		}
		if c.DirectVehicle.TokenFile == "" {
			c.DirectVehicle.TokenFile = "/etc/domikia/vehicle.token"
		}
		if c.DirectVehicle.PollIntervalSeconds <= 0 {
			c.DirectVehicle.PollIntervalSeconds = 15
		}
	}
	if c.DirectCharger.Enabled {
		if c.DirectCharger.BaseURL == "" {
			c.DirectCharger.BaseURL = "http://127.0.0.1:8092"
		}
		if c.DirectCharger.TokenFile == "" {
			c.DirectCharger.TokenFile = "/etc/domikia/charger.token"
		}
	}
	return nil
}

// ResolveHAToken reads the upstream Home Assistant token without caching it in Config serialization.
func (c Config) ResolveHAToken() string {
	if c.HomeAssistant.TokenEnv != "" {
		if tok := strings.TrimSpace(os.Getenv(c.HomeAssistant.TokenEnv)); tok != "" {
			return tok
		}
	}
	if c.HomeAssistant.TokenFile != "" {
		if raw, err := os.ReadFile(c.HomeAssistant.TokenFile); err == nil {
			return strings.TrimSpace(string(raw))
		}
	}
	return ""
}

// ResolveAdminToken reads the local Admin bearer token from env first, then admin_token_file.
func (c Config) ResolveAdminToken() string {
	envName := strings.TrimSpace(c.Server.AdminTokenEnv)
	if envName == "" {
		envName = "DOMIKIA_ADMIN_TOKEN"
	}
	if tok := strings.TrimSpace(os.Getenv(envName)); tok != "" {
		if len(tok) >= 32 {
			return tok
		}
		return ""
	}
	if path := strings.TrimSpace(c.Server.AdminTokenFile); path != "" {
		if raw, err := os.ReadFile(path); err == nil {
			if tok := strings.TrimSpace(string(raw)); len(tok) >= 32 {
				return tok
			}
		}
	}
	return ""
}

// ResolveLocation returns the configured IANA timezone, TZ env override, or time.Local.
func (c Config) ResolveLocation() *time.Location {
	if tz := strings.TrimSpace(c.Server.Timezone); tz != "" {
		if loc, err := time.LoadLocation(tz); err == nil {
			return loc
		}
	}
	if envTZ := strings.TrimSpace(os.Getenv("TZ")); envTZ != "" {
		if loc, err := time.LoadLocation(envTZ); err == nil {
			return loc
		}
	}
	return time.Local
}

// AllowlistedEntities returns the deduplicated slice of HA entity IDs required by configured modules.
func (c Config) AllowlistedEntities() []string {
	seen := make(map[string]struct{})
	out := make([]string, 0, 80)
	add := func(eid string) {
		eid = strings.TrimSpace(eid)
		if eid == "" {
			return
		}
		if _, ok := seen[eid]; ok {
			return
		}
		seen[eid] = struct{}{}
		out = append(out, eid)
	}

	v := c.Resources.Vehicle
	for _, eid := range []string{
		v.Online, v.Tracker, v.SOC, v.LimitSOC, v.ChargeState,
		v.CLTCRange, v.ComprehensiveRange, v.PersonalizedRange, v.FullRangeMonth,
		v.CautiousRange, v.LearningStatus, v.Updated, v.Odometer,
		v.CabinTemp, v.TargetTemp, v.TireFL, v.TireFR, v.TireRL, v.TireRR,
		v.PrepareSwitch, v.SentrySwitch,
	} {
		add(eid)
	}

	ch := c.Resources.Charger
	for _, eid := range []string{
		ch.Status, ch.Plugged, ch.Charging, ch.Mode, ch.TargetSOC,
		ch.Power, ch.Voltage, ch.Current, ch.SessionEnergy, ch.Efficiency,
		ch.MonthEnergy, ch.TotalEnergy, ch.GuestAllow, ch.GuestAlert,
		ch.GuestLimit, ch.TokenDays, ch.RefreshButton,
	} {
		add(eid)
	}

	m := c.Resources.Meters
	for _, eid := range []string{
		m.HomeYearEnergy, m.HomeYearCost, m.ChargerMonthEnergy,
		m.ChargerYearEnergy, m.ChargerYearCost, m.ChargerLastedDate,
		m.ChargerMonthlyList, m.HomeMonthlyList,
	} {
		add(eid)
	}

	ent := c.Resources.Entertainment
	for _, eid := range []string{
		ent.PCOnline, ent.PCProbe, ent.PCStage, ent.Light, ent.LightingStatus,
		ent.TVPlayer, ent.TVRemote, ent.ATVPlayer, ent.ATVRemote, ent.ATVFocus, ent.SpeakerPlayer,
	} {
		add(eid)
	}
	for _, eid := range ent.ModeSwitches {
		add(eid)
	}

	for _, room := range c.Rooms {
		for _, card := range room.Cards {
			add(card.Entity)
		}
	}
	return out
}
