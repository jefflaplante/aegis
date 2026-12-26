package main

import (
	"encoding/json"
	"strings"

	"github.com/jefflaplante/aegis-plugin-sdk/protocol"
)

// The plugins' tiles say where to go in the app that usually draws them,
// Aegis on the iPhone beside a server. Here the tiles are in the app
// itself, so those sentences are told its way. Only what a view answers is
// touched, never a tool's answer: what the owner typed stays as it is.
var words = strings.NewReplacer(
	" in Aegis on the iPhone (Log, Goal)", " under Log food, Goal",
	" in Aegis on the iPhone (Config, Health sync)", " in Settings",
	" in Aegis on the iPhone", " under Log food",
	"Aegis sends them from Apple Health once Health sync is on.", "They come from Apple Health once Health sync is on.",
	"On the iPhone, open Settings, Health,", "In the iPhone's own Settings, open Health,",
	"Devices, Aegis and check", "Devices, Aegis Health and check",
	"which Aegis can read", "which Aegis Health can read",
	"Hand the coach a photo or a file of a report, or add a result by hand.", "Add the figures of a report with Add lab results.",
	"Hand The coach a photo or a file of a report, or add a result by hand.", "Add the figures of a report with Add lab results.",
	"Proposed by the assistant", "Proposed by the coach",
)

// inOurWords is a view's answer, as JSON, in this app's words.
func inOurWords(res *protocol.ViewResult) (any, error) {
	b, err := json.Marshal(res)
	if err != nil {
		return nil, err
	}
	return json.RawMessage(words.Replace(string(b))), nil
}
