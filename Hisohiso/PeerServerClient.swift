import Foundation

/// PeerJS の無料サーバー(0.peerjs.com)との通信。
/// 「相手を見つける」ためだけに使います。会話の中身はここを通りません。
/// Web版の PeerJS ライブラリと同じ手順で話すので、Web版の人ともつながれます。
final class PeerServerClient: NSObject, URLSessionWebSocketDelegate {
    enum Event {
        case open
        case idTaken
        case message([String: Any])
        case closed
    }

    static let host = "0.peerjs.com"

    let id: String
    var onEvent: ((Event) -> Void)?
    private(set) var isOpen = false

    private let token: String
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var heartbeat: Timer?

    init(id: String, token: String) {
        self.id = id
        self.token = token
        super.init()
    }

    func connect() {
        var comps = URLComponents()
        comps.scheme = "wss"
        comps.host = Self.host
        comps.port = 443
        comps.path = "/peerjs"
        comps.queryItems = [
            URLQueryItem(name: "key", value: "peerjs"),
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "version", value: "1.5.5"),
        ]
        guard let url = comps.url else { return }
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: OperationQueue.main)
        session = s
        let t = s.webSocketTask(with: url)
        task = t
        t.resume()
        receive(t)
        // サーバーに「まだいるよ」と5秒ごとに伝える(PeerJS と同じ)
        heartbeat = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.send(["type": "HEARTBEAT"])
        }
    }

    private func receive(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, self.task === t else { return }
                switch result {
                case .failure:
                    self.handleClosed()
                case .success(let message):
                    var data: Data?
                    switch message {
                    case .string(let s): data = s.data(using: .utf8)
                    case .data(let d): data = d
                    @unknown default: data = nil
                    }
                    if let data = data,
                       let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                        self.handle(obj)
                    }
                    if self.task === t { self.receive(t) }
                }
            }
        }
    }

    private func handle(_ obj: [String: Any]) {
        let type = obj["type"] as? String ?? ""
        switch type {
        case "OPEN":
            isOpen = true
            onEvent?(.open)
        case "ID-TAKEN":
            let cb = onEvent
            close()
            cb?(.idTaken)
        case "HEARTBEAT":
            break
        default:
            onEvent?(.message(obj))
        }
    }

    func send(_ obj: [String: Any]) {
        guard let task = task,
              let data = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: data, encoding: .utf8) else { return }
        task.send(.string(s)) { _ in }
    }

    /// 自分から閉じる(onEvent の .closed は呼ばない)
    func close() {
        heartbeat?.invalidate()
        heartbeat = nil
        isOpen = false
        let t = task
        task = nil
        t?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
        session = nil
    }

    private func handleClosed() {
        guard task != nil else { return }
        let cb = onEvent
        close()
        cb?(.closed)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        DispatchQueue.main.async {
            if webSocketTask === self.task { self.handleClosed() }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        DispatchQueue.main.async {
            if task === self.task { self.handleClosed() }
        }
    }
}
