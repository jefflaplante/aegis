import AegisCore
import CryptoKit
import Foundation
import SwiftUI

/// What the current connection's `client_hello` declared, readable from the
/// connection's greeting (which runs off the main actor).
final class HelloBox: @unchecked Sendable {
    private let lock = NSLock()
    private var signature: HelloSignature?

    private var liveDeclared = false
    private var pushDeclared = false
    private var focusDeclared = false

    var value: HelloSignature? {
        get { lock.lock(); defer { lock.unlock() }; return signature }
        set { lock.lock(); signature = newValue; lock.unlock() }
    }

    /// The hello asked for push.v1.
    var push: Bool {
        get { lock.lock(); defer { lock.unlock() }; return pushDeclared }
        set { lock.lock(); pushDeclared = newValue; lock.unlock() }
    }

    /// The hello asked for focus.v1.
    var focus: Bool {
        get { lock.lock(); defer { lock.unlock() }; return focusDeclared }
        set { lock.lock(); focusDeclared = newValue; lock.unlock() }
    }

    /// The hello asked for threads.live.v1.
    var live: Bool {
        get { lock.lock(); defer { lock.unlock() }; return liveDeclared }
        set { lock.lock(); liveDeclared = newValue; lock.unlock() }
    }
}

/// State kept per identity (`IdentityScope` in AegisCore): one gateway
/// address with one token. The identity is a digest of both, so the token
/// cannot be read back from the defaults. Another token or gateway loads
/// its own threads, sessions, cached home screen, tile arrangement, hidden
/// shared tiles and last known access; switching back restores the first.
/// Transcripts, images, saved views, the household and device state are
/// held in memory only and are dropped on every switch.
extension AppModel {
    /// The last `MemberAccess` a gateway gave this identity (a member's
    /// only), applied at launch until `gateway_info` arrives.
    nonisolated static let accessKey = "aegis.access.v1"

    /// Every per-identity default, by its base key. The state saved before
    /// identities existed is moved under the first identity once.
    static var identityBases: [String] {
        [threadsDefaultsKey, sessionDefaultsKey, homeCacheKey, homePagesCacheKey, homeDismissedKey, homeAddedKey,
         homeCollapsedKey, homeOrderKey, homePageKey, sharedTileHidesKey, accessKey, threadSyncFlagsKey]
    }

