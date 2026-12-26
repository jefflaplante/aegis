package main

// What a backup file needs of the plugins: a consistent copy of each store,
// and a try-out of stores that came from a file before they replace the
// owner's. The stores are only ever opened with this one SQLite: the
// app's own, in the same process, would not see these locks.

/*
#include <stdlib.h>
*/
import "C"

import (
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"

	"github.com/jefflaplante/aegis-plugin-sdk/inproc"
	"github.com/jefflaplante/aegis-plugin-sdk/protocol"
	_ "modernc.org/sqlite"
)

var stores = []string{"fuel", "reps", "vitals"}

func storePath(root, name string) string { return filepath.Join(root, name, name+".db") }

func openStore(path string) (*sql.DB, error) {
	if _, err := os.Stat(path); err != nil {
		return nil, err
	}
	db, err := sql.Open("sqlite", "file:"+(&url.URL{Path: path}).EscapedPath()+"?_pragma=busy_timeout(5000)")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	return db, nil
}

// plugins_snapshot copies the open stores to <dest>/<name>/<name>.db, each
// as one transaction saw it, without its log files.
//
//export plugins_snapshot
func plugins_snapshot(dest *C.char) *C.char {
	to := C.GoString(dest)
	return answer(func(*inproc.Host) (any, error) {
		hostMu.Lock()
		root := hostRoot
		hostMu.Unlock()
		if err := snapshot(root, to); err != nil {
			return nil, err
		}
		counts, err := countStores(to)
		return map[string]any{"ok": true, "counts": counts}, err
	})
}

func snapshot(root, dest string) error {
	for _, name := range stores {
		out := storePath(dest, name)
		if err := os.MkdirAll(filepath.Dir(out), 0o700); err != nil {
			return err
		}
		db, err := openStore(storePath(root, name))
		if err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}
		_, err = db.Exec("VACUUM INTO ?", out)
		if err = errors.Join(err, db.Close()); err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}
	}
	return nil
}

// plugins_counts is how many rows each table of the open stores has.
//
//export plugins_counts
func plugins_counts() *C.char {
	return answer(func(*inproc.Host) (any, error) {
		hostMu.Lock()
		root := hostRoot
		hostMu.Unlock()
		counts, err := countStores(root)
		return map[string]any{"ok": true, "counts": counts}, err
	})
}

// plugins_check tries the stores under data_root, which are not the open
// ones: each must be whole, and the plugins must open it (bringing an older
// one up to date) and answer. Nothing is left open.
//
//export plugins_check
func plugins_check(dataRoot, foodsDB *C.char) *C.char {
	root, foods := C.GoString(dataRoot), C.GoString(foodsDB)
	return C.CString(string(answerJSON(func() (any, error) {
		if err := check(root, foods); err != nil {
			return nil, err
		}
		counts, err := countStores(root)
		return map[string]any{"ok": true, "counts": counts}, err
	})))
}

func check(root, foods string) error {
	for _, name := range stores {
		if err := whole(storePath(root, name)); err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}
	}
	h, err := openHost(root, foods)
	if err != nil {
		return err
	}
	defer h.Close()
	for _, name := range stores {
		res, err := h.Call(name, "status", nil, protocol.CallContext{Origin: protocol.OriginTap, Principal: protocol.PrincipalOwner})
		if err != nil {
			return fmt.Errorf("%s: %w", name, err)
		}
		if !res.OK {
			return fmt.Errorf("%s: %s", name, res.Error)
		}
	}
	return nil
}

func whole(path string) error {
	db, err := openStore(path)
	if err != nil {
		return err
	}
	defer db.Close()
	var said string
	if err := db.QueryRow("PRAGMA integrity_check(1)").Scan(&said); err != nil {
		return err
	}
	if said != "ok" {
		return errors.New("the store is damaged: " + said)
	}
	// An empty file is a valid database, and not a store.
	var n int
	if err := db.QueryRow("SELECT count(*) FROM schema_migrations").Scan(&n); err != nil || n == 0 {
		return errors.New("this is not one of the stores")
	}
	return nil
}

func countStores(root string) (map[string]map[string]int, error) {
	out := map[string]map[string]int{}
	for _, name := range stores {
		counts, err := countTables(storePath(root, name))
		if err != nil {
			return nil, fmt.Errorf("%s: %w", name, err)
		}
		out[name] = counts
	}
	return out, nil
}

func countTables(path string) (map[string]int, error) {
	db, err := openStore(path)
	if err != nil {
		return nil, err
	}
	defer db.Close()
	rows, err := db.Query("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND sql NOT LIKE 'CREATE VIRTUAL%'")
	if err != nil {
		return nil, err
	}
	var tables []string
	for rows.Next() {
		var t string
		if err := rows.Scan(&t); err != nil {
			rows.Close()
			return nil, err
		}
		tables = append(tables, t)
	}
	if err := errors.Join(rows.Err(), rows.Close()); err != nil {
		return nil, err
	}
	out := map[string]int{}
	for _, t := range tables {
		var n int
		if err := db.QueryRow(`SELECT count(*) FROM "` + t + `"`).Scan(&n); err != nil {
			return nil, err
		}
		out[t] = n
	}
	return out, nil
}
