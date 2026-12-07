package ha

import "testing"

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
