import Foundation
import NetworkExtension
import Libmihomo

/// VPN 扩展：主 App 内的 sing-box 内核监听 127.0.0.1:7899，扩展负责把系统
/// HTTP/HTTPS 代理指向该端口（sing-box 内核不再由扩展启动）。
final class PacketTunnelProvider: NEPacketTunnelProvider {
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
        AggLog.write("startTunnel begin (sing-box kernel in App)")
        let proto = protocolConfiguration as? NETunnelProviderProtocol
        let proxyPort = (proto?.providerConfiguration?["proxyPort"] as? Int) ?? 7899
        let excludeIPs = (proto?.providerConfiguration?["excludeIPs"] as? [String]) ?? []
        AggLog.write("proxyPort=\(proxyPort) exclude=\(excludeIPs)")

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

        // 内核由主 App 中的 sing-box 提供；扩展只负责把系统代理指向 127.0.0.1:7899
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
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)? = nil) {
        let payload = lastError.isEmpty ? "ok" : lastError
        completionHandler?(Data(payload.utf8))
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}
