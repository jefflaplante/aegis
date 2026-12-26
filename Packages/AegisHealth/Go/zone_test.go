package main

import (
	"encoding/json"
	"testing"
	"time"
)

// Two zones that are never on the same date: the plugins' day is the one
// the phone is in.
func TestTheDayIsThePhones(t *testing.T) {
	was := time.Local
	defer func() { time.Local = was }()
	h, err := openHost(t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	defer h.Close()
	today := func() string {
		res, err := h.Call("fuel", "status", json.RawMessage(`{}`), ownerCall)
		if err != nil {
			t.Fatal(err)
		}
		b, _ := json.Marshal(res.Data)
		var d struct {
			Today string `json:"today"`
		}
		_ = json.Unmarshal(b, &d)
		return d.Today
	}
	setZone("Pacific/Kiritimati", 0)
	east := today()
	setZone("Pacific/Pago_Pago", 0)
	if west := today(); east <= west || len(west) != 10 {
		t.Errorf("today is %q in the east and %q in the west", east, west)
	}
	setZone("No/Such_Zone", -8*3600)
	if _, off := time.Now().Local().Zone(); off != -8*3600 {
		t.Errorf("offset %d", off)
	}
}
