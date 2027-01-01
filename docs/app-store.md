# App Store submission

What the two apps need for App Review, and what to paste where: Aegis
Assistant first, then [Aegis Health](#aegis-health). The full
readiness review (2026-12-18) is a separate document; this file holds what
stays true between submissions.

## Aegis Assistant

### In the repository

- Privacy manifests: `Apps/{iOS,macOS,watchOS,iOSWidgets}/PrivacyInfo.xcprivacy`
  (no tracking, no collected data, required-reason APIs: UserDefaults
  CA92.1, file timestamps C617.1, system boot time 35F9.1 where
  `ProcessInfo.systemUptime` is used). TailscaleKit gets
  `scripts/TailscaleKit-PrivacyInfo.xcprivacy`, copied into each slice by
  `scripts/build-tailscalekit.sh`; rebuild the framework once after
  pulling this. Before each submission, archive and run Organizer >
  Generate Privacy Report: anything it lists that a manifest does not
  declare must be added.
- Privacy policy: `site/privacy.html`, published with the site at
  https://code.jefflaplante.com/aegis/privacy.html and opened from
  Config > Privacy (`AegisPrivacy.policyURL`). Change the page and
  `AegisPrivacy.summary` together.
- Health sync asks once, before the first upload, where the data goes
  (`HealthSyncView.consentMessage`), as guidelines 5.1.2(i) and 5.1.3 want.
- The policy page has a section for each app; this app's is the first.
- Reviewer access: on first launch Config opens with **Try the demo**
  (invented content, nothing sent).

### App Store Connect

Decided by Jeff on 2026-12-18, the store name on 2026-12-25.

**Name and category.** Store name "Aegis Assistant" (the home-screen
name stays Aegis). Category Productivity.

**App Privacy.** "Data Not Collected": the developer receives nothing,
and data sent to a server the user runs is not collection by the developer.
The one third party is the tailnet's control server (Tailscale by default),
only when the user switches the tailnet on; the privacy policy names it.
Revisit this if Aegis ever sends anything to a server Jeff runs.

**Privacy policy URL.** https://code.jefflaplante.com/aegis/privacy.html
(check that the Pages site serves it over https).

**Export compliance.** TailscaleKit brings WireGuard and TLS of its own,
which is encryption beyond the operating system's: standard algorithms in a
mass-market app, which is exempt. `ITSAppUsesNonExemptEncryption` is false
in `project.yml` (iPhone, widget, watch), so builds do not stop to ask. If
App Store Connect's questionnaire is ever answered by hand: uses encryption,
not proprietary, standard algorithms; for France, a declaration may be
needed (or leave France out).

**Privacy contact.** GitHub issues (in the policy). No review gateway: the
demo covers review.

**Review notes** (paste and fill in):

> Aegis is the client for Conduit, an assistant server the user runs
> themselves (like the Home Assistant or Plex apps for their servers).
> Without a server, tap **Try the demo** on the first screen (Config) to
> see every feature with invented content; nothing is sent anywhere.
> [If a review gateway is up: Address https://…, access token conduit_v1_…]
>
> Tiles, pages and HTML on the home screen are drawn from data the user's
> own server sends. No native code is downloaded; HTML runs in WKWebView
> with no network access and no bridge to the app.
>
> The Mac app's network server entitlement is for the embedded tailnet
> node, which listens on loopback for this app only.
>
> Health: read only for the categories the user switches on, sent only to
> the user's own server after a one-time explanation; written only for the
> food log, only when the user switches that on.
>
> Household members on the same server can share notes and send each other
> short messages (Relay); members are invited by the server's owner, and
> each can mute another.

### TestFlight

Once:

1. In App Store Connect > Apps > + > New App: platform iOS, name
   "Aegis Assistant", the bundle identifier `<your iOS prefix>.ios` (the prefix is in
   `project.local.yml`), any SKU. The identifier is offered there once a
   signed build has registered it (`make ios-build`). This needs the
   Account Holder, an Admin or an App Manager, and the latest agreement
   signed under Business.
2. After the first upload, TestFlight > Internal Testing > + makes a group.
   With automatic distribution on, every later build reaches it by itself.

Every build, from a clean checkout of main on the Mac (`make testflight`
refuses any other commit):

```bash
make testflight        # archive, check the tailnet is inside, sign, upload
make ios-ipa           # the same without uploading: the .ipa stays in build-ios/testflight
```

- Signing is Xcode's own sign-in (Settings > Accounts), which makes the
  distribution certificate and profiles itself. A shell that cannot reach
  that sign-in (ssh, a background session) passes an App Store Connect API
  key: `ASC_KEY_PATH`, `ASC_KEY_ID`, `ASC_ISSUER_ID`. The App Manager role
  is enough, because the app is then signed with the Apple
  Distribution certificate in the keychain (add it once in Xcode > Settings >
  Accounts > Manage Certificates) and not with Apple's cloud certificate,
  which needs an Admin key.
- The version is the newest release tag and the build number the commit
  count. App Store Connect takes a build number once per version: to send
  the same commit again, set `BUILD_NUMBER` higher.
- Internal testers (up to 100, all users of the App Store Connect team) get
  a build without review. External testers (up to 10,000) wait for Beta App
  Review of the first build, which uses the review notes above. A build
  stops working after 90 days.
- A TestFlight build replaces one installed by `make ios-install`, because
  both have the same bundle identifier.
- Push tokens from TestFlight are for Apple's production service, those from
  `make ios-install` for its sandbox.

### Mac

Decided (Jeff, 2026-12-18): iPhone, iPad and Watch go through the App
Store; the Mac app stays Developer ID (notarized, `make release`), so it
needs no App Review. Its `com.apple.security.cs.disable-library-validation`
and sandbox setup stay as they are.

## Aegis Health

A separate app for iPhone and Apple Watch: the training, food and health
log with its data on the phone. It shares no data with Aegis Assistant.
Registered in App Store Connect; not submitted yet.

### In the repository

- Bundle identifiers `<your iOS prefix>.health`, `.health.widgets`,
  `.health.preview` and `.health.watchkitapp`; App Group `group.<your iOS prefix>.health`;
  URL scheme `aegishealth`; the backup file's type
  `<your iOS prefix>.health.backup` (`.aegishealth`).
- `make health-sim` (simulator), `make health-unsigned` (device, unsigned,
  registers nothing) and `make health-build` (signed). **The first signed
  build registers the identifiers, the App Group and the HealthKit
  capability** with the developer account.
- Privacy manifests in `Apps/Health/{iOS,Widgets,Watch}`.
- Privacy policy: the Aegis Health section of `site/privacy.html`
  (https://code.jefflaplante.com/aegis/privacy.html#aegis-health), opened
  from Settings > Privacy. Change it, the Privacy panel and the welcome
  screen together.
- The data is excluded from iCloud backups, as guideline 5.1.3(ii) wants of
  health information; the app says so in Settings > Backup.
- Reviewer access: **Look at sample data** on the first screen.

### App Store Connect

The record's name is "Aegis: Holistic Health Tracker" ("Aegis Health" was
taken; under the icon the app is still called Aegis Health). The name can be
changed until a version is submitted. To be decided by Jeff: the category
(Health & Fitness fits), the price.

**App Privacy.** "Data Not Collected": nothing reaches the developer. A
barcode that is looked up goes to Open Food Facts, or for a supplement also
to the NIH label database, as a number with no name or identifier. The
optional coach sends its questions, and a label's photo the user attaches,
straight to Anthropic under the user's own account and key; the developer gets nothing and has no agreement for it.
Check this answer against Apple's definition of "collect" when submitting.

**AI consent (guideline 5.1.2(i)).** Before a key can be entered, a screen
says what is sent and that it goes to Anthropic, and asks for agreement.
Photos came later: who had agreed before is asked again before the first one
(`Coach.consentVersion`), and a photo goes only when the user presses Send.

**Microphone and speech.** Asked for at the first tap on the food log's
microphone. Recognition is on-device only (`requiresOnDeviceRecognition`), and
no sound is stored or sent.

**Export compliance.** The operating system's and the Go standard
library's HTTPS, and backup files encrypted with the system's own CryptoKit
and CommonCrypto (AES-GCM, HPKE, PBKDF2), which is exempt; `ITSAppUsesNonExemptEncryption` is false.

**Review notes** (paste):

> Aegis Health is a training, food and health log that keeps its data on
> the iPhone. There is no account and no server. Tap **Look at sample
> data** on the first screen to see it filled with invented content.
>
> Health: read only for the categories the user switches on, and kept on
> the iPhone; the coach reads only the categories opened to it. Written only for the food log, when the user switches that
> on, and for a finished workout.
>
> Coach (optional, Settings > Coach): questions about the user's own log,
> answered by Anthropic's Claude with the user's own API key. A consent
> screen comes first. Without a key the app is complete and contacts no AI
> service.
>
> The app is not a medical device and gives no diagnosis. Its data is left
> out of iCloud backups; Settings > Backup makes an encrypted file instead.

### TestFlight for Aegis Health

As for Aegis Assistant above, with its own record and its own profiles
("Aegis Health App Store ..."). From a clean checkout of main:

```bash
make health-testflight   # archive, check nothing of the tailnet is inside, sign, upload
make health-ipa          # the same without uploading, from any commit
```

The archive needs the reference foods file (`make foods-db`, once).
