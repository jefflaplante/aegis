import AegisCore
import Foundation
import UserNotifications
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// Push notifications (AegisCore Push.swift; Conduit's docs/push.md). The
// gateway wakes the phone when something needs the owner and no app of
// theirs is in front. Here: the device token reaches the gateway over the
// app's own connection, every app says whether it is in front, and a tap
// on a notification asks the gateway which thread to open.
//
// iPhone and iPad register. The Mac declares push.v1 for presence only, so
// a Mac in the menu bar with no window in front does not keep the phone
// quiet.

/// Where the system's push callbacks meet the app model: the app delegate
/// hands over the token, the notification delegate a tap. Either may come
/// before the model exists or before it is connected.
@MainActor
public final class PushBridge {
    public static let shared = PushBridge()

    weak var app: AppModel?
    /// This install's APNs device token, once the system gave it.
    private(set) var token: Data?
    /// A tap waiting for a connection that speaks push.v1.
    var pendingTap: PushPayload?

    /// The app delegate's `didRegisterForRemoteNotificationsWithDeviceToken`.
    public func registered(token: Data) {
        self.token = token
        app?.pushFactsChanged()
    }

    /// The app delegate's `didFailToRegisterForRemoteNotificationsWithError`
    /// (a simulator, or a build without the entitlement).
    public func failed(_ error: Error) {
        app?.pushRegistrationFailed(error.localizedDescription)
    }

    /// The token was given up.
    func forget() { token = nil }

    /// A notification of the gateway's was tapped.
    func tapped(_ payload: PushPayload) {
        pendingTap = payload
        app?.resolvePendingTap()
    }
}

/// The install id the gateway keys this device by, kept in the Keychain
/// (this device only) so a reinstall from a backup is a new install.
enum PushInstall {
    /// Read once and held: what this process registered is what it takes
    /// back, also when the Keychain could not keep it.
    static let id: String = {
        if let saved = Keychain.read(.pushInstallID), PushInstallID.isValid(saved) { return saved }
        let made = PushInstallID.make()
        Keychain.write(.pushInstallID, made)
        return made
    }()
}

extension AppModel {
    /// Whether this connection negotiated push.v1.
    var pushNegotiated: Bool { helloBox.push && connection == .online && !demoMode }

    /// After `gateway_info`: tell the gateway where this app is, and
    /// register.
    func pushConnected() {
        PushBridge.shared.app = self
        // gateway_info can come again on one connection; register once.
        let link = gateway.map(ObjectIdentifier.init)
        guard link != pushConnection else {
            sendPushPresence()
            return
        }
        pushConnection = link
        pushRegistrar.connected()
        guard pushNegotiated else {
            pushStatus = nil
            return
        }
        observePushPresence()
        sendPushPresence()
        #if os(iOS)
        guard Self.registersForPush() else { return }
        Task { @MainActor [weak self] in
            await self?.askNotificationPermission()
            guard Self.registersForPush() else { return }
            UIApplication.shared.registerForRemoteNotifications()
            self?.pushFactsChanged()
        }
        #endif
        resolvePendingTap()
    }

