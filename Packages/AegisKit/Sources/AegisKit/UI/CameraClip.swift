import AegisCore
import AegisScene
import AVFoundation
import SwiftUI
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

// Saving a part of a recording: what is under the timeline while the part is
// chosen on it, and what fetches the file and hands it over.

@MainActor
final class CameraClipSaver: ObservableObject {
    enum Step: Equatable { case choosing, loading, ready(URL), failed(String) }

    /// What became of a clip that was kept.
    struct Kept: Equatable {
        var text: String
        var name = ""
        /// Where it is, on a Mac.
        var file: URL?
    }

    @Published private(set) var step = Step.choosing
    /// Shown for a while after a clip was kept, also once choosing is over.
    @Published private(set) var kept: Kept?
    private var fading: Task<Void, Never>?
    /// The share sheet of a phone or tablet is open.
    @Published var sharing = false
    private var work: Task<Void, Never>?
    private var saved: () -> Void = {}

    /// Fetches `range` and hands it over; `saved` is called once it is kept.
    func save(api: MediaAPI?, camera: LiveCamera, range: CameraClipRange, saved: @escaping () -> Void) {
        self.saved = saved
        dismiss()
        switch step {
        case .loading: return
        case .ready(let url): return hand(url)
        case .choosing, .failed: break
        }
        guard let api else {
            fail(CameraFailure.notConnected.message)
            return
        }
        step = .loading
        work = Task {
            do {
                let (file, start) = try await api.cameraClip(
                    id: camera.id, from: range.start, to: range.end, name: Self.fileName(camera.title, range.start))
                let url = await Self.trimmed(file, start: start, to: range.interval)
                guard !Task.isCancelled else {
                    Self.remove(url)
                    return
                }
                step = .ready(url)
                hand(url)
            } catch {
                guard !Task.isCancelled else { return }
                fail(CameraFootageFailure(error).message)
            }
        }
    }

    private func fail(_ reason: String) {
        step = .failed(reason)
        Self.say("The clip was not saved. \(reason)")
    }

    private func keep(_ kept: Kept) {
        self.kept = kept
        Self.say(kept.text)
        saved()
        fading?.cancel()
        fading = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { self?.kept = nil }
        }
    }

    func dismiss() {
        fading?.cancel()
        if kept != nil { kept = nil }
    }

    /// For VoiceOver.
    private static func say(_ text: String) { AccessibilityNotification.Announcement(text).post() }

    /// Back to choosing, without what was fetched.
    func reset() {
        work?.cancel()
        work = nil
        if case .ready(let url) = step { Self.remove(url) }
        if step != .choosing { step = .choosing }
        sharing = false
    }

    private static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    /// "Front door 2026-01-31 14.05.09.mp4", without what a file system
    /// does not take.
    static func fileName(_ camera: String, _ date: Date) -> String {
        let safe = String(camera.map { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" ? $0 : " " }).trimmingCharacters(in: .whitespaces)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(safe.isEmpty ? "Camera" : String(safe.prefix(60))) \(format.string(from: date)).mp4"
    }

    /// The camera system's file begins at the keyframe before the start. This
    /// makes it begin and end where it was asked to, without encoding it anew.
    /// The file as it came where that does not work.
    static func trimmed(_ url: URL, start: Date?, to range: DateInterval) async -> URL {
        let asset = AVURLAsset(url: url)
        guard let start, let length = try? await asset.load(.duration).seconds else { return url }
        let from = max(range.start.timeIntervalSince(start), 0), to = min(range.end.timeIntervalSince(start), length)
        guard to - from > 0.5, from > 0.05 || length - to > 0.05,
              let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { return url }
        let out = url.deletingLastPathComponent().appendingPathComponent("trimmed.mp4")
        export.timeRange = CMTimeRange(
            start: CMTime(seconds: from, preferredTimescale: 90000), end: CMTime(seconds: to, preferredTimescale: 90000))
        guard await write(export, to: out), (try? FileManager.default.replaceItemAt(url, withItemAt: out)) != nil else {
            try? FileManager.default.removeItem(at: out)
            return url
        }
        return url
    }

    private static func write(_ export: AVAssetExportSession, to out: URL) async -> Bool {
        #if canImport(TailscaleKit)
        // With the tailnet the app needs macOS 15.6 and iOS 18.1 anyway.
        return (try? await export.export(to: out, as: .mp4)) != nil
        #else
        export.outputURL = out
        export.outputFileType = .mp4
        await export.export()
        return export.status == .completed
        #endif
    }

    #if os(macOS)
    private static let folderKey = "cameraClipFolder"

    private func hand(_ url: URL) {
        let panel = NSSavePanel(), name = url.lastPathComponent
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [.mpeg4Movie]
        // Downloads the first time, then where the last one went.
        panel.directoryURL = UserDefaults.standard.string(forKey: Self.folderKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath()
        var answered = false
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] answer in
            answered = true
            guard let self, answer == .OK, let to = panel.url else { return }
            do {
                try Self.write(url, to: to)
                let folder = to.deletingLastPathComponent()
                UserDefaults.standard.set(folder.path, forKey: Self.folderKey)
                self.keep(Kept(
                    text: "Saved to \(FileManager.default.displayName(atPath: folder.path))", name: to.lastPathComponent, file: to))
            } catch {
                self.fail(error.localizedDescription)
            }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
        // An app that may not write gets no panel and no answer.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !answered, !panel.isVisible, self.step == .ready(url) else { return }
            self.fail("macOS did not open the window to save it in.")
        }
    }

    /// Copies into the file that was chosen, over what is in it: the sandbox
    /// opens that one file, not the folder around it, and the panel has asked
    /// whether to replace it.
    static func write(_ url: URL, to: URL) throws {
        guard copyfile(url.path, to.path, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func reveal(_ file: URL) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
    #else
    private func hand(_ url: URL) { sharing = true }

    /// The share sheet is done with it, or was closed.
    func shared(_ done: Bool, by activity: UIActivity.ActivityType?, error: Error?) {
        sharing = false
        if done {
            keep(Kept(text: Self.outcome(activity)))
        } else if let error {
            fail(error.localizedDescription)
        }
    }

    static func outcome(_ activity: UIActivity.ActivityType?) -> String {
        switch activity {
        case .saveToCameraRoll: return "Saved to Photos"
        case .copyToPasteboard: return "Copied"
        case .airDrop: return "Sent with AirDrop"
        case .mail, .message: return "Sent"
        case let other? where other.rawValue.contains("SaveToFiles"): return "Saved to Files"
        default: return "Saved"
        }
    }
    #endif
}

/// Says where a clip went.
struct CameraClipNotice: View {
    let kept: CameraClipSaver.Kept
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: kept.text).font(Theme.body(13).weight(.semibold)).foregroundStyle(Theme.text)
                if !kept.name.isEmpty {
                    Text(verbatim: kept.name).font(Theme.body(11)).foregroundStyle(Theme.dim).truncationMode(.middle)
                }
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            #if os(macOS)
            if let file = kept.file {
                HUDButton(title: "Show in Finder", symbol: "folder") { CameraClipSaver.reveal(file) }.fixedSize().frame(minHeight: 44)
            }
            #endif
            CameraControl(symbol: "xmark", label: "Dismiss", action: onClose)
        }
        .padding(.leading, 12)
        .background(Theme.void.opacity(0.9), in: ChamferedRect(cut: 8))
        .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.ok.opacity(0.6), lineWidth: 1))
    }
}

