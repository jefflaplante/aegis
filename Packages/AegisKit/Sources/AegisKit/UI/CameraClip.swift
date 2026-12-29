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

    @Published private(set) var step = Step.choosing
    /// The share sheet of a phone or tablet is open.
    @Published var sharing = false
    private var work: Task<Void, Never>?
    private var saved: () -> Void = {}

    /// Fetches `range` and hands it over; `saved` is called once it is kept.
    func save(api: MediaAPI?, camera: LiveCamera, range: CameraClipRange, saved: @escaping () -> Void) {
        self.saved = saved
        switch step {
        case .loading: return
        case .ready(let url): return hand(url)
        case .choosing, .failed: break
        }
        guard let api else {
            step = .failed(CameraFailure.notConnected.message)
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
                step = .failed(CameraFootageFailure(error).message)
            }
        }
    }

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
        export.outputURL = out
        export.outputFileType = .mp4
        export.timeRange = CMTimeRange(
            start: CMTime(seconds: from, preferredTimescale: 90000), end: CMTime(seconds: to, preferredTimescale: 90000))
        await export.export()
        guard export.status == .completed, (try? FileManager.default.replaceItemAt(url, withItemAt: out)) != nil else {
            try? FileManager.default.removeItem(at: out)
            return url
        }
        return url
    }

    private func hand(_ url: URL) {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.allowedContentTypes = [.mpeg4Movie]
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] answer in
            guard let self, answer == .OK, let to = panel.url else { return }
            do {
                // The panel has asked whether to replace a file.
                if FileManager.default.fileExists(atPath: to.path) {
                    _ = try FileManager.default.replaceItemAt(to, withItemAt: url)
                } else {
                    try FileManager.default.copyItem(at: url, to: to)
                }
                self.saved()
            } catch {
                self.step = .failed(error.localizedDescription)
            }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
        #else
        sharing = true
        #endif
    }

    /// The share sheet is done with it.
    func shared(_ kept: Bool) {
        sharing = false
        if kept { saved() }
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
            Group {
                switch saver.step {
                case .loading:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small).tint(Theme.accent)
                        Text("Saving").font(Theme.body(12)).foregroundStyle(Theme.text)
                    }
                    .accessibilityElement(children: .combine)
                case .failed(let reason):
                    Text(verbatim: reason).font(Theme.body(11)).foregroundStyle(Theme.warn)
                        .lineLimit(3).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                case .choosing, .ready:
                    EmptyView()
                }
            }
            Spacer(minLength: 0)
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
                CameraShareSheet(url: url) { saver.shared($0) }.presentationDetents([.medium, .large])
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
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { activity, kept, _, _ in
            // Without an activity the sheet itself was closed.
            if kept || activity == nil { done(kept) }
        }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
#endif
