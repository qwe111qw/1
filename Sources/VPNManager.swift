import Foundation
import NetworkExtension

/// 管理 Packet Tunnel 扩展：把 sing-box 配置写进 App Group，再启动 VPN。
enum VPNManager {
    static let groupID = "group.com.flyx.agg"
    static let tunnelBundleID = "com.flyx.agg.tunnel"

    /// lite 版（无扩展）不能建 VPN。
    static var hasTunnel: Bool {
        guard let plugins = Bundle.main.builtInPlugInsURL else { return false }
        return FileManager.default.fileExists(atPath: plugins.appendingPathComponent("FlyxAggTunnel.appex").path)
    }

    static func reset() async {
        let managers = try? await NETunnelProviderManager.loadAllFromPreferences()
        for manager in managers ?? [] {
            try? await manager.removeFromPreferences()
        }
    }

    static func start(singboxConfig: String, mode: String = "proxy", proxyPort: Int = 7899, excludeIPs: [String] = []) async throws {
        guard hasTunnel else {
            throw NSError(domain: "flyx.vpn", code: 10, userInfo: [NSLocalizedDescriptionKey: "当前是 lite 版，没有 VPN 扩展，请安装 vpn 版"])
        }
        // 复用已有 VPN 配置，只在第一次连接时创建。
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        let manager = managers.first ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = tunnelBundleID
        proto.serverAddress = "flyx"
        proto.providerConfiguration = ["singboxConfig": singboxConfig, "mode": mode, "proxyPort": proxyPort, "excludeIPs": excludeIPs]
        manager.protocolConfiguration = proto
        manager.localizedDescription = "FlyxAgg"
        manager.isEnabled = true
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
        try manager.connection.startVPNTunnel()
    }

    static func stop() async {
        let managers = try? await NETunnelProviderManager.loadAllFromPreferences()
        managers?.forEach { $0.connection.stopVPNTunnel() }
    }

    /// 向扩展查询最近一次错误。
    static func providerMessage() async -> String {
        guard let managers = try? await NETunnelProviderManager.loadAllFromPreferences(),
              let session = managers.first?.connection as? NETunnelProviderSession else { return "" }
        return await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(Data("status".utf8)) { data in
                    continuation.resume(returning: data.flatMap { String(data: $0, encoding: .utf8) } ?? "")
                }
            } catch {
                continuation.resume(returning: "无法连接扩展：\(error.localizedDescription)")
            }
        }
    }

    static func status() async -> NEVPNStatus {
        let managers = try? await NETunnelProviderManager.loadAllFromPreferences()
        return managers?.first?.connection.status ?? .invalid
    }

    static func isActive() async -> Bool {
        let managers = try? await NETunnelProviderManager.loadAllFromPreferences()
        return managers?.first?.connection.status == .connected
    }
}