    /// The identity of a gateway address and token: 16 hex digits of a
    /// SHA-256 over both. `none` without a token.
    nonisolated static func identityDigest(endpoint: URL?, token: String?) -> String {
        let token = (token ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return IdentityScope.none }
        let digest = SHA256.hash(data: Data(((endpoint?.absoluteString ?? "") + "\n" + token).utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// What follows the owner to a new identity of the owner's (a rotated
    /// token, a new address for the gateway): threads and their sessions,
    /// the cached home screen and its arrangement. Not hidden shared tiles
    /// or the saved access, which are a member's.
    static var ownerCarriedBases: [String] {
        [threadsDefaultsKey, sessionDefaultsKey, homeCacheKey, homePagesCacheKey, homeDismissedKey, homeAddedKey,
         homeCollapsedKey, homeOrderKey, homePageKey]
    }

    /// The gateway said who this identity is (`gateway_info`, every time).
    /// For the owner: if the device's last owner identity was another one
    /// and this identity has no thread list of its own, the owner's state
    /// is copied here and loaded, and the app connects again so the hello
    /// names the restored session. Then this becomes the last owner
    /// identity. A member's identity changes nothing here. Returns whether
    /// it reconnects.
    @discardableResult
    func carryOwnerState(isMember: Bool) -> Bool {
        guard !demoMode, !isMember, identity != IdentityScope.none else { return false }
        let defaults = UserDefaults.standard
        let last = defaults.string(forKey: OwnerCarryOver.lastOwnerKey)
        let hasOwn = defaults.object(forKey: scoped(Self.threadsDefaultsKey)) != nil
        defaults.set(identity, forKey: OwnerCarryOver.lastOwnerKey)
        guard let last, OwnerCarryOver.shouldAdopt(
            lastOwner: last, identity: identity, isMember: isMember, hasOwnState: hasOwn) else { return false }
        OwnerCarryOver.copy(defaults, bases: Self.ownerCarriedBases, from: last, to: identity)
        // The cached home screen is a file of its own (AppModel+HomeCache).
        homeCache.carry(from: last, to: identity)
        loadIdentityState()
        // Sessions of another gateway install are refused (`forbidden`
        // with the key) and the thread starts a new one, as for any
        // session the gateway no longer has.
        Task { @MainActor [weak self] in self?.connect() }
        return true
    }

    /// The defaults key for `base` under the loaded identity.
    func scoped(_ base: String) -> String {
        IdentityScope.key(base, identity: identity)
    }

    /// Settings were saved with another address or token: if that is
    /// another identity, its state replaces this one's.
    func switchIdentityIfNeeded() {
        let next = Self.identityDigest(endpoint: settings.endpoint.normalizedBase, token: Keychain.read(.gatewayToken))
        guard next != identity else { return }
        disconnect()
        forgetTaps()
        identity = next
        IdentityScope.migrateOnce(UserDefaults.standard, bases: Self.identityBases, identity: identity)
        loadIdentityState()
    }

    /// Forgets what was tapped and not yet answered. A plugin's tile has the
    /// same id for everyone, so a swipe the next person's gateway snapshot
    /// made this device send again would act on their records.
    func forgetTaps() {
        listOutbox = ListOutbox()
        pluginButtons = PluginButtons()
        sliderQueue = [:]
        openSheet = nil
    }

    /// Loads everything kept for the identity and forgets everything held
    /// in memory for the previous one.
    func loadIdentityState() {
        let defaults = UserDefaults.standard
        // Threads (titles and sessions; transcripts are not kept). The
        // main thread's session used to be saved by itself.
        var restored = Self.loadThreads(key: scoped(Self.threadsDefaultsKey))
        if restored.isEmpty {
            restored = [ThreadSummary(
                id: Threads.mainID, title: Threads.mainTitle,
                sessionKey: defaults.string(forKey: scoped(Self.sessionDefaultsKey)))]
        }
        threads = restored.map {
            var thread = Conversation(id: $0.id, title: $0.title, sessionKey: $0.sessionKey)
            thread.stopOnDisconnect = $0.stopOnDisconnect == true
            return thread
        }
        activeThreadID = Threads.mainID
        scopeThreadID = Threads.mainID
        openSubAgent = nil
        requestOwners = [:]
        requestOrder = []
        sessionBox.value = restored.first { $0.id == Threads.mainID }?.sessionKey
        canvasPresented = false
        pendingAttachments.removeAll()
        mediaStore.forget()

        // The arrangement of the home screen on this device.
        homeDismissedBuiltIns = Set(defaults.stringArray(forKey: scoped(Self.homeDismissedKey)) ?? [])
        homeAddedTiles = Set(defaults.stringArray(forKey: scoped(Self.homeAddedKey)) ?? [])
        homeCollapsed = Set(defaults.stringArray(forKey: scoped(Self.homeCollapsedKey)) ?? [])
        homeOrder = defaults.stringArray(forKey: scoped(Self.homeOrderKey)) ?? []
        homePageID = defaults.string(forKey: scoped(Self.homePageKey))
        sharedTileHides = SharedTileHides(
            hidden: defaults.dictionary(forKey: scoped(Self.sharedTileHidesKey)) as? [String: String] ?? [:])
        homeClosing = []
        homeAwaiting = []
        homeUndo = nil
        homeMoves = HomeMoves()
        homeReorders = HomeReorders()
        homePageResync = HomePageResync()

        // Who this identity was last time: a member's cached home is drawn
        // with member rules, and no owner control shows, until the gateway
        // says otherwise. Nothing saved: the owner.
        memberAccess = defaults.data(forKey: scoped(Self.accessKey))
            .flatMap { try? JSONDecoder().decode(MemberAccess.self, from: $0) } ?? .owner

        // The last home screen this identity saw, until the gateway sends
        // the current one; each tile says how old it is.
        home = cachedHome(showing: memberAccess.homeScreen)

        savedViews.reset()
        household.reset()
        relayInbox.reset()
        householdOpen = false
        tileNotices = [:]
        resetEntityStore()
        // Whether this identity's gateway keeps its threads (a new owner
        // identity offers its threads again: adopting is harmless).
        loadThreadSync()
        applyPersonalAccess()
    }

    /// Keeps a member's access for the next launch; the owner's is the
    /// default and is not kept.
    func saveAccess() {
        let key = scoped(Self.accessKey)
        if memberAccess.isMember, let data = try? JSONEncoder().encode(memberAccess) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Forgets the home screen and its cached copy: this connection has
    /// none (a household member without a home screen).
    func clearHome() {
        home.reset()
        homeMoves = HomeMoves()
        homeReorders = HomeReorders()
        homePageResync = HomePageResync()
        clearHomeCache()
        UserDefaults.standard.removeObject(forKey: scoped(Self.homeCacheKey))
        UserDefaults.standard.removeObject(forKey: scoped(Self.homePagesCacheKey))
    }
}
