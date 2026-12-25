package main

import (
	"encoding/json"
	"runtime"
	"runtime/debug"
	"testing"
	"time"

	"github.com/jefflaplante/aegis-plugin-sdk/protocol"
)

// The plugins start nothing of their own: once calls have been answered,
// the goroutines left are the stores' idle connection openers (one per
// open database, parked), and nothing grows from call to call.
func TestPluginsLeaveNoWorkRunning(t *testing.T) {
	before := runtime.NumGoroutine()
	h, err := openHost(t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	opened := runtime.NumGoroutine()
	all := []string{protocol.CapSheet, protocol.CapRich, protocol.CapBars}
	round := func() {
		for _, name := range []string{"fuel", "reps", "vitals"} {
			m, _ := h.Manifest(name)
			for _, v := range m.Views {
				if v.Sheet {
					continue
				}
				res, err := h.View(name, protocol.ViewRequest{View: v.Name, Supports: all})
				if err != nil || !res.OK {
					t.Errorf("%s view %s: %+v %v", name, v.Name, res, err)
				}
			}
		}
		res, err := h.Call("fuel", "query", json.RawMessage(`{"op":"search","q":"egg"}`),
			protocol.CallContext{Origin: protocol.OriginDevice, Principal: protocol.PrincipalOwner})
		if err != nil || !res.OK {
			t.Errorf("fuel search: %+v %v", res, err)
		}
	}
	round()
	time.Sleep(50 * time.Millisecond)
	after1 := runtime.NumGoroutine()
	for i := 0; i < 5; i++ {
		round()
	}
	time.Sleep(50 * time.Millisecond)
	after := runtime.NumGoroutine()
	t.Logf("goroutines: before %d, opened %d, after one round %d, after six %d", before, opened, after1, after)
	if after > after1 {
		t.Errorf("goroutines grew from %d to %d over five rounds of calls", after1, after)
	}
	h.Close()
}

// A panic inside a plugin is the call's failure; the next call works.
func TestPanicIsAnAnswer(t *testing.T) {
	h, err := openHost(t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	defer h.Close()
	out := answerJSON(func() (any, error) { panic("boom") })
	if !json.Valid(out) || string(out) == "" {
		t.Fatalf("not JSON: %s", out)
	}
	var r struct {
		OK    bool   `json:"ok"`
		Error string `json:"error"`
	}
	_ = json.Unmarshal(out, &r)
	if r.OK || r.Error == "" {
		t.Fatalf("a panic answered %s", out)
	}
	res, err := h.Call("reps", "status", nil, protocol.CallContext{Origin: protocol.OriginTap})
	if err != nil || !res.OK {
		t.Fatalf("after a panic: %+v %v", res, err)
	}
}

// The higher limit lasts as long as the last merge call.
func TestRoomToMerge(t *testing.T) {
	before := debug.SetMemoryLimit(memoryLimit)
	defer debug.SetMemoryLimit(before)
	limit := func() int64 { return debug.SetMemoryLimit(-1) }
	a := roomToMerge()
	b := roomToMerge()
	a()
	if limit() != mergeLimit {
		t.Fatalf("limit %d while a call still runs", limit())
	}
	b()
	if limit() != memoryLimit {
		t.Fatalf("limit %d after the last call", limit())
	}
}
