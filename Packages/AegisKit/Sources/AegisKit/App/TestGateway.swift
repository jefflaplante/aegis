import Foundation

/// A gateway on this machine to test a build against, given at launch:
///
///     AEGIS_TEST_TOKEN=<token> Aegis --test-gateway=http://localhost:18990
///
/// A test bundle takes no arguments, so there the address is
/// AEGIS_TEST_GATEWAY.
///
/// With both set, the app talks to that gateway with that token and
/// nothing else: the saved settings are neither read nor written and the
/// Keychain is not touched, so a test run can never change or use the
/// address and token the app is really set up with. Only a loopback
/// address is taken, since the token goes over plain HTTP; anything else
/// is ignored and the app starts as usual.
public struct TestGateway: Equatable, Sendable {
    public var baseURL: String
    public var token: String
    /// Nil: dialled directly. Otherwise the loopback address stands in for
    /// the tailnet one, to try the local network route (RouteResolver)
    /// without a tailnet.
    public var lan: LAN?

    public struct LAN: Equatable, Sendable {
        public var allowsPlain = false
        /// The address on the local network, when not the gateway's own.
        public var address = ""
    }

    /// `tls` or `plain`.
    public static let lanVariable = "AEGIS_TEST_LAN"
    public static let lanAddressVariable = "AEGIS_TEST_LAN_ADDRESS"
    public static let flag = "--test-gateway="
    public static let tokenVariable = "AEGIS_TEST_TOKEN"
    public static let addressVariable = "AEGIS_TEST_GATEWAY"

    /// What this process was launched with, read once.
    public static let current = parse(
        arguments: ProcessInfo.processInfo.arguments, environment: ProcessInfo.processInfo.environment)

    public static func parse(arguments: [String], environment: [String: String]) -> TestGateway? {
        let argument = arguments.first { $0.hasPrefix(flag) }.map { String($0.dropFirst(flag.count)) }
        guard let address = argument ?? environment[addressVariable] else { return nil }
        let token = (environment[tokenVariable] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), ["localhost", "127.0.0.1", "::1"].contains(host)
        else { return nil }
        var lan: LAN?
        if let mode = environment[lanVariable], ["tls", "plain"].contains(mode) {
            lan = LAN(allowsPlain: mode == "plain", address: environment[lanAddressVariable] ?? "")
        }
        return TestGateway(baseURL: address, token: token, lan: lan)
    }

    /// The settings a test run starts from: defaults, with the test
    /// gateway dialled directly.
    public var settings: AppSettings {
        var settings = AppSettings()
        settings.endpoint = Endpoint(baseURL: baseURL, useTailnet: lan != nil)
        settings.endpoint.allowPlainLAN = lan?.allowsPlain ?? false
        settings.endpoint.lanAddress = lan?.address ?? ""
        return settings
    }
}
