package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/anthropics/anthropic-sdk-go/v2"
	"github.com/jefflaplante/aegis-plugin-sdk/inproc"
	"github.com/jefflaplante/aegis-plugin-sdk/protocol"
)

const testKeyText = "sk-ant-test-0123456789"

// fakeAPI is the Messages API as far as the coach uses it. It checks what
// the real one would refuse, and answers with the next reply of a script.
type fakeAPI struct {
	t      *testing.T
	server *httptest.Server

	mu       sync.Mutex
	replies  []func(w http.ResponseWriter)
	requests []apiRequest
}

type apiRequest struct {
	Model        string            `json:"model"`
	MaxTokens    int64             `json:"max_tokens"`
	Stream       bool              `json:"stream"`
	System       json.RawMessage   `json:"system"`
	Tools        json.RawMessage   `json:"tools"`
	Messages     []json.RawMessage `json:"messages"`
	ToolChoice   map[string]any    `json:"tool_choice"`
	OutputConfig map[string]any    `json:"output_config"`
	CacheControl map[string]any    `json:"cache_control"`
}

func newFakeAPI(t *testing.T, replies ...func(w http.ResponseWriter)) *fakeAPI {
	f := &fakeAPI{t: t, replies: replies}
	f.server = httptest.NewServer(http.HandlerFunc(f.serve))
	t.Cleanup(f.server.Close)
	return f
}

func (f *fakeAPI) serve(w http.ResponseWriter, r *http.Request) {
	body, _ := io.ReadAll(r.Body)
	if r.Header.Get("Authorization") != "Bearer "+testKeyText {
		apiError(401, "authentication_error", "invalid x-api-key")(w)
		return
	}
	if strings.HasPrefix(r.URL.Path, "/v1/models/") {
		w.Header().Set("Content-Type", "application/json")
		fmt.Fprint(w, `{"type":"model","id":"claude-opus-5-6","display_name":"x","created_at":"2026-01-01T00:00:00Z"}`)
		return
	}
	var req apiRequest
	if err := json.Unmarshal(body, &req); err != nil || r.URL.Path != "/v1/messages" {
		f.t.Errorf("request to %s: %v", r.URL.Path, err)
	}
	var fields map[string]json.RawMessage
	_ = json.Unmarshal(body, &fields)
	for _, never := range []string{"temperature", "top_p", "top_k", "thinking"} {
		if _, ok := fields[never]; ok {
			f.t.Errorf("the request sets %s", never)
		}
	}
	if !req.Stream || req.MaxTokens != coachMaxTokens || req.ToolChoice["type"] != "auto" ||
		req.OutputConfig["effort"] != "medium" || req.CacheControl["type"] != "ephemeral" ||
		!bytes.Contains(req.System, []byte(`"cache_control"`)) {
		f.t.Errorf("the request is not as it should be: %+v", req.OutputConfig)
	}
	f.checkResults(req.Messages)
	f.mu.Lock()
	f.requests = append(f.requests, req)
	var next func(http.ResponseWriter)
	if len(f.replies) > 0 {
		next, f.replies = f.replies[0], f.replies[1:]
	}
	f.mu.Unlock()
	if next == nil {
		f.t.Error("more requests than the script has replies")
		next = says("?")
	}
	next(w)
}

// checkResults holds the messages to the API's rule: the results of every
// tool call, in the one message after it, and first in it.
func (f *fakeAPI) checkResults(messages []json.RawMessage) {
	type block struct {
		Type string `json:"type"`
		ID   string `json:"id"`
		For  string `json:"tool_use_id"`
	}
	var asked []string
	for n, raw := range messages {
		var m struct {
			Role    string  `json:"role"`
			Content []block `json:"content"`
		}
		if err := json.Unmarshal(raw, &m); err != nil || len(m.Content) == 0 {
			f.t.Errorf("message %d: %v, %d blocks", n, err, len(m.Content))
		}
		var got []string
		for i, b := range m.Content {
			if b.Type == "tool_result" {
				if i != len(got) {
					f.t.Errorf("message %d has a result after something else", n)
				}
				got = append(got, b.For)
			}
		}
		if fmt.Sprint(got) != fmt.Sprint(asked) {
			f.t.Errorf("message %d answers %v, asked were %v", n, got, asked)
		}
		asked = nil
		for _, b := range m.Content {
			if b.Type == "tool_use" {
				asked = append(asked, b.ID)
			}
		}
	}
	if len(asked) > 0 {
		f.t.Errorf("tool calls %v were never answered", asked)
	}
}

func (f *fakeAPI) seen() []apiRequest {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]apiRequest{}, f.requests...)
}

func apiError(status int, kind, message string) func(http.ResponseWriter) {
	return func(w http.ResponseWriter) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		fmt.Fprintf(w, `{"type":"error","error":{"type":%q,"message":%q}}`, kind, message)
	}
}

func sse(w http.ResponseWriter, kind string, v map[string]any) {
	v["type"] = kind
	b, _ := json.Marshal(v)
	fmt.Fprintf(w, "event: %s\ndata: %s\n\n", kind, b)
	w.(http.Flusher).Flush()
}

