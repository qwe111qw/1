import Foundation
import Combine

/// 内核/界面共用的日志存储。
final class LogStore: ObservableObject {
    static let shared = LogStore()
    @Published var lines: [String] = []

    @Published var streaming = false
    private var socketTask: URLSessionWebSocketTask?
    private var socketSession: URLSession?

    func startMihomoLogs() {
        guard !streaming else { return }
        streaming = true
        let session = URLSession(configuration: .default)
        socketSession = session
        guard let url = URL(string: "ws://127.0.0.1:9090/logs?level=debug") else { return }
        let task = session.webSocketTask(with: url)
        socketTask = task
        task.resume()
        receiveLoop(task)
    }

    private func receiveLoop(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self = self, self.streaming else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text): self.append("sing-box: " + text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        self.append("sing-box: " + text)
                    }
                @unknown default: break
                }
                self.receiveLoop(task)
            case .failure(let error):
                self.append("sing-box 日志断开: " + error.localizedDescription)
                self.stopMihomoLogs()
            }
        }
    }

    func stopMihomoLogs() {
        streaming = false
        socketTask?.cancel(with: .goingAway, reason: nil)
        socketTask = nil
        socketSession?.invalidateAndCancel()
        socketSession = nil
    }

    func append(_ line: String) {
        DispatchQueue.main.async {
            self.lines.append(line)
            if self.lines.count > 300 { self.lines.removeFirst(self.lines.count - 300) }
        }
    }
}
