package provider

import "encoding/json"

type ProviderKind string

const (
	KindEnergyMeter       ProviderKind = "energy.meter"
	KindEnergyEVSE        ProviderKind = "energy.evse"
	KindSpaceDevice       ProviderKind = "space.device"
	KindMediaHub          ProviderKind = "media.hub"
	KindTelemetryMobility ProviderKind = "telemetry.mobility"
)

// Capability declares an action exposed by an external provider adapter.
type Capability struct {
	ActionID             string         `json:"actionId"`
	Label                string         `json:"label"`
	Level                string         `json:"level"`
	Confirm              string         `json:"confirm"`
	RequiresPrecondition bool           `json:"requiresPrecondition,omitempty"`
	ParamsSchema         map[string]any `json:"paramsSchema,omitempty"`
	Reason               string         `json:"reason,omitempty"`
}

// Manifest describes a provider implementing Domikia Provider Protocol v1.
type Manifest struct {
	SchemaVersion   int            `json:"schemaVersion"`
	ID              string         `json:"id"`
	Name            string         `json:"name"`
	Version         string         `json:"version"`
	Kind            ProviderKind   `json:"kind"`
	Description     string         `json:"description,omitempty"`
	PollIntervalSec *int           `json:"pollIntervalSec,omitempty"`
	ConfigSchema    map[string]any `json:"configSchema,omitempty"`
	Capabilities    []Capability   `json:"capabilities"`
}

// StateEnvelope wraps provider state responses conforming to provider.schema.json.
type StateEnvelope struct {
	Connected  bool            `json:"connected"`
	ObservedAt int64           `json:"observedAt"`
	MeasuredAt *int64          `json:"measuredAt,omitempty"`
	CycleID    string          `json:"cycleId,omitempty"`
	StateRev   string          `json:"stateRev,omitempty"`
	Data       json.RawMessage `json:"data"`
}

// ProviderStatus reports runtime health for an external provider connection.
type ProviderStatus struct {
	Name      string `json:"name"`
	Kind      string `json:"kind"`
	BaseURL   string `json:"baseUrl"`
	Connected bool   `json:"connected"`
	LastError string `json:"lastError,omitempty"`
}

// IndeterminateError marks a dispatched provider command whose execution outcome is unknown.
type IndeterminateError struct {
	Cause error
}

func (e *IndeterminateError) Error() string         { return e.Cause.Error() }
func (e *IndeterminateError) Unwrap() error         { return e.Cause }
func (e *IndeterminateError) IsIndeterminate() bool { return true }

// VehicleSnapshot holds vendor-neutral mobility telemetry consumed by projection.Engine.
type VehicleSnapshot struct {
	Connected              bool                `json:"connected"`
	Online                 bool                `json:"online"`
	Home                   *bool               `json:"home"`
	SOCPct                 *float64            `json:"socPct"`
	LimitSOCPct            *int                `json:"limitSocPct"`
	ChargingState          string              `json:"chargingState"`
	CLTCRangeKm            *float64            `json:"cltcRangeKm"`
	ComprehensiveRangeKm   *float64            `json:"comprehensiveRangeKm"`
	OdometerKm             *float64            `json:"odometerKm"`
	CabinTempC             *float64            `json:"cabinTempC"`
	TargetTempC            *float64            `json:"targetTempC"`
	OutsideTempC           *float64            `json:"outsideTempC"`
	InsidePM25             *int                `json:"insidePm25"`
	TiresBar               map[string]float64  `json:"tiresBar"`
	TireTempsC             map[string]float64  `json:"tireTempsC"`
	PrepareActive          bool                `json:"prepareActive"`
	SentryActive           bool                `json:"sentryActive"`
	MeasuredAt             *int64              `json:"measuredAt"`
	ReceivedAt             int64               `json:"receivedAt"`
	StateRev               string              `json:"stateRev,omitempty"`
	Moving                 bool                `json:"moving"`
	Parked                 *bool               `json:"parked"`
	MoveStatus             *int                `json:"moveStatus"`
	MoveStatusKnown        bool                `json:"moveStatusKnown"`
	SpeedKmh               *float64            `json:"speedKmh"`
	SpeedKnown             bool                `json:"speedKnown"`
	Gear                   *int                `json:"gear"`
	GearKnown              bool                `json:"gearKnown"`
	ChargePowerKw          *float64            `json:"chargePowerKw"`
	ChargeVoltageV         *float64            `json:"chargeVoltageV"`
	ChargeCurrentA         *float64            `json:"chargeCurrentA"`
	RemainChargeMin        *int                `json:"remainChargeMin"`
	ACPortOpen             bool                `json:"acPortOpen"`
	DCPortOpen             bool                `json:"dcPortOpen"`
	ChargePortOpen         bool                `json:"chargePortOpen"`
	ACPlugged              bool                `json:"acPlugged"`
	DCPlugged              bool                `json:"dcPlugged"`
	ACActive               bool                `json:"acActive"`
	HvacKnown              bool                `json:"hvacKnown"`
	RapidCool              bool                `json:"rapidCool"`
	RapidHeat              bool                `json:"rapidHeat"`
	DefrostActive          bool                `json:"defrostActive"`
	SteeringHeat           bool                `json:"steeringHeat"`
	SteeringHeatLevel      *int                `json:"steeringHeatLevel"`
	Locked                 *bool               `json:"locked"`
	TrunkOpen              bool                `json:"trunkOpen"`
	DoorsOpen              map[string]bool     `json:"doorsOpen"`
	WindowsOpen            map[string]bool     `json:"windowsOpen"`
	SunshadeOpen           *bool               `json:"sunshadeOpen"`
	SunshadePosPct         *int                `json:"sunshadePosPct"`
	FridgeActive           bool                `json:"fridgeActive"`
	FridgeMode             string              `json:"fridgeMode"`
	FridgeTempC            *float64            `json:"fridgeTempC"`
	FridgeTargetTempC      *float64            `json:"fridgeTargetTempC"`
	AvgConsumptionKwh      *float64            `json:"avgConsumptionKwh"`
	TotalAvgConsumptionKwh *float64            `json:"totalAvgConsumptionKwh"`
	BatteryTempC           *float64            `json:"batteryTempC"`
	SohPct                 *float64            `json:"sohPct"`
	InsideHumidity         *int                `json:"insideHumidity"`
	InsideCO2              *int                `json:"insideCo2"`
	FragranceActive        *bool               `json:"fragranceActive"`
	SeatHeat               map[string]int      `json:"seatHeat,omitempty"`
	SeatVent               map[string]int      `json:"seatVent,omitempty"`
	SupportedControls      []string            `json:"supportedControls"`
	SectionKeys            map[string][]string `json:"sectionKeys,omitempty"`
}

// VehicleSink receives normalized mobility provider snapshots.
type VehicleSink interface {
	OnDirectVehicle(snap VehicleSnapshot)
}
