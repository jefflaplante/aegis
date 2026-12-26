package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/jefflaplante/aegis-plugin-sdk/protocol"
)

func TestSnapshotOfOpenStoresIsWholeAndEqual(t *testing.T) {
	root, dest := t.TempDir(), t.TempDir()
	h, err := openHost(root, "")
	if err != nil {
		t.Fatal(err)
	}
	defer h.Close()
	res, err := h.Call("fuel", "log", json.RawMessage(`{"name":"Oats","kcal":300,"protein":10}`),
		protocol.CallContext{Origin: protocol.OriginTap, Principal: protocol.PrincipalOwner})
	if err != nil || !res.OK {
		t.Fatalf("log: %+v %v", res, err)
	}
	if err := snapshot(root, dest); err != nil {
		t.Fatal(err)
	}
	have, err := countStores(root)
	if err != nil {
		t.Fatal(err)
	}
	if have["fuel"]["entries"] != 1 {
		t.Fatalf("one entry was logged: %v", have["fuel"])
	}
	if err := check(dest, ""); err != nil {
		t.Fatal(err)
	}
	copied, err := countStores(dest)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(have, copied) {
		t.Errorf("the copy counts %v, the stores %v", copied, have)
	}
	// The open stores still take writes after both.
	if res, err := h.Call("fuel", "log", json.RawMessage(`{"name":"Milk","kcal":90}`),
		protocol.CallContext{Origin: protocol.OriginTap, Principal: protocol.PrincipalOwner}); err != nil || !res.OK {
		t.Fatalf("log after: %+v %v", res, err)
	}
}

func TestCheckRefusesWhatIsNoStore(t *testing.T) {
	good := t.TempDir()
	h, err := openHost(good, "")
	if err != nil {
		t.Fatal(err)
	}
	h.Close()
	for what, spoil := range map[string]func(path string) error{
		"missing":   os.Remove,
		"empty":     func(p string) error { return os.WriteFile(p, nil, 0o600) },
		"truncated": func(p string) error { return os.Truncate(p, 6000) },
		"noise":     func(p string) error { return os.WriteFile(p, []byte(strings.Repeat("noise", 4000)), 0o600) },
		"newer": func(p string) error {
			db, err := openStore(p)
			if err != nil {
				return err
			}
			defer db.Close()
			_, err = db.Exec("INSERT INTO schema_migrations (version, applied_at) VALUES (9999, '')")
			return err
		},
	} {
		root := t.TempDir()
		if err := os.CopyFS(root, os.DirFS(good)); err != nil {
			t.Fatal(err)
		}
		if err := spoil(filepath.Join(root, "reps", "reps.db")); err != nil {
			t.Fatalf("%s: %v", what, err)
		}
		if err := check(root, ""); err == nil {
			t.Errorf("a %s store passed", what)
		} else {
			t.Logf("%s: %v", what, err)
		}
	}
}