type use struct {
	id, name, input string
}

func start(w http.ResponseWriter) {
	w.Header().Set("Content-Type", "text/event-stream")
	sse(w, "message_start", map[string]any{"message": map[string]any{
		"id": "msg_1", "type": "message", "role": "assistant", "model": "claude-opus-5-6", "content": []any{},
		"stop_reason": nil, "stop_sequence": nil,
		"usage": map[string]any{"input_tokens": 100, "cache_read_input_tokens": 1000, "cache_creation_input_tokens": 200, "output_tokens": 1},
	}})
}

func text(w http.ResponseWriter, index int, parts ...string) {
	sse(w, "content_block_start", map[string]any{"index": index, "content_block": map[string]any{"type": "text", "text": ""}})
	for _, p := range parts {
		sse(w, "content_block_delta", map[string]any{"index": index, "delta": map[string]any{"type": "text_delta", "text": p}})
	}
	sse(w, "content_block_stop", map[string]any{"index": index})
}

func finish(w http.ResponseWriter, reason string) {
	sse(w, "message_delta", map[string]any{"delta": map[string]any{"stop_reason": reason, "stop_sequence": nil}, "usage": map[string]any{"output_tokens": 50}})
	sse(w, "message_stop", map[string]any{})
}

// reply is a whole streamed reply: an empty thinking block with its
// signature, text, then tool calls.
func reply(reason, said string, uses ...use) func(http.ResponseWriter) {
	return func(w http.ResponseWriter) {
		start(w)
		sse(w, "content_block_start", map[string]any{"index": 0, "content_block": map[string]any{"type": "thinking", "thinking": "", "signature": ""}})
		sse(w, "content_block_delta", map[string]any{"index": 0, "delta": map[string]any{"type": "signature_delta", "signature": "c2lnbmVk"}})
		sse(w, "content_block_stop", map[string]any{"index": 0})
		at := 1
		if said != "" {
			half := len(said) / 2
			text(w, at, said[:half], said[half:])
			at++
		}
		for _, u := range uses {
			sse(w, "content_block_start", map[string]any{"index": at, "content_block": map[string]any{"type": "tool_use", "id": u.id, "name": u.name, "input": map[string]any{}}})
			sse(w, "content_block_delta", map[string]any{"index": at, "delta": map[string]any{"type": "input_json_delta", "partial_json": u.input}})
			sse(w, "content_block_stop", map[string]any{"index": at})
			at++
		}
		finish(w, reason)
	}
}

func says(said string) func(http.ResponseWriter) { return reply("end_turn", said) }
func asks(uses ...use) func(http.ResponseWriter) { return reply("tool_use", "", uses...) }

// rig is a coach on empty stores.
type rig struct {
	t    *testing.T
	h    *inproc.Host
	dir  string
	api  *fakeAPI
	talk *talk
	// What next has said, folded as the app folds it.
	items   map[string]*item
	order   []string
	state   string
	changed []string
	// The days of a client's program it gave the app.
	programs []string
}

type httpWriter = http.ResponseWriter

func newRig(t *testing.T, replies ...func(http.ResponseWriter)) *rig {
	coachRetryWaits = []time.Duration{time.Millisecond, time.Millisecond}
	h, err := openHost(t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(h.Close)
	r := &rig{t: t, h: h, dir: t.TempDir(), api: newFakeAPI(t, replies...), items: map[string]*item{}}
	r.open("")
	t.Cleanup(func() { r.talk.close() })
	return r
}

func (r *rig) open(id string) {
	r.t.Helper()
	tk, err := openTalk(r.dir, id, "claude-opus-5-6", testKeyText, r.api.server.URL, func() (*inproc.Host, error) { return r.h, nil })
	if err != nil {
		r.t.Fatal(err)
	}
	r.talk = tk
}

func (r *rig) call(plugin, tool, args string) map[string]any {
	r.t.Helper()
	ctx := ownerCall
	if tool == "routine_put" || tool == "exercise_put" || tool == "sync" {
		ctx.Origin = "device"
	}
	res, err := r.h.Call(plugin, tool, json.RawMessage(args), ctx)
	if err != nil || !res.OK {
		r.t.Fatalf("%s %s: %+v %v", plugin, tool, res, err)
	}
	b, _ := json.Marshal(res.Data)
	var out map[string]any
	_ = json.Unmarshal(b, &out)
	return out
}

// until reads events until the state is one of these.
func (r *rig) until(states ...string) {
	r.t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		e := r.talk.next(200 * time.Millisecond)
		switch e.Type {
		case "item":
			if r.items[e.Item.ID] == nil {
				r.order = append(r.order, e.Item.ID)
			}
			i := *e.Item
			r.items[i.ID] = &i
		case "text":
			r.items[e.ID].Text += e.Text
		case "gone":
			delete(r.items, e.ID)
		case "changed":
			r.changed = append(r.changed, e.Plugin)
			if e.Program != "" {
				r.programs = append(r.programs, e.Program)
			}
		case "state":
			r.state = e.State
			for _, s := range states {
				if s == e.State {
					return
				}
			}
		}
	}
	r.t.Fatalf("the state never became %v; it is %q", states, r.state)
}

