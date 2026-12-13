import AegisCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// An image picked or dropped into the conversation, waiting to be sent.
public struct PendingAttachment: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    var data: Data
    var mediaType: String
    /// PNG preview; nil for an SVG.
    public var thumbnail: Data?
}

/// A small picture shown with a message in the conversation.
public struct ChatImage: Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    /// PNG preview; nil when there is none to show (an SVG).
    public var thumbnail: Data?
    /// A picture known only by its gateway media id (paged history): it is
    /// fetched when shown.
    public var mediaID: String? = nil
}

extension AppModel {
    /// The most images one message can carry (the gateway's limit).
    public static let maxAttachments = 6

    /// Whether the connected gateway takes images. False against an older
    /// Conduit, and until the gateway has answered.
    public var canAttachImages: Bool { (mediaCapable || demoActive) && memberAccess.imageAttachments }

    /// Whether the message box offers images at all (the + control, drops
    /// and pasting). Not on a household member's connection without
    /// `media_upload`, which the gateway would refuse.
    public var attachmentsOffered: Bool { memberAccess.imageAttachments }

    // MARK: Showing images

    /// The bytes of an image the agent put on a surface. Cached, so a
    /// scene that is redrawn does not fetch again.
    public func loadMedia(_ id: String) async throws -> (data: Data, mediaType: String) {
        if let cached = mediaCache[id] { return cached }
        if demoActive, let demo = DemoContent.media(id) { return demo }
        guard let api = mediaAPI else { throw MediaAPIError.notConnected }
        let fetched = try await api.fetch(id: id)
        // The header can be missing or generic; the bytes say what it is.
        let kind = ImageKind.sniff(fetched.data) ?? ImageKind(mediaType: fetched.mediaType)
        let entry = (data: fetched.data, mediaType: kind?.mediaType ?? fetched.mediaType)
        mediaCache[id] = entry
        mediaCacheOrder.append(id)
        // A few dozen megabytes at most: drop the oldest beyond 40 images.
        while mediaCacheOrder.count > 40 {
            mediaCache.removeValue(forKey: mediaCacheOrder.removeFirst())
        }
        return entry
    }

    /// `loadMedia` in a form scene views can hold without holding the
    /// model.
    public var mediaFetcher: @Sendable (String) async throws -> (data: Data, mediaType: String) {
        { [weak self] id in
            guard let self else { throw MediaAPIError.notConnected }
            return try await self.loadMedia(id)
        }
    }

    // MARK: Attaching images

    /// Adds an image to the message being written.
    public func attach(data: Data, name: String?) {
        guard attachmentsOffered else { return }
        guard pendingAttachments.count < Self.maxAttachments else {
            noteAttachmentProblem("A message can carry at most \(Self.maxAttachments) images.")
            return
        }
        let limit = maxImageBytes
        Task { [weak self] in
            // Decoding and re-encoding a photo takes a moment: off the
            // main thread.
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ImagePrep.prepare(data, maxBytes: limit) }
            }.value
            guard let self else { return }
            switch result {
            case .success(let prepared):
                guard self.pendingAttachments.count < Self.maxAttachments else { return }
                let given = (name ?? "").trimmingCharacters(in: .whitespaces)
                let stem = given.isEmpty ? "image" : (given as NSString).deletingPathExtension
                self.pendingAttachments.append(PendingAttachment(
                    id: UUID().uuidString, name: "\(stem).\(prepared.fileExtension)",
                    data: prepared.data, mediaType: prepared.mediaType, thumbnail: prepared.thumbnail))
            case .failure(let error):
                self.noteAttachmentProblem(error.localizedDescription)
            }
        }
    }

    /// Adds an image file. The file may be outside the app's sandbox (a
    /// pick or a drop), so access is opened around the read.
    public func attach(fileAt url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            noteAttachmentProblem("\(url.lastPathComponent) could not be read.")
            return
        }
        attach(data: data, name: url.lastPathComponent)
    }

    /// Adds what was dragged onto the conversation: image data (from a
    /// browser or Photos) or image files (from the Finder or Files).
    public func attach(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            let name = provider.suggestedName
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                    guard let url else { return }
                    Task { @MainActor [weak self] in self?.attach(fileAt: url) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                    guard let data else { return }
                    Task { @MainActor [weak self] in self?.attach(data: data, name: name) }
                }
            }
        }
        return accepted
    }

    // MARK: Clipboard

    #if os(macOS)
    /// Attaches the image on the clipboard: image files copied in the
    /// Finder, or image data (a screenshot, "Copy Image" in a browser).
    /// Returns whether anything was attached.
    ///
    /// `unlessText` is for plain Command-V in the message box: when the
    /// clipboard also holds text, the text is what gets pasted (a
    /// spreadsheet or a word processor puts a picture of the text beside
    /// the text itself), and this returns false. The Paste Image command
    /// passes false and takes the picture regardless.
    @discardableResult
    public func pasteImages(unlessText: Bool) -> Bool {
        guard attachmentsOffered else { return false }
        let board = NSPasteboard.general
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let imageFiles = files.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
        if !imageFiles.isEmpty {
            imageFiles.forEach { attach(fileAt: $0) }
            return true
        }
        // Copied files that are not images: leave them to the text field.
        if !files.isEmpty { return false }
        if unlessText, let text = board.string(forType: .string), !text.isEmpty { return false }
        let types = board.types ?? []
        // PNG first when the clipboard offers several encodings.
        let ordered = types.filter { $0 == .png } + types.filter { $0 != .png }
        for type in ordered {
            guard let kind = UTType(type.rawValue), kind.conforms(to: .image), let data = board.data(forType: type) else { continue }
            attach(data: data, name: nil)
            return true
        }
        return false
    }

    /// Whether the clipboard holds something `pasteImages` would attach.
    public var clipboardHasImage: Bool {
        let board = NSPasteboard.general
        let files = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if files.contains(where: { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }) { return true }
        return (board.types ?? []).contains { UTType($0.rawValue)?.conforms(to: .image) == true }
    }
    #else
    /// Whether the clipboard holds an image. Asking this does not read the
    /// clipboard's contents, so iOS shows no paste notice for it.
    public var clipboardHasImage: Bool { UIPasteboard.general.hasImages }

    /// Attaches the images on the clipboard. iOS may ask the user to allow
    /// the paste, since the content comes from another app.
    @discardableResult
    public func pasteImages(unlessText: Bool = false) -> Bool {
        guard attachmentsOffered else { return false }
        let board = UIPasteboard.general
        guard board.hasImages else { return false }
        if unlessText, board.hasStrings { return false }
        return attach(providers: board.itemProviders)
    }
    #endif

    public func removeAttachment(_ id: String) {
        pendingAttachments.removeAll { $0.id == id }
    }

    private func noteAttachmentProblem(_ text: String) {
        appendNotice(fault: text)
    }

    /// Uploads the pending images and returns their gateway ids, in order.
    func upload(_ attachments: [PendingAttachment]) async throws -> [String] {
        guard let api = mediaAPI else { throw MediaAPIError.notConnected }
        var ids: [String] = []
        for attachment in attachments {
            let stored = try await api.upload(attachment.data, mediaType: attachment.mediaType, filename: attachment.name)
            ids.append(stored.id)
        }
        return ids
    }
}
