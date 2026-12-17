import SwiftUI
import NetworkExtension

struct ContentView: View {
    @AppStorage("panel.url") private var panelURL = ""
    @AppStorage("panel.token") private var panelToken = ""
    @AppStorage("agg.entries") private var entriesText = ""
    @AppStorage("agg.token") private var token = ""
    @AppStorage("agg.port") private var port = 1080

    @AppStorage("panel.user") private var username = ""
    @State private var password = ""
    @State private var groups: [PanelAPI.Group] = []
    @State private var myNodes: [PanelAPI.NodeItem] = []
    @State private var selectedGroup = 0
    @State private var busy = false
    @State private var running = false
    @State private var logs: [String] = []
    @State private var testing = false
    @State private var speed = ""
    @State private var server: Socks5Server?
    @State private var subURL = ""
    @State private var subNodes: [ProxyNode] = []
    @State private var clashYAML = ""
    @State private var importing = false
    @State private var savedSubs: [SavedSub] = SavedSub.load()
    @State private var latency: [String: Int] = [:]
    @State private var newSubName = ""
    @State private var showAddSub = false
    @State private var coreRunning = false
    @AppStorage("agg.selectedNode") private var selectedNode = ""
    @AppStorage("agg.ruleMode") private var routeMode = 0
    @State private var vpnMode = 1
    @State private var exitIP = ""
    @State private var vpnStatus = "未连接"
    @State private var usage = "—"
    @State private var usageTimer: Timer?
    @State private var extLogTimer: Timer?
    @State private var seenExtLines: Set<String> = []
    @State private var exportURL: URL?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    header
                    accountCard
                    subscriptionCard
                    aggregateCard
                    actionsCard
                    logCard
                }
                .padding(16)
            }
            .background(
                LinearGradient(colors: [Color(red: 0.05, green: 0.07, blue: 0.12), Color(red: 0.08, green: 0.12, blue: 0.2)],
                               startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            )
            .onAppear {
                if subNodes.isEmpty { subNodes = loadNodes() }
            }
            .navigationTitle("FlyxAgg")
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .font(.system(size: 30)).foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text("FlyxAgg").font(.title2.bold())
                    Text("sing-box 内核").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(coreRunning ? "内核运行中" : "未连接")
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(coreRunning ? Color.green.opacity(0.2) : Color.white.opacity(0.08))
                    .foregroundStyle(coreRunning ? .green : .secondary)
                    .clipShape(Capsule())
            }
            if !speed.isEmpty { Text(speed).font(.caption).foregroundStyle(.cyan) }
            if !exitIP.isEmpty {
                Text("出口 IP：\(exitIP)").font(.caption).foregroundStyle(.green)
            }
            Text("使用情况：\(usage)").font(.caption).foregroundStyle(.secondary)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(cardBackground)
    }

    private var accountCard: some View {
        card(title: "面板账号", icon: "person.crop.circle") {
            field("面板地址", text: $panelURL, placeholder: "http://1.2.3.4:8090")
            field("用户名", text: $username, placeholder: "账号")
            secureField("密码", text: $password)
            Button { Task { await sync() } } label: {
                Label(busy ? "同步中…" : "登录并同步", systemImage: "arrow.triangle.2.circlepath")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).disabled(busy)

            if !groups.isEmpty {
                Picker("融合入口", selection: $selectedGroup) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                        Text(group.name).tag(index)
                    }
                }
                .onChange(of: selectedGroup) { _ in apply(groups[selectedGroup]) }
            }
        }
    }

    private var subscriptionCard: some View {
        card(title: "订阅与节点", icon: "link") {
            HStack {
                Text("已保存订阅").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("＋ 保存当前") {
                    guard !subURL.isEmpty else { return }
                    let name = newSubName.isEmpty ? "订阅 \(savedSubs.count + 1)" : newSubName
                    savedSubs.append(SavedSub(name: name, url: subURL))
                    SavedSub.save(savedSubs)
                    newSubName = ""
                    log("已保存订阅：\(name)")
                }
                .font(.caption2)
            }
            ForEach(savedSubs, id: \.id) { sub in
                HStack {
                    Button {
                        subURL = sub.url
                        Task { await importSubscription() }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sub.name).font(.footnote)
                            Text(sub.url).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                    Button {
                        savedSubs.removeAll { $0.id == sub.id }
                        SavedSub.save(savedSubs)
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                }
            }
            TextField("订阅名称", text: $newSubName)
                .textInputAutocapitalization(.never)
                .font(.caption)
            field("订阅地址", text: $subURL, placeholder: "任意机场 / Clash / sing-box")
            Button { Task { await importSubscription() } } label: {
                Label(importing ? "解析中…" : "导入订阅", systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).disabled(importing || subURL.isEmpty)

            if subNodes.isEmpty {
                Text("还没有节点：登录同步面板订阅，或粘贴订阅地址导入")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("共 \(subNodes.count) 个节点，按协议自动匹配内核")
                    .font(.caption2).foregroundStyle(.secondary)
                Picker("选择节点", selection: $selectedNode) {
                    ForEach(subNodes) { node in
                        Text("\(node.name) · \(node.type.uppercased())\(latency[node.name].map { " · \($0) ms" } ?? "")").tag(node.name)
                    }
                }
                .pickerStyle(.menu)
                if let node = subNodes.first(where: { $0.name == selectedNode }) {
                    Text("\(node.server):\(node.port) → \(node.engine)")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Button("测所有节点延迟") {
                    Task { await measureAll() }
                }
                .font(.caption2)
                Button("导出改写列表") {
                    let lines = subNodes.compactMap { node -> String? in
                        guard let raw = node.raw else { return nil }
                        return rewrite(raw: raw, host: node.server, port: String(node.port))
                    }
                    UIPasteboard.general.string = lines.joined(separator: "\n")
                    log("已复制 \(lines.count) 个节点")
                }
                .font(.caption2)
            }
        }
    }

    private var aggregateCard: some View {
        card(title: "聚合入口", icon: "point.3.connected.trianglepath.dotted") {
            field("入口列表（逗号分隔）", text: $entriesText, placeholder: "1.2.3.4:20000,5.6.7.8:20000")
            field("聚合密钥", text: $token, placeholder: "token")
            Stepper("本地 SOCKS5 端口：\(port)", value: $port, in: 1024...65535)
                .foregroundStyle(.secondary)
        }
    }

    private var actionsCard: some View {
        card(title: "连接", icon: "play.circle") {
            Button {
                Task { await connectVPN() }
            } label: {
                Label(coreRunning ? "重新连接选中节点" : "启动连接（选中节点）", systemImage: "bolt.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(subNodes.isEmpty || selectedNode.isEmpty)

            Button {
                Task { await checkExitIP() }
            } label: {
                Label("查询出口 IP", systemImage: "globe")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button { runTest() } label: {
                Label(testing ? "测速中" : "通过当前代理测速", systemImage: "speedometer")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(vpnStatus != "已连接" || testing)

            HStack {
                Text("VPN 状态").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(vpnStatus).font(.caption2).foregroundStyle(.cyan)
            }
            if !VPNManager.hasTunnel {
                Text("当前是 lite 版：没有 VPN 扩展，只能用本地代理（127.0.0.1:7890）")
                    .font(.caption2).foregroundStyle(.orange)
            }
            Picker("代理模式", selection: $routeMode) {
                Text("全局代理").tag(0)
                Text("规则代理（国内直连）").tag(1)
            }
            .pickerStyle(.segmented)

            Button {
                Task { await connectVPN() }
            } label: {
                Label(vpnStatus == "已连接" ? "断开连接" : "连接", systemImage: vpnStatus == "已连接" ? "stop.fill" : "bolt.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedNode.isEmpty || !VPNManager.hasTunnel)

            Button {
                let url = FileManager.default
                    .containerURL(forSecurityApplicationGroupIdentifier: "group.com.flyx.agg")?
                    .appendingPathComponent("agg.log")
                let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                log("---- 扩展日志 ----")
                text.split(separator: "\n").suffix(30).forEach { log(String($0)) }
                log("---- 结束 ----")
            } label: {
                Label("查看扩展日志", systemImage: "doc.text.magnifyingglass")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            Button {
                Task {
                    await VPNManager.reset()
                    vpnStatus = "已重置"
                    log("VPN 配置已清除")
                }
            } label: {
                Label("重置 VPN 配置", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(!VPNManager.hasTunnel)

            if !clashYAML.isEmpty {
                ShareLink(item: clashYAML) {
                    Label("导出当前 Clash 配置", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            Text("内核代理开启后，本地 SOCKS/HTTP 在 127.0.0.1:7890；SOCKS5 聚合在 127.0.0.1:\(port)。HTTP 代理模式仅转发 TCP，UDP/QUIC 需要 TUN 模式。")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    @ObservedObject private var logStore = LogStore.shared

    private var logCard: some View {
        card(title: "日志", icon: "text.alignleft") {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Button {
                        exportLogs()
                    } label: {
                        Label("导出完整日志", systemImage: "square.and.arrow.up")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("保存/分享日志文件", systemImage: "doc.badge.arrow.up")
                                .font(.caption)
                        }
                    }

                    ForEach(Array((Array(logs.suffix(80)) + logStore.lines.suffix(120)).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 180)
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color.white.opacity(0.06))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.08)))
    }

    private func card<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.subheadline.bold()).foregroundStyle(.cyan)
            content()
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(cardBackground)
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(10).background(Color.black.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func secureField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            SecureField("密码", text: text)
                .padding(10).background(Color.black.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var entries: [String] {
        entriesText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func sync() async {
        busy = true
        defer { busy = false }
        guard let base = PanelAPI.normalize(panelURL) else { log("面板地址无效"); return }
        do {
            let token = try await PanelAPI.login(base: base, username: username, password: password)
            panelToken = token
            let api = PanelAPI(baseURL: base, token: token)
            let result = try await api.fetchGroups()
            groups = result.groups
            myNodes = result.nodes ?? []
            if let first = result.groups.first { apply(first) }
            log("同步成功：入口 \(result.groups.count) 个，转发节点 \(myNodes.count) 个")

            if let sub = result.subscriptions?.first {
                let full = base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + sub.path
                let fetched = try await RawHTTP.request(full, headers: ["User-Agent": "v2rayN/6.0", "Accept": "*/*"])
                var parsed = SubscriptionParser.parse(data: fetched.body)
                if parsed.isEmpty {
                    let alt = try await RawHTTP.request(full, headers: ["User-Agent": "v2rayN/6.0", "Accept": "*/*"])
                    parsed = SubscriptionParser.parse(data: alt.body)
                }
                subNodes = parsed
                saveNodes(parsed)
                if parsed.contains(where: { $0.name == selectedNode }) == false, let first = parsed.first { selectedNode = first.name }
                log("面板订阅 \(sub.name ?? "") HTTP \(fetched.status)，解析出 \(parsed.count) 个节点")
                if parsed.isEmpty {
                    let preview = String(data: fetched.body.prefix(200), encoding: .utf8) ?? ""
                    log("内容开头：\(preview)")
                }
            }
        } catch {
            log("同步失败：\(error.localizedDescription)")
        }
    }

    private func apply(_ group: PanelAPI.Group) {
        let list = group.entries.compactMap { node -> String? in
            guard let ip = node.ip, !ip.isEmpty else { return nil }
            return "\(ip):\(group.port)"
        }
        if !list.isEmpty { entriesText = list.joined(separator: ",") }
        if let groupToken = group.token, !groupToken.isEmpty { token = groupToken }
        log("已填入 \(group.name)：\(list.count) 个入口")
    }

    private func importSubscription() async {
        importing = true
        defer { importing = false }
        do {
            // 与 Android/Windows 保持一致：优先用 Clash UA 拿到完整 Clash YAML（含 reality/vision 等完整字段）
            let result = try await RawHTTP.request(subURL.trimmingCharacters(in: .whitespaces), headers: ["User-Agent": "clash-verge/v1.6.0", "Accept": "*/*"])
            var nodes = SubscriptionParser.parse(data: result.body)
            if let yamlText = String(data: result.body, encoding: .utf8), yamlText.contains("proxies:") {
                clashYAML = yamlText
                log("已保存 Clash 配置（\(yamlText.count) 字节）")
            }
            if nodes.isEmpty {
                for ua in ["v2rayN/6.0", "Shadowrocket/2.2.0", ""] {
                    var headers: [String: String] = ["Accept": "*/*"]
                    if !ua.isEmpty { headers["User-Agent"] = ua }
                    if let alt = try? await RawHTTP.request(subURL.trimmingCharacters(in: .whitespaces), headers: headers) {
                        nodes = SubscriptionParser.parse(data: alt.body)
                        if !nodes.isEmpty { break }
                    }
                }
            }
            subNodes = nodes
            saveNodes(nodes)
            if nodes.contains(where: { $0.name == selectedNode }) == false, let first = nodes.first { selectedNode = first.name }
            log("订阅 HTTP \(result.status)，解析出 \(nodes.count) 个节点")
            if nodes.isEmpty {
                let preview = String(data: result.body.prefix(200), encoding: .utf8) ?? ""
                log("内容开头：\(preview)")
            }
        } catch {
            log("订阅导入失败：\(error.localizedDescription)")
        }
    }

    private func connectSelected() {
        guard let node = subNodes.first(where: { $0.name == selectedNode }) else {
            log("请先选择节点")
            return
        }
        do {
            if coreRunning { ProxyCore.shared.stop(); coreRunning = false }
            if clashYAML.isEmpty && !subNodes.isEmpty { clashYAML = ClashYAML.generate(nodes: subNodes) }
            guard !clashYAML.isEmpty else { log("没有可用的订阅配置：先导入订阅"); return }
            let yaml = ProxyCore.transform(yaml: clashYAML, mixedPort: 7899, enableTun: false, forceNode: node.name)
            try ProxyCore.shared.start(yaml: yaml)
            coreRunning = true
            log("已连接 \(node.name)，sing-box 本地 SOCKS/HTTP 127.0.0.1:7899")
        } catch {
            log("连接失败：\(error.localizedDescription)")
        }
    }

    private func exportLogs() {
        var parts: [String] = []
        parts.append("version: \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")")
        parts.append("vpnStatus: \(vpnStatus) exitIP: \(exitIP) selected: \(selectedNode)")
        parts.append("nodes: \(subNodes.count) clashYAML: \(clashYAML.count) bytes")
        parts.append("---- app logs ----")
        parts.append(contentsOf: logs)
        parts.append("---- sing-box ----")
        parts.append(contentsOf: logStore.lines)
        if let url = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: "group.com.flyx.agg")?
            .appendingPathComponent("agg.log"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            parts.append("---- extension ----")
            parts.append(text)
        } else {
            parts.append("---- extension ----")
            parts.append("(agg.log 不可读：App Group 权限可能未生效)")
        }
        let text = parts.joined(separator: "\n")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flyx-log.txt")
        try? text.write(to: url, atomically: true, encoding: .utf8)
        exportURL = url
        log("日志已导出：\(text.count) 字节")
    }

    private func startExtensionLogPolling() {
        extLogTimer?.invalidate()
        extLogTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            guard let url = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: "group.com.flyx.agg")?
                .appendingPathComponent("agg.log") else { return }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            let lines = text.split(separator: "\n").map(String.init)
            for line in lines.suffix(40) where !seenExtLines.contains(line) {
                seenExtLines.insert(line)
                LogStore.shared.append("扩展: " + line)
            }
        }
    }

    private func startUsagePolling() {
        usageTimer?.invalidate()
        usageTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            Task {
                guard let result = try? await RawHTTP.request("http://127.0.0.1:9090/connections", headers: ["Accept": "application/json"]),
                      let obj = try? JSONSerialization.jsonObject(with: result.body) as? [String: Any] else { return }
                let down = (obj["downloadTotal"] as? NSNumber)?.doubleValue ?? 0
                let up = (obj["uploadTotal"] as? NSNumber)?.doubleValue ?? 0
                let fmt = { (v: Double) in ByteCountFormatter.string(fromByteCount: Int64(v), countStyle: .binary) }
                await MainActor.run {
                    usage = "↑ \(fmt(up))  ↓ \(fmt(down))"
                }
            }
        }
    }

    private func stopUsagePolling() {
        usageTimer?.invalidate()
        usageTimer = nil
        usage = "—"
    }

    private func measureAll() async {
        for node in subNodes {
            if let ms = await NodeLatency.measure(host: node.server, port: node.port) {
                latency[node.name] = ms
            } else {
                latency[node.name] = -1
            }
        }
        log("延迟测试完成")
    }

    private func connectVPN() async {
        if vpnStatus == "已连接" {
            await VPNManager.stop()
            ProxyCore.shared.stop()
            coreRunning = false
            stopUsagePolling()
            LogStore.shared.stopMihomoLogs()
            extLogTimer?.invalidate()
            extLogTimer = nil
            vpnStatus = "已断开"
            log("已断开连接")
            return
        }
        guard let node = subNodes.first(where: { $0.name == selectedNode }) else {
            log("请先选择节点")
            return
        }
        // 只有基于 TCP 的协议才做 TCP 连通性预检；hysteria2/hysteria/tuic 等 UDP 协议直接放行。
        let udpBased = ["hysteria2", "hy2", "hysteria", "tuic"].contains(node.type.lowercased())
        if udpBased {
            log("节点 \(node.name) 为 UDP 协议（\(node.type.uppercased())），跳过 TCP 检测")
        } else if let ms = await NodeLatency.measure(host: node.server, port: node.port) {
            latency[node.name] = ms
            log("节点 TCP 连通，延迟 \(ms) ms")
        } else {
            latency[node.name] = -1
            log("节点 TCP 不可达（\(node.server):\(node.port) 超时）：请换节点或检查服务器防火墙/端口")
            return
        }
        if clashYAML.isEmpty && !subNodes.isEmpty {
            clashYAML = ClashYAML.generate(nodes: subNodes)
            log("已从节点生成 Clash 配置（订阅不是 Clash 格式）")
        }
        guard !clashYAML.isEmpty else { log("没有可用的订阅配置：先导入订阅"); return }
        let proxyYAML = ProxyCore.transform(yaml: clashYAML, mixedPort: 7899, enableTun: false, forceNode: node.name)
        do {
            try ProxyCore.shared.start(yaml: proxyYAML)
            coreRunning = true
            log("sing-box 内核已启动 127.0.0.1:7899")
            var excluded = [node.server]
            excluded.append(contentsOf: Resolver.ipv4(node.server))
            try await VPNManager.start(clashConfig: proxyYAML, mode: "proxy", proxyPort: 7899, excludeIPs: excluded)
            log("已请求开启全局代理：\(node.name)")
            vpnStatus = "连接中…"
            startUsagePolling()
            Task {
                for _ in 0..<8 {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    let message = await VPNManager.providerMessage()
                    if !message.isEmpty && message != "ok" {
                        log("扩展返回：\(message)")
                        break
                    }
                }
            }
            LogStore.shared.startMihomoLogs()
            startExtensionLogPolling()
            Task {
                for _ in 0..<6 {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    let status = await VPNManager.status()
                    vpnStatus = statusText(status)
                    if status == .connected { break }
                }
                if await VPNManager.status() != .connected {
                    vpnStatus = "VPN 未启动"
                }
                let message = await VPNManager.providerMessage()
                if !message.isEmpty && message != "ok" {
                    log("扩展返回：\(message)")
                }
                await checkExitIP()
            }
        } catch {
            log("全局代理失败：\(error.localizedDescription)")
        }
    }

    private func statusText(_ status: NEVPNStatus) -> String {
        switch status {
        case .connected: return "已连接"
        case .connecting: return "连接中…"
        case .disconnecting: return "断开中…"
        case .disconnected: return "已断开"
        case .invalid: return "无配置"
        case .reasserting: return "重新连接…"
        @unknown default: return "未知"
        }
    }

    private func checkExitIP() async {
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        // 优先走本地代理（127.0.0.1:7899）检测出口，反映真实代理结果
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.connectionProxyDictionary = [
            "HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 7899,
            "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 7899,
        ]
        let proxied = URLSession(configuration: cfg)
        for urlText in ["https://api-ipv4.ip.sb/ip", "https://ipv4.icanhazip.com", "https://v4.ident.me"] {
            guard let url = URL(string: urlText) else { continue }
            if let (data, _) = try? await proxied.data(from: url),
               let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty, text.count < 64 {
                exitIP = text
                log("代理出口 IP：\(text)")
                return
            }
        }
        // 代理检测失败再看直连，便于区分是代理失败还是本机没网
        if let url = URL(string: "https://api-ipv4.ip.sb/ip"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty, text.count < 64 {
            log("代理出口检测失败；本机直连 IP：\(text)（代理未生效）")
        } else {
            log("出口 IP 检测失败（本机网络也不通）")
        }
    }

    private func startKernelLocal() {
        guard let node = subNodes.first(where: { $0.name == selectedNode }) ?? subNodes.first else {
            log("没有可用节点：先登录同步或导入订阅")
            return
        }
        do {
            if clashYAML.isEmpty && !subNodes.isEmpty { clashYAML = ClashYAML.generate(nodes: subNodes) }
            guard !clashYAML.isEmpty else { log("没有可用的订阅配置：先导入订阅"); return }
            let yaml = ProxyCore.transform(yaml: clashYAML, mixedPort: 7899, enableTun: false, forceNode: node.name)
            try ProxyCore.shared.start(yaml: yaml)
            coreRunning = true
            running = true
            log("sing-box 代理已开启：127.0.0.1:7899（\(node.name)）")
        } catch {
            log("启动失败：\(error.localizedDescription)")
        }
    }

    private func stopKernelLocal() {
        ProxyCore.shared.stop()
        coreRunning = false
        running = false
        log("代理已关闭")
    }

    private func toggle() {
        if running {
            server?.stop()
            server = nil
            running = false
            log("已停止 SOCKS5")
            return
        }
        guard !entries.isEmpty else { log("请先填写聚合入口"); return }
        let srv = Socks5Server(port: UInt16(port), entries: entries, token: token) { line in
            DispatchQueue.main.async { self.log(line) }
        }
        do {
            try srv.start()
            server = srv
            running = true
            log("SOCKS5 已启动 127.0.0.1:\(port)")
        } catch {
            log("启动失败: \(error)")
        }
    }

    private func runTest() {
        testing = true
        speed = "测速中…"
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = ["SOCKSEnable": 1, "SOCKSProxy": "127.0.0.1", "SOCKSPort": 7890]
        let session = URLSession(configuration: config)
        let url = URL(string: "https://speed.cloudflare.com/__down?bytes=10000000")!
        let started = Date()
        session.dataTask(with: url) { data, _, error in
            DispatchQueue.main.async {
                testing = false
                if let error { speed = "失败：\(error.localizedDescription)"; return }
                let bytes = data?.count ?? 0
                let seconds = max(0.1, Date().timeIntervalSince(started))
                let mbps = Double(bytes) * 8 / seconds / 1_000_000
                speed = String(format: "%.1f Mbps", mbps)
                log(speed)
            }
        }.resume()
    }

    private func rewrite(raw: String, host: String, port: String) -> String {
        guard let range = raw.range(of: "://") else { return raw }
        let scheme = String(raw[raw.startIndex..<range.upperBound])
        var rest = String(raw[range.upperBound...])
        var suffix = ""
        if let hash = rest.firstIndex(of: "#") {
            suffix = String(rest[hash...]); rest = String(rest[..<hash])
        }
        var query = ""
        if let q = rest.firstIndex(of: "?") {
            query = String(rest[q...]); rest = String(rest[..<q])
        }
        if let at = rest.lastIndex(of: "@") {
            let user = String(rest[..<at])
            return scheme + user + "@" + host + ":" + port + query + suffix
        }
        return scheme + host + ":" + port + query + suffix
    }

    private func saveNodes(_ nodes: [ProxyNode]) {
        if let data = try? JSONEncoder().encode(nodes) {
            UserDefaults.standard.set(data, forKey: "savedNodes")
        }
    }

    private func loadNodes() -> [ProxyNode] {
        guard let data = UserDefaults.standard.data(forKey: "savedNodes") else { return [] }
        return (try? JSONDecoder().decode([ProxyNode].self, from: data)) ?? []
    }

    private func log(_ line: String) { logs.append(line) }
}


struct SavedSub: Codable, Identifiable {
    var id = UUID()
    var name: String
    var url: String

    static func load() -> [SavedSub] {
        guard let data = UserDefaults.standard.data(forKey: "savedSubs"),
              let list = try? JSONDecoder().decode([SavedSub].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [SavedSub]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: "savedSubs")
        }
    }
}
