package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/anthropics/anthropic-sdk-go/v2"
	"github.com/anthropics/anthropic-sdk-go/v2/option"
	"github.com/anthropics/anthropic-sdk-go/v2/packages/param"
	"github.com/jefflaplante/aegis-plugin-sdk/inproc"
	"github.com/jefflaplante/aegis-plugin-sdk/protocol"
)

const (
	// coachMaxTokens bounds one reply, reasoning included.
	coachMaxTokens = 32000
	// coachMaxRounds bounds the requests one message of the owner's can
	// lead to, so a loop cannot run up a bill.
	coachMaxRounds = 24
	// maxResultChars bounds one tool result.
	maxResultChars = 60000
)

// Waits before a reply that broke off is asked for again; a test shortens them.
var coachRetryWaits = []time.Duration{time.Second, 3 * time.Second}

var (
	yes       = true
	ownerCall = protocol.CallContext{Origin: protocol.OriginTap, Principal: protocol.PrincipalOwner}
	agentCall = protocol.CallContext{Origin: protocol.OriginAgent, Principal: protocol.PrincipalOwner, Interactive: &yes}
)

// event is what coach_next answers. An item replaces the one with its id,
// or is new; text is added to the end of an item's.
type event struct {
	Type    string   `json:"type"` // item, text, gone, state, changed, used, none, closed
	Item    *item    `json:"item,omitempty"`
	ID      string   `json:"id,omitempty"`
	Text    string   `json:"text,omitempty"`
	State   string   `json:"state,omitempty"` // idle, thinking, waiting, or stuck: Try again goes on
	Plugin  string   `json:"plugin,omitempty"`
	Changed []string `json:"changed,omitempty"`
	// Program is a day of a client's program the trainer accepted: see programOf.
	Program string `json:"program,omitempty"`
	Used    *usage `json:"used,omitempty"`
}

// talk is an open conversation.
type talk struct {
	dir  string
	api  anthropic.Client
	http *http.Client
	host func() (*inproc.Host, error)
	// client is set when the conversation is a trainer's about a client;
	// host is not used then.
	client *clientData

	mu     sync.Mutex
	file   *talkFile
	stop   context.CancelFunc // of the turn that runs, or nil
	done   chan struct{}      // closed when that turn has ended
	card   string             // the item waiting for the owner
	answer chan bool
	events []event
	wake   chan struct{} // holds one token while events wait
	closed bool
}

