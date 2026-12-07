import Foundation

public struct VoiceCapabilities: Decodable, Equatable, Sendable {
    public var stt: Bool
    public var tts: Bool
    public var ttsFormat: String?
    public var maxAudioBytes: Int?
    public var maxTextChars: Int?
    /// The gateway stores images: it serves pictures the agent shows and
    /// takes uploads. Absent on a gateway from before images.
    public var media: Bool?
    public var maxImageBytes: Int?

    enum CodingKeys: String, CodingKey {
        case stt, tts, media
        case ttsFormat = "tts_format"
        case maxAudioBytes = "max_audio_bytes"
        case maxTextChars = "max_text_chars"
        case maxImageBytes = "max_image_bytes"
    }

    public static let none = VoiceCapabilities(stt: false, tts: false)

    public init(stt: Bool, tts: Bool, ttsFormat: String? = nil, maxAudioBytes: Int? = nil, maxTextChars: Int? = nil) {
        self.stt = stt
        self.tts = tts
        self.ttsFormat = ttsFormat
        self.maxAudioBytes = maxAudioBytes
        self.maxTextChars = maxTextChars
    }
}

public enum VoiceAPIError: LocalizedError {
    case badEndpoint
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .badEndpoint: return "The gateway address is not valid."
        case .http(503): return "The gateway has no speech backend configured."
        case .http(let code): return "The gateway answered \(code)."
        }
    }
}

/// The gateway's voice endpoints (the server half of hybrid voice).
public struct VoiceAPI: Sendable {
    public let endpoint: Endpoint
    public let token: String
    public let session: URLSession

    public init(endpoint: Endpoint, token: String, session: URLSession) {
        self.endpoint = endpoint
        self.token = token
        self.session = session
    }

    private func makeRequest(_ path: String, method: String) throws -> URLRequest {
        guard let url = endpoint.apiURL(path) else { throw VoiceAPIError.badEndpoint }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw VoiceAPIError.http(0) }
        guard http.statusCode == 200 else { throw VoiceAPIError.http(http.statusCode) }
    }

    public func capabilities() async throws -> VoiceCapabilities {
        let (data, response) = try await session.data(for: try makeRequest("api/voice/capabilities", method: "GET"))
        try check(response)
        return try JSONDecoder().decode(VoiceCapabilities.self, from: data)
    }

    public func transcribe(audio: Data, contentType: String) async throws -> String {
        var request = try makeRequest("api/voice/transcribe", method: "POST")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.upload(for: request, from: audio)
        try check(response)
        struct Body: Decodable { let text: String }
        return try JSONDecoder().decode(Body.self, from: data).text
    }

    public func speak(text: String) async throws -> Data {
        var request = try makeRequest("api/voice/speak", method: "POST")
        // A local speech model can sit silent while it synthesizes; the
        // gateway waits up to five minutes for it, so wait as long here.
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["text": text])
        let (data, response) = try await session.data(for: request)
        try check(response)
        return data
    }
}
