import AegisCore
import Foundation
import SwiftUI
import UniformTypeIdentifiers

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
}

extension AppModel {
    /// The most images one message can carry (the gateway's limit).
    public static let maxAttachments = 6

    /// Whether the connected gateway takes images. False against an older
    /// Conduit, and until the gateway has answered.
    public var canAttachImages: Bool { mediaCapable || demoActive }

    // MARK: Showing images

    /// The bytes of an image the agent put on a surface. Cached, so a
    /// scene that is redrawn does not fetch again.
    public func loadMedia(_ id: String) async throws -> (data: Data, mediaType: String) {
        if let cached = mediaCache[id] { return cached }
        if demoActive, let demo = DemoContent.media(id) { return demo }
        guard let api = mediaAPI else { throw MediaAPIError.badEndpoint }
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
            guard let self else { throw MediaAPIError.badEndpoint }
            return try await self.loadMedia(id)
        }
    }

    // MARK: Attaching images

    /// Adds an image to the message being written.
    public func attach(data: Data, name: String?) {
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
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor [weak self] in self?.attach(fileAt: url) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor [weak self] in self?.attach(data: data, name: name) }
                }
            }
        }
        return accepted
    }

    public func removeAttachment(_ id: String) {
        pendingAttachments.removeAll { $0.id == id }
    }

    private func noteAttachmentProblem(_ text: String) {
        appendNotice(fault: text)
    }

    /// Uploads the pending images and returns their gateway ids, in order.
    func upload(_ attachments: [PendingAttachment]) async throws -> [String] {
        guard let api = mediaAPI else { throw MediaAPIError.badEndpoint }
        var ids: [String] = []
        for attachment in attachments {
            let stored = try await api.upload(attachment.data, mediaType: attachment.mediaType, filename: attachment.name)
            ids.append(stored.id)
        }
        return ids
    }
}