// coachClient talks to Anthropic with the owner's key and nothing from the
// environment. base is for tests, and only ever this device itself.
func coachClient(key, base string) (anthropic.Client, *http.Client, error) {
	var none anthropic.Client
	key = strings.TrimSpace(key)
	if key == "" {
		return none, nil, errors.New("there is no key")
	}
	if strings.ContainsFunc(key, func(r rune) bool { return r <= ' ' || r > '~' }) {
		return none, nil, errors.New("that is not a key: it has spaces or other characters a key never has")
	}
	hc := &http.Client{Transport: &http.Transport{
		DialContext:         (&net.Dialer{Timeout: 20 * time.Second, KeepAlive: 30 * time.Second}).DialContext,
		TLSHandshakeTimeout: 20 * time.Second, IdleConnTimeout: 60 * time.Second, ForceAttemptHTTP2: true,
	}, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	opts := []option.RequestOption{option.WithoutEnvironmentDefaults(), option.WithAPIKey(key), option.WithHTTPClient(hc)}
	if base != "" {
		u, err := url.Parse(base)
		if err != nil || !net.ParseIP(u.Hostname()).IsLoopback() {
			return none, nil, errors.New("the key goes to Anthropic only")
		}
		opts = append(opts, option.WithBaseURL(base))
	}
	return anthropic.NewClient(opts...), hc, nil
}

func newID() string {
	b := make([]byte, 6)
	_, _ = rand.Read(b)
	return time.Now().UTC().Format("20060102-150405-") + hex.EncodeToString(b)
}

// openTalk opens the owner's conversation id, or begins one when id is empty.
func openTalk(dir, id, model, key, base string, host func() (*inproc.Host, error)) (*talk, error) {
	return beginTalk(&talk{dir: dir, host: host}, id, model, key, base)
}

// openClientTalk does the same about a client, whose store is in folder.
func openClientTalk(dir, id, model, key, base, folder string) (*talk, error) {
	c, err := openClient(folder)
	if err != nil {
		return nil, err
	}
	t, err := beginTalk(&talk{dir: dir, client: c}, id, model, key, base)
	if err != nil {
		c.host.Close()
	}
	return t, err
}

func beginTalk(t *talk, id, model, key, base string) (_ *talk, err error) {
	if t.api, t.http, err = coachClient(key, base); err != nil {
		return nil, err
	}
	t.wake = make(chan struct{}, 1)
	if id != "" {
		if t.file, err = loadTalk(t.dir, id); err != nil {
			return nil, err
		}
		if t.file.Client != (t.client != nil) {
			return nil, errors.New("no such conversation")
		}
		t.repair()
		return t, nil
	}
	if _, ok := prices[model]; !ok {
		return nil, fmt.Errorf("there is no model %q here", model)
	}
	var system string
	var tools []json.RawMessage
	if t.client != nil {
		system, tools, err = clientBrief(t.client.host)
	} else {
		var h *inproc.Host
		if h, err = t.host(); err == nil {
			system, tools, err = coachBrief(h)
		}
	}
	if err != nil {
		return nil, err
	}
	now := time.Now().UTC()
	t.file = &talkFile{Version: 1, ID: newID(), Client: t.client != nil, Started: now, Updated: now, Model: model, System: system, Tools: tools, Items: []item{}}
	return t, nil
}

// loadClient gives a client's conversation what the app has of them now.
func (t *talk) loadClient(data []byte) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	switch {
	case t.client == nil:
		return errors.New("this conversation is about nobody else")
	case t.closed:
		return errors.New("the conversation is closed")
	case t.stop != nil:
		return errors.New("the coach is still answering")
	}
	return t.client.load(data)
}

// who is at the other end of the conversation.
func (t *talk) who() string {
	if t.client != nil {
		return "trainer"
	}
	return "owner"
}

// repair settles a turn the app was closed in: every tool call must have a
// result before the conversation can go on.
func (t *talk) repair() {
	if t.file.Pending != nil {
		t.finishPending("The app was closed before this ran to its end. Read the data again before repeating it.")
	}
	for i := range t.file.Items {
		if t.file.Items[i].State == "waiting" {
			t.file.Items[i].State = "declined"
		}
	}
}

// Everything below that touches t.file or t.events holds t.mu, unless it
// says otherwise.

func (t *talk) emit(e event) {
	if t.closed {
		return
	}
	if n := len(t.events); n > 0 && e.Type == "text" && t.events[n-1].Type == "text" && t.events[n-1].ID == e.ID {
		t.events[n-1].Text += e.Text
	} else {
		t.events = append(t.events, e)
	}
	select {
	case t.wake <- struct{}{}:
	default:
	}
}

// next is the oldest event, waiting up to wait for one. Not under t.mu.
func (t *talk) next(wait time.Duration) event {
	timer := time.NewTimer(wait)
	defer timer.Stop()
	for {
		t.mu.Lock()
		if len(t.events) > 0 {
			e := t.events[0]
			t.events = t.events[1:]
			t.mu.Unlock()
			return e
		}
		closed := t.closed
		t.mu.Unlock()
		if closed {
			return event{Type: "closed"}
		}
		select {
		case <-t.wake:
		case <-timer.C:
			return event{Type: "none"}
		}
	}
}

