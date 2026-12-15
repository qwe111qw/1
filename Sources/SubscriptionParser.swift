import Foundation

/// 一条订阅节点：协议、地址、端口，以及建议使用的内核。
struct ProxyNode: Identifiable, Codable {
    let id = UUID()
    let name: String
    let type: String
    let server: String
    let port: Int
    let raw: String?
    var fields: [String: String]? = nil

    enum CodingKeys: String, CodingKey { case name, type, server, port, raw }

    /// 市面内核的自动匹配：这些协议优先交给 sing-box，其它交给 xray/hysteria。
    var engine: String {
        switch type.lowercased() {
        case "vless", "vmess", "trojan", "shadowsocks", "ss", "wireguard", "anytls", "ssh":
            return "sing-box"
        case "hysteria2", "hy2", "hysteria":
            return "hysteria2"
        case "tuic":
            return "sing-box"
        case "snell":
            return "sing-box"
        default:
            return "sing-box"
        }
    }
}

/// 订阅解析：支持 sing-box JSON、Clash YAML（基础）、base64 节点列表、明文 URI 列表。
enum SubscriptionParser {
    static func parse(data: Data) -> [ProxyNode] {
        if let text = String(data: data, encoding: .utf8) {
            if let nodes = parseJSON(text), !nodes.isEmpty { return nodes }
            if let nodes = parseClash(text), !nodes.isEmpty { return nodes }
            let direct = parseURIList(text)
            if !direct.isEmpty { return direct }
            if let decoded = decodeBase64(text) {
                let nodes = parseURIList(decoded)
                if !nodes.isEmpty { return nodes }
            }
        }
        if let decoded = decodeBase64(String(data: data, encoding: .utf8) ?? "") {
            return parseURIList(decoded)
        }
        return []
    }

    static func decodeBase64(_ text: String) -> String? {
        var cleaned = text.replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .trimmingCharacters(in: .whitespaces)
        cleaned = cleaned.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        if let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters),
           let decoded = String(data: data, encoding: .utf8), decoded.contains("://") {
            return decoded
        }
        // 补齐 padding 再试一次
        let remainder = cleaned.count % 4
        if remainder != 0 {
            cleaned += String(repeating: "=", count: 4 - remainder)
            if let data = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters),
               let decoded = String(data: data, encoding: .utf8), decoded.contains("://") {
                return decoded
            }
        }
        return nil
    }

    static func parseJSON(_ text: String) -> [ProxyNode]? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var outbounds: [[String: Any]] = []
        if let list = object["outbounds"] as? [[String: Any]] {
            outbounds = list
        } else if let list = object["proxies"] as? [[String: Any]] {
            outbounds = list
        }
        let nodes = outbounds.compactMap { item -> ProxyNode? in
            let type = (item["type"] as? String) ?? ""
            let server = (item["server"] as? String) ?? ""
            let port = (item["server_port"] as? Int) ?? (item["port"] as? Int) ?? 0
            guard !type.isEmpty, !server.isEmpty, port > 0 else { return nil }
            if ["direct", "block", "dns", "selector", "urltest"].contains(type) { return nil }
            let tag = (item["tag"] as? String) ?? (item["name"] as? String) ?? "\(type) \(server)"
            return ProxyNode(name: tag, type: type, server: server, port: port, raw: nil)
        }
        return nodes
    }

    static func parseClash(_ text: String) -> [ProxyNode]? {
        guard text.contains("proxies:") else { return nil }
        var nodes: [ProxyNode] = []
        var current: [String: String]?
        var stack: [(Int, String)] = []
        var inProxies = false

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("proxies:") {
                inProxies = true
                continue
            }
            guard inProxies else { continue }
            if !line.isEmpty && !rawLine.hasPrefix(" ") && !rawLine.hasPrefix("-") && !line.hasPrefix("-") {
                inProxies = false
                continue
            }
            let indent = rawLine.prefix { $0 == " " }.count
            var content = line
            var isNewItem = false
            if content.hasPrefix("- ") {
                isNewItem = true
                content = String(content.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if content == "-" {
                continue
            }
            if isNewItem {
                if let item = current.flatMap(makeNode) { nodes.append(item) }
                current = [:]
                stack = []
            }
            guard let kv = keyValue(content), current != nil else { continue }
            while let top = stack.last, top.0 >= indent { stack.removeLast() }
            let fullKey = (stack.map { $0.1 } + [kv.0]).joined(separator: ".")
            if kv.1.isEmpty {
                stack.append((indent, kv.0))
            } else {
                current?[fullKey] = kv.1
            }
        }
        if let item = current.flatMap(makeNode) { nodes.append(item) }
        return nodes.isEmpty ? nil : nodes
    }

    private static func keyValue(_ text: String) -> (String, String)? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let key = String(text[..<colon]).trimmingCharacters(in: .whitespaces)
        var value = String(text[text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        value = value.replacingOccurrences(of: " #", with: "#")
        guard !key.isEmpty, !value.isEmpty else { return nil }
        return (key.lowercased(), value)
    }

    private static func makeNode(_ map: [String: String]) -> ProxyNode? {
        guard let name = map["name"], let server = map["server"],
              let portText = map["port"], let port = Int(portText), port > 0 else { return nil }
        return ProxyNode(name: name, type: map["type"] ?? "unknown", server: server, port: port, raw: nil, fields: map)
    }

    private static func value(in line: String, key: String) -> String {
        guard let range = line.range(of: "\(key):") else { return "" }
        var rest = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
        if rest.hasPrefix("{") || rest.hasPrefix("\"") { rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: "{}")) }
        let stop = rest.firstIndex(where: { $0 == "," || $0 == "}" }) ?? rest.endIndex
        return String(rest[..<stop]).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    static func parseURIList(_ text: String) -> [ProxyNode] {
        var nodes: [ProxyNode] = []
        for rawLine in text.split(separator: "\n") {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            guard let schemeEnd = line.range(of: "://") else { continue }
            let scheme = String(line[line.startIndex..<schemeEnd.lowerBound]).lowercased()
            let supported = ["vless", "vmess", "trojan", "ss", "shadowsocks", "hysteria2", "hy2", "tuic", "anytls"]
            guard supported.contains(scheme) else { continue }
            var body = String(line[schemeEnd.upperBound...])
            var name = "\(scheme) node"
            if let hash = body.firstIndex(of: "#") {
                name = String(body[body.index(after: hash)...]).removingPercentEncoding ?? name
                body = String(body[..<hash])
            }
            if let query = body.firstIndex(of: "?") { body = String(body[..<query]) }
            if scheme == "vmess" {
                // vmess://base64(json)
                if let data = Data(base64Encoded: body), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    let server = (obj["add"] as? String) ?? ""
                    let port = Int((obj["port"] as? String) ?? "") ?? 0
                    if !server.isEmpty, port > 0 {
                        nodes.append(ProxyNode(name: name, type: "vmess", server: server, port: port, raw: line))
                    }
                }
                continue
            }
            var hostPort = body
            if let at = body.lastIndex(of: "@") { hostPort = String(body[body.index(after: at)...]) }
            let parts = hostPort.split(separator: ":")
            guard parts.count >= 2, let port = Int(parts.last ?? "") else { continue }
            let host = parts.dropLast().joined(separator: ":")
            nodes.append(ProxyNode(name: name, type: scheme, server: host, port: port, raw: line))
        }
        return nodes
    }
}
