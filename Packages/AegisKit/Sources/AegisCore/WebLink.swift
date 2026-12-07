import Foundation

/// An address the agent attached to something it drew. Only a full http or
/// https address with a host is opened, and it is handed to the system
/// browser: the app never loads an agent-chosen page itself.
public enum WebLink {
    public static func url(_ text: String?) -> URL? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2000,
              trimmed.rangeOfCharacter(from: forbidden) == nil,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil
        else { return nil }
        return components.url
    }

    /// The site an address points at, for showing next to a link:
    /// "news.example.com" (a leading "www." is dropped).
    public static func host(_ text: String?) -> String? {
        guard let host = url(text)?.host else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static let forbidden = CharacterSet(charactersIn: " \t\r\n\"<>").union(.controlCharacters)
}
