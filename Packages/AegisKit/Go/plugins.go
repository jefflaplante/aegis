package main

// The plugins inside the app: fuel, reps and vitals, linked into the same
// Go archive as libtailscale (one Go runtime per process) and called from
// Swift through these exports. Every answer is a C string of JSON that
// the caller frees with plugin_free. Nothing here runs on its own: no
// goroutine is started until Swift calls, and a call returns when it is
// done.
//
// The JSON is protocol 1's, as Conduit sends and reads it: a CallContext
// and arguments in, a CallResult or a ViewResult out. A failure the caller
// can show (no such plugin, bad JSON, a panic inside a plugin) is the
// result {"ok": false, "error": ...}; nothing here ends the process.

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"errors"
	"fmt"
	"path/filepath"
	"runtime/debug"
	"strings"
	"sync"
	"unsafe"

	"github.com/jefflaplante/aegis-plugin-sdk/inproc"
	"github.com/jefflaplante/aegis-plugin-sdk/protocol"
	fuel "github.com/jefflaplante/fuel/embed"
	reps "github.com/jefflaplante/reps/embed"
	vitals "github.com/jefflaplante/vitals/embed"
)

// memoryLimit is the soft limit of the Go heap of the whole process
// (plugins and tailnet together), set when the plugins open. The runtime
// collects harder as it nears it; it never refuses memory.
const memoryLimit = 48 << 20

// mergeLimit is that limit while a merge call runs, on the owner's own
// tap with the app in front. A merge holds both stores' records at once:
// at two years of data it needs about 90 MB, and under the usual limit
// the collector took three quarters of its time.
const mergeLimit = 160 << 20

var merging struct {
	sync.Mutex
	calls int
}

// roomToMerge raises the limit until the returned func is called.
func roomToMerge() func() {
	merging.Lock()
	defer merging.Unlock()
	merging.calls++
	debug.SetMemoryLimit(mergeLimit)
	return func() {
		merging.Lock()
		defer merging.Unlock()
		if merging.calls--; merging.calls == 0 {
			debug.SetMemoryLimit(memoryLimit)
		}
	}
}

var (
	hostMu sync.Mutex
	host   *inproc.Host
)

// plugins_open registers the plugins, each with its store in
// <data_root>/<name>, and opens the stores. foods_db is the read-only
// foods.db in the app's bundle, or empty. It returns NULL, or the reason
// it failed (free it with plugin_free). Calling it again is a no-op.
//
//export plugins_open
func plugins_open(dataRoot, foodsDB *C.char) (out *C.char) {
	defer func() {
		if r := recover(); r != nil {
			out = C.CString(fmt.Sprintf("the plugins failed to open: %v", r))
		}
	}()
	root := C.GoString(dataRoot)
	if root == "" {
		return C.CString("no data directory")
	}
	hostMu.Lock()
	defer hostMu.Unlock()
	if host != nil {
		return nil
	}
	debug.SetMemoryLimit(memoryLimit)
	h, err := openHost(root, C.GoString(foodsDB))
	if err != nil {
		return C.CString(err.Error())
	}
	host = h
	return nil
}

// openHost registers the plugins with their stores under root.
func openHost(root, foodsDB string) (*inproc.Host, error) {
	h := inproc.New()
	dir := func(name string) string { return filepath.Join(root, name) }
	err := errors.Join(
		h.Register(fuel.New(dir("fuel"), fuel.Options{Version: version("fuel"), RefPath: foodsDB}), dir("fuel")),
		h.Register(reps.New(dir("reps"), reps.Options{Version: version("reps")}), dir("reps")),
		h.Register(vitals.New(dir("vitals"), vitals.Options{Version: version("vitals")}), dir("vitals")),
	)
	if err != nil {
		h.Close()
		return nil, err
	}
	return h, nil
}

// plugins_close closes the stores. A call after it fails until
// plugins_open runs again.
//
//export plugins_close
func plugins_close() {
	hostMu.Lock()
	h := host
	host = nil
	hostMu.Unlock()
	if h != nil {
		h.Close()
	}
}

// plugin_manifest is a plugin's manifest.
//
//export plugin_manifest
func plugin_manifest(name *C.char) *C.char {
	return answer(func(h *inproc.Host) (any, error) {
		m, ok := h.Manifest(C.GoString(name))
		if !ok {
			return nil, fmt.Errorf("no plugin %q", C.GoString(name))
		}
		return m, nil
	})
}

// plugin_call runs one tool: ctx_json is a CallContext, args_json the
// arguments (NULL or "" for none). The answer is a CallResult.
//
//export plugin_call
func plugin_call(name, tool, ctxJSON, argsJSON *C.char) *C.char {
	return answer(func(h *inproc.Host) (any, error) {
		var cc protocol.CallContext
		if s := C.GoString(ctxJSON); s != "" {
			if err := json.Unmarshal([]byte(s), &cc); err != nil {
				return nil, fmt.Errorf("the call's context is not JSON: %w", err)
			}
		}
		var args json.RawMessage
		if s := C.GoString(argsJSON); s != "" {
			if !json.Valid([]byte(s)) {
				return nil, errors.New("the call's arguments are not JSON")
			}
			args = json.RawMessage(s)
		}
		if strings.HasPrefix(C.GoString(tool), "merge_") {
			defer roomToMerge()()
		}
		return h.Call(C.GoString(name), C.GoString(tool), args, cc)
	})
}

// plugin_view draws a view: req_json is a ViewRequest (its view is set
// here from view). The answer is a ViewResult.
//
//export plugin_view
func plugin_view(name, view, reqJSON *C.char) *C.char {
	return answer(func(h *inproc.Host) (any, error) {
		var req protocol.ViewRequest
		if s := C.GoString(reqJSON); s != "" {
			if err := json.Unmarshal([]byte(s), &req); err != nil {
				return nil, fmt.Errorf("the view request is not JSON: %w", err)
			}
		}
		req.View = C.GoString(view)
		return h.View(C.GoString(name), req)
	})
}

// plugin_free frees an answer.
//
//export plugin_free
func plugin_free(p *C.char) {
	C.free(unsafe.Pointer(p))
}

// answer runs fn on the open host and writes its result, or the failure,
// as JSON.
func answer(fn func(h *inproc.Host) (any, error)) *C.char {
	return C.CString(string(answerJSON(func() (any, error) {
		hostMu.Lock()
		h := host
		hostMu.Unlock()
		if h == nil {
			return nil, errors.New("the plugins are not open")
		}
		return fn(h)
	})))
}

// answerJSON is fn's result as JSON, or {"ok": false, "error": ...} for
// an error or a panic.
func answerJSON(fn func() (any, error)) (out []byte) {
	defer func() {
		if r := recover(); r != nil {
			out = failure(fmt.Errorf("the plugin call panicked: %v", r))
		}
	}()
	v, err := fn()
	if err != nil {
		return failure(err)
	}
	b, err := json.Marshal(v)
	if err != nil {
		return failure(err)
	}
	return b
}

func failure(err error) []byte {
	b, _ := json.Marshal(map[string]any{"ok": false, "error": err.Error()})
	return b
}

// version is a plugin module's version as this archive was built with it.
func version(name string) string {
	info, ok := debug.ReadBuildInfo()
	if !ok {
		return "dev"
	}
	for _, m := range info.Deps {
		if m.Path == "github.com/jefflaplante/"+name {
			if m.Replace != nil {
				return m.Replace.Version
			}
			return m.Version
		}
	}
	return "dev"
}
