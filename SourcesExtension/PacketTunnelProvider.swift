import Foundation
import NetworkExtension
import Libbox

/// 全局代理：Packet Tunnel 接管全部流量，交给 sing-box 的 TUN 入站。
final class PacketTunnelProvider: NEPacketTunnelProvider {
    private var service: LibboxBoxService?
    private let bridge = FLXTunnelBridge()
    private var utun: Int32 = -1
    private var lastError = ""

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        Task {
            do {
                try await setUpTunnel(options: options)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }
    }

    private func setUpTunnel(options: [String: NSObject]?) async throws {
        AggLog.write("startTunnel begin")
        let proto = protocolConfiguration as? NETunnelProviderProtocol
        let config = (proto?.providerConfiguration?["singboxConfig"] as? String) ?? ""
        let mode = (proto?.providerConfiguration?["mode"] as? String) ?? "proxy"
        let proxyPort = (proto?.providerConfiguration?["proxyPort"] as? Int) ?? 7890
        let excludeIPs = (proto?.providerConfiguration?["excludeIPs"] as? [String]) ?? []
        AggLog.write("providerConfiguration keys: \(proto?.providerConfiguration?.keys.map { "\($0)" } ?? [])")
        AggLog.write("mode=\(mode) configLen=\(config.count)")
        guard !config.isEmpty else {
            throw NSError(domain: "flyx.tunnel", code: 1, userInfo: [NSLocalizedDescriptionKey: "没有下发配置"])
        }
        bridge.provider = self
        if mode == "proxy" {
            // 代理模式：接管默认路由但排除回环和 DNS，系统 HTTP/HTTPS 代理指向扩展内 mixed 入站。
            let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
            let ipv4 = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
            ipv4.includedRoutes = [NEIPv4Route.default()]
            var excluded: [NEIPv4Route] = [
                NEIPv4Route(destinationAddress: "127.0.0.0", subnetMask: "255.0.0.0"),
                NEIPv4Route(destinationAddress: "1.1.1.1", subnetMask: "255.255.255.255"),
                NEIPv4Route(destinationAddress: "8.8.8.8", subnetMask: "255.255.255.255"),
            ]
            // 节点服务器本身不能进隧道，否则 sing-box 自己连节点会绕回隧道造成 i/o timeout。
            for ip in excludeIPs where !ip.isEmpty {
                excluded.append(NEIPv4Route(destinationAddress: ip, subnetMask: "255.255.255.255"))
            }
            ipv4.excludedRoutes = excluded
            settings.ipv4Settings = ipv4
            settings.dnsSettings = NEDNSSettings(servers: ["1.1.1.1", "8.8.8.8"])
            let proxy = NEProxySettings()
            let server = NEProxyServer(address: "127.0.0.1", port: proxyPort)
            proxy.httpServer = server
            proxy.httpsServer = server
            proxy.httpEnabled = true
            proxy.httpsEnabled = true
            proxy.matchDomains = [""]
            settings.proxySettings = proxy
            try await setTunnelNetworkSettings(settings)
            AggLog.write("proxy settings applied -> embedded mixed 127.0.0.1:\(proxyPort)")
        } else {

            // TUN 模式：设置和 utun fd 都由 openTun 回调从系统 packetFlow 获取，
            // 不自己再开 utun（会干扰系统隧道）。
        }
        var createError: NSError?
        guard let service = LibboxNewService(config, bridge, &createError) else {
            lastError = createError?.localizedDescription ?? "内核创建失败"
            AggLog.write("libbox create error: \(lastError)")
            // 兼容代理模式下即使内核起不来也先把隧道立住，错误写进日志返回给 App。
            if mode == "proxy" { return }
            throw createError ?? NSError(domain: "flyx.tunnel", code: 2, userInfo: [NSLocalizedDescriptionKey: "内核创建失败"])
        }
        do {
            AggLog.write("starting libbox")
            try service.start()
            self.service = service
            lastError = ""
            AggLog.write("libbox started")
        } catch {
            lastError = error.localizedDescription
            AggLog.write("libbox error: \(error.localizedDescription)")
            if mode == "proxy" { return }
            throw error
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
        let payload = lastError.isEmpty ? "ok" : lastError
        completionHandler?(Data(payload.utf8))
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        try? service?.close()
        service = nil
        if utun >= 0 { close(utun); utun = -1 }
        completionHandler()
    }

    private func teardown() {
        try? service?.close()
        service = nil
        if utun >= 0 { close(utun); utun = -1 }
    }

    private func applySettings() async throws {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "172.19.0.1")
        let ipv4 = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        settings.ipv4Settings = ipv4
        settings.dnsSettings = NEDNSSettings(servers: ["1.1.1.1", "8.8.8.8"])
        settings.mtu = 9000
        try await setTunnelNetworkSettings(settings)
    }
}
