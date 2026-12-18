# App Store submission

What Aegis needs for App Review, and what to paste where. The full
readiness review (2026-12-18) is a separate document; this file holds what
stays true between submissions.

## In the repository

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
- Reviewer access: on first launch Config opens with **Try the demo**
  (invented content, nothing sent).

## App Store Connect

Decided by Jeff on 2026-12-18: everything in this section.

**Name and category.** Store name "Aegis for Conduit" (the home-screen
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

## Mac

Decided (Jeff, 2026-12-18): iPhone, iPad and Watch go through the App
Store; the Mac app stays Developer ID (notarized, `make release`), so it
needs no App Review. Its `com.apple.security.cs.disable-library-validation`
and sandbox setup stay as they are.
