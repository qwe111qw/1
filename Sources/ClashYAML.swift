import Foundation

/// 把解析出的节点转成 mihomo/Clash 配置（订阅只给 base64 URI 列表时用）。
enum ClashYAML {
    static func generate(nodes: [ProxyNode], mixedPort: Int = 7899) -> String {
        var lines: [String] = []
        lines.append("mixed-port: \(mixedPort)")
        lines.append("allow-lan: false")
        lines.append("bind-address: 127.0.0.1")
        lines.append("mode: rule")
        lines.append("log-level: info")
        lines.append("external-controller: 127.0.0.1:9090")
        lines.append("ipv6: false")
        lines.append("dns:")
        lines.append("  enable: true")
        lines.append("  ipv6: false")
        lines.append("  nameserver:")
        lines.append("    - 1.1.1.1")
        lines.append("    - 8.8.8.8")
        lines.append("  enhanced-mode: redir-host")
        lines.append("proxies:")
        for node in nodes {
            guard let proxy = proxyLines(node) else { continue }
            lines.append(contentsOf: proxy)
        }
        lines.append("proxy-groups:")
        lines.append("  - name: PROXY")
        lines.append("    type: select")
        lines.append("    proxies:")
        for node in nodes {
            lines.append("      - \"\(escape(node.name))\"")
        }
        lines.append("rules:")
        lines.append("  - MATCH,PROXY")
        return lines.joined(separator: "\n")
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func proxyLines(_ node: ProxyNode) -> [String]? {
        let type = node.type.lowercased()
        var extra: [String: String] = [:]
        if let fields = node.fields {
            for (key, value) in fields where !["name", "type", "server", "port"].contains(key) {
                extra[key] = value
            }
        }
        var rawUser = ""
        var rawQuery: [String: String] = [:]
        if let raw = node.raw {
            (rawUser, rawQuery) = parseURI(raw)
        }

        var lines = ["  - name: \"\(escape(node.name))\"",
                     "    type: \(clashType(type))",
                     "    server: \(node.server)",
                     "    port: \(node.port)"]
        switch type {
        case "ss", "shadowsocks":
            var method = extra["cipher"] ?? ""
            var password = extra["password"] ?? ""
            if method.isEmpty || password.isEmpty {
                var user = rawUser
                user = user.removingPercentEncoding ?? user
                if let data = Data(base64Encoded: user, options: .ignoreUnknownCharacters),
                   let decoded = String(data: data, encoding: .utf8),
                   let colon = decoded.firstIndex(of: ":") {
                    method = String(decoded[..<colon])
                    password = String(decoded[decoded.index(after: colon)...])
                }
            }
            if method.isEmpty || password.isEmpty { return nil }
            lines.append("    cipher: \(method)")
            lines.append("    password: \"\(escape(password))\"")
            lines.append("    udp: true")
        case "anytls":
            let password = extra["password"] ?? rawUser
            lines.append("    password: \"\(escape(password))\"")
            lines.append("    udp: true")
            lines.append("    sni: \(extra["sni"] ?? rawQuery["sni"] ?? node.server)")
            lines.append("    skip-cert-verify: true")
        case "tuic":
            let uuid = extra["uuid"] ?? rawUser.split(separator: ":").first.map(String.init) ?? ""
            var pass = extra["password"] ?? ""
            if pass.isEmpty {
                let parts = rawUser.split(separator: ":", maxSplits: 1).map(String.init)
                pass = parts.count > 1 ? parts[1] : uuid
            }
            lines.append("    uuid: \(uuid)")
            lines.append("    password: \"\(escape(pass))\"")
            lines.append("    udp-relay-mode: native")
            if let alpn = extra["alpn"] ?? rawQuery["alpn"] { lines.append("    alpn: [\(alpn)]") }
            if let cc = extra["congestion-controller"] ?? rawQuery["congestion_control"] { lines.append("    congestion-controller: \(cc)") }
            if let sni = extra["sni"] ?? rawQuery["sni"] { lines.append("    sni: \(sni)") }
            lines.append("    skip-cert-verify: true")
        case "hysteria2", "hy2":
            let password = extra["password"] ?? rawUser
            lines.append("    password: \"\(escape(password))\"")
            if let sni = extra["sni"] ?? rawQuery["sni"] { lines.append("    sni: \(sni)") }
            if let obfs = extra["obfs"] ?? rawQuery["obfs"] {
                lines.append("    obfs: \(obfs)")
                if let op = extra["obfs-password"] ?? rawQuery["obfs-password"] {
                    lines.append("    obfs-password: \(op)")
                }
            }
            lines.append("    skip-cert-verify: true")
            lines.append("    up: \"50 Mbps\"")
            lines.append("    down: \"200 Mbps\"")
        case "vless":
            let uuid = extra["uuid"] ?? rawUser
            lines.append("    uuid: \(uuid)")
            if let flow = extra["flow"] ?? rawQuery["flow"] { lines.append("    flow: \(flow)") }
            lines.append("    network: \(extra["network"] ?? rawQuery["type"] ?? "tcp")")
            lines.append("    tls: true")
            if let sni = extra["servername"] ?? extra["sni"] ?? rawQuery["sni"] {
                lines.append("    servername: \(sni)")
            }
            lines.append("    skip-cert-verify: true")
            appendReality(&lines, extra: extra, query: rawQuery)
            let net = extra["network"] ?? rawQuery["type"] ?? "tcp"
            if net == "ws" {
                lines.append("    ws-opts:")
                lines.append("      path: \(extra["ws-opts.path"] ?? rawQuery["path"] ?? "/")")
                if let host = extra["ws-opts.headers.Host"] ?? extra["host"] ?? rawQuery["host"] {
                    lines.append("      headers:")
                    lines.append("        Host: \(host)")
                }
            }
        case "vmess":
            lines.append("    uuid: \(extra["uuid"] ?? "")")
            lines.append("    alterId: \(extra["alterId"] ?? "0")")
            lines.append("    cipher: \(extra["cipher"] ?? "auto")")
        case "trojan":
            lines.append("    password: \"\(escape(extra["password"] ?? rawUser))\"")
            lines.append("    udp: true")
            lines.append("    skip-cert-verify: true")
        default:
            return nil
        }
        return lines
    }

    private static func appendReality(_ lines: inout [String], extra: [String: String], query: [String: String]) {
        if let pbk = extra["reality-opts.public-key"] ?? query["pbk"] {
            lines.append("    reality-opts:")
            lines.append("      public-key: \(pbk)")
            if let sid = extra["reality-opts.short-id"] ?? query["sid"] {
                lines.append("      short-id: \(sid)")
            }
            lines.append("    client-fingerprint: \(extra["client-fingerprint"] ?? query["fp"] ?? "chrome")")
        }
    }

    private static func clashType(_ type: String) -> String {
        switch type {
        case "hy2": return "hysteria2"
        case "ss": return "ss"
        default: return type
        }
    }

    private static func parseURI(_ raw: String) -> (String, [String: String]) {
        guard let range = raw.range(of: "://") else { return ("", [:]) }
        var body = String(raw[range.upperBound...])
        if let hash = body.firstIndex(of: "#") { body = String(body[..<hash]) }
        var query: [String: String] = [:]
        if let q = body.firstIndex(of: "?") {
            for pair in body[body.index(after: q)...].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 { query[String(kv[0])] = String(kv[1]).removingPercentEncoding ?? String(kv[1]) }
            }
            body = String(body[..<q])
        }
        var user = ""
        if let at = body.lastIndex(of: "@") {
            user = String(body[..<at])
        }
        return (user, query)
    }

    private static func ssPassword(_ raw: String) -> String {
        guard let range = raw.range(of: "://") else { return "" }
        var user = String(raw[range.upperBound...])
        if let at = user.lastIndex(of: "@") { user = String(user[..<at]) }
        if let data = Data(base64Encoded: user, options: .ignoreUnknownCharacters),
           let decoded = String(data: data, encoding: .utf8),
           let colon = decoded.firstIndex(of: ":") {
            return String(decoded[decoded.index(after: colon)...])
        }
        return ""
    }
}
