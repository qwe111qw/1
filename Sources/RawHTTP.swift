import Foundation
import Network

/// 直接用 TCP 发 HTTP 请求，绕过 ATS（ATS 只约束 URLSession/WKWebView，
/// 不管原始 socket）。面板和订阅地址是 http 时也能用。
enum RawHTTP {
    struct Response {
        let status: Int
        let body: Data
        var location: String? = nil
        var baseURL: URL? = nil
    }

    static func request(_ rawURL: String, method: String = "GET", headers: [String: String] = [:], body: Data? = nil, redirects: Int = 0) async throws -> Response {
        var text = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            text = "http://" + text
        }
        guard let url = URL(string: text), let host = url.host else {
            throw NSError(domain: "flyx", code: 10, userInfo: [NSLocalizedDescriptionKey: "地址无效"])
        }
        let baseURL = url
        let scheme = (url.scheme ?? "http").lowercased()
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        let path = url.path.isEmpty ? "/" : url.path
        let query = url.query.map { "?" + $0 } ?? ""
        let hostHeader = url.port.map { "\(host):\($0)" } ?? host

        if scheme == "https" {
            // 保持简单：https 走 URLSession
            var req = URLRequest(url: url)
            req.httpMethod = method
            headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
            req.httpBody = body
            let (data, response) = try await URLSession.shared.data(for: req)
            return Response(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: data)
        }

        var head = "\(method) \(path)\(query) HTTP/1.1\r\nHost: \(hostHeader)\r\nConnection: close\r\n"
        var allHeaders = headers
        if allHeaders.keys.first(where: { $0.lowercased() == "accept-encoding" }) == nil {
            allHeaders["Accept-Encoding"] = "identity"
        }
        if allHeaders.keys.first(where: { $0.lowercased() == "user-agent" }) == nil {
            allHeaders["User-Agent"] = "v2rayN/6.0"
        }
        for (key, value) in allHeaders { head += "\(key): \(value)\r\n" }
        if let body { head += "Content-Length: \(body.count)\r\n" }
        head += "\r\n"
        var payload = Data(head.utf8)
        if let body { payload.append(body) }

        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
        let response: Response = try await withCheckedThrowingContinuation { continuation in
            var received = Data()
            var finished = false
            func finish(_ result: Result<Response, Error>) {
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(with: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: payload, completion: .contentProcessed { error in
                        if let error { finish(.failure(error)); return }
                        receive()
                    })
                case .failed(let error):
                    finish(.failure(error))
                default:
                    break
                }
            }
            func receive() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                    if let data, !data.isEmpty { received.append(data) }
                    if isComplete || error != nil {
                        finish(parse(received, error: error))
                        return
                    }
                    receive()
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
                finish(.failure(NSError(domain: "flyx", code: 11, userInfo: [NSLocalizedDescriptionKey: "请求超时"])))
            }
        }
        // 跟随 301/302/307/308 重定向
        if [301, 302, 303, 307, 308].contains(response.status), redirects < 3,
           let location = response.location, let next = URL(string: location, relativeTo: baseURL) {
            return try await request(next.absoluteString, method: method, headers: headers, body: body, redirects: redirects + 1)
        }
        return response
    }

    private static func parse(_ data: Data, error: Error?) -> Result<Response, Error> {
        guard let text = String(data: data, encoding: .isoLatin1),
              let headerEnd = text.range(of: "\r\n\r\n") else {
            return .failure(error ?? NSError(domain: "flyx", code: 12, userInfo: [NSLocalizedDescriptionKey: "响应无效"]))
        }
        let head = String(text[..<headerEnd.lowerBound])
        let lines = head.components(separatedBy: "\r\n")
        let status = Int(lines.first?.components(separatedBy: " ").dropFirst().first ?? "0") ?? 0
        var bodyText = String(text[headerEnd.upperBound...])
        var bodyData = Data(bodyText.utf8)
        if head.lowercased().contains("transfer-encoding: chunked") {
            bodyData = dechunk(bodyText)
        } else if let lengthLine = lines.first(where: { $0.lowercased().hasPrefix("content-length:") }),
                  let length = Int(lengthLine.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces) ?? "") {
            let raw = data.suffix(length)
            bodyData = Data(raw)
        }
        bodyText = ""
        let location = lines.first(where: { $0.lowercased().hasPrefix("location:") })
            .map { $0.components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces) }
        return .success(Response(status: status, body: bodyData, location: location))
    }

    private static func dechunk(_ text: String) -> Data {
        var data = Data()
        var rest = Substring(text)
        while let lineEnd = rest.range(of: "\r\n") {
            let sizeText = rest[..<lineEnd.lowerBound].split(separator: ";").first ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
            let start = lineEnd.upperBound
            guard rest.distance(from: start, to: rest.endIndex) >= size else { break }
            let chunk = rest[start..<rest.index(start, offsetBy: size)]
            data.append(Data(chunk.utf8))
            let after = rest.index(start, offsetBy: size)
            rest = rest[after...].drop(while: { $0 == "\r" || $0 == "\n" })
        }
        return data
    }
}
