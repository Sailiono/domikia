package main

import (
	"context"
	"flag"
	"log"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/Sailiono/domikia/bff/internal/auth"
	"github.com/Sailiono/domikia/bff/internal/automation"
	"github.com/Sailiono/domikia/bff/internal/charger"
	"github.com/Sailiono/domikia/bff/internal/commands"
	"github.com/Sailiono/domikia/bff/internal/config"
	"github.com/Sailiono/domikia/bff/internal/ha"
	"github.com/Sailiono/domikia/bff/internal/httpapi"
	"github.com/Sailiono/domikia/bff/internal/models"
	"github.com/Sailiono/domikia/bff/internal/projection"
	"github.com/Sailiono/domikia/bff/internal/provider"
	"github.com/Sailiono/domikia/bff/internal/store"
)

const embeddedDemoSnapshot = `{"epoch":"demo-epoch-001","generatedAt":1764900000,"upstreamConnected":true,"modules":{"energy.summary":{"module":"energy.summary","epoch":"demo-epoch-001","rev":1,"controlRev":1,"observedAt":1764900000,"measuredAt":1764896400,"stale":false,"data":{"homeMeterYearKwh":1200.0,"homeMeterYearCostRmb":600.0,"chargerMeterYearKwh":500.0,"chargerMeterYearCost":250.0}},"charger.primary":{"module":"charger.primary","epoch":"demo-epoch-001","rev":1,"controlRev":1,"observedAt":1764900000,"measuredAt":1764900000,"stale":false,"data":{"statusCode":201,"statusDesc":"充电暂停","plugged":true,"charging":false,"mode":"谷电定时(22:00)","targetSocPct":80,"effectiveMaxSocPct":80,"powerW":0,"monthKwh":50.0,"totalKwh":1000.0,"guestAllow":false,"guestAlert":false,"plugCycleId":"demo-cyc-01"}}}}`

