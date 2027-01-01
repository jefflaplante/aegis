import QuickLook
import UniformTypeIdentifiers

/// Quick Look's page for a shared programme (`ProgrammePage`) and for a
/// progress file (`ProgressMark`), in both iPhone apps. AegisTraining's files that it needs are in this target (project.yml).
/// It reads the one file it is given and keeps nothing.
final class ProgrammePreview: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let size = try request.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        // An empty file reads as one that is not a programme.
        let data = size <= SharedProgramme.longestFile ? try Data(contentsOf: request.fileURL) : Data()
        let html = ProgressMark.isProgress(request.fileURL) ? ProgressMark.page(of: data) : ProgrammePage.html(of: data)
        let page = Data(html.utf8)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 390, height: 700)) { reply in
            reply.stringEncoding = .utf8
            return page
        }
    }
}