func (t *talk) put(i item) {
	for n := range t.file.Items {
		if t.file.Items[n].ID == i.ID {
			t.file.Items[n] = i
			t.emit(event{Type: "item", Item: &i})
			return
		}
	}
	t.file.Items = append(t.file.Items, i)
	t.emit(event{Type: "item", Item: &i})
}

func (t *talk) drop(id string) {
	for n := range t.file.Items {
		if t.file.Items[n].ID == id {
			t.file.Items = append(t.file.Items[:n], t.file.Items[n+1:]...)
			t.emit(event{Type: "gone", ID: id})
			return
		}
	}
}

func (t *talk) itemID() string { return newID() }

func (t *talk) note(text string) { t.put(item{ID: t.itemID(), Kind: "note", Text: text}) }

func (t *talk) save() {
	t.file.Updated = time.Now().UTC()
	if err := t.file.save(t.dir); err != nil {
		t.emit(event{Type: "item", Item: &item{ID: t.itemID(), Kind: "note", Text: "This conversation could not be saved on this device."}})
	}
}

func (t *talk) message(m anthropic.MessageParam) error {
	b, err := json.Marshal(m)
	if err != nil {
		return err
	}
	t.file.Messages = append(t.file.Messages, b)
	return nil
}

// owes says whether the last message is the owner's side, still without a
// reply.
func (t *talk) owes() bool {
	if len(t.file.Messages) == 0 {
		return false
	}
	var last struct {
		Role string `json:"role"`
	}
	_ = json.Unmarshal(t.file.Messages[len(t.file.Messages)-1], &last)
	return last.Role == "user"
}

// send begins a turn with the owner's message; with an empty one it goes
// on with a turn that broke off. photo is a JPEG in base64 that goes with
// the message, or "". now is the date and time as the phone says them.
func (t *talk) send(text, photo, now string) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	switch {
	case t.closed:
		return errors.New("the conversation is closed")
	case t.stop != nil:
		return errors.New("the coach is still answering")
	case t.client != nil && !t.client.told:
		// Without it nobody knows which name to keep back.
		return errors.New("the client's training has not been read yet")
	}
	if text = strings.TrimSpace(text); text != "" {
		lead, sent := "Sent "+now+".", text
		if t.client != nil {
			if photo != "" {
				return errors.New("a photo cannot go into a client's conversation")
			}
			lead, sent = t.client.says(strings.TrimSpace(lead+" "+t.client.about)), t.client.says(text)
		}
		blocks := []anthropic.ContentBlockParamUnion{anthropic.NewTextBlock(lead)}
		name := ""
		if photo != "" {
			var err error
			if name, err = t.file.addPhoto(t.dir, photo); err != nil {
				return err
			}
			blocks = append(blocks, anthropic.NewImageBlockBase64("image/jpeg", photoMark+name))
		}
		t.file.Turn = len(t.file.Messages)
		if err := t.message(anthropic.NewUserMessage(append(blocks, anthropic.NewTextBlock(sent))...)); err != nil {
			return err
		}
		if t.file.Title == "" {
			t.file.Title = clipped(strings.Join(strings.Fields(text), " "), 60)
		}
		t.put(item{ID: t.itemID(), Kind: "you", Text: text, Photo: name})
	} else if !t.owes() {
		return errors.New("there is nothing to go on with")
	}
	t.save()
	ctx, stop := context.WithCancel(context.Background())
	t.stop, t.done = stop, make(chan struct{})
	t.emit(event{Type: "state", State: "thinking"})
	go t.run(ctx, t.done)
	return nil
}

