package ha

import (
	"context"
	"encoding/json"
	"testing"
)

type recordingSink struct {
	snapshot     map[string]EntityState
	deltaChanged map[string]EntityState
	removedAttrs map[string][]string
	removedEnts  []string
	upstreamUp   []bool
}

func (r *recordingSink) OnUpstreamStatus(connected bool) {
	r.upstreamUp = append(r.upstreamUp, connected)
}

func (r *recordingSink) OnEntitySnapshot(states map[string]EntityState) {
	r.snapshot = states
}

func (r *recordingSink) OnEntityDelta(changed map[string]EntityState, removedAttrs map[string][]string, removedEntities []string) {
	r.deltaChanged = changed
	r.removedAttrs = removedAttrs
	r.removedEnts = removedEntities
}

func TestHandleCompressedEventDecodesRemovedAttributes(t *testing.T) {
	sink := &recordingSink{}
	cli := &Client{sink: sink}
	initialized := false

	initPayload := json.RawMessage(`{
		"a": {
			"sensor.chg_status": {
				"s": "待机",
				"a": {"status_code": 102, "plug_cycle_id": "cyc_1"},
				"lu": 1765000100
			}
		}
	}`)
	cli.handleCompressedEvent(initPayload, &initialized)
	if !initialized {
		t.Fatal("expected initialized=true after initial snapshot event")
	}
	st, ok := sink.snapshot["sensor.chg_status"]
	if !ok || st.Attributes["status_code"] != float64(102) || st.Attributes["plug_cycle_id"] != "cyc_1" {
		t.Fatalf("unexpected initial snapshot attributes: %+v", st)
	}

	deltaPayload := json.RawMessage(`{
		"c": {
			"sensor.chg_status": {
				"+": {"lu": 1765000200},
				"-": {"a": ["status_code", "plug_cycle_id"]}
			}
		}
	}`)
	cli.handleCompressedEvent(deltaPayload, &initialized)
	gotRemoved := sink.removedAttrs["sensor.chg_status"]
	if len(gotRemoved) != 2 || gotRemoved[0] != "status_code" || gotRemoved[1] != "plug_cycle_id" {
		t.Fatalf("expected removedAttrs [status_code plug_cycle_id], got %#v", sink.removedAttrs)
	}
}

func TestCompressedStateFallsBackToLastChanged(t *testing.T) {
	s := "home"
	onlyLC := compressedState{
		S:  &s,
		LC: 1765000100,
	}
	ent := onlyLC.toEntityState("device_tracker.ev", EntityState{})
	if ent.LastChanged == "" {
		t.Fatalf("expected non-empty LastChanged")
	}
	if ent.LastUpdated != ent.LastChanged {
		t.Fatalf("expected LastUpdated to fall back to LastChanged when lu omitted: updated=%q changed=%q", ent.LastUpdated, ent.LastChanged)
	}

	both := compressedState{
		S:  &s,
		LC: 1765000100,
		LU: 1765000200,
		LR: 1765000300,
	}
	entBoth := both.toEntityState("device_tracker.ev", EntityState{})
	if entBoth.LastUpdated == entBoth.LastChanged {
		t.Fatalf("expected explicit lu to take precedence over lc")
	}
	if entBoth.LastReported != "2025-12-06T05:51:40Z" {
		t.Fatalf("expected lr to populate LastReported, got %q", entBoth.LastReported)
	}
}

func TestRefreshAdminStatusFailsClosedWhenDisconnected(t *testing.T) {
	cli := &Client{
		userAdminKnown: true,
		userIsAdmin:    true,
	}
	known, isAdm := cli.RefreshAdminStatus(context.Background())
	if known || isAdm {
		t.Fatalf("expected disconnected RefreshAdminStatus to fail closed (false, false), got known=%v isAdm=%v", known, isAdm)
	}
	cachedKnown, cachedAdmin := cli.IsAdminKnown()
	if cachedKnown || cachedAdmin {
		t.Fatalf("expected cached admin status to be invalidated after failed refresh, got known=%v isAdm=%v", cachedKnown, cachedAdmin)
	}
}
