package main

import "C"

import (
	"time"
	_ "time/tzdata" // iOS has no zone files that Go can find
)

// plugins_set_zone tells the plugins the phone's time zone: its name, and
// its offset from UTC for a name that is not known. On iOS Go knows no
// zone and takes UTC for local, which would move every day's boundary.
// Swift calls it before the stores open, and again when the zone changes.
//
//export plugins_set_zone
func plugins_set_zone(name *C.char, offset C.int) {
	setZone(C.GoString(name), int(offset))
}

func setZone(name string, offset int) {
	loc, err := time.LoadLocation(name)
	if err != nil || name == "" {
		loc = time.FixedZone(name, offset)
	}
	time.Local = loc
}
