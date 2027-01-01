#ifndef AEGIS_PLUGINS_C_H
#define AEGIS_PLUGINS_C_H

/// The plugins (fuel, reps, vitals) inside Aegis Health. They are Go, built
/// from Packages/AegisHealth/Go into a static library (`make plugins`), the
/// only Go in the app. Swift calls them through AegisPlugins.LocalPluginHost.
///
/// Every char * returned is JSON (or, from plugins_open, a sentence) that
/// the caller frees with plugin_free. A call blocks until it is answered:
/// never call one on the main thread.

/// Opens each plugin's store in <data_root>/<name>. foods_db is the
/// read-only foods.db in the app's bundle, or "". NULL on success, else the
/// reason. Again after success: a no-op.
char *plugins_open(const char *data_root, const char *foods_db);

/// The phone's time zone, by name, with its seconds from UTC for a name Go
/// does not know. Before plugins_open, and when the zone changes.
void plugins_set_zone(const char *name, int offset);

/// Closes the stores.
void plugins_close(void);

/// A plugin's manifest, or {"ok": false, "error": ...}.
char *plugin_manifest(const char *name);

/// Runs a tool. ctx_json is a CallContext, args_json the arguments (NULL or
/// "" for none). The answer is a CallResult.
char *plugin_call(const char *name, const char *tool, const char *ctx_json, const char *args_json);

/// Draws a view. req_json is a ViewRequest. The answer is a ViewResult.
char *plugin_view(const char *name, const char *view, const char *req_json);

/// Copies each open store, as one transaction saw it, to
/// <dest>/<name>/<name>.db. {"ok": true, "counts": {store: {table: rows}}}.
char *plugins_snapshot(const char *dest);

/// The rows in each table of the open stores, as plugins_snapshot has them.
char *plugins_counts(void);

/// Tries stores that are not the open ones: whole, and the plugins open
/// them (an older one is brought up to date) and answer. Leaves nothing
/// open. The answer is as plugins_snapshot's.
char *plugins_check(const char *data_root, const char *foods_db);

/// The coach: conversations about the data in the open stores, on the
/// owner's own Anthropic key. Only coach_send and coach_test_key reach
/// Anthropic. Each answer is JSON, {"ok": false, "error": ...} for a failure.

/// Opens a conversation, or begins one when id is "": {dir, id, model, key,
/// base_url, client}. client is the folder of the one client a trainer's
/// conversation is about, or "". The answer has its handle, items, used and
/// state.
char *coach_open(const char *request);

/// Gives a client's conversation what the app has of them: {name, about,
/// tz, records}. Comes before each message.
char *coach_client(long long handle, const char *data);

/// Sends a message; "" goes on with a turn that broke off. photo is a JPEG
/// in base64 to go with it, or "". now is the date and time as the phone
/// shows them.
char *coach_send(long long handle, const char *text, const char *photo, const char *now);

/// The next event, waiting up to wait_ms for it ({"type": "none"}).
char *coach_next(long long handle, int wait_ms);

/// Answers a card.
char *coach_decide(long long handle, const char *item, int accept);

/// Takes back a routine change.
char *coach_undo(long long handle, const char *item);

/// Stops the reply that is being made, and waits for it to end.
char *coach_stop(long long handle);

/// Ends a conversation's work. It stays on the phone.
void coach_close(long long handle);

/// The kept conversations, newest first; deleting one.
char *coach_list(const char *dir);
char *coach_delete(const char *dir, const char *id);

/// Whether Anthropic takes the key. Costs nothing.
char *coach_test_key(const char *key, const char *model, const char *base_url);

/// Frees an answer.
void plugin_free(char *p);

#endif
