package main

// The coach: conversations with Claude about the data in the plugins, on
// the owner's own Anthropic key. Swift opens a conversation, sends a
// message and polls coach_next for what to show. Nothing here reaches
// Anthropic until coach_send or coach_test_key is called, and a
// conversation's work ends with coach_close.

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"encoding/json"
	"errors"
	"sync"
	"time"

	"github.com/jefflaplante/aegis-plugin-sdk/inproc"
)

var (
	talksMu  sync.Mutex
	talks    = map[int64]*talk{}
	nextTalk int64
)

func openPlugins() (*inproc.Host, error) {
	hostMu.Lock()
	defer hostMu.Unlock()
	if host == nil {
		return nil, errors.New("the plugins are not open")
	}
	return host, nil
}

func talkFor(handle C.longlong) (*talk, error) {
	talksMu.Lock()
	defer talksMu.Unlock()
	if t := talks[int64(handle)]; t != nil {
		return t, nil
	}
	return nil, errors.New("the conversation is closed")
}

type okay struct {
	OK bool `json:"ok"`
}

func coachAnswer(fn func() (any, error)) *C.char { return C.CString(string(answerJSON(fn))) }

func onTalk(handle C.longlong, fn func(t *talk) error) *C.char {
	return coachAnswer(func() (any, error) {
		t, err := talkFor(handle)
		if err != nil {
			return nil, err
		}
		return okay{true}, fn(t)
	})
}

// coach_open opens a conversation, or begins one. The request is {dir, id,
// model, key, base_url, client}; base_url is for tests and must be this
// device. client is the folder of the one client the conversation is
// about, or empty for the owner's own.
//
//export coach_open
func coach_open(request *C.char) *C.char {
	return coachAnswer(func() (any, error) {
		var r struct {
			Dir   string `json:"dir"`
			ID    string `json:"id"`
			Model string `json:"model"`
			Key   string `json:"key"`
			Base  string `json:"base_url"`
			// Client is a folder nothing but that client's data is in.
			Client string `json:"client"`
		}
		if json.Unmarshal([]byte(C.GoString(request)), &r) != nil {
			return nil, errors.New("the request is not JSON")
		}
		var t *talk
		var err error
		if r.Client != "" {
			t, err = openClientTalk(r.Dir, r.ID, r.Model, r.Key, r.Base, r.Client)
		} else {
			t, err = openTalk(r.Dir, r.ID, r.Model, r.Key, r.Base, openPlugins)
		}
		if err != nil {
			return nil, err
		}
		talksMu.Lock()
		nextTalk++
		handle := nextTalk
		talks[handle] = t
		talksMu.Unlock()
		t.mu.Lock()
		defer t.mu.Unlock()
		state := "idle"
		if t.owes() {
			state = "stuck"
		}
		return map[string]any{"ok": true, "handle": handle, "id": t.file.ID, "model": t.file.Model,
			"items": t.file.Items, "used": t.file.Used, "state": state}, nil
	})
}

// coach_client gives a client's conversation what the app has of them: the
// name to keep back, where their program stands, and their training. It
// comes before each message.
//
//export coach_client
func coach_client(handle C.longlong, data *C.char) *C.char {
	return onTalk(handle, func(t *talk) error { return t.loadClient([]byte(C.GoString(data))) })
}

// coach_send sends the owner's message; an empty one goes on with a turn
// that broke off. photo is a JPEG in base64 to go with it, or empty. now is
// the date and time as the phone shows them.
//
//export coach_send
func coach_send(handle C.longlong, text, photo, now *C.char) *C.char {
	return onTalk(handle, func(t *talk) error { return t.send(C.GoString(text), C.GoString(photo), C.GoString(now)) })
}

// coach_next is the next thing to show, waiting up to wait_ms for it.
//
//export coach_next
func coach_next(handle C.longlong, waitMS C.int) *C.char {
	return coachAnswer(func() (any, error) {
		t, err := talkFor(handle)
		if err != nil {
			return event{Type: "closed"}, nil
		}
		return t.next(time.Duration(waitMS) * time.Millisecond), nil
	})
}

// coach_decide answers a card: accept runs what it says.
//
//export coach_decide
func coach_decide(handle C.longlong, item *C.char, accept C.int) *C.char {
	return onTalk(handle, func(t *talk) error { return t.decide(C.GoString(item), accept != 0) })
}

// coach_undo takes back a routine change.
//
//export coach_undo
func coach_undo(handle C.longlong, item *C.char) *C.char {
	return onTalk(handle, func(t *talk) error { return t.undo(C.GoString(item)) })
}

// coach_stop stops the reply that is being made.
//
//export coach_stop
func coach_stop(handle C.longlong) *C.char {
	return onTalk(handle, func(t *talk) error { t.halt(); return nil })
}

// coach_close stops the conversation's work. It stays on the phone.
//
//export coach_close
func coach_close(handle C.longlong) {
	talksMu.Lock()
	t := talks[int64(handle)]
	delete(talks, int64(handle))
	talksMu.Unlock()
	if t != nil {
		t.close()
	}
}

// coach_list is the kept conversations, newest first.
//
//export coach_list
func coach_list(dir *C.char) *C.char {
	return coachAnswer(func() (any, error) {
		return map[string]any{"ok": true, "talks": listTalks(C.GoString(dir))}, nil
	})
}

// coach_delete deletes a kept conversation.
//
//export coach_delete
func coach_delete(dir, id *C.char) *C.char {
	return coachAnswer(func() (any, error) { return okay{true}, deleteTalk(C.GoString(dir), C.GoString(id)) })
}

// coach_test_key asks Anthropic whether it takes the key, for nothing.
//
//export coach_test_key
func coach_test_key(key, model, baseURL *C.char) *C.char {
	return coachAnswer(func() (any, error) {
		return okay{true}, testKey(context.Background(), C.GoString(key), C.GoString(model), C.GoString(baseURL))
	})
}
