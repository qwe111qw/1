import Foundation
import Libmihomo

/// sing-box 内核驱动（Go 桥接层保留旧 Libmihomo 符号名）：接收 Clash YAML，内部转换为 sing-box 配置。
final class ProxyCore {
    static let shared = ProxyCore()
    private(set) var running = false

    func start(yaml: String, homeDir: String? = nil) throws {
        let home = homeDir ?? ProxyCore.makeHomeDir()
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        var error: NSError?
        if !LibmihomoStart(yaml, home, &error) {
            throw error ?? NSError(domain: "flyx.singbox", code: 1,
                                   userInfo: [NSLocalizedDescriptionKey: "sing-box 启动失败"])
        }
        running = true
    }

    func stop() {
        LibmihomoStop()
        running = false
    }

    static func makeHomeDir() -> String {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("singbox").path
    }

    /// 把订阅 YAML 的顶层网络设置替换成我们的（mixed-port / 关闭 tun 等），其余 proxies/rules 原样保留。
    static func transform(yaml: String, mixedPort: Int, enableTun: Bool, excludeIPs: [String] = [], forceNode: String = "") -> String {
        var out: [String] = []
        var skippingIndent = 0
        var dropKeys = ["mixed-port", "port", "socks-port", "redir-port", "tproxy-port",
                        "allow-lan", "bind-address", "mode", "log-level", "tun", "dns",
                        "external-controller", "secret", "ipv6"]
        if !forceNode.isEmpty {
            // 强制全部流量走选中的节点：去掉默认订阅规则与策略组
            dropKeys += ["rules", "proxy-groups", "rule-providers"]
        }
        for line in yaml.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = String(line)
            let indent = text.prefix { $0 == " " }.count
            if skippingIndent > 0 {
                if text.trimmingCharacters(in: .whitespaces).isEmpty || indent > skippingIndent {
                    continue
                }
                skippingIndent = 0
            }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if indent == 0, let colon = trimmed.firstIndex(of: ":") {
                let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
                if dropKeys.contains(key) {
                    skippingIndent = indent + 1
                    continue
                }
            }
            out.append(text)
        }
        var header = """
        mixed-port: \(mixedPort)
        allow-lan: false
        bind-address: 127.0.0.1
        mode: rule
        log-level: info
        ipv6: false
        external-controller: 127.0.0.1:9090
        dns:
          enable: true
          ipv6: false
          nameserver:
            - 223.5.5.5
            - 119.29.29.29
          enhanced-mode: redir-host

        """
        if enableTun {
            header += """
            tun:
              enable: true
              stack: gvisor
              auto-route: false
              auto-detect-interface: false
              dns-hijack: []
              mtu: 9000
              file-descriptor: __FD__

            """
        } else {
            header += "tun:\n  enable: false\n\n"
        }
        var body = out.joined(separator: "\n")
        if !forceNode.isEmpty {
            let escaped = forceNode.replacingOccurrences(of: "\\\\", with: "\\\\\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            body += "\nrules:\n  - \"MATCH,\(escaped)\"\n"
        }
        return header + body
    }
}
