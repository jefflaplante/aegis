package main

import (
	"encoding/json"
	"regexp"
	"testing"

	"github.com/jefflaplante/aegis-plugin-sdk/protocol"
)

// No tile of a new owner speaks of a server, or of Aegis as another app.
// The vitals sync tile is not shown here: Settings has its own.
func TestTilesAreInThisAppsWords(t *testing.T) {
	h, err := openHost(t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	defer h.Close()
	foreign := regexp.MustCompile(`(?i)gateway|server|conduit|jules|standalone|assistant|in Aegis on|\bAegis (sends|can)\b|Devices, Aegis and`)
	all := []string{protocol.CapSheet, protocol.CapRich, protocol.CapBars}
	for _, name := range []string{"fuel", "reps", "vitals"} {
		m, _ := h.Manifest(name)
		for _, v := range m.Views {
			if v.Sheet || name == "vitals" && v.Name == "sync" {
				continue
			}
			res, err := h.View(name, protocol.ViewRequest{View: v.Name, Supports: all})
			if err != nil || !res.OK {
				t.Fatalf("%s %s: %+v %v", name, v.Name, res, err)
			}
			told, err := inOurWords(res)
			if err != nil {
				t.Fatal(err)
			}
			b, _ := json.Marshal(told)
			if found := foreign.FindAllString(string(b), -1); found != nil {
				t.Errorf("%s %s says %q: %s", name, v.Name, found, b)
			}
		}
	}
}

func TestWords(t *testing.T) {
	for in, want := range map[string]string{
		"No target yet. Set a goal in Aegis on the iPhone (Log, Goal).":     "No target yet. Set a goal under Log food, Goal.",
		"built a meal in Aegis on the iPhone, it is":                        "built a meal under Log food, it is",
		"Turn on Health sync in Aegis on the iPhone (Config, Health sync).": "Turn on Health sync in Settings.",
	} {
		if got := words.Replace(in); got != want {
			t.Errorf("%q is told as %q, want %q", in, got, want)
		}
	}
}
