import Foundation

public enum PipelineError: Error, LocalizedError {
    case serverUnreachable(String)
    case badResponse(String)

    public var errorDescription: String? {
        switch self {
        case .serverUnreachable(let s): return "Server unreachable: \(s)"
        case .badResponse(let s): return "Bad response: \(s)"
        }
    }
}

private func makeSession(timeout: TimeInterval) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = timeout
    config.timeoutIntervalForResource = timeout
    return URLSession(configuration: config)
}

/// Client for whisper-server's /inference endpoint (multipart WAV upload).
public struct TranscriptionClient {
    public let port: Int
    public let timeout: TimeInterval

    public init(port: Int, timeout: TimeInterval = 120) {
        self.port = port
        self.timeout = timeout
    }

    public func transcribe(wav: Data) async throws -> String {
        let boundary = "LocalFlowBoundary-7d1a3c9e"
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/inference")!)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.multipartBody(boundary: boundary, wav: wav)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await makeSession(timeout: timeout).data(for: request)
        } catch {
            throw PipelineError.serverUnreachable("whisper-server :\(port) — \(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw PipelineError.badResponse("whisper-server HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1): \(body.prefix(300))")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = json["text"] as? String else {
            throw PipelineError.badResponse("whisper-server returned non-JSON or missing 'text'")
        }
        return text
    }

    /// Exposed for unit testing.
    public static func multipartBody(boundary: String, wav: Data) -> Data {
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("temperature", "0.0")
        field("response_format", "json")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }
}

/// Client for llama-server's OpenAI-compatible chat endpoint.
public struct CleanupClient {
    public let port: Int
    public let timeout: TimeInterval

    public init(port: Int, timeout: TimeInterval = 60) {
        self.port = port
        self.timeout = timeout
    }

    public func cleanup(transcript: String) async throws -> String {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "model": "local",
            "messages": CleanupPrompt.messages(for: transcript),
            "temperature": 0.1,
            "max_tokens": CleanupPrompt.maxTokens(forInputChars: transcript.count),
            "stream": false,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await makeSession(timeout: timeout).data(for: request)
        } catch {
            throw PipelineError.serverUnreachable("llama-server :\(port) — \(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw PipelineError.badResponse("llama-server HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1): \(body.prefix(300))")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw PipelineError.badResponse("llama-server returned unexpected JSON shape")
        }
        return content
    }
}