// run is one turn: replies, and the tools they ask for, until the coach is
// done. Not under t.mu.
func (t *talk) run(ctx context.Context, done chan struct{}) {
	state := "idle"
	defer func() {
		if r := recover(); r != nil {
			state = "stuck"
			t.mu.Lock()
			t.note("Something went wrong in the app.")
			t.mu.Unlock()
		}
		t.mu.Lock()
		if t.file.Pending != nil {
			t.finishPending("Stopped by the " + t.who() + " before this ran.")
		}
		t.stop()
		t.stop = nil
		t.save()
		t.emit(event{Type: "state", State: state})
		t.mu.Unlock()
		close(done)
	}()
	for round := 0; ; round++ {
		if round == coachMaxRounds {
			t.mu.Lock()
			t.note("The coach stopped after many steps. Try again lets it go on.")
			t.mu.Unlock()
			state = "stuck"
			return
		}
		reply, err := t.reply(ctx)
		if ctx.Err() != nil {
			t.mu.Lock()
			t.note("Stopped.")
			t.mu.Unlock()
			return
		}
		if err != nil {
			why, again := explain(err)
			t.mu.Lock()
			t.note(why)
			t.mu.Unlock()
			if again {
				state = "stuck"
			}
			return
		}
		if !t.take(reply) {
			return
		}
		if !t.tools(ctx, reply) {
			t.mu.Lock()
			t.note("Stopped.")
			t.mu.Unlock()
			return
		}
	}
}

// request is the conversation as the API takes it. System and tools come
// first and never change, so they are read from the cache; the second
// breakpoint moves with the conversation.
func (t *talk) request() (anthropic.MessageNewParams, error) {
	p := anthropic.MessageNewParams{
		Model:     anthropic.Model(t.file.Model),
		MaxTokens: coachMaxTokens,
		System: []anthropic.TextBlockParam{{
			Text: t.file.System, CacheControl: anthropic.NewCacheControlEphemeralParam(),
		}},
		OutputConfig: anthropic.OutputConfigParam{Effort: anthropic.OutputConfigEffortMedium},
		ToolChoice:   anthropic.ToolChoiceUnionParam{OfAuto: &anthropic.ToolChoiceAutoParam{}},
		CacheControl: anthropic.NewCacheControlEphemeralParam(),
	}
	for _, raw := range t.file.Tools {
		p.Tools = append(p.Tools, param.Override[anthropic.ToolUnionParam](raw))
	}
	for _, raw := range t.file.Messages {
		whole, err := t.file.whole(t.dir, raw)
		if err != nil {
			return p, err
		}
		p.Messages = append(p.Messages, param.Override[anthropic.MessageParam](whole))
	}
	return p, nil
}

// reply asks for one reply and shows its text as it comes. One that breaks
// off on the way is asked for again; the SDK itself retries what fails
// before a reply begins. Not under t.mu.
func (t *talk) reply(ctx context.Context) (*anthropic.Message, error) {
	t.mu.Lock()
	params, err := t.request()
	t.mu.Unlock()
	if err != nil {
		return nil, err
	}
	for try := 0; ; try++ {
		message, began, err := t.stream(ctx, params)
		if err == nil || ctx.Err() != nil {
			return message, err
		}
		if _, again := explain(err); !began || !again || try >= len(coachRetryWaits) {
			return nil, err
		}
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(coachRetryWaits[try]):
		}
	}
}

