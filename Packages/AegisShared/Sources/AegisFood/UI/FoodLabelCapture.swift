import AegisCore
import AegisDesign
import PhotosUI
import SwiftUI

/// Gets a supplement's label: by its barcode, or from a photo read on this
/// device. Hands over the label, and the owner's supplement that has the
/// barcode already, if one has.
struct FoodLabelCapture: View {
    @ObservedObject var model: FoodModel
    let way: SupplementWay
    /// The last photo taken, for the assistant when the reading is poor.
    @Binding var photo: Data?
    let onLabel: (SupplementLabel, String?) -> Void
    /// A barcode with no label: kept with the supplement all the same.
    let onCode: (String, String?) -> Void
    let onType: () -> Void

    @State private var digits: String
    @State private var canScan = false
    @State private var busy: String?
    @State private var problem: String?
    @State private var picked: PhotosPickerItem?
    @State private var camera = false
    @State private var unread: [String] = []

    init(
        model: FoodModel, way: SupplementWay, photo: Binding<Data?>, barcode: String, onLabel: @escaping (SupplementLabel, String?) -> Void,
        onCode: @escaping (String, String?) -> Void, onType: @escaping () -> Void
    ) {
        self.model = model
        self.way = way
        _photo = photo
        self.onLabel = onLabel
        self.onCode = onCode
        self.onType = onType
        _digits = State(initialValue: barcode)
    }

    var body: some View {
        FPanel(title: way == .scan ? "Scan its barcode" : "Photo of its label", symbol: way.symbol, tint: Palette.violet) {
            if way == .scan { scan } else { photos }
            if let busy { FNote(busy) }
            if let problem { FNote(problem, color: Palette.text) }
            if busy == nil { FoodAskAssistant(model: model, photo: photo) }
            FButton("Type it in", wide: true, action: onType)
        }
    }

    // MARK: Barcode

    @ViewBuilder private var scan: some View {
        #if os(iOS)
        Group {
            if canScan {
                FoodBarcodeScanner { code in look(code) }
                    .frame(height: 200)
                    .clipShape(FChamfer(cut: 10))
                    .accessibilityLabel("Camera, looking for a barcode")
            } else {
                FNote("The camera cannot scan here. Type the digits under the barcode.")
            }
        }
        .task { canScan = await FoodBarcodeScanner.ready() }
        #else
        FNote("Scanning needs the iPhone's camera. Type the digits under the barcode.")
        #endif
        HStack(alignment: .bottom, spacing: 8) {
            FField(label: "Barcode digits", placeholder: "0000000000000", text: $digits, keyboard: .digits) { look(digits) }
            FButton("Look up") { look(digits) }.disabled(digits.trimmingCharacters(in: .whitespaces).isEmpty || busy != nil)
        }
        FNote(HostApp.words("Your gateway asks the NIH supplement label database and Open Food Facts for the barcode.", local: "The barcode is looked up in the NIH supplement label database and Open Food Facts. Nothing else is sent."), color: Palette.faint)
    }

    private func look(_ code: String) {
        let code = code.filter(\.isNumber)
        guard busy == nil else { return }
        guard (8...14).contains(code.count) else {
            problem = "A barcode is 8 to 14 digits."
            return
        }
        FoodUI.dismissKeyboard()
        digits = code
        busy = "Looking it up."
        problem = nil
        Task {
            let result = await model.lookUp(supplement: code)
            busy = nil
            switch result {
            case .label(let label, let existing):
                onCode(code, existing)
                onLabel(label, existing)
            case .notFound(let existing):
                onCode(code, existing)
                problem = "No label found for \(code). Photograph the label or type it in; the barcode is kept with it."
            case .failed(let why): problem = why
            }
        }
    }

    // MARK: Photo

    @ViewBuilder private var photos: some View {
        FNote(HostApp.words("Fill the picture with the Supplement Facts panel. It is read on this device, and only the text goes to your gateway.", local: "Fill the picture with the Supplement Facts panel. It is read on this iPhone, and nothing is sent."))
        HStack(spacing: 8) {
            #if os(iOS)
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { camera = true } label: { FAddLabel("Take a photo", symbol: "camera", tint: Palette.violet) }
                    .buttonStyle(.plain)
                    .sheet(isPresented: $camera) {
                        FoodCamera { data in
                            camera = false
                            if let data { read(data) }
                        }
                        .ignoresSafeArea()
                    }
            }
            #endif
            PhotosPicker(selection: $picked, matching: .images) {
                FAddLabel("Choose a photo", symbol: "photo", tint: Palette.violet)
            }
            .buttonStyle(.plain)
        }
        .disabled(busy != nil)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    problem = "That photo could not be opened."
                    return
                }
                read(data)
            }
        }
        if !unread.isEmpty {
            FLabel("Text that was no row", size: 9)
            ForEach(Array(unread.enumerated()), id: \.offset) { _, line in FNote(line) }
        }
    }

    private func read(_ data: Data) {
        photo = data
        problem = nil
        unread = []
        busy = "Reading the label."
        Task {
            defer { busy = nil }
            guard let texts = try? await PanelReader.read(data) else {
                problem = "That picture could not be read."
                return
            }
            let panel = PanelParser.parse(texts)
            guard !panel.lines.isEmpty else {
                unread = panel.unread
                problem = "No Supplement Facts rows were found. Try again closer, in even light and square to the label."
                return
            }
            switch await model.read(panel) {
            case .label(let label, _): onLabel(label, nil)
            case .notFound: break
            case .failed(let why): problem = why
            }
        }
    }
}

/// Hands the photo to the owner's assistant (in Aegis Health, the coach),
/// in the conversation.
struct FoodAskAssistant: View {
    @ObservedObject var model: FoodModel
    let photo: Data?

    var body: some View {
        if let photo, let ask = model.askAssistant {
            FButton("Ask \(ask.name()) instead", wide: true) { ask.send(photo, "Add this supplement from the label") }
            FNote(HostApp.words(
                "Sends the photo to the conversation. What \(ask.name()) makes of it waits here for you to confirm.",
                local: "Opens \(ask.name()), which needs your own Anthropic API key, with the photo. It goes to Anthropic only when you send it there. What \(ask.name()) adds waits here for you to confirm."))
        }
    }
}

#if os(iOS)
/// The system camera, for one photo.
struct FoodCamera: UIViewControllerRepresentable {
    let onPhoto: (Data?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPhoto: onPhoto) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onPhoto: (Data?) -> Void
        init(onPhoto: @escaping (Data?) -> Void) { self.onPhoto = onPhoto }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onPhoto((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onPhoto(nil) }
    }
}
#endif
