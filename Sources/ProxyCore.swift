import Foundation
import Libbox

/// 用 sing-box 内核（Libbox）跑订阅节点：本地 mixed 入站 + 订阅出站。
final class ProxyCore {
    private var service: LibboxBoxService?
    private let bridge = FLXPlatformBridge()

    init() {
        bridge.onLog = { line in
            LogStore.shared.append("sing-box: " + (line ?? ""))
        }
    }

    var isRunning: Bool { service != nil }

    func start(singboxConfig: String) throws {
        var createError: NSError?
        guard let service = LibboxNewService(singboxConfig, bridge, &createError) else {
            throw createError ?? NSError(domain: "flyx.core", code: 1, userInfo: [NSLocalizedDescriptionKey: "内核创建失败"])
        }
        try service.start()
        self.service = service
    }

    func stop() {
        try? service?.close()
        service = nil
    }

    /// 把解析出来的节点拼成 sing-box 配置；本地开 mixed(SOCKS+HTTP) 入站。
    static func buildConfig(nodes: [ProxyNode], port: Int, global: Bool = false, ruleMode: Bool = false, compatPort: Int? = nil) -> String {
        var outbounds: [[String: Any]] = []
        for node in nodes {
            var item: [String: Any]?
            if let raw = node.raw {
                item = outbound(from: raw)
            }
            if item == nil, let fields = node.fields {
                item = outbound(fromClash: fields)
            }
            guard var built = item else { continue }
            built["tag"] = "proxy"
            outbounds.append(built)
        }
        if outbounds.isEmpty {
            outbounds = [["type": "direct", "tag": "direct"]]
        }
        outbounds.append(["type": "direct", "tag": "direct"])
        let finalTag = outbounds[0]["tag"] as? String ?? "direct"
        var route: [String: Any] = ["final": finalTag]
        if ruleMode {
            let rules: [[String: Any]] = [
                ["ip_is_private": true, "outbound": "direct"],
                ["domain_suffix": [".cn"], "outbound": "direct"],
            ]
            route["rules"] = rules
        }
        let config: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "inbounds": (compatPort != nil) ? [[
                "type": "mixed",
                "tag": "compat-in",
                "listen": "127.0.0.1",
                "listen_port": compatPort!,
            ]] : global ? [[
                "type": "tun",
                "tag": "tun-in",
                "inet4_address": ["172.19.0.1/30"],
                "mtu": 9000,
                "auto_route": false,
                "strict_route": false,
                "stack": "gvisor",
                "sniff": true,
            ]] : [[
                "type": "mixed",
                "tag": "mixed-in",
                "listen": "127.0.0.1",
                "listen_port": port,
            ]],
            "outbounds": outbounds,
            "route": route,
            "experimental": [
                "cache_file": [
                    "enabled": false,
                    "path": cachePath(),
                ],
                "clash_api": [
                    "external_controller": "127.0.0.1:9090",
                ],
            ],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: config)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// 给外部客户端（SFI/Shadowrocket）用的干净配置：去掉本机 clash api 与缓存路径。
    static func exportConfig(nodes: [ProxyNode], port: Int = 7890) -> String {
        var outbounds: [[String: Any]] = []
        for node in nodes {
            var item: [String: Any]?
            if let raw = node.raw { item = outbound(from: raw) }
            if item == nil, let fields = node.fields { item = outbound(fromClash: fields) }
            guard var built = item else { continue }
            built["tag"] = "proxy"
            outbounds.append(built)
        }
        outbounds.append(["type": "direct", "tag": "direct"])
        let config: [String: Any] = [
            "log": ["level": "warn", "timestamp": true],
            "inbounds": [[
                "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": port,
            ]],
            "outbounds": outbounds,
            "route": ["final": "proxy"],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted])) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// 沙盒里可写的缓存路径（缓存实际关闭，但部分版本仍会打开文件）。
    static func cachePath() -> String {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("flyx-cache.db").path
    }

    /// Clash 字段（name/type/server/port/uuid/password/cipher/tls/network/ws-opts…）转 outbound。
    static func outbound(fromClash fields: [String: String]) -> [String: Any]? {
        guard let server = fields["server"], let portText = fields["port"], let port = Int(portText) else { return nil }
        let type = (fields["type"] ?? "").lowercased()
        var item: [String: Any] = ["server": server, "server_port": port]
        switch type {
        case "vless":
            item["type"] = "vless"
            item["uuid"] = fields["uuid"] ?? ""
        case "vmess":
            item["type"] = "vmess"
            item["uuid"] = fields["uuid"] ?? ""
            item["security"] = fields["cipher"] ?? "auto"
            item["alter_id"] = Int(fields["alterId"] ?? "0") ?? 0
        case "trojan":
            item["type"] = "trojan"
            item["password"] = fields["password"] ?? ""
        case "ss", "shadowsocks":
            item["type"] = "shadowsocks"
            item["method"] = fields["cipher"] ?? ""
            item["password"] = fields["password"] ?? ""
        case "hysteria2", "hy2":
            item["type"] = "hysteria2"
            item["password"] = fields["auth"] ?? fields["password"] ?? ""
        case "hysteria":
            item["type"] = "hysteria"
            item["auth_str"] = fields["auth-str"] ?? fields["auth_str"] ?? ""
            item["up_mbps"] = Int(fields["up"] ?? "10") ?? 10
            item["down_mbps"] = Int(fields["down"] ?? "50") ?? 50
        case "tuic":
            item["type"] = "tuic"
            item["uuid"] = fields["uuid"] ?? ""
            item["password"] = fields["password"] ?? ""
        case "anytls":
            item["type"] = "anytls"
            item["password"] = fields["password"] ?? ""
        case "socks5", "socks":
            item["type"] = "socks"
            if let user = fields["username"] { item["username"] = user }
            if let pass = fields["password"] { item["password"] = pass }
        case "http":
            item["type"] = "http"
            if let user = fields["username"] { item["username"] = user }
            if let pass = fields["password"] { item["password"] = pass }
            if fields["tls"] == "true" { item["tls"] = ["enabled": true] }
        case "snell":
            item["type"] = "snell"
            item["psk"] = fields["psk"] ?? ""
        case "ssh":
            item["type"] = "ssh"
            item["user"] = fields["username"] ?? ""
            item["password"] = fields["password"] ?? ""
        case "wireguard":
            item["type"] = "wireguard"
            item["private_key"] = fields["private-key"] ?? ""
            if let addr = fields["ip"] { item["local_address"] = [addr] }
        default:
            return nil
        }
        if fields["tls"] == "true" || fields["tls"] == "1" || type == "trojan" || type == "hysteria2" {
            var tls: [String: Any] = ["enabled": true]
            if let sni = fields["servername"] ?? fields["sni"] { tls["server_name"] = sni }
            if type == "hysteria2" && fields["skip-cert-verify"] != "false" {
                tls["insecure"] = true
            }
            if let fp = fields["client-fingerprint"] {
                tls["utls"] = ["enabled": true, "fingerprint": fp]
            }
            if fields["skip-cert-verify"] == "true" { tls["insecure"] = true }
            var reality: [String: Any] = [:]
            if let pbk = fields["reality-opts.public-key"] { reality["public_key"] = pbk }
            if let sid = fields["reality-opts.short-id"] { reality["short_id"] = sid }
            if !reality.isEmpty {
                tls["reality"] = reality
                if tls["utls"] == nil { tls["utls"] = ["enabled": true, "fingerprint": "chrome"] }
            }
            item["tls"] = tls
        }
        if let flow = fields["flow"], !flow.isEmpty { item["flow"] = flow }
        if let network = fields["network"], network == "ws" {
            var ws: [String: Any] = ["type": "ws",
                                     "path": fields["ws-opts.path"] ?? fields["path"] ?? "/"]
            if let host = fields["ws-opts.headers.Host"] ?? fields["ws-host"] ?? fields["host"] {
                ws["headers"] = ["Host": host]
            }
            item["transport"] = ws
        } else if let network = fields["network"], network == "grpc" {
            item["transport"] = ["type": "grpc",
                                 "service_name": fields["grpc-opts.grpc-service-name"] ?? ""]
        }
        return item
    }

    /// 把一个订阅 URI 转成 sing-box outbound；字段不全就返回 nil。
    static func outbound(from raw: String) -> [String: Any]? {
        guard let range = raw.range(of: "://") else { return nil }
        let scheme = String(raw[raw.startIndex..<range.lowerBound]).lowercased()
        var body = String(raw[range.upperBound...])
        if let hash = body.firstIndex(of: "#") { body = String(body[..<hash]) }
        var query: [String: String] = [:]
        if let q = body.firstIndex(of: "?") {
            for pair in body[body.index(after: q)...].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 {
                    let key = String(kv[0])
                    query[key] = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                }
            }
            body = String(body[..<q])
        }
        var userInfo = ""
        var hostPort = body
        if let at = body.lastIndex(of: "@") {
            userInfo = String(body[..<at])
            hostPort = String(body[body.index(after: at)...])
        }
        let parts = hostPort.split(separator: ":")
        guard parts.count >= 2, let port = Int(parts.last ?? "") else { return nil }
        let host = parts.dropLast().joined(separator: ":")

        func transport() -> [String: Any]? {
            let type = query["type"] ?? "tcp"
            switch type {
            case "ws":
                var ws: [String: Any] = ["type": "ws", "path": query["path"] ?? "/"]
                if let h = query["host"] { ws["headers"] = ["Host": h] }
                return ws
            case "grpc":
                return ["type": "grpc", "service_name": query["serviceName"] ?? ""]
            case "httpupgrade":
                var hu: [String: Any] = ["type": "httpupgrade", "path": query["path"] ?? "/"]
                if let h = query["host"] { hu["host"] = h }
                return hu
            default:
                return nil
            }
        }

        func tls(serverName: String?) -> [String: Any]? {
            let security = query["security"] ?? ""
            guard security == "tls" || security == "reality" || query["sni"] != nil else { return nil }
            var tls: [String: Any] = ["enabled": true]
            if let sni = query["sni"] ?? serverName { tls["server_name"] = sni }
            if let fp = query["fp"] { tls["utls"] = ["enabled": true, "fingerprint": fp] }
            if query["allowInsecure"] == "1" || query["insecure"] == "1" { tls["insecure"] = true }
            if security == "reality" {
                var reality: [String: Any] = [:]
                if let pbk = query["pbk"] { reality["public_key"] = pbk }
                if let sid = query["sid"] { reality["short_id"] = sid }
                tls["reality"] = reality
                if tls["utls"] == nil { tls["utls"] = ["enabled": true, "fingerprint": "chrome"] }
            }
            return tls
        }

        switch scheme {
        case "vless":
            guard !userInfo.isEmpty else { return nil }
            var item: [String: Any] = ["type": "vless", "server": host, "server_port": port, "uuid": userInfo]
            if let flow = query["flow"], !flow.isEmpty { item["flow"] = flow }
            var vlessTLS = tls(serverName: query["sni"]) ?? ["enabled": true]
            if let pbk = query["pbk"] {
                var reality: [String: Any] = ["public_key": pbk]
                if let sid = query["sid"] { reality["short_id"] = sid }
                vlessTLS["reality"] = reality
                if vlessTLS["utls"] == nil {
                    vlessTLS["utls"] = ["enabled": true, "fingerprint": query["fp"] ?? "chrome"]
                }
            }
            if query["allowInsecure"] == "1" { vlessTLS["insecure"] = true }
            item["tls"] = vlessTLS
            if let tr = transport() { item["transport"] = tr }
            return item
        case "vmess":
            guard let data = Data(base64Encoded: userInfo, options: .ignoreUnknownCharacters),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let server = obj["add"] as? String,
                  let port = Int((obj["port"] as? String) ?? "") else { return nil }
            var item: [String: Any] = ["type": "vmess", "server": server, "server_port": port,
                                       "uuid": (obj["id"] as? String) ?? "",
                                       "security": (obj["scy"] as? String) ?? "auto",
                                       "alter_id": Int((obj["aid"] as? String) ?? "0") ?? 0]
            if let net = obj["net"] as? String, net == "ws" {
                item["transport"] = ["type": "ws", "path": (obj["path"] as? String) ?? "/",
                                     "headers": ["Host": (obj["host"] as? String) ?? ""]]
            }
            if (obj["tls"] as? String) == "tls" {
                item["tls"] = ["enabled": true, "server_name": (obj["sni"] as? String) ?? ""]
            }
            return item
        case "trojan":
            guard !userInfo.isEmpty else { return nil }
            var item: [String: Any] = ["type": "trojan", "server": host, "server_port": port, "password": userInfo]
            var trojanTLS = tls(serverName: query["sni"]) ?? ["enabled": true]
            if query["allowInsecure"] == nil && query["insecure"] == nil {
                trojanTLS["insecure"] = true
            }
            item["tls"] = trojanTLS
            if let tr = transport() { item["transport"] = tr }
            return item
        case "ss", "shadowsocks":
            var method = ""
            var password = ""
            if userInfo.contains(":") {
                let kv = userInfo.split(separator: ":", maxSplits: 1)
                method = String(kv[0])
                password = kv.count > 1 ? String(kv[1]) : ""
            } else if let data = Data(base64Encoded: userInfo, options: .ignoreUnknownCharacters),
                      let decoded = String(data: data, encoding: .utf8), decoded.contains(":") {
                let kv = decoded.split(separator: ":", maxSplits: 1)
                method = String(kv[0])
                password = kv.count > 1 ? String(kv[1]) : ""
            }
            guard !method.isEmpty, !password.isEmpty else { return nil }
            return ["type": "shadowsocks", "server": host, "server_port": port,
                    "method": method, "password": password]
        case "hysteria2", "hy2":
            var item: [String: Any] = ["type": "hysteria2", "server": host, "server_port": port]
            item["password"] = userInfo
            var tls: [String: Any] = ["enabled": true]
            if let sni = query["sni"] { tls["server_name"] = sni }
            if query["insecure"] == "1" || query["insecure"] == "true" || query["insecure"] == nil { tls["insecure"] = true }
            item["tls"] = tls
            if let obfs = query["obfs"], !obfs.isEmpty {
                item["obfs"] = ["type": obfs, "password": query["obfs-password"] ?? ""]
            }
            return item
        case "anytls":
            guard !userInfo.isEmpty else { return nil }
            var item: [String: Any] = ["type": "anytls", "server": host, "server_port": port, "password": userInfo]
            var tls: [String: Any] = ["enabled": true]
            if let sni = query["sni"] { tls["server_name"] = sni }
            if query["insecure"] == "1" { tls["insecure"] = true }
            item["tls"] = tls
            return item
        case "tuic":
            let kv = userInfo.split(separator: ":", maxSplits: 1)
            guard kv.count == 2 else { return nil }
            return ["type": "tuic", "server": host, "server_port": port,
                    "uuid": String(kv[0]), "password": String(kv[1]),
                    "tls": ["enabled": true]]
        default:
            return nil
        }
    }

}