    #if os(iOS)
    /// Asked once, the first time a gateway offers push: the person asked
    /// for notifications by setting it up.
    private func askNotificationPermission() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        pushAuthorized = await Self.notificationsAllowed()
    }
    #endif

    static func notificationsAllowed() async -> Bool {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    /// The token or the permission changed: register again when this
    /// connection has not been told.
    func pushFactsChanged() {
        #if os(iOS)
        guard pushNegotiated, let token = PushBridge.shared.token else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let allowed = await Self.notificationsAllowed()
            guard Self.registersForPush() else { return }
            self.pushAuthorized = allowed
            let facts = PushRegistrar.Facts(token: PushToken.hex(token), authorized: allowed)
            guard self.pushRegistrar.shouldSend(facts) else { return }
            guard let environment = PushEnvironment.from(provisioningProfile: Self.embeddedProfile()) else {
                self.pushStatus = "This build cannot receive notifications (no push entitlement)."
                return
            }
            let device = UIDevice.current
            let frame = PushRegisterOut(
                requestID: "push-\(UUID().uuidString.prefix(8))", deviceID: PushInstall.id, platform: "ios",
                topic: Bundle.main.bundleIdentifier ?? "", environment: environment, token: facts.token,
                deviceName: device.name, appVersion: Self.clientVersion, osVersion: device.systemVersion,
                authorized: allowed)
            self.pushRequests.insert(frame.requestID)
            self.sendPush(frame)
        }
        #endif
    }

    #if os(iOS)
    private static func embeddedProfile() -> Data? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") else { return nil }
        return try? Data(contentsOf: url)
    }
    #endif

    /// Not once standalone was chosen: this process still runs, and may
    /// connect again, until the app is opened again in that mode.
    static func registersForPush(defaults: UserDefaults = .standard) -> Bool {
        AppMode.current(defaults: defaults, hasServer: true) == .conduit
    }

    /// Standalone was chosen: the gateway forgets this device and the
    /// token stops working. The gateway may be out of reach; without the
    /// token its next notification fails and it forgets the device then.
    func stopPush() {
        #if os(iOS)
        if pushNegotiated {
            let frame = PushUnregisterOut(requestID: "push-\(UUID().uuidString.prefix(8))", deviceID: PushInstall.id)
            pushRequests.insert(frame.requestID)
            sendPush(frame)
        }
        PushBridge.shared.forget()
        UIApplication.shared.unregisterForRemoteNotifications()
        #endif
    }

    func pushRegistrationFailed(_ reason: String) {
        pushStatus = "This device could not get a push token: \(reason)"
    }

    /// Sends a test notification to this device (Settings).
    public func sendTestPush() {
        guard pushNegotiated else { return }
        let frame = PushTestOut(requestID: "push-\(UUID().uuidString.prefix(8))", deviceID: PushInstall.id)
        pushRequests.insert(frame.requestID)
        pushStatus = "Sending a test notification…"
        sendPush(frame)
    }

    /// What Settings shows about push on this device, nil when the gateway
    /// does not offer it.
    public var pushSettingsLine: String? {
        guard pushNegotiated else { return nil }
        if let pushStatus { return pushStatus }
        #if os(iOS)
        if pushAuthorized == false {
            return "Notifications are off for Aegis. Turn them on in the Settings app to be told when an approval or a question waits."
        }
        return PushBridge.shared.token == nil ? "Waiting for a push token from Apple." : "This iPhone is told when an approval, a question or a long reply waits and no Aegis is open."
        #else
        return "Notifications go to your iPhone; this Mac tells the gateway when you are looking at it."
        #endif
    }

    /// Whether this device can be sent a test (an iPhone that registered).
    public var pushTestAvailable: Bool {
        #if os(iOS)
        return pushNegotiated && PushBridge.shared.token != nil
        #else
        return false
        #endif
    }

    // MARK: Presence

    private var pushAppInFront: Bool {
        #if os(macOS)
        return NSApp.isActive
        #elseif os(iOS)
        return UIApplication.shared.applicationState == .active
        #else
        return true
        #endif
    }

    func sendPushPresence(active: Bool? = nil) {
        guard pushNegotiated else { return }
        sendPush(PushPresenceOut(active: active ?? pushAppInFront))
    }

    /// Follows the app coming to the front and leaving it. Installed once.
    private func observePushPresence() {
        guard pushObservers.isEmpty else { return }
        let center = NotificationCenter.default
        #if os(iOS)
        let pairs: [(Notification.Name, Bool)] = [
            (UIApplication.didBecomeActiveNotification, true), (UIApplication.willResignActiveNotification, false),
            (UIApplication.didEnterBackgroundNotification, false),
        ]
        #elseif os(macOS)
        let pairs: [(Notification.Name, Bool)] = [
            (NSApplication.didBecomeActiveNotification, true), (NSApplication.didResignActiveNotification, false),
        ]
        #else
        let pairs: [(Notification.Name, Bool)] = []
        #endif
        for (name, active) in pairs {
            pushObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.sendPushPresence(active: active) }
            })
        }
    }

    // MARK: Taps

    /// Asks the gateway what the tapped notification is about.
    func resolvePendingTap() {
        guard let tap = PushBridge.shared.pendingTap, pushNegotiated else { return }
        PushBridge.shared.pendingTap = nil
        guard !tap.nid.isEmpty else { return }
        let frame = PushResolveOut(requestID: "push-\(UUID().uuidString.prefix(8))", nid: tap.nid)
        pushRequests.insert(frame.requestID)
        sendPush(frame)
    }

    // MARK: Frames

    private func sendPush<T: Encodable & Sendable>(_ frame: T) {
        guard let gateway else { return }
        Task { try? await gateway.send(frame) }
    }

    /// push_result and push_resolved: never lines in a transcript.
    func pushTake(_ frame: Inbound) -> Bool {
        switch frame {
        case .pushResult(let result):
            guard pushRequests.remove(result.requestID) != nil else { return true }
            if result.ok, pushStatus?.hasPrefix("Sending") != true {
                pushStatus = nil // a registration went through
            } else {
                pushStatus = PushResultText.describe(result)
            }
            return true
        case .pushResolved(let resolved):
            guard pushRequests.remove(resolved.requestID) != nil else { return true }
            if resolved.found, !resolved.threadID.isEmpty, threads.contains(where: { $0.id == resolved.threadID }) {
                showSettings = false
                selectThread(resolved.threadID)
            }
            return true
        default:
            return false
        }
    }
}
