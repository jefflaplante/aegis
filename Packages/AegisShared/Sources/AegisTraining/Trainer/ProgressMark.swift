import Foundation

/// How a progress file is known from outside: its name and its first
/// bytes. The preview extensions have this file and not the rest.
public enum ProgressMark {
    public static let pathExtension = "aegisprogress"
    static let magic = Data("AEGIS PROGRESS\n".utf8)
    static let version: UInt8 = 1
    /// Far more than years of sessions need.
    public static let longestFile = 1 << 20

    public static func isProgress(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == pathExtension
    }

    /// What Quick Look shows. The file is sealed to one trainer, so this
    /// can say what it is and not what is in it.
    public static func page(of data: Data) -> String {
        guard data.count <= longestFile, data.starts(with: magic) else {
            return ProgrammePage.page(title: "Progress", body: "<p>This file could not be read. Ask for it to be sent again.</p>")
        }
        return ProgrammePage.page(title: "Training progress", body: """
            <p class="how">To open it, tap the share button here and choose <b>Aegis</b> or <b>Aegis Health</b>.</p>\
            <p>It is sealed: only the trainer it was made for can read it, with Trainer tools turned on.</p>
            """)
    }
}
