package main

import (
	"encoding/json"
	"fmt"
	"os"
	"regexp"
	"slices"
	"strings"
	"testing"

	"github.com/jefflaplante/aegis-plugin-sdk/inproc"
)

// clientRig is a trainer's conversation about a client whose store is in
// folder, which another rig may share.
func clientRig(t *testing.T, folder string, replies ...func(w httpWriter)) *rig {
	r := &rig{t: t, dir: folder + "/talks", api: newFakeAPI(t, replies...), items: map[string]*item{}}
	if err := os.MkdirAll(r.dir, 0o700); err != nil {
		t.Fatal(err)
	}
	tk, err := openClientTalk(r.dir, "", "claude-opus-5-6", testKeyText, r.api.server.URL, folder)
	if err != nil {
		t.Fatal(err)
	}
	r.talk, r.h = tk, tk.client.host
	t.Cleanup(func() { r.talk.close() })
	return r
}

// training is a client with one exercise, one day and one session, each
// with mark in its words, as the app sends them.
func training(name, mark string) []byte {
	b, _ := json.Marshal(map[string]any{
		"name": name, "about": "Program: " + name + " strength, version 2.", "tz": "UTC",
		"records": []map[string]any{
			{"type": "exercise", "id": mark + "-squat", "name": "Squat " + mark, "equipment": "barbell", "muscles": []string{"quads"}, "kind": "weight_reps"},
			{"type": "exercise", "id": mark + "-row", "name": "Row " + mark, "equipment": "cable", "muscles": []string{"back"}, "kind": "weight_reps"},
			{"type": "routine", "id": mark + "-day", "name": name + " lower " + mark, "note": "For " + name, "rev": 7, "items": []any{
				map[string]any{"exercise_id": mark + "-squat", "rest_s": 120, "note": "Slow, " + name, "group": "",
					"sets": []any{map[string]any{"kind": "work", "reps": 5, "weight_rule": "last"}, map[string]any{"kind": "work", "reps": 5, "weight_rule": "last"}}},
			}},
			{"type": "schedule", "id": "schedule", "rotation": []string{mark + "-day"}, "pins": map[string]any{}},
			{"type": "session", "id": mark + "-session", "routine_id": mark + "-day", "started_at": "2026-12-20T10:00:00Z", "ended_at": "2026-12-20T11:00:00Z", "note": "Session " + mark, "device": "phone"},
			{"type": "set", "id": mark + "-set", "session_id": mark + "-session", "exercise_id": mark + "-squat", "ord": 1, "kind": "work", "weight": 100, "unit": "kg", "reps": 5, "done_at": "2026-12-20T10:10:00Z", "device": "phone", "note": "Set " + mark},
		},
	})
	return b
}

func (r *rig) load(data []byte) {
	r.t.Helper()
	if err := r.talk.loadClient(data); err != nil {
		r.t.Fatal(err)
	}
	if strings.Contains(r.talk.client.about, "could not be read") {
		r.t.Fatal(r.talk.client.about)
	}
}

// sent is everything the API was sent.
func (r *rig) sent() string {
	b, _ := json.Marshal(r.api.seen())
	return string(b)
}

