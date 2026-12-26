#ifndef AEGIS_PLUGINS_C_H
#define AEGIS_PLUGINS_C_H

/// The plugins (fuel, reps, vitals) inside the app. They are Go, built into
/// the same archive as the tailnet (Packages/AegisKit/Go) and exported from
/// TailscaleKit.framework, which is why this module links only where that
/// framework is. Swift calls them through AegisPlugins.LocalPluginHost.
///
/// Every char * returned is JSON (or, from plugins_open, a sentence) that
/// the caller frees with plugin_free. A call blocks until it is answered:
/// never call one on the main thread.

/// Opens each plugin's store in <data_root>/<name>. foods_db is the
/// read-only foods.db in the app's bundle, or "". NULL on success, else the
/// reason. Again after success: a no-op.
char *plugins_open(const char *data_root, const char *foods_db);

/// Closes the stores.
void plugins_close(void);

/// A plugin's manifest, or {"ok": false, "error": ...}.
char *plugin_manifest(const char *name);

/// Runs a tool. ctx_json is a CallContext, args_json the arguments (NULL or
/// "" for none). The answer is a CallResult.
char *plugin_call(const char *name, const char *tool, const char *ctx_json, const char *args_json);

/// Draws a view. req_json is a ViewRequest. The answer is a ViewResult.
char *plugin_view(const char *name, const char *view, const char *req_json);

/// Frees an answer.
void plugin_free(char *p);

#endif
