import Foundation
import NetworkExtension
import Libmihomo

/// VPN 扩展：
/// - proxy 模式：只设置系统 HTTP/HTTPS 代理到主 App 内的 mihomo mixed 端口；
/// - tunnel 模式：由扩展启动 mihomo，使用 TUN 入站接管全部流量。
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var mihomoStarted = false
    private var lastError = ""

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        Task {
            do {
                try await setUp()
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }
    }

    private func setUp() async throws {
        AggLog.write("startTunnel begin")
        let proto = protocolConfiguration as? NETunnelProviderProtocol
        let config = (proto?.providerConfiguration?["clashConfig"] as? String) ?? ""
        let mode = (proto?.providerConfiguration?["mode"] as? String) ?? "proxy"
        let proxyPort = (proto?.providerConfiguration?["proxyPort"] as? Int) ?? 7899
        let excludeIPs = (proto?.providerConfiguration?["excludeIPs"] as? [String]) ?? []
        AggLog.write("mode=\(mode) configLen=\(config.count) exclude=\(excludeIPs)")

        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "172.19.0.1")
        let ipv4 = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        var excluded: [NEIPv4Route] = [
            NEIPv4Route(destinationAddress: "127.0.0.0", subnetMask: "255.0.0.0"),
            NEIPv4Route(destinationAddress: "223.5.5.5", subnetMask: "255.255.255.255"),
            NEIPv4Route(destinationAddress: "119.29.29.29", subnetMask: "255.255.255.255"),
        ]
        for ip in excludeIPs where !ip.isEmpty {
            excluded.append(NEIPv4Route(destinationAddress: ip, subnetMask: "255.255.255.255"))
        }
        ipv4.excludedRoutes = excluded
        settings.ipv4Settings = ipv4
        settings.dnsSettings = NEDNSSettings(servers: ["223.5.5.5", "119.29.29.29"])

        if mode == "proxy" {
            let proxy = NEProxySettings()
            let server = NEProxyServer(address: "127.0.0.1", port: proxyPort)
            proxy.httpServer = server
            proxy.httpsServer = server
            proxy.httpEnabled = true
            proxy.httpsEnabled = true
            proxy.matchDomains = [""]
            settings.proxySettings = proxy
            try await setTunnelNetworkSettings(settings)
            AggLog.write("proxy settings applied -> 127.0.0.1:\(proxyPort)")
            lastError = ""
            return
        } else {
            // tunnel 模式：设置系统隧道，mihomo 用 file-descriptor 接管。
            try await setTunnelNetworkSettings(settings)
            AggLog.write("tun settings applied")
        }
        guard !config.isEmpty else {
            throw NSError(domain: "flyx.tunnel", code: 1, userInfo: [NSLocalizedDescriptionKey: "没有下发配置"])
        }
        // 把系统 utun fd 填进配置，mihomo 直接读系统隧道，避免自开 utun 导致没路由。
        var fd = mode == "tunnel" ? LibmihomoTunnelFD() : -1
        AggLog.write("fd scan=\(fd)")
        if fd < 0 {
            fd = Int32(FLXGetPacketFlowFD(self))
            AggLog.write("fd kvc=\(fd)")
        }
        AggLog.write("using fd=\(fd)")
        var finalConfig = config
        if mode == "tunnel" {
            if fd >= 0 {
                finalConfig = config.replacingOccurrences(of: "__FD__", with: "\(fd)")
            } else {
                finalConfig = config.replacingOccurrences(of: "\n  file-descriptor: __FD__", with: "")
            }
        }
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let home = base.appendingPathComponent("mihomo").path
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        var error: NSError?
        if !LibmihomoStart(finalConfig, home, &error) {
            let message = error?.localizedDescription ?? "mihomo 启动失败"
            lastError = message
            AggLog.write("mihomo error: \(message)")
            // 保持隧道已连接状态，让 App 能取回错误信息。
            return
        }
        AggLog.write("mihomo started")
        mihomoStarted = true
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
        let payload = lastError.isEmpty ? "ok" : lastError
        completionHandler?(Data(payload.utf8))
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        if mihomoStarted {
            LibmihomoStop()
            mihomoStarted = false
        }
        completionHandler()
    }
}