func TestClientBrief(t *testing.T) {
	c, err := openClient(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer c.host.Close()
	if names := c.host.Names(); !slices.Equal(names, []string{"reps"}) {
		t.Fatalf("a client's host has %v", names)
	}
	system, tools, err := clientBrief(c.host)
	if err != nil {
		t.Fatal(err)
	}
	foreign := regexp.MustCompile(`(?i)conduit|gateway|seriesjoin|\bowner|\bserver\b|jules|fuel_|vitals_|open_tools`)
	if found := foreign.FindString(system); found != "" {
		t.Errorf("the instructions say %q", found)
	}
	has := map[string]bool{}
	size := len(system)
	for _, raw := range tools {
		var d coachTool
		if err := json.Unmarshal(raw, &d); err != nil {
			t.Fatal(err)
		}
		has[d.Name] = true
		size += len(raw)
		if found := foreign.FindString(d.Description); found != "" {
			t.Errorf("%s says %q", d.Name, found)
		}
	}
	for name := range clientTools {
		if !has[name] {
			t.Errorf("%s is missing", name)
		}
	}
	if len(has) != len(clientTools) {
		t.Errorf("there are %d tools, not %d", len(has), len(clientTools))
	}
	again, toolsAgain, _ := clientBrief(c.host)
	if again != system || fmt.Sprintf("%s", toolsAgain) != fmt.Sprintf("%s", tools) {
		t.Error("two briefs differ, so nothing would be cached")
	}
	t.Logf("%d tools, %d characters", len(tools), size)
}

// Every tool there is anywhere, asked for in every conversation: nothing
// of the owner or of another client comes into a client's, and nothing of
// a client into the owner's.
func TestClientAndOwnerNeverMeet(t *testing.T) {
	var names []string
	all, err := openHost(t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	for _, p := range all.Names() {
		m, _ := all.Manifest(p)
		for _, tool := range m.Tools {
			names = append(names, p+"_"+tool.Name)
		}
	}
	all.Close()
	names = append(names, openTools, "reps", "../reps_history", "reps_reps_history")
	every := func() []func(httpWriter) {
		var uses []use
		for i, n := range names {
			input := `{}`
			if n == openTools {
				input = `{"areas":["food_log","labs","series"]}`
			}
			if n == "reps_progress" {
				input = `{"exercise":"OWNERMARK-squat"}`
			}
			uses = append(uses, use{fmt.Sprintf("toolu_%d", i), n, input})
		}
		return []func(httpWriter){asks(uses...), says("Done.")}
	}

	owner := newRig(t, every()...)
	var mine struct {
		Records json.RawMessage `json:"records"`
	}
	_ = json.Unmarshal(training("Owner", "OWNERMARK"), &mine)
	owner.call("reps", "sync", `{"device":"app","tz":"UTC","records":`+withBase(t, mine.Records)+`}`)
	owner.call("fuel", "log", `{"name":"OWNERMARK soup","kcal":300}`)

	root := t.TempDir()
	first := clientRig(t, root+"/a", every()...)
	first.load(training("Maya Torres", "MAYAMARK"))
	second := clientRig(t, root+"/b", every()...)
	second.load(training("Robin Example", "ROBINMARK"))

	for _, r := range []struct {
		*rig
		own    string
		others []string
	}{
		{owner, "OWNERMARK", []string{"MAYAMARK", "ROBINMARK", "Maya", "Robin"}},
		{first, "MAYAMARK", []string{"ROBINMARK", "Owner lower", "soup", "Robin", "Maya", "Torres"}},
		{second, "ROBINMARK", []string{"MAYAMARK", "Owner lower", "soup", "Maya", "Robin", "Example"}},
	} {
		r.say("Read everything you can.")
		sent := r.sent()
		if !strings.Contains(sent, r.own+"-set") && !strings.Contains(sent, "Squat "+r.own) {
			t.Errorf("%s: its own training was not read", r.own)
		}
		// Only what came back: the calls themselves name the owner's mark.
		results := r.results(1)
		for _, other := range r.others {
			if strings.Contains(results, other) {
				t.Errorf("%s: %q came into it", r.own, other)
			}
		}
		if r.talk.client != nil {
			for _, n := range names {
				if _, ok := clientTools[n]; !ok && !strings.Contains(results, "There is no tool "+n+".") {
					t.Errorf("%s: %s was not refused", r.own, n)
				}
			}
		}
	}
}

// withBase gives routine records the base_rev that load would.
func withBase(t *testing.T, raw json.RawMessage) string {
	var records []map[string]any
	if err := json.Unmarshal(raw, &records); err != nil {
		t.Fatal(err)
	}
	for _, r := range records {
		if r["type"] == "routine" || r["type"] == "schedule" {
			r["base_rev"] = 0
		}
	}
	b, _ := json.Marshal(records)
	return string(b)
}

func TestClientTalkOpensAsNothingElse(t *testing.T) {
	folder := t.TempDir()
	r := clientRig(t, folder, says("Hello."))
	r.load(training("Maya Torres", "MM"))
	r.say("Hello")
	id := r.talk.file.ID
	r.talk.close()
	own := func() (*inproc.Host, error) { return openHost(t.TempDir(), "") }
	if _, err := openTalk(r.dir, id, "claude-opus-5-6", testKeyText, r.api.server.URL, own); err == nil {
		t.Error("a client's conversation opened as the owner's")
	}
	owner := newRig(t, says("Hello."))
	owner.say("Hello")
	if _, err := openClientTalk(owner.dir, owner.talk.file.ID, "claude-opus-5-6", testKeyText, r.api.server.URL, folder); err == nil {
		t.Error("the owner's conversation opened as a client's")
	}
	if err := owner.talk.loadClient(training("Maya", "MM")); err == nil {
		t.Error("the owner's conversation took a client's training")
	}
	again, err := openClientTalk(r.dir, id, "claude-opus-5-6", testKeyText, r.api.server.URL, folder)
	if err != nil {
		t.Fatal(err)
	}
	again.close()
}

func TestClientNameStaysHere(t *testing.T) {
	for _, c := range []struct{ name, text, want string }{
		{"Maya Torres", "Is MAYA TORRES ready? Maya's squat, torres.", "Is the client ready? the client's squat, the client."},
		{"Maya Torres", "Mayans and Torresian", "Mayans and Torresian"},
		{"José J. Ñandú", "josé and ÑANDÚ, J. too", "the client and the client, J. too"},
		{"", "Maya", "Maya"},
		{"Ann", "Plan for Ann, Anna", "Plan for the client, Anna"},
	} {
		if got := withoutName(c.text, c.name); got != c.want {
			t.Errorf("%q without %q is %q", c.text, c.name, got)
		}
	}
	r := clientRig(t, t.TempDir(),
		asks(use{"toolu_1", "reps_programme_get", `{}`}, use{"toolu_2", "reps_history", `{}`}), says("The client did well."))
	r.load(training("Maya Torres", "MM"))
	r.say("How is Maya doing? Torres, maya.")
	if sent := strings.ToLower(r.sent()); strings.Contains(sent, "maya") || strings.Contains(sent, "torres") {
		t.Errorf("the name was sent: %s", sent)
	}
	if !strings.Contains(r.sent(), "Program: the client strength, version 2.") {
		t.Error("where the program stands was not sent")
	}
	if got := r.last("you").Text; got != "How is Maya doing? Torres, maya." {
		t.Errorf("the trainer reads %q", got)
	}
	if err := r.talk.send("Look", "AAAA", "now"); err == nil {
		t.Error("a photo went into a client's conversation")
	}
}

func TestClientProposal(t *testing.T) {
	put := func(rev int, sets, more string) string {
		return fmt.Sprintf(`{"id":"MM-day","name":"the client lower MM","note":"For the client","base_rev":%d,"items":[{"exercise_id":"MM-squat","rest_s":120,"note":"Slow, the client","sets":[%s]}%s]}`, rev, sets, more)
	}
	five := `{"kind":"work","reps":5,"weight_rule":"last"}`
	row := `,{"exercise_id":"MM-row","rest_s":90,"sets":[{"kind":"warmup","reps":12,"weight_rule":"last"},{"kind":"work","reps_min":8,"reps_max":10,"weight_rule":"fixed","weight":40,"unit":"kg"}]}`
	folder := t.TempDir()
	r := clientRig(t, folder,
		asks(use{"toolu_1", "reps_routine_put", put(1, five+","+five+","+five, row)}), says("Done."),
		asks(use{"toolu_2", "reps_routine_put", put(1, five, "")}, use{"toolu_3", "reps_routine_put", put(2, five+","+five+","+five, row)},
			use{"toolu_4", "reps_routine_put", put(2, `{"kind":"odd","reps":5}`, "")}), says("Sorry."),
		asks(use{"toolu_5", "reps_routine_put", put(2, five, "")}), says("Fine."),
		asks(use{"toolu_6", "reps_exercise_put", `{"name":"Hack squat","equipment":"machine","muscles":["quads"],"kind":"weight_reps"}`}), says("Made."))
	r.load(training("Maya Torres", "MM"))
	r.say("Add a set", "waiting")
	card := r.last("card")
	want := []string{"Squat MM: 3 x 5, was 2 x 5", "Add Row MM: warm-up 1 x 12, 1 x 8-10 at 40 kg, rest 90 s"}
	if card.Text != "Maya Torres lower MM" || !slices.Equal(card.Lines, want) {
		t.Errorf("the card says %q %q", card.Text, card.Lines)
	}
	if now, _ := routineNow(r.h, "MM-day"); now.Rev != 1 {
		t.Error("it was changed before the trainer accepted")
	}
	if err := r.talk.decide(card.ID, true); err != nil {
		t.Fatal(err)
	}
	r.until("idle")
	if r.last("card").State != "accepted" || !strings.Contains(r.results(1), "The trainer accepted.") {
		t.Errorf("accepted: %+v %s", r.last("card"), r.results(1))
	}
	if len(r.programs) != 1 {
		t.Fatalf("the app was told %d times", len(r.programs))
	}
	for _, want := range []string{`"Maya Torres lower MM"`, `"For Maya Torres"`, `"Slow, Maya Torres"`, `"Row MM"`, `"Squat MM"`} {
		if !strings.Contains(r.programs[0], want) {
			t.Errorf("the app was not told %s: %s", want, r.programs[0])
		}
	}

	// Stale, the same, and not a routine: no card.
	r.say("Again")
	for _, want := range []string{"stale: the routine is at rev 2", "nothing in it is different", "No card was shown: "} {
		if !strings.Contains(r.results(3), want) {
			t.Errorf("%q is not in %s", want, r.results(3))
		}
	}
	// Declined: nothing changes.
	r.say("Less", "waiting")
	card = r.last("card")
	if !slices.Contains(card.Lines, "Take out Row MM") {
		t.Errorf("the card says %q", card.Lines)
	}
	if err := r.talk.decide(card.ID, false); err != nil {
		t.Fatal(err)
	}
	r.until("idle")
	if now, _ := routineNow(r.h, "MM-day"); now.Rev != 2 || len(r.programs) != 1 {
		t.Error("a declined change was made")
	}
	r.say("Hack squat")
	if r.last("coach").Text != "Made." {
		t.Error("the exercise was not made")
	}

	// What the app has counts, and makes the next revision.
	r.load(training("Maya Torres", "MM"))
	if now, _ := routineNow(r.h, "MM-day"); now.Rev != 3 || strings.Contains(string(now.Items), "MM-row") {
		t.Errorf("the app's own copy was not taken over: %+v", now)
	}
	if _, err := os.Stat(folder + "/reps"); err != nil {
		t.Error(err)
	}
}

// A phone that turns out to be somebody else's takes its sessions along,
// and may come back with them.
func TestClientSessionsGoAndComeBack(t *testing.T) {
	r := clientRig(t, t.TempDir())
	var in map[string]any
	_ = json.Unmarshal(training("Maya", "MM"), &in)
	all := in["records"].([]any)
	without := func() []byte {
		in["records"] = all[:4]
		b, _ := json.Marshal(in)
		in["records"] = all
		return b
	}()
	for n, step := range []struct {
		data []byte
		sets bool
	}{{training("Maya", "MM"), true}, {without, false}, {training("Maya", "MM"), true}} {
		r.load(step.data)
		res, err := r.talk.client.host.Call("reps", "history", json.RawMessage(`{}`), agentCall)
		if err != nil || strings.Contains(res.Content, "Set MM") != step.sets && strings.Contains(res.Content, "100 kg") != step.sets {
			t.Errorf("step %d: %+v %v", n, res, err)
		}
	}
}

// Once the client's folder is gone, a conversation that was open leaves
// nothing behind.
func TestClientDeletedWhileOpen(t *testing.T) {
	folder := t.TempDir() + "/client"
	r := clientRig(t, folder, says("Hello."))
	r.load(training("Maya", "MM"))
	r.say("Hello")
	if err := os.RemoveAll(folder); err != nil {
		t.Fatal(err)
	}
	r.talk.mu.Lock()
	r.talk.save()
	r.talk.mu.Unlock()
	r.talk.close()
	if _, err := os.Stat(folder); !os.IsNotExist(err) {
		t.Error("the folder came back")
	}
}

// Nothing is sent before the app has said whose name is kept back.
func TestClientNothingSentBeforeTheNameIsKnown(t *testing.T) {
	r := clientRig(t, t.TempDir(), says("Hello."))
	for _, data := range []string{"", "not json"} {
		if data != "" {
			if err := r.talk.loadClient([]byte(data)); err == nil {
				t.Error("nonsense was taken")
			}
		}
		if err := r.talk.send("How is Maya?", "", "today"); err == nil {
			t.Error("sent")
		}
	}
	if n := len(r.api.seen()); n != 0 {
		t.Errorf("%d requests", n)
	}
}
