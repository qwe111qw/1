import Foundation

/// 解析域名到 IPv4 列表（用于隧道排除节点本身，避免连接节点被路由回隧道）。
enum Resolver {
    static func ipv4(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0 else { return [] }
        defer { freeaddrinfo(result) }
        var out: [String] = []
        var cursor = result
        while let info = cursor {
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            if let addr = info.pointee.ai_addr {
                let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
                    inet_ntop(AF_INET, &sin.pointee.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN))
                }
                if ip != nil {
                    let text = String(cString: buffer)
                    if !text.isEmpty { out.append(text) }
                }
            }
            cursor = info.pointee.ai_next
        }
        return out
    }
}
