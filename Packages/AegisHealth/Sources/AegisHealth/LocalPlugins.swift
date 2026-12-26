import Foundation
#if canImport(AegisPlugins)
import AegisPlugins
#endif

/// The plugins in this process, as LocalSurface reaches them: protocol-1
/// JSON in and out. `LocalPluginHost` (AegisPlugins) is the real one; a
/// test hands in its own.
public protocol LocalPlugins: AnyObject, Sendable {
    /// One tool call. `context` is the call's CallContext as JSON.
    func call(_ plugin: String, _ tool: String, context: Data, args: Data) async throws -> Data
    /// One view: `request` is the ViewRequest as JSON.
    func view(_ plugin: String, _ view: String, request: Data) async throws -> Data
}

#if canImport(AegisPlugins)
extension LocalPluginHost: LocalPlugins {
    public func call(_ plugin: String, _ tool: String, context: Data, args: Data) async throws -> Data {
        let ctx = (try? JSONSerialization.jsonObject(with: context)) as? [String: Any] ?? [:]
        return try await call(plugin, tool, context: ctx, args: args)
    }
}
#endif