// stream reads one reply. began says whether any of it came.
func (t *talk) stream(ctx context.Context, params anthropic.MessageNewParams) (_ *anthropic.Message, began bool, err error) {
	stream := t.api.Messages.NewStreaming(ctx, params)
	defer stream.Close()
	message := anthropic.Message{}
	shown := ""
	defer func() {
		t.mu.Lock()
		defer t.mu.Unlock()
		if began {
			t.file.Used.add(t.file.Model, message.Usage)
			used := t.file.Used
			t.emit(event{Type: "used", Used: &used})
		}
		if err != nil && shown != "" {
			t.drop(shown)
		}
	}()
	block := int64(-1)
	for stream.Next() {
		e := stream.Current()
		began = true
		if err := message.Accumulate(e); err != nil {
			return nil, true, errBroken
		}
		delta, ok := e.AsAny().(anthropic.ContentBlockDeltaEvent)
		if !ok {
			continue
		}
		text, ok := delta.Delta.AsAny().(anthropic.TextDelta)
		if !ok || text.Text == "" {
			continue
		}
		t.mu.Lock()
		if shown == "" {
			shown = t.itemID()
			t.put(item{ID: shown, Kind: "coach"})
		} else if block != delta.Index {
			text.Text = "\n\n" + text.Text
		}
		block = delta.Index
		for n := range t.file.Items {
			if t.file.Items[n].ID == shown {
				t.file.Items[n].Text += text.Text
			}
		}
		t.emit(event{Type: "text", ID: shown, Text: text.Text})
		t.mu.Unlock()
	}
	if err := stream.Err(); err != nil {
		return nil, began, err
	}
	if message.StopReason == "" {
		return nil, began, errBroken
	}
	if message.StopReason == anthropic.StopReasonRefusal && shown != "" {
		// What came before a refusal is not to be used.
		t.mu.Lock()
		t.drop(shown)
		t.mu.Unlock()
	}
	return &message, true, nil
}

// take keeps a whole reply and says whether its tools are to run. Not
// under t.mu.
func (t *talk) take(m *anthropic.Message) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	keep := func() bool {
		if len(m.Content) == 0 {
			return false
		}
		if err := t.message(m.ToParam()); err != nil {
			t.note("The reply could not be kept.")
			return false
		}
		return true
	}
	asks := false
	for _, b := range m.Content {
		asks = asks || b.Type == "tool_use"
	}
	switch m.StopReason {
	case anthropic.StopReasonToolUse:
		if !asks || !keep() {
			t.note("The coach's reply made no sense. Ask again.")
			return false
		}
		t.file.Pending = map[string]toolResult{}
		t.save()
		return true
	case anthropic.StopReasonRefusal:
		// The refused message goes too, or every later one is refused with
		// it. What was said before it stays as it was.
		t.file.Messages = t.file.Messages[:t.file.Turn]
		t.note("Claude declined to answer that. Your last message is left out of what the coach reads from here on.")
	case anthropic.StopReasonMaxTokens:
		// A tool call that was cut short must not run, so a reply with one
		// is not kept at all.
		if !asks {
			keep()
		}
		t.note("The reply was cut short because it got too long.")
	case anthropic.StopReasonModelContextWindowExceeded:
		if !asks {
			keep()
		}
		t.note("This conversation is as long as it can get. Start a new one.")
	default:
		if !asks && !keep() {
			t.note("The coach had nothing to say. Ask again.")
		}
	}
	return false
}

