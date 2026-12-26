package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"time"

	"github.com/anthropics/anthropic-sdk-go/v2"
)

// A conversation is one JSON file in the coach's folder: what was sent to
// the API, exactly as it was sent, and what the owner saw. The key is in
// neither.

// talkFile is a conversation as it is kept.
type talkFile struct {
	Version int       `json:"version"`
	ID      string    `json:"id"`
	Title   string    `json:"title"`
	Started time.Time `json:"started"`
	Updated time.Time `json:"updated"`
	Model   string    `json:"model"`

	// The API's side. System and Tools never change, and Messages only
	// grows: each reply's reasoning is tied to everything before it.
	System   string            `json:"system"`
	Tools    []json.RawMessage `json:"tools"`
	Messages []json.RawMessage `json:"messages"`
	// Turn is where the messages of the owner's last question begin.
	Turn int `json:"turn"`
	// Pending are the results so far for the tool calls the last message
	// asks for; they are sent together, once every call has one.
	Pending map[string]toolResult `json:"pending,omitempty"`

	// The owner's side.
	Items []item `json:"items"`
	Used  usage  `json:"used"`
}

type toolResult struct {
	Text   string `json:"text"`
	Failed bool   `json:"failed,omitempty"`
	// Opened are the tools this result brings in; it has no text then.
	Opened []string `json:"opened,omitempty"`
}

// item is one thing in the chat.
type item struct {
	ID string `json:"id"`
	// you, coach, tool, card or note.
	Kind string `json:"kind"`
	Text string `json:"text"`
	// A tool's plugin, and whether it was refused or failed.
	Plugin string `json:"plugin,omitempty"`
	Failed bool   `json:"failed,omitempty"`
	// A card's lines, and where it stands: waiting, accepted, declined or
	// failed.
	Lines []string `json:"lines,omitempty"`
	State string   `json:"state,omitempty"`
	// What Undo takes back: a routine's revision before the change, or 0
	// for one that is new.
	Undo *undo `json:"undo,omitempty"`
}

type undo struct {
	Routine string `json:"routine"`
	Name    string `json:"name"`
	ToRev   int64  `json:"to_rev"`
	Rev     int64  `json:"rev"`
	Done    bool   `json:"done,omitempty"`
}

// usage is what the conversation has used, and an estimate of its price.
type usage struct {
	Input      int64   `json:"input"`
	CacheRead  int64   `json:"cache_read"`
	CacheWrite int64   `json:"cache_write"`
	Output     int64   `json:"output"`
	USD        float64 `json:"usd"`
}

// price is US dollars for a million tokens.
type price struct{ input, cacheRead, cacheWrite, output float64 }

// prices are Anthropic's list prices on 2026-12-25, for the models offered
// (cache writes that last five minutes). An estimate: the bill is theirs.
var prices = map[string]price{
	string(anthropic.ModelClaudeOpus5_6):   {4, 0.20, 5, 20},
	string(anthropic.ModelClaudeSonnet5_6): {2, 0.10, 2.50, 10},
}

func (u *usage) add(model string, used anthropic.Usage) {
	p := prices[model]
	u.Input += used.InputTokens
	u.CacheRead += used.CacheReadInputTokens
	u.CacheWrite += used.CacheCreationInputTokens
	u.Output += used.OutputTokens
	u.USD += (float64(used.InputTokens)*p.input + float64(used.CacheReadInputTokens)*p.cacheRead +
		float64(used.CacheCreationInputTokens)*p.cacheWrite + float64(used.OutputTokens)*p.output) / 1e6
}

var talkID = regexp.MustCompile(`^[a-z0-9-]{8,64}$`)

func talkPath(dir, id string) (string, error) {
	if dir == "" || !talkID.MatchString(id) {
		return "", errors.New("no such conversation")
	}
	return filepath.Join(dir, id+".json"), nil
}

func loadTalk(dir, id string) (*talkFile, error) {
	path, err := talkPath(dir, id)
	if err != nil {
		return nil, err
	}
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, errors.New("no such conversation")
	}
	var f talkFile
	if err := json.Unmarshal(b, &f); err != nil || f.ID != id || f.Version != 1 {
		return nil, errors.New("the conversation could not be read")
	}
	return &f, nil
}

// save writes the conversation in one step, for the owner's account only.
func (f *talkFile) save(dir string) error {
	path, err := talkPath(dir, f.ID)
	if err != nil {
		return err
	}
	b, err := json.Marshal(f)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	tmp := path + ".new"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// talkSummary is a conversation in the list.
type talkSummary struct {
	ID      string    `json:"id"`
	Title   string    `json:"title"`
	Updated time.Time `json:"updated"`
	Used    usage     `json:"used"`
}

func listTalks(dir string) []talkSummary {
	out := []talkSummary{}
	files, _ := filepath.Glob(filepath.Join(dir, "*.json"))
	for _, path := range files {
		id := filepath.Base(path)
		f, err := loadTalk(dir, id[:len(id)-len(".json")])
		if err != nil {
			continue
		}
		out = append(out, talkSummary{ID: f.ID, Title: f.Title, Updated: f.Updated, Used: f.Used})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Updated.After(out[j].Updated) })
	return out
}

func deleteTalk(dir, id string) error {
	path, err := talkPath(dir, id)
	if err != nil {
		return err
	}
	return os.Remove(path)
}