func (r *rig) say(text string, states ...string) {
	r.t.Helper()
	if err := r.talk.send(text, "", "Friday 25 December 2026, 14:05"); err != nil {
		r.t.Fatal(err)
	}
	if len(states) == 0 {
		states = []string{"idle", "stuck"}
	}
	r.until(states...)
}

func (r *rig) last(kind string) *item {
	r.t.Helper()
	for n := len(r.order) - 1; n >= 0; n-- {
		if i := r.items[r.order[n]]; i != nil && i.Kind == kind {
			return i
		}
	}
	for _, id := range r.order {
		r.t.Logf("%+v", r.items[id])
	}
	r.t.Fatalf("no %s item", kind)
	return nil
}

func (r *rig) results(request int) string {
	m := r.api.seen()[request].Messages
	return string(m[len(m)-1])
}

func TestCoachBriefIsThisApps(t *testing.T) {
	h, err := openHost(t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	defer h.Close()
	system, tools, err := coachBrief(h)
	if err != nil {
		t.Fatal(err)
	}
	foreign := regexp.MustCompile(`(?i)conduit|gateway|seriesjoin|brain|\bcron\b|heartbeat|command line|\bserver\b|jules|surface action|sync and privacy|\w+_paths|\w+_export|unattended|refused to you`)
	name := regexp.MustCompile(`^[a-zA-Z0-9_-]{1,64}$`)
	for _, line := range strings.Split(system, "\n") {
		if found := foreign.FindString(line); found != "" {
			t.Errorf("the instructions say %q: %s", found, line)
		}
	}
	for _, want := range []string{"You are not a clinician, but coach", "sports medicine and sports nutrition practice", "Do not diagnose or treat", "get emergency help now"} {
		if !strings.Contains(system, want) {
			t.Errorf("the instructions no longer say %q", want)
		}
	}
	if !strings.Contains(fmt.Sprintf("%s", tools), "photo of a label") {
		t.Error("no area says what to do with a label's photo")
	}
	has := map[string]bool{}
	size, atHand := len(system), len(system)
	for _, raw := range tools {
		var d coachTool
		if err := json.Unmarshal(raw, &d); err != nil {
			t.Fatal(err)
		}
		has[d.Name] = true
		size += len(raw)
		if !d.Defer {
			atHand += len(raw)
		}
		if !name.MatchString(d.Name) || d.InputSchema["type"] != "object" {
			t.Errorf("tool %q is not one the API takes", d.Name)
		}
		text := strings.ReplaceAll(string(raw), `"jules"`, "")
		if found := foreign.FindString(text); found != "" {
			t.Errorf("%s says %q", d.Name, found)
		}
		if bytes.Contains(raw, []byte(`"strict"`)) {
			t.Errorf("%s is strict", d.Name)
		}
	}
	for _, want := range []string{"reps_routine_put", "reps_history", "fuel_day", "fuel_log", "fuel_target_set", "fuel_phase_set", "fuel_checkin_decide", "vitals_summary"} {
		if !has[want] {
			t.Errorf("%s is missing", want)
		}
	}
	for _, never := range []string{"reps_sync", "reps_routine_revert", "reps_access_set", "fuel_access_set", "fuel_settings_set", "vitals_access_set", "vitals_category_set", "vitals_wipe", "vitals_labs_confirm", "reps_merge_apply", "reps_paths", "fuel_export"} {
		if has[never] {
			t.Errorf("%s is offered to the model", never)
		}
	}
	again, toolsAgain, _ := coachBrief(h)
	if again != system || fmt.Sprintf("%s", toolsAgain) != fmt.Sprintf("%s", tools) {
		t.Error("two briefs differ, so nothing would be cached")
	}
	// Every conversation pays for what is at hand; the rest only when opened.
	if atHand > 18000 {
		t.Errorf("%d characters are sent before anything is opened", atHand)
	}
	t.Logf("%d tools, %d characters, %d at hand", len(tools), size, atHand)
}

// guideSums are the plugins' guides coachRules and coachAreas were written
// from. When one differs, read what changed in the guide, bring the coach's
// words up to date where it matters, and put the new sum here.
var guideSums = map[string]string{
	"reps":   "663ddf2543568ab8",
	"fuel":   "2a048dcee531e5f1",
	"vitals": "ce56c39641f86473",
}

func TestCoachAreas(t *testing.T) {
	h, err := openHost(t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	defer h.Close()
	for _, name := range coachPlugins {
		m, _ := h.Manifest(name)
		sum := sha256.Sum256([]byte(m.Guide))
		if got := hex.EncodeToString(sum[:8]); got != guideSums[name] {
			t.Errorf("the guide of %s has changed (%s): see guideSums", name, got)
		}
	}
	system, tools, err := coachBrief(h)
	if err != nil {
		t.Fatal(err)
	}
	deferred := map[string]bool{}
	for _, raw := range tools {
		var d coachTool
		_ = json.Unmarshal(raw, &d)
		deferred[d.Name] = d.Defer
		if d.Name == openTools {
			continue
		}
		_, tool := splitTool(h, d.Name)
		if tool == nil {
			t.Errorf("%s cannot run", d.Name)
		} else if tool.Effect == protocol.EffectWrite && !d.Defer {
			t.Errorf("%s changes something and is in no area, so it has no notes", d.Name)
		}
	}
	if deferred[openTools] {
		t.Error("the tool that opens the others is itself closed")
	}
	seen := map[string]bool{}
	for _, a := range coachAreas {
		if !strings.Contains(system, "- "+a.name+": ") {
			t.Errorf("the instructions do not name the area %s", a.name)
		}
		for _, name := range a.tools {
			if closed, ok := deferred[name]; !ok || !closed || seen[name] {
				t.Errorf("%s in %s: offered %v, closed %v, in another area %v", name, a.name, ok, closed, seen[name])
			}
			seen[name] = true
		}
	}
	for _, name := range regexp.MustCompile(`\b(?:reps|fuel|vitals)_[a-z_]+`).FindAllString(system, -1) {
		if closed, ok := deferred[name]; !ok || closed {
			t.Errorf("the instructions name %s, which is not at hand", name)
		}
	}
}

// A conversation begun with the instructions and tools of an earlier
// version goes on with exactly those.
func TestCoachOlderConversationGoesOn(t *testing.T) {
	r := newRig(t, asks(use{"t1", "fuel_water", `{"ml":300}`}), says("Logged."), says("Still here."))
	old := json.RawMessage(`{"name":"fuel_water","description":"As it was","input_schema":{"type":"object"}}`)
	r.talk.file.System, r.talk.file.Tools = "As it was", []json.RawMessage{old}
	r.say("Log a glass of water")
	id := r.talk.file.ID
	r.talk.close()
	r.open(id)
	r.say("And now?")
	for n, req := range r.api.seen() {
		if !strings.Contains(string(req.System), `"As it was"`) || string(req.Tools) != "["+string(old)+"]" {
			t.Errorf("request %d has other instructions or tools: %s", n, req.Tools)
		}
	}
	if r.last("coach").Text != "Still here." {
		t.Errorf("said %q", r.last("coach").Text)
	}
}

func TestCoachOpensTools(t *testing.T) {
	r := newRig(t,
		asks(use{"t1", openTools, `{"areas":["food_log","goals"]}`}, use{"t2", "fuel_day", `{}`}),
		asks(use{"t3", "fuel_water", `{"ml":300}`}), says("Logged 300 ml."),
		asks(use{"t4", openTools, `{"areas":["nothing"]}`}), says("Sorry."))
	r.say("Log a glass of water")
	got := r.results(1)
	if !strings.Contains(got, `{"tool_name":"fuel_water","type":"tool_reference"}`) || !strings.Contains(got, `"fuel_target_set"`) || strings.Contains(got, "fuel_supplement_put") {
		t.Errorf("opened: %s", got)
	}
	// References stand alone in their result: no empty text beside them.
	if strings.Contains(got, `"text":""`) {
		t.Errorf("an empty text: %s", got)
	}
	if r.last("coach").Text != "Logged 300 ml." || len(r.changed) != 1 {
		t.Errorf("said %q, changed %v", r.last("coach").Text, r.changed)
	}
	for _, i := range r.items {
		if strings.Contains(i.Text, "open") {
			t.Errorf("the owner is shown %+v", i)
		}
	}
	r.say("And something else")
	if got := r.results(4); !strings.Contains(got, `"is_error":true`) {
		t.Errorf("an unknown area: %s", got)
	}
}

func TestCoachReadsAndAnswers(t *testing.T) {
	r := newRig(t,
		asks(use{"t1", "reps_status", `{}`}, use{"t2", "fuel_status", `{}`}, use{"t3", "vitals_labs_latest", `{}`}),
		says("You have no sessions yet."), says("Still none."))
	r.call("vitals", "labs_add", `{"marker":"vitamin_d","value":"41","unit":"ng/mL"}`)
	r.say("How am I doing?")
	if r.last("coach").Text != "You have no sessions yet." || r.state != "idle" {
		t.Errorf("said %q, state %s", r.last("coach").Text, r.state)
	}
	// Every category starts closed to the coach.
	if tool := r.last("tool"); tool.Plugin != "vitals" || !tool.Failed {
		t.Errorf("health was read while closed: %+v", tool)
	}
	if got := r.results(1); strings.Count(got, `"tool_result"`) != 3 || !strings.Contains(got, "level is off") {
		t.Errorf("the results: %s", got)
	}
	r.say("And now?")
	seen := r.api.seen()
	if len(seen) != 3 {
		t.Fatalf("%d requests", len(seen))
	}
	// Append-only: each request begins with exactly the one before.
	for n := 1; n < len(seen); n++ {
		if !bytes.Equal(seen[n].System, seen[0].System) || !bytes.Equal(seen[n].Tools, seen[0].Tools) {
			t.Error("the instructions or tools changed")
		}
		for i, m := range seen[n-1].Messages {
			if !bytes.Equal(m, seen[n].Messages[i]) {
				t.Errorf("request %d changed message %d", n, i)
			}
		}
	}
	if m := string(seen[1].Messages[1]); !strings.Contains(m, `"signature":"c2lnbmVk"`) || !strings.Contains(m, `"thinking":""`) {
		t.Errorf("the thinking block did not go back whole: %s", m)
	}
	if !strings.Contains(string(seen[0].Messages[0]), "25 December 2026") || strings.Contains(string(seen[0].System), "2026-") {
		t.Error("the date belongs in the message")
	}
	used := r.talk.file.Used
	// Three replies of 100 in, 1,000 read, 200 written and 50 out.
	if used.Output != 150 || used.CacheRead != 3000 || used.USD < 0.00779 || used.USD > 0.00781 {
		t.Errorf("used %+v", used)
	}
}

func TestCoachHealthOpensByCategory(t *testing.T) {
	r := newRig(t, asks(use{"t1", "vitals_labs_latest", `{}`}), says("Read."))
	r.call("vitals", "labs_add", `{"marker":"vitamin_d","value":"41","unit":"ng/mL"}`)
	r.call("vitals", "access_set", `{"category":"labs","level":"summary"}`)
	r.say("Labs?")
	if got := r.results(1); strings.Contains(got, "is_error\":true") || !strings.Contains(got, "41") {
		t.Errorf("labs are open and were not read: %s", got)
	}
}

func TestCoachRoutineAndUndo(t *testing.T) {
	r := newRig(t)
	ex := r.call("reps", "exercise_put", `{"name":"Bench Press"}`)["exercise"].(map[string]any)["id"].(string)
	items := func(n int) string {
		return fmt.Sprintf(`[{"exercise_id":%q,"sets":[{"kind":"work","reps":%d,"weight_rule":"last"}]}]`, ex, n)
	}
	made := r.call("reps", "routine_put", `{"name":"Push","base_rev":0,"items":`+items(5)+`}`)["routine"].(map[string]any)
	id, rev := made["id"].(string), int(made["rev"].(float64))
	r.api.replies = []func(http.ResponseWriter){
		asks(use{"t1", "reps_routine_put", fmt.Sprintf(`{"id":%q,"name":"Push","base_rev":%d,"items":%s}`, id, rev, items(8))}), says("Changed."),
		asks(use{"t2", "reps_routine_put", `{"name":"Pull","base_rev":0,"items":` + items(6) + `}`}), says("Added."),
	}
	reps := func() string {
		s, err := routineNow(r.h, id)
		if err != nil {
			t.Fatal(err)
		}
		return string(s.Items)
	}
	r.say("Eights, please")
	change := r.last("tool")
	if change.Undo == nil || !strings.Contains(reps(), `"reps":8`) || len(r.changed) != 1 {
		t.Fatalf("no change with an undo: %+v %s", change, reps())
	}
	if err := r.talk.undo(change.ID); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(reps(), `"reps":5`) {
		t.Errorf("after undo: %s", reps())
	}
	if err := r.talk.undo(change.ID); err == nil {
		t.Error("undone twice")
	}
	r.say("And a pull day")
	added := r.last("tool")
	if added.Undo == nil || added.Undo.ToRev != 0 {
		t.Fatalf("a new routine has no undo: %+v", added)
	}
	if err := r.talk.undo(added.ID); err != nil {
		t.Fatal(err)
	}
	b, _ := json.Marshal(r.call("reps", "programme_get", `{}`))
	if !regexp.MustCompile(`"archived":true[^{}]*`).Match(b) {
		t.Errorf("the new routine is not put away: %s", b)
	}
}

func TestCoachProposalsRunOnlyOnAccept(t *testing.T) {
	target := func(id, args string) func(http.ResponseWriter) { return asks(use{id, "fuel_target_set", args}) }
	r := newRig(t,
		target("t1", `{"avg_kcal":2300,"protein_g":160,"fat_g":70}`), says("As you like."),
		target("t2", `{"avg_kcal":2300,"protein_g":160,"fat_g":70}`), says("Set."),
		target("t3", `{"avg_kcal":2200}`), says("Set again."),
		target("t4", `{"avg_kcal":-5}`), says("No."),
		asks(use{"t5", "fuel_checkin_decide", `{"decision":"accept"}`}), says("None."),
		asks(use{"t6", "fuel_phase_set", `{"kind":"cut","goal_kg":75,"rate_pct_week":0.5}`}), says("Cutting."))
	now := func() map[string]any {
		tg, _ := r.call("fuel", "targets_get", `{}`)["target"].(map[string]any)
		return tg
	}
	r.say("Lower my target", "waiting")
	card := r.last("card")
	if card.State != "waiting" || card.Lines[0] != "Energy 2,300 kcal a day" || now() != nil {
		t.Fatalf("card %+v, target %v", card, now())
	}
	if err := r.talk.decide("another", true); err == nil {
		t.Error("another card's answer was taken")
	}
	_ = r.talk.decide(card.ID, false)
	r.until("idle")
	if now() != nil || r.last("card").State != "declined" || !strings.Contains(r.results(1), "declined") {
		t.Errorf("declined, yet: %v %+v", now(), r.last("card"))
	}
	r.say("Do it after all", "waiting")
	_ = r.talk.decide(r.last("card").ID, true)
	r.until("idle")
	if now()["avg_kcal"] != 2300.0 || r.last("card").State != "accepted" || len(r.changed) != 1 {
		t.Errorf("accepted, yet: %v", now())
	}
	// What the model leaves out stays as it is, and the card says so.
	r.say("A little less", "waiting")
	if l := strings.Join(r.last("card").Lines, "; "); !strings.Contains(l, "2,200 kcal a day (now 2,300)") || !strings.Contains(l, "Protein 160 g, as now") {
		t.Errorf("card says %s", l)
	}
	_ = r.talk.decide(r.last("card").ID, true)
	r.until("idle")
	if now()["protein_g"] != 160.0 || now()["fat_g"] != 70.0 {
		t.Errorf("the rest of the target was lost: %v", now())
	}
	// Nonsense, and a check-in that is not on offer, show no card.
	cards := len(r.order)
	r.say("Minus five")
	r.say("Accept the check-in")
	for _, id := range r.order[cards:] {
		if r.items[id].Kind == "card" {
			t.Errorf("a card was shown: %+v", r.items[id])
		}
	}
	r.say("Cut", "waiting")
	_ = r.talk.decide(r.last("card").ID, true)
	r.until("idle")
	if r.last("card").State != "accepted" {
		t.Errorf("phase: %+v", r.last("card"))
	}
}

func TestCoachSurvivesAClosedApp(t *testing.T) {
	r := newRig(t, asks(use{"t1", "reps_status", `{}`}, use{"t2", "fuel_target_set", `{"avg_kcal":2300,"protein_g":160,"fat_g":70}`}), says("Back again."))
	r.say("Lower it", "waiting")
	id := r.talk.file.ID
	// As the disk has it while the card waits.
	b, _ := os.ReadFile(filepath.Join(r.dir, id+".json"))
	r.talk.close()
	if err := os.WriteFile(filepath.Join(r.dir, id+".json"), b, 0o600); err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(b, []byte(testKeyText)) {
		t.Error("the key is in the file")
	}
	r.open(id)
	if s := r.talk.file.Items[len(r.talk.file.Items)-1]; s.State != "declined" {
		t.Errorf("the card is %q", s.State)
	}
	r.say("Never mind")
	seen := r.api.seen()[1]
	if len(seen.Messages) != 4 || !strings.Contains(string(seen.Messages[2]), "closed before") {
		t.Errorf("%d messages, %s", len(seen.Messages), seen.Messages[2])
	}
	list := listTalks(r.dir)
	if len(list) != 1 || list[0].Title != "Lower it" {
		t.Errorf("list %+v", list)
	}
	if err := deleteTalk(r.dir, id); err != nil || len(listTalks(r.dir)) != 0 {
		t.Errorf("delete: %v", err)
	}
	if _, err := talkPath(r.dir, "../../etc/passwd"); err == nil {
		t.Error("a path was taken for an id")
	}
}

// A label's photo goes with its message, stays out of the conversation's
// file, and goes again unchanged, so that the cached prefix holds.
func TestCoachPhoto(t *testing.T) {
	put := `{"name":"Acme magnesium","serving_label":"2 capsules","serving_units":2,"per_serving":{"magnesium":200},"source":"label_photo"}`
	r := newRig(t, asks(use{"t1", "fuel_supplement_put", put}), says("Added it."), says("Yes."))
	photo := append([]byte{0xFF, 0xD8, 0xFF, 0xE0}, bytes.Repeat([]byte("pixels"), 2000)...)
	encoded := base64.StdEncoding.EncodeToString(photo)
	now := "Friday 25 December 2026, 14:05"
	for what, bad := range map[string]string{
		"no JPEG":   base64.StdEncoding.EncodeToString([]byte("PNG")),
		"no base64": "%%",
		"too large": base64.StdEncoding.EncodeToString(append([]byte{0xFF, 0xD8, 0xFF}, make([]byte, maxPhotoBytes)...)),
	} {
		if err := r.talk.send("Add it", bad, now); err == nil {
			t.Errorf("%s was taken", what)
		}
	}
	if len(r.talk.file.Messages) != 0 || r.talk.file.Photos != 0 {
		t.Fatal("a refused photo left something behind")
	}
	if err := r.talk.send("Add this supplement from the label", encoded, now); err != nil {
		t.Fatal(err)
	}
	r.until("idle", "stuck")
	id := r.talk.file.ID
	if you := r.last("you"); you.Photo != photoName(id, 1) {
		t.Errorf("the chat shows %+v", you)
	}
	// What the coach added waits for the owner.
	b, _ := json.Marshal(r.call("fuel", "supplement_get", `{}`))
	if !strings.Contains(string(b), "Acme magnesium") || !strings.Contains(string(b), `"confirmed":false`) {
		t.Errorf("the supplement: %s", b)
	}
	// Closed and opened again: the same bytes.
	r.talk.close()
	r.open(id)
	r.say(`Is "data":"photo:` + photoName(id, 1) + `" fine?`)
	seen := r.api.seen()
	if len(seen) != 3 {
		t.Fatalf("%d requests", len(seen))
	}
	var first struct {
		Content []struct {
			Type   string            `json:"type"`
			Text   string            `json:"text"`
			Source map[string]string `json:"source"`
		} `json:"content"`
	}
	if err := json.Unmarshal(seen[0].Messages[0], &first); err != nil || len(first.Content) != 3 {
		t.Fatalf("the message: %v, %d blocks", err, len(first.Content))
	}
	image := first.Content[1]
	if image.Type != "image" || image.Source["type"] != "base64" || image.Source["media_type"] != "image/jpeg" || image.Source["data"] != encoded ||
		first.Content[2].Text != "Add this supplement from the label" {
		t.Errorf("the blocks are %s, %s", image.Type, first.Content[2].Text)
	}
	for n := 1; n < len(seen); n++ {
		for i, m := range seen[n-1].Messages {
			if !bytes.Equal(m, seen[n].Messages[i]) {
				t.Errorf("request %d changed message %d", n, i)
			}
		}
	}
	if last := r.results(2); strings.Contains(last, encoded) {
		t.Error("the owner's words were taken for a photo")
	}
	kept, _ := os.ReadFile(filepath.Join(r.dir, id+".json"))
	if bytes.Contains(kept, []byte(encoded[:200])) {
		t.Error("the photo is in the conversation's file")
	}
	// Only so many, and the count outlives a launch.
	r.talk.file.Photos = maxPhotos
	if err := r.talk.send("One more", encoded, now); err == nil || !strings.Contains(err.Error(), "Start a new one") {
		t.Errorf("one too many: %v", err)
	}
	r.talk.file.Photos = 1
	// A photo that is gone ends the conversation, not the app.
	path := filepath.Join(r.dir, photoName(id, 1))
	if err := os.Rename(path, path+".away"); err != nil {
		t.Fatal(err)
	}
	r.say("And now?")
	if n := r.last("note"); !strings.Contains(n.Text, "gone from this device") || r.state != "idle" {
		t.Errorf("it said %q, state %s", n.Text, r.state)
	}
	if err := os.Rename(path+".away", path); err != nil {
		t.Fatal(err)
	}
	r.talk.close()
	if err := deleteTalk(r.dir, id); err != nil {
		t.Fatal(err)
	}
	if left, _ := os.ReadDir(r.dir); len(left) != 0 {
		t.Errorf("%d files are left", len(left))
	}
}

func TestCoachStopReasons(t *testing.T) {
	r := newRig(t, says("Fine."),
		reply("refusal", "Half an ans"),
		reply("max_tokens", "Long"), reply("max_tokens", "Then", use{"t9", "fuel_status", `{}`}),
		func(w http.ResponseWriter) { start(w); finish(w, "end_turn") }, says("Good."))
	r.say("One")
	r.say("Two")
	if n := r.last("note"); !strings.Contains(n.Text, "declined") {
		t.Errorf("a refusal said %q", n.Text)
	}
	for _, i := range r.items {
		if strings.Contains(i.Text, "Half") {
			t.Error("a refused reply is still shown")
		}
	}
	r.say("Three")
	r.say("Four")
	if n := r.last("note"); !strings.Contains(n.Text, "cut short") {
		t.Errorf("max_tokens said %q", n.Text)
	}
	r.say("Five")
	r.say("Six")
	last := r.api.seen()[5].Messages
	all := fmt.Sprintf("%s", last)
	if strings.Contains(all, "Two") || strings.Contains(all, "t9") || !strings.Contains(all, "Long") {
		t.Errorf("the history: %s", all)
	}
}

func TestCoachErrors(t *testing.T) {
	overloadedMidway := func(w http.ResponseWriter) {
		start(w)
		sse(w, "content_block_start", map[string]any{"index": 0, "content_block": map[string]any{"type": "text", "text": ""}})
		sse(w, "content_block_delta", map[string]any{"index": 0, "delta": map[string]any{"type": "text_delta", "text": "Broken"}})
		sse(w, "error", map[string]any{"error": map[string]any{"type": "overloaded_error", "message": "Overloaded"}})
	}
	r := newRig(t, overloadedMidway, says("Whole."),
		apiError(400, "invalid_request_error", "Your organization must allow data retention"),
		overloadedMidway, overloadedMidway, overloadedMidway, says("At last."))
	r.say("One")
	if r.last("coach").Text != "Whole." || r.state != "idle" {
		t.Errorf("after a broken reply: %q %s", r.last("coach").Text, r.state)
	}
	r.say("Two")
	if n := r.last("note"); !strings.Contains(n.Text, "data retention") || r.state != "idle" {
		t.Errorf("a refused request said %q, %s", n.Text, r.state)
	}
	r.say("Three")
	if n := r.last("note"); !strings.Contains(n.Text, "busy") || r.state != "stuck" {
		t.Errorf("busy said %q, %s", n.Text, r.state)
	}
	r.say("")
	if r.last("coach").Text != "At last." {
		t.Errorf("trying again said %q", r.last("coach").Text)
	}
	// 429 and 5xx before a reply are the SDK's to retry.
	quick := func(status int, kind string) func(http.ResponseWriter) {
		return func(w http.ResponseWriter) { w.Header().Set("Retry-After-Ms", "1"); apiError(status, kind, "x")(w) }
	}
	r.api.mu.Lock()
	r.api.replies = []func(http.ResponseWriter){quick(429, "rate_limit_error"), quick(500, "api_error"), says("Through.")}
	r.api.mu.Unlock()
	r.say("Four")
	if r.last("coach").Text != "Through." {
		t.Errorf("after 429 and 500: %q", r.last("coach").Text)
	}
	for _, c := range []struct {
		status     int
		kind, want string
		again      bool
	}{
		{401, "authentication_error", "did not accept the key", false},
		{402, "billing_error", "billing", false},
		{403, "permission_error", "may not use", false},
		{404, "not_found_error", "does not have that model", false},
		{413, "request_too_large", "Start a new one", false},
		{429, "rate_limit_error", "rate limit", true},
		{529, "overloaded_error", "busy", true},
	} {
		api := newFakeAPI(t)
		no := func(w http.ResponseWriter) {
			w.Header().Set("X-Should-Retry", "false")
			apiError(c.status, c.kind, "secret detail")(w)
		}
		api.replies = []func(http.ResponseWriter){no}
		client, hc, _ := coachClient(testKeyText, api.server.URL)
		tk := &talk{api: client, http: hc, wake: make(chan struct{}, 1), file: &talkFile{Model: "claude-opus-5-6", System: "s",
			Messages: []json.RawMessage{json.RawMessage(`{"role":"user","content":[{"type":"text","text":"x"}]}`)}}}
		params, err := tk.request()
		if err != nil {
			t.Fatal(err)
		}
		_, _, err = tk.stream(context.Background(), params)
		if said, again := explain(err); !strings.Contains(said, c.want) || again != c.again || strings.Contains(said, testKeyText) {
			t.Errorf("%d said %q, again %v", c.status, said, again)
		}
		hc.CloseIdleConnections()
	}
}

func TestCoachStopsWhenTold(t *testing.T) {
	held := make(chan struct{})
	r := newRig(t, func(w http.ResponseWriter) {
		start(w)
		text(w, 0, "Beginning")
		<-held
	}, says("Fresh."))
	defer close(held)
	if err := r.talk.send("Go", "", "now"); err != nil {
		t.Fatal(err)
	}
	if err := r.talk.send("Again", "", "now"); err == nil {
		t.Error("a second message was taken while the first is answered")
	}
	time.Sleep(50 * time.Millisecond)
	r.talk.halt()
	r.until("idle")
	r.say("Go on")
	if r.last("coach").Text != "Fresh." {
		t.Errorf("said %q", r.last("coach").Text)
	}
}

func TestCoachLoopEnds(t *testing.T) {
	var replies []func(http.ResponseWriter)
	for n := 0; n < coachMaxRounds; n++ {
		replies = append(replies, asks(use{fmt.Sprintf("t%d", n), "reps_status", `{}`}))
	}
	r := newRig(t, replies...)
	r.say("Forever")
	if r.state != "stuck" || len(r.api.seen()) != coachMaxRounds {
		t.Errorf("%s after %d requests", r.state, len(r.api.seen()))
	}
}

func TestCoachLeavesNoWorkRunning(t *testing.T) {
	r := newRig(t, says("One."), says("Two."))
	r.talk.close()
	time.Sleep(50 * time.Millisecond)
	before := runtime.NumGoroutine()
	for n := 0; n < 2; n++ {
		r.open("")
		r.say("Hi")
		r.talk.close()
		if e := r.talk.next(time.Second); e.Type != "closed" {
			t.Errorf("after close: %+v", e)
		}
	}
	r.api.server.CloseClientConnections()
	for n := 0; n < 40 && runtime.NumGoroutine() > before; n++ {
		time.Sleep(25 * time.Millisecond)
	}
	if after := runtime.NumGoroutine(); after > before {
		t.Errorf("goroutines went from %d to %d", before, after)
	}
}

func TestCoachKey(t *testing.T) {
	// A key in the environment is never used.
	t.Setenv("ANTHROPIC_API_KEY", testKeyText)
	api := newFakeAPI(t)
	ctx := context.Background()
	if err := testKey(ctx, testKeyText, "claude-opus-5-6", api.server.URL); err != nil {
		t.Error(err)
	}
	if err := testKey(ctx, "sk-ant-wrong", "claude-opus-5-6", api.server.URL); err == nil || !strings.Contains(err.Error(), "did not accept") {
		t.Errorf("a wrong key: %v", err)
	}
	for _, key := range []string{"", "  ", "two words", "a\nb"} {
		if err := testKey(ctx, key, "claude-opus-5-6", api.server.URL); err == nil {
			t.Errorf("%q was taken for a key", key)
		}
	}
	if err := testKey(ctx, testKeyText, "claude-opus-5-6", "https://example.com"); err == nil || !strings.Contains(err.Error(), "Anthropic only") {
		t.Errorf("another host: %v", err)
	}
	if string(anthropic.ModelClaudeSonnet5_6) != "claude-sonnet-5-6" {
		t.Error("the model's name has changed")
	}
}
