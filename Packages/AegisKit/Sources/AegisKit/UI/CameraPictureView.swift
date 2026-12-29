import AegisCore
import AegisDesign
import AegisScene
import SwiftUI

/// One camera's picture, filling the place it is given: the picture, the
/// camera's name and the picture's age over its lower edge, and a small tag
/// when it is late or the camera is offline. Nothing ever covers the
/// picture. It is fetched again every few seconds while somebody can see
/// it: not scrolled away, on another home page, behind a live view or a
/// backgrounded app, or in a Mac window nobody can see. A tap opens the
/// live view.
struct CameraPictureView: View {
    let spec: CameraNodeSpec
    /// The camera's latest detection is shown on it: a wall's lead.
    var badge = false
    /// A larger caption, for a large picture.
    var large = false
    /// The cut corners of the frame around it.
    var cut: CGFloat = 0
    let model: AppModel
    @ObservedObject var hub: CameraHub
    @ObservedObject var shot: CameraShot
    /// The name of this place, where someone else opens the live view too.
    var named: UUID?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.homePageInView) private var pageInView
    @Environment(\.windowInView) private var windowInView
    /// The place's size in points.
    @State private var drawn = CGSize.zero
    @State private var onScreen = false
    /// Names this place, so the live view can come out of it.
    @State private var place = UUID()

    /// The most pixels a side a camera's picture is decoded at.
    private static let maxSide = 1920
    /// Seconds a connection that is being made is waited for in silence.
    private static let connectTries = 5

    /// What restarts the fetch loop when it changes.
    private struct Watch: Equatable {
        var camera: String
        var refresh: Double
        var fetching: Bool
        var available: Bool
        /// A place that grew needs more pixels than were fetched for it.
        var width: Int?
    }

    private var fetching: Bool {
        CameraRefresh.fetches(
            onScreen: onScreen && drawn.width > 0, pageInView: pageInView,
            appShowing: AppShowing.now(windowInView: windowInView, scenePhase: scenePhase),
            liveOpen: hub.live != nil, hasPicture: shot.image != nil)
    }

    private var info: CameraInfo? { hub.cameras[spec.camera] }
    private var name: String { spec.label ?? info?.name ?? "Camera" }

    /// The width in pixels the picture is needed in: a picture that is
    /// wider than its place is cut at the sides.
    private var pixels: Double {
        Double(max(drawn.width, drawn.height * (shot.shape ?? CameraFrameShape.standard)) * displayScale)
    }

    private func standing(at now: Date) -> CameraStanding {
        CameraStanding.of(
            takenAt: shot.image == nil ? nil : shot.takenAt, state: shot.state, info: info, listedAt: hub.listedAt,
            failure: shot.failure, interval: spec.refresh, now: now)
    }

    private var offline: Bool {
        if case .offline = standing(at: Date()) { return true }
        return false
    }

    var body: some View {
        Button {
            model.openCamera(spec, from: named ?? place)
        } label: {
            Theme.void.opacity(0.5)
                .overlay {
                    if let image = offline ? shot.gray : shot.image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .overlay {
                    // Read again every second, for the age. Not where nobody
                    // sees it: it is drawn anew when it comes back.
                    TimelineView(.periodic(from: .now, by: fetching ? 1 : 3600)) { context in
                        words(at: context.date)
                    }
                }
                .clipped()
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cameraPlace(named ?? place, camera: spec.camera, cut: cut, in: hub.probes)
        .accessibilityElement()
        .accessibilityLabel("\(name) camera")
        .accessibilityValue(spoken(at: Date()))
        .accessibilityHint("Opens the live view")
        .accessibilityAddTraits(.isButton)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { drawn = $0 }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .task(id: Watch(
            camera: spec.camera, refresh: spec.refresh, fetching: fetching, available: hub.available,
            width: CameraRefresh.width(pixels: pixels))
        ) {
            await run()
        }
    }

    @ViewBuilder
    private func words(at now: Date) -> some View {
        let standing = standing(at: now)
        ZStack {
            switch standing {
            case .loading: CameraNotice(title: "Loading picture", message: nil, warn: false)
            case .missing(let reason): CameraNotice(title: reason.title, message: large ? reason.message : nil, warn: true)
            default: EmptyView()
            }
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if case .offline(let since) = standing {
                        CameraTag(text: "Offline" + (large || drawn.width > 190 ? since.map { " since \(CameraClock.text($0, now: now))" } ?? "" : ""), color: Theme.text)
                    } else if standing == .notUpdating {
                        CameraTag(text: "Not updating", color: Theme.warn)
                    }
                    if badge, let seen = info?.lastDetection, let text = seen.badge(now: now) {
                        CameraTag(text: text, symbol: seen.kind.symbol, color: seen.kind.color)
                    }
                    Spacer(minLength: 0)
                }
                .padding(large ? 10 : 6)
                Spacer(minLength: 0)
                caption(at: now)
            }
        }
    }

    private func caption(at now: Date) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 6) {
            Text(verbatim: name)
                .font(Theme.body(large ? 14 : 11).weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 2)
            if shot.image != nil, let taken = shot.takenAt {
                Text(verbatim: CameraAge.text(now.timeIntervalSince(taken)))
                    .font(Theme.mono(large ? 11 : 9))
                    .foregroundStyle(.white.opacity(0.85))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, large ? 12 : 7)
        .padding(.bottom, large ? 9 : 5)
        .padding(.top, large ? 30 : 18)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
    }

    private func spoken(at now: Date) -> String {
        var parts: [String] = []
        switch standing(at: now) {
        case .loading: parts.append("Loading")
        case .missing(let reason): parts.append(reason.title)
        case .offline(let since): parts.append("Offline" + (since.map { " since \(CameraClock.text($0, now: now))" } ?? ""))
        case .notUpdating: parts.append("Not updating")
        case .showing: break
        }
        if shot.image != nil, let taken = shot.takenAt {
            parts.append("picture from \(CameraAge.spoken(now.timeIntervalSince(taken))) ago")
        }
        if badge, let text = info?.lastDetection?.badge(now: now) { parts.append(text) }
        return parts.joined(separator: ", ")
    }

    /// Fetches the picture now and then again every `refresh` seconds,
    /// until the place leaves the screen (the task is cancelled).
    private func run() async {
        guard fetching else { return }
        var connecting = 0
        while !Task.isCancelled {
            let pixels = pixels
            let result = await model.cameraPicture(spec.camera, width: CameraRefresh.width(pixels: pixels))
            if Task.isCancelled { return }
            switch result {
            case .success(let picture) where shot.has(picture, pixels: pixels):
                shot.note(picture.state)
            case .success(let picture):
                // Decoded away from the main thread and no larger than it
                // is shown: this runs every few seconds for every camera.
                let place = DisplayDecode.Place(
                    width: Double(drawn.width), height: Double(drawn.height), cover: true, scale: Double(displayScale),
                    cap: Self.maxSide)
                let decoded = await DisplayDecode.decode(picture.data, for: place)
                if Task.isCancelled { return }
                if let decoded {
                    shot.show(decoded, of: picture, pixels: pixels)
                } else {
                    shot.fail(.other("The camera's picture could not be read."))
                }
            case .failure(.notConnected) where connecting < Self.connectTries:
                // The app has just started or is connecting again: soon
                // over, and nothing to say about the camera yet.
                connecting += 1
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                continue
            case .failure(let reason):
                shot.fail(reason)
                // Nothing to wait for: the loop starts again when the
                // gateway's camera support or the tile's place changes.
                if !reason.retries { return }
            }
            // The list says whether the camera is offline.
            if shot.late { model.refreshCameraList(maxAge: 10) }
            let wait = CameraRefresh.wait(interval: spec.refresh, late: shot.late, offline: offline)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }
}

enum CameraFrameShape {
    /// Width over height of a picture that is not here yet.
    static let standard: CGFloat = 16.0 / 9.0
}

/// A few words on a dark ground in a picture's corner.
struct CameraTag: View {
    let text: String
    var symbol: String?
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: Theme.scaled(9), weight: .semibold)) }
            Text(verbatim: text).font(Theme.body(10).weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.black.opacity(0.62), in: ChamferedRect(cut: 4))
    }
}

/// A time as a person would name it now: "4:09 PM", with the day when it was
/// not today.
enum CameraClock {
    static func text(_ date: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

extension CameraDetection.Kind {
    var symbol: String {
        switch self {
        case .person: return "person.fill"
        case .vehicle: return "car.fill"
        case .animal: return "pawprint.fill"
        case .package: return "shippingbox.fill"
        }
    }

    var color: Color {
        switch self {
        case .person: return Theme.accent
        case .vehicle: return Theme.info
        case .animal: return Theme.warn
        case .package: return Palette.violet
        }
    }
}