// tools runs what a reply asks for, in its order, and adds every result as
// one message. False when the owner stopped it. Not under t.mu.
func (t *talk) tools(ctx context.Context, m *anthropic.Message) bool {
	for _, b := range m.Content {
		use, ok := b.AsAny().(anthropic.ToolUseBlock)
		if !ok {
			continue
		}
		if ctx.Err() != nil {
			return false
		}
		r, ok := t.tool(ctx, use.Name, use.Input)
		if !ok {
			return false
		}
		t.mu.Lock()
		t.file.Pending[use.ID] = r
		t.save()
		t.mu.Unlock()
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	t.finishPending("")
	t.save()
	return true
}

// finishPending adds the message with the results of the last reply's tool
// calls; a call without one gets missing as its failure.
func (t *talk) finishPending(missing string) {
	pending := t.file.Pending
	t.file.Pending = nil
	if len(t.file.Messages) == 0 {
		return
	}
	var last struct {
		Content []struct {
			Type string `json:"type"`
			ID   string `json:"id"`
		} `json:"content"`
	}
	if json.Unmarshal(t.file.Messages[len(t.file.Messages)-1], &last) != nil {
		return
	}
	var results []anthropic.ContentBlockParamUnion
	for _, b := range last.Content {
		if b.Type != "tool_use" {
			continue
		}
		r, ok := pending[b.ID]
		if !ok {
			r = toolResult{Text: missing, Failed: true}
		}
		result := anthropic.NewToolResultBlock(b.ID, r.Text, r.Failed)
		if len(r.Opened) > 0 {
			result.OfToolResult.Content = nil
			for _, name := range r.Opened {
				result.OfToolResult.Content = append(result.OfToolResult.Content, anthropic.ToolResultBlockParamContentUnion{
					OfToolReference: &anthropic.ToolReferenceBlockParam{ToolName: name},
				})
			}
		}
		results = append(results, result)
	}
	if len(results) > 0 {
		_ = t.message(anthropic.NewUserMessage(results...))
	}
}

// tool runs one call. False when the owner stopped the turn at a card.
// Not under t.mu.
func (t *talk) tool(ctx context.Context, name string, input json.RawMessage) (toolResult, bool) {
	fail := func(why string) (toolResult, bool) { return toolResult{Text: why, Failed: true}, true }
	if t.client != nil {
		return t.clientTool(ctx, name, input)
	}
	if name == openTools {
		return open(input), true // nothing the owner needs to see
	}
	h, err := t.host()
	if err != nil {
		return fail("The app's data is not open.")
	}
	plugin, tool := splitTool(h, name)
	if tool == nil {
		return fail("There is no tool " + name + ".")
	}
	if _, proposed := proposals[name]; proposed {
		return t.propose(ctx, h, name, tool, input)
	}
	var base struct {
		Rev int64 `json:"base_rev"`
	}
	_ = json.Unmarshal(input, &base)
	res, err := h.Call(plugin, tool.Name, input, agentCall)
	r := resultOf(tool, res, err)
	shown := item{ID: t.itemID(), Kind: "tool", Text: toolLabel(plugin, tool), Plugin: plugin, Failed: r.Failed}
	if name == "reps_routine_put" && !r.Failed {
		shown.Undo = undoOf(res, base.Rev)
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	t.put(shown)
	if !r.Failed && tool.Effect == protocol.EffectWrite {
		t.emit(event{Type: "changed", Plugin: plugin, Changed: res.Changed})
	}
	return r, true
}

func undoOf(res *protocol.CallResult, base int64) *undo {
	b, err := json.Marshal(res.Data)
	if err != nil {
		return nil
	}
	var d struct {
		Routine struct {
			ID   string `json:"id"`
			Name string `json:"name"`
			Rev  int64  `json:"rev"`
		} `json:"routine"`
	}
	if json.Unmarshal(b, &d) != nil || d.Routine.ID == "" || d.Routine.Rev == base {
		return nil
	}
	return &undo{Routine: d.Routine.ID, Name: d.Routine.Name, ToRev: base, Rev: d.Routine.Rev}
}

// resultOf is a call's answer as the model reads it.
func resultOf(tool *protocol.Tool, res *protocol.CallResult, err error) toolResult {
	if err != nil {
		return toolResult{Text: "The app could not run that: " + err.Error(), Failed: true}
	}
	if !res.OK {
		return toolResult{Text: res.Error, Failed: true}
	}
	text := res.Content
	if tool.DataInMessage && res.Data != nil {
		if b, err := json.Marshal(res.Data); err == nil {
			text += "\n\n" + string(b)
		}
	}
	if text = strings.TrimSpace(text); text == "" {
		text = "Done."
	}
	if cut := clipped(text, maxResultChars); cut != text {
		text = cut + "\n\n[Cut here: ask for a shorter range to see the rest.]"
	}
	return toolResult{Text: text}
}

// propose shows the owner a card and waits. The tool runs only if they
// accept, as their tap. Not under t.mu.
func (t *talk) propose(ctx context.Context, h *inproc.Host, name string, tool *protocol.Tool, input json.RawMessage) (toolResult, bool) {
	c, err := proposalCard(h, name, tool, input)
	if err != nil {
		return toolResult{Text: "No card was shown: " + err.Error() + ".", Failed: true}, true
	}
	args, err := json.Marshal(c.args)
	if err != nil {
		return toolResult{Text: "No card was shown.", Failed: true}, true
	}
	shown := item{ID: t.itemID(), Kind: "card", Text: c.title, Lines: c.lines, Plugin: "fuel", State: "waiting"}
	accepted, answered := t.ask(ctx, shown)
	r := toolResult{Text: "The owner declined. Nothing was changed."}
	shown.State = "declined"
	var changed []string
	if accepted {
		res, err := h.Call("fuel", tool.Name, args, ownerCall)
		r = resultOf(tool, res, err)
		shown.State = "accepted"
		if r.Failed {
			shown.State = "failed"
			shown.Lines = append(shown.Lines, "It did not go through: "+r.Text)
		} else {
			changed = res.Changed
			r.Text = "The owner accepted. " + r.Text
		}
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	t.card, t.answer = "", nil
	t.put(shown)
	if changed != nil {
		t.emit(event{Type: "changed", Plugin: "fuel", Changed: changed})
	}
	if answered {
		t.emit(event{Type: "state", State: "thinking"})
	}
	return r, answered
}

// ask shows a card and waits for its answer. answered is false when the
// turn was stopped instead. The caller puts the card's new state and ends
// the wait. Not under t.mu.
func (t *talk) ask(ctx context.Context, shown item) (accepted, answered bool) {
	answer := make(chan bool, 1)
	t.mu.Lock()
	t.put(shown)
	t.card, t.answer = shown.ID, answer
	t.save()
	t.emit(event{Type: "state", State: "waiting"})
	t.mu.Unlock()
	select {
	case accepted = <-answer:
		return accepted, true
	case <-ctx.Done():
		return false, false
	}
}

// decide is the owner's answer to the card id.
func (t *talk) decide(id string, accept bool) error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.answer == nil || t.card != id {
		return errors.New("that card is no longer open")
	}
	t.answer <- accept
	t.answer = nil
	return nil
}

// undo takes back the routine change of the item id, as the owner.
func (t *talk) undo(id string) error {
	t.mu.Lock()
	var it item
	for _, i := range t.file.Items {
		if i.ID == id {
			it = i
		}
	}
	t.mu.Unlock()
	if it.Undo == nil || it.Undo.Done || t.client != nil {
		return errors.New("there is nothing to undo")
	}
	h, err := t.host()
	if err != nil {
		return err
	}
	u := *it.Undo
	current, err := routineNow(h, u.Routine)
	if err != nil {
		return err
	}
	if current.Rev != u.Rev {
		return errors.New("the routine has been changed since. Open it in Training to see its revisions")
	}
	device := protocol.CallContext{Origin: protocol.OriginDevice, Principal: protocol.PrincipalOwner, Client: "this device"}
	var res *protocol.CallResult
	if u.ToRev > 0 {
		args, _ := json.Marshal(map[string]any{"routine": u.Routine, "to_rev": u.ToRev})
		res, err = h.Call("reps", "routine_revert", args, ownerCall)
	} else {
		// A new routine has nothing to go back to: it is put away.
		args, _ := json.Marshal(map[string]any{"id": u.Routine, "name": current.Name, "items": current.Items,
			"note": current.Note, "archived": true, "base_rev": current.Rev})
		res, err = h.Call("reps", "routine_put", args, device)
	}
	if err != nil {
		return err
	}
	if !res.OK {
		return errors.New(res.Error)
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	u.Done = true
	it.Undo = &u
	t.put(it)
	t.save()
	t.emit(event{Type: "changed", Plugin: "reps", Changed: res.Changed})
	return nil
}

type routineState struct {
	ID    string          `json:"id"`
	Name  string          `json:"name"`
	Items json.RawMessage `json:"items"`
	Note  string          `json:"note"`
	Rev   int64           `json:"rev"`
}

func routineNow(h *inproc.Host, id string) (*routineState, error) {
	now, err := programmeNow(h)
	if err != nil {
		return nil, err
	}
	if r := now.routine(id); r != nil {
		return r, nil
	}
	return nil, errors.New("the routine is no longer there")
}

// halt stops the turn that runs, and waits for it to end. Not under t.mu.
func (t *talk) halt() {
	t.mu.Lock()
	stop, done := t.stop, t.done
	t.mu.Unlock()
	if stop != nil {
		stop()
		<-done
	}
}

// close ends the conversation's work and its connections. Not under t.mu.
func (t *talk) close() {
	t.halt()
	t.mu.Lock()
	if t.client != nil && !t.closed {
		t.client.host.Close()
	}
	t.closed = true
	t.events = nil
	select {
	case t.wake <- struct{}{}:
	default:
	}
	t.mu.Unlock()
	t.http.CloseIdleConnections()
}

func clipped(s string, max int) string {
	r := []rune(s)
	if len(r) <= max {
		return s
	}
	return string(r[:max])
}

// errBroken is a reply that ended without saying why.
var errBroken = errors.New("the reply broke off")

// explain says what went wrong in the owner's words, and whether trying
// again may help. Nothing of the request, and so nothing of the key, is
// ever in it.
func explain(err error) (string, bool) {
	var api *anthropic.Error
	if !errors.As(err, &api) {
		if errors.Is(err, errBroken) {
			return "The reply broke off.", true
		}
		if errors.Is(err, errNoPhoto) {
			return "A photo of this conversation is gone from this device, so it cannot go on. Start a new one.", false
		}
		return "Anthropic could not be reached. Check the connection.", true
	}
	if api.ErrorCode() == anthropic.ErrorCodeEnforcedSpendLimitReached {
		return "Your Anthropic account has reached its spend limit.", false
	}
	// An error inside a reply has no status of its own; its type says it.
	switch api.Type() {
	case anthropic.ErrorTypeOverloadedError:
		return "Anthropic is busy right now.", true
	case anthropic.ErrorTypeRateLimitError:
		return "Your Anthropic account is over its rate limit. Wait a minute.", true
	case anthropic.ErrorTypeAPIError, anthropic.ErrorTypeTimeoutError:
		return "Anthropic had a problem answering.", true
	}
	said := clipped(strings.Join(strings.Fields(api.Message), " "), 200)
	switch code := api.StatusCode; {
	case code == http.StatusUnauthorized:
		return badKey, false
	case code == http.StatusPaymentRequired:
		return "Your Anthropic account needs its billing looked at.", false
	case code == http.StatusForbidden:
		return "This key may not use that model.", false
	case code == http.StatusNotFound:
		return "Your Anthropic account does not have that model.", false
	case code == http.StatusRequestEntityTooLarge:
		return "This conversation is as long as it can get. Start a new one.", false
	case code == http.StatusTooManyRequests:
		return "Your Anthropic account is over its rate limit. Wait a minute.", true
	case code >= 500 || code < 400:
		return "Anthropic had a problem answering.", true
	}
	if said == "" {
		return "Anthropic refused the request.", false
	}
	return "Anthropic refused the request: " + said, false
}

const badKey = "Anthropic did not accept the key. Check it in Settings, Coach."

// testKey asks for the model's description, which costs nothing.
func testKey(ctx context.Context, key, model, base string) error {
	client, hc, err := coachClient(key, base)
	if err != nil {
		return err
	}
	defer hc.CloseIdleConnections()
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	if _, err := client.Models.Get(ctx, model, anthropic.ModelGetParams{}, option.WithMaxRetries(1)); err != nil {
		why, _ := explain(err)
		if why == badKey {
			why = "Anthropic did not accept this key. Copy it again from the Claude Console, or make a new one."
		}
		return errors.New(why)
	}
	return nil
}