func main() {
	cfgPath := flag.String("config", "./config.yaml", "path to Domikia BFF YAML config")
	demoMode := flag.Bool("demo", false, "run standalone in demo mode using fixture snapshot (no HA or device channels)")
	demoFixture := flag.String("demo-fixture", "../contract/fixtures/snapshot_demo.json", "optional path to demo snapshot JSON")
	flag.Parse()

	cfg, err := config.Load(*cfgPath)
	if err != nil {
		log.Fatalf("load config: %v", err)
	}
	if *demoMode {
		demoDir := filepath.Join(filepath.Dir(cfg.Server.SQLitePath), ".domikia-demo")
		if err := os.MkdirAll(demoDir, 0o700); err != nil {
			log.Fatalf("create demo data dir: %v", err)
		}
		cfg.Server.SQLitePath = filepath.Join(demoDir, "demo.db")
		cfg.Server.JWTSecretFile = filepath.Join(demoDir, "demo-jwt.secret")
		cfg.Server.AdminTokenFile = filepath.Join(demoDir, "demo-admin.token")
		cfg.Server.AdminTokenEnv = "DOMIKIA_DEMO_ADMIN_TOKEN"
		cfg.Server.ModelsDir = filepath.Join(demoDir, "models")
		cfg.Resources.Vehicle.Title = "My EV"
		cfg.Resources.Charger.Title = "Home EVSE"
		cfg.Rooms = nil
		log.Printf("demo mode isolated storage: dir=%s", demoDir)
	}
	envAdminName := strings.TrimSpace(cfg.Server.AdminTokenEnv)
	if envAdminName == "" {
		envAdminName = "DOMIKIA_ADMIN_TOKEN"
	}
	if envTok := strings.TrimSpace(os.Getenv(envAdminName)); envTok != "" && len(envTok) < 32 {
		log.Fatalf("env %s must be at least 32 characters", envAdminName)
	}
	if cfg.ResolveAdminToken() == "" {
		if _, err := auth.LoadOrCreateAdminToken(cfg.Server.AdminTokenFile); err != nil {
			log.Fatalf("load admin token (%s): %v", cfg.Server.AdminTokenFile, err)
		}
		log.Printf("admin bearer token initialized at %s (0600)", cfg.Server.AdminTokenFile)
	}
	haToken := ""
	if !*demoMode {
		haToken = cfg.ResolveHAToken()
		if haToken == "" {
			log.Print("WARN: Home Assistant token missing; starting in standby mode (HA control disabled until token_file is populated)")
		}
	}
	jwtSecret, err := auth.LoadOrCreateSecret(cfg.Server.JWTSecretFile)
	if err != nil {
		log.Fatalf("load jwt secret: %v", err)
	}
	st, err := store.Open(cfg.Server.SQLitePath)
	if err != nil {
		log.Fatalf("open store: %v", err)
	}
	defer st.Close()

	recovered, err := st.MarkInflightUncertain(time.Now().Unix())
	if err != nil {
		log.Fatalf("mark inflight commands uncertain: %v", err)
	}
	if recovered > 0 {
		log.Printf("marked %d interrupted inflight commands as uncertain", recovered)
	}

	eng := projection.NewEngine(cfg, st)
	haClient := ha.NewClient(cfg.HomeAssistant.WSURL, cfg.HomeAssistant.RestURL, haToken, cfg.AllowlistedEntities(), eng)
	var execUpstream ha.Upstream
	if haToken != "" {
		execUpstream = haClient
	}
	exec := commands.NewExecutor(cfg, st, eng, execUpstream)

	var vehCli *provider.VehicleClient
	var vehicleCmd commands.DirectCommander
	if !*demoMode && cfg.DirectVehicle.Enabled {
		pollInterval := time.Duration(cfg.DirectVehicle.PollIntervalSeconds) * time.Second
		vehCli, err = provider.NewVehicleClient(cfg.DirectVehicle.BaseURL, cfg.DirectVehicle.TokenFile, pollInterval, eng)
		if err != nil {
			log.Fatalf("init vehicle provider client: %v", err)
		}
		vehicleCmd = vehCli
		log.Printf("external vehicle provider enabled (base=%s)", cfg.DirectVehicle.BaseURL)
	}

	var chgCli *charger.Client
	var chargerCmd commands.DirectCommander
	if !*demoMode && cfg.DirectCharger.Enabled {
		chgCli, err = charger.NewClient(cfg.DirectCharger.BaseURL, cfg.DirectCharger.TokenFile, 5*time.Second, eng)
		if err != nil {
			log.Fatalf("init charger provider client: %v", err)
		}
		chargerCmd = chgCli
		log.Printf("external charger provider enabled (base=%s)", cfg.DirectCharger.BaseURL)
	}
	exec.SetDirectProviders(vehicleCmd, chargerCmd)
	if vehCli != nil {
		exec.SetProviderPolicy(cfg.Resources.Vehicle.ID, func(actionID string) (provider.Capability, bool) {
			if !vehCli.ManifestReady() {
				return provider.Capability{}, false
			}
			m := vehCli.Manifest()
			if m == nil {
				return provider.Capability{}, false
			}
			for _, cap := range m.Capabilities {
				if cap.ActionID == actionID {
					return cap, true
				}
			}
			return provider.Capability{}, false
		})
	}
	if chgCli != nil {
		exec.SetProviderPolicy(cfg.Resources.Charger.ID, func(actionID string) (provider.Capability, bool) {
			if !chgCli.ManifestReady() {
				return provider.Capability{}, false
			}
			m := chgCli.Manifest()
			if m == nil {
				return provider.Capability{}, false
			}
			for _, cap := range m.Capabilities {
				if cap.ActionID == actionID {
					return cap, true
				}
			}
			return provider.Capability{}, false
		})
	}

	apiSrv := httpapi.NewServer(cfg, st, eng, exec, jwtSecret)

	modelReg, err := models.NewRegistry(cfg.Server.ModelsDir)
	if err != nil {
		log.Fatalf("init model registry: %v", err)
	}
	apiSrv.SetModelRegistry(modelReg)
	apiSrv.SetRuntimeStatus(*demoMode, func() []provider.ProviderStatus {
		out := make([]provider.ProviderStatus, 0, 2)
		if vehCli != nil {
			out = append(out, vehCli.Status())
		}
		if chgCli != nil {
			baseURL, connected := chgCli.Status()
			out = append(out, provider.ProviderStatus{
				Name:      "Charger Provider",
				Kind:      string(provider.KindEnergyEVSE),
				BaseURL:   baseURL,
				Connected: connected,
			})
		}
		return out
	}, func() *provider.Manifest {
		if vehCli == nil {
			return nil
		}
		return vehCli.Manifest()
	})

	if *demoMode {
		rawDemo, err := os.ReadFile(*demoFixture)
		if err != nil {
			rawDemo = []byte(embeddedDemoSnapshot)
		}
		if err := eng.LoadDemoSnapshot(rawDemo); err != nil {
			log.Fatalf("load demo snapshot: %v", err)
		}
		log.Printf("domikia-bff running in standalone demo mode")
	}

	autoEng := automation.NewEngine(st, eng, exec)
	autoEng.SetLocation(cfg.ResolveLocation())
	if err := autoEng.SeedPresetsIfEmpty(); err != nil {
		log.Printf("WARN: seed automation presets: %v", err)
	}
	apiSrv.SetAutomationEngine(autoEng)

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	go autoEng.Run(ctx)

	if !*demoMode && haToken != "" {
		go haClient.Run(ctx)
	}
	if vehCli != nil {
		go vehCli.Run(ctx)
	}
	if chgCli != nil {
		go chgCli.Run(ctx)
	}

	appHTTP := &http.Server{
		Addr:              cfg.Server.AppListen,
		Handler:           apiSrv.AppHandler(),
		ReadHeaderTimeout: 10 * time.Second,
		MaxHeaderBytes:    64 << 10,
		IdleTimeout:       120 * time.Second,
	}
	adminHTTP := &http.Server{
		Addr:              cfg.Server.AdminListen,
		Handler:           apiSrv.AdminHandler(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       15 * time.Second,
		MaxHeaderBytes:    64 << 10,
		IdleTimeout:       120 * time.Second,
	}

	go func() {
		log.Printf("domikia-bff app listening on %s", cfg.Server.AppListen)
		if err := appHTTP.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("app server: %v", err)
		}
	}()
	go func() {
		log.Printf("domikia-bff admin listening on %s", cfg.Server.AdminListen)
		if err := adminHTTP.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			log.Fatalf("admin server: %v", err)
		}
	}()

	<-ctx.Done()
	log.Println("shutting down domikia-bff...")
	eng.CloseAllStreams()
	shutCtx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	if err := appHTTP.Shutdown(shutCtx); err != nil {
		log.Printf("WARN: app server shutdown: %v", err)
	}
	if err := adminHTTP.Shutdown(shutCtx); err != nil {
		log.Printf("WARN: admin server shutdown: %v", err)
	}
}