/// The start, the length and the end of the chosen part.
struct CameraClipTimes: View {
    let range: CameraClipRange
    let selected: CameraClipRange.Part
    let day: DateInterval

    var body: some View {
        HStack(spacing: 4) {
            time(range.start, .start)
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: Self.length(range.length)).font(Theme.mono(13)).monospacedDigit().foregroundStyle(Theme.accent)
                if let limit { Text(verbatim: limit).font(Theme.body(10)).foregroundStyle(Theme.warn) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            time(range.end, .end)
        }
        .accessibilityElement()
        .accessibilityLabel("Clip")
        .accessibilityValue(
            "\(range.start.formatted(date: .omitted, time: .standard)) to \(range.end.formatted(date: .omitted, time: .standard)), \(Int(range.length.rounded())) seconds\(limit.map { ". " + $0 } ?? "")")
    }

    private func time(_ date: Date, _ part: CameraClipRange.Part) -> some View {
        Text(verbatim: date.formatted(date: .omitted, time: .standard))
            .font(Theme.mono(13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(selected == part ? Theme.text : Theme.dim)
    }

    /// Why the handle that was moved goes no further.
    private var limit: String? {
        switch range.stop(selected) {
        case .longest: "\(Int(range.longest / 60)) min at most"
        case .recorded:
            range.moment(selected) == (selected == .end ? day.end : day.start) ? "day ends" : "video ends"
        case nil: nil
        }
    }

    static func length(_ seconds: TimeInterval) -> String {
        let tenths = Int((seconds * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
}

/// Plays, saves or leaves the chosen part.
struct CameraClipBar: View {
    @ObservedObject var saver: CameraClipSaver
    let playing: Bool
    let onPlay: () -> Void
    let onSave: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            CameraControl(symbol: playing ? "pause.fill" : "play.fill", label: playing ? "Pause" : "Play the clip", action: onPlay)
            if case .failed(let reason) = saver.step {
                Text(verbatim: reason).font(Theme.body(11)).foregroundStyle(Theme.warn)
                    .lineLimit(3).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if saver.step == .loading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    Text("Fetching").font(Theme.body(12)).foregroundStyle(Theme.text).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            HUDButton(title: "Cancel", action: onCancel).fixedSize().frame(minHeight: 44)
            HUDButton(title: failed ? "Try again" : "Save", symbol: "square.and.arrow.down", prominent: true, action: onSave)
                .fixedSize().frame(minHeight: 44).disabled(saver.step == .loading)
        }
        .padding(.trailing, 10)
    }

    private var failed: Bool {
        if case .failed = saver.step { return true }
        return false
    }
}

/// The share sheet, on the whole view: the bar goes when a phone is turned.
struct CameraClipSheet: ViewModifier {
    @ObservedObject var saver: CameraClipSaver

    func body(content: Content) -> some View {
        #if os(iOS)
        content.sheet(isPresented: $saver.sharing) {
            if case .ready(let url) = saver.step {
                CameraShareSheet(url: url) { saver.shared($0, by: $1, error: $2) }.presentationDetents([.medium, .large])
            }
        }
        #else
        content
        #endif
    }
}

#if os(iOS)
private struct CameraShareSheet: UIViewControllerRepresentable {
    let url: URL
    let done: (Bool, UIActivity.ActivityType?, Error?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { activity, kept, _, error in
            // Without an activity the sheet itself was closed; one that was
            // given up goes back to the sheet.
            if kept || activity == nil || error != nil { done(kept, activity, error) }
        }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
#endif
