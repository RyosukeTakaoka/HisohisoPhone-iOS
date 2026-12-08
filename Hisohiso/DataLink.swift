import Foundation
import WebRTC

/// 文字・合図をやりとりする通り道(PeerJS の「データ接続」と同じ形式)。
/// メッセージは JSON を UTF-8 のバイナリで送ります(PeerJS の serialization: "json" と同じ)。
final class DataLink: NSObject, RTCPeerConnectionDelegate, RTCDataChannelDelegate {
    let remoteId: String
    let connectionId: String

    var onOpen: ((DataLink) -> Void)?
    var onMessage: ((DataLink, [String: Any]) -> Void)?
    var onClose: ((DataLink) -> Void)?

    private(set) var isOpen = false
    private var closed = false
    private var pc: RTCPeerConnection?
    private var channel: RTCDataChannel?
    private var pendingCandidates: [RTCIceCandidate] = []
    private var hasRemote = false
    private weak var server: PeerServerClient?

    init(remoteId: String, connectionId: String, server: PeerServerClient) {
        self.remoteId = remoteId
        self.connectionId = connectionId
        self.server = server
        super.init()
        pc = RTC.makePeerConnection(delegate: self)
    }

    // MARK: - 接続の開始

    /// 自分から相手につなぐ(後から入った人)
    func startAsOfferer() {
        guard let pc = pc else { return }
        let cfg = RTCDataChannelConfiguration()
        cfg.isOrdered = true
        let ch: RTCDataChannel? = pc.dataChannel(forLabel: connectionId, configuration: cfg)
        ch?.delegate = self
        channel = ch
        pc.offer(for: RTC.emptyConstraints()) { [weak self] sdp, _ in
            guard let self = self, let sdp = sdp else { return }
            self.pc?.setLocalDescription(sdp) { error in
                guard error == nil else { return }
                DispatchQueue.main.async {
                    self.server?.send([
                        "type": "OFFER",
                        "dst": self.remoteId,
                        "payload": [
                            "sdp": RTC.dict(from: sdp),
                            "type": "data",
                            "connectionId": self.connectionId,
                            "label": self.connectionId,
                            "reliable": true,
                            "serialization": "json",
                        ] as [String: Any],
                    ])
                }
            }
        }
    }

    /// 相手からの接続を受ける(先に入った人)
    func startAsAnswerer(offer: RTCSessionDescription) {
        guard let pc = pc else { return }
        pc.setRemoteDescription(offer) { [weak self] error in
            guard let self = self, error == nil else { return }
            DispatchQueue.main.async { self.remoteDescriptionReady() }
            self.pc?.answer(for: RTC.emptyConstraints()) { sdp, _ in
                guard let sdp = sdp else { return }
                self.pc?.setLocalDescription(sdp) { error in
                    guard error == nil else { return }
                    DispatchQueue.main.async {
                        self.server?.send([
                            "type": "ANSWER",
                            "dst": self.remoteId,
                            "payload": [
                                "sdp": RTC.dict(from: sdp),
                                "type": "data",
                                "connectionId": self.connectionId,
                            ] as [String: Any],
                        ])
                    }
                }
            }
        }
    }

    func handleAnswer(_ sdp: RTCSessionDescription) {
        pc?.setRemoteDescription(sdp) { [weak self] error in
            guard error == nil else { return }
            DispatchQueue.main.async { self?.remoteDescriptionReady() }
        }
    }

    func handleCandidate(_ c: RTCIceCandidate) {
        if hasRemote {
            pc?.add(c) { _ in }
        } else {
            pendingCandidates.append(c)
        }
    }

    private func remoteDescriptionReady() {
        hasRemote = true
        for c in pendingCandidates { pc?.add(c) { _ in } }
        pendingCandidates = []
    }

    // MARK: - 送受信

    func send(_ obj: [String: Any]) {
        guard isOpen, let ch = channel,
              let data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        _ = ch.sendData(RTCDataBuffer(data: data, isBinary: true))
    }

    /// 相手に「閉じるよ」と伝えてから閉じる(Web版もすぐ気づける)
    func sayGoodbyeAndClose() {
        send(["__peerData": ["type": "close"]])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.close() }
    }

    func close() {
        guard !closed else { return }
        closed = true
        isOpen = false
        channel?.delegate = nil
        channel?.close()
        channel = nil
        pc?.close()
        pc = nil
        let cb = onClose
        onClose = nil
        cb?(self)
    }

    private func markOpen() {
        guard !isOpen, !closed, channel != nil else { return }
        isOpen = true
        onOpen?(self)
    }

    // MARK: - RTCDataChannelDelegate

    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        let state = dataChannel.readyState
        DispatchQueue.main.async {
            switch state {
            case .open: self.markOpen()
            case .closed: self.close()
            default: break
            }
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let data = buffer.data
        DispatchQueue.main.async {
            guard !self.closed,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            if let peerData = obj["__peerData"] as? [String: Any], peerData["type"] as? String == "close" {
                self.close()
                return
            }
            self.onMessage?(self, obj)
        }
    }

    // MARK: - RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        if newState == .failed || newState == .closed {
            DispatchQueue.main.async { self.close() }
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let d = RTC.dict(from: candidate)
        DispatchQueue.main.async {
            self.server?.send([
                "type": "CANDIDATE",
                "dst": self.remoteId,
                "payload": ["candidate": d, "type": "data", "connectionId": self.connectionId] as [String: Any],
            ])
        }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        // 相手が作った通り道を受け取る(先に入った人側)
        dataChannel.delegate = self
        DispatchQueue.main.async {
            guard self.channel == nil else { return }
            self.channel = dataChannel
            if dataChannel.readyState == .open { self.markOpen() }
        }
    }
}
