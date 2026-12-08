import Foundation
import WebRTC

/// 声・映像の通り道。
/// 音声用と映像用の「枠」を最初に1つずつ作り、モードが変わったら中身(マイク/カメラ)を入れ替えるだけにしています。
/// やりとりの手順は Web版(index.html)と同じです。
final class MediaLink: NSObject, RTCPeerConnectionDelegate {
    let pcId: String

    /// 相手に合図を送る(DataLink 経由)
    var sendSignal: (([String: Any]) -> Void)?
    /// 今の自分のマイク/カメラ
    var localTracks: (() -> (RTCAudioTrack?, RTCVideoTrack?))?
    /// 相手の声・映像が受け取れる状態になった
    var onRemoteTracks: ((RTCAudioTrack?, RTCVideoTrack?) -> Void)?
    var onIceState: ((RTCIceConnectionState) -> Void)?

    private(set) var remoteAudioTrack: RTCAudioTrack?
    private(set) var remoteVideoTrack: RTCVideoTrack?

    private var pc: RTCPeerConnection?
    private var audioTx: RTCRtpTransceiver?
    private var videoTx: RTCRtpTransceiver?
    private var pendingCandidates: [RTCIceCandidate] = []
    private var hasRemote = false

    init(pcId: String) {
        self.pcId = pcId
        super.init()
        pc = RTC.makePeerConnection(delegate: self)
    }

    /// 先に入った人が呼ぶ
    func startAsCaller() {
        guard let pc = pc else { return }
        let audioInit = RTCRtpTransceiverInit()
        audioInit.direction = .sendRecv
        let videoInit = RTCRtpTransceiverInit()
        videoInit.direction = .sendRecv
        let a: RTCRtpTransceiver? = pc.addTransceiver(of: .audio, init: audioInit)
        let v: RTCRtpTransceiver? = pc.addTransceiver(of: .video, init: videoInit)
        audioTx = a
        videoTx = v
        refreshLocalTracks()
        captureRemoteTracks()
        makeOffer(iceRestart: false)
    }

    func makeOffer(iceRestart: Bool) {
        let constraints = RTCMediaConstraints(mandatoryConstraints: iceRestart ? ["IceRestart": "true"] : nil,
                                              optionalConstraints: nil)
        pc?.offer(for: constraints) { [weak self] sdp, _ in
            guard let self = self, let sdp = sdp else { return }
            self.pc?.setLocalDescription(sdp) { error in
                guard error == nil else { return }
                DispatchQueue.main.async {
                    self.sendSignal?(["t": "desc", "pcId": self.pcId, "d": RTC.dict(from: sdp)])
                }
            }
        }
    }

    /// 後から入った人が、相手からの申し込みを受ける
    func handleOffer(_ sdp: RTCSessionDescription) {
        pc?.setRemoteDescription(sdp) { [weak self] error in
            DispatchQueue.main.async {
                guard let self = self, error == nil, let pc = self.pc else { return }
                for t in pc.transceivers {
                    t.setDirection(.sendRecv, error: nil)
                    if t.mediaType == .audio { self.audioTx = t }
                    if t.mediaType == .video { self.videoTx = t }
                }
                self.refreshLocalTracks()
                self.captureRemoteTracks()
                self.remoteDescriptionReady()
                pc.answer(for: RTC.emptyConstraints()) { sdp, _ in
                    guard let sdp = sdp else { return }
                    pc.setLocalDescription(sdp) { error in
                        guard error == nil else { return }
                        DispatchQueue.main.async {
                            self.sendSignal?(["t": "desc", "pcId": self.pcId, "d": RTC.dict(from: sdp)])
                        }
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

    /// マイク/カメラの中身を入れ替える(文字モードなら空にする = 何も送らない)
    func refreshLocalTracks() {
        let (audio, video) = localTracks?() ?? (nil, nil)
        audioTx?.sender.track = audio
        videoTx?.sender.track = video
    }

    private func captureRemoteTracks() {
        if remoteAudioTrack == nil { remoteAudioTrack = audioTx?.receiver.track as? RTCAudioTrack }
        if remoteVideoTrack == nil { remoteVideoTrack = videoTx?.receiver.track as? RTCVideoTrack }
        onRemoteTracks?(remoteAudioTrack, remoteVideoTrack)
    }

    func close() {
        remoteAudioTrack?.isEnabled = false
        pc?.close()
        pc = nil
        audioTx = nil
        videoTx = nil
    }

    // MARK: - RTCPeerConnectionDelegate

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        DispatchQueue.main.async { self.onIceState?(newState) }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let d = RTC.dict(from: candidate)
        DispatchQueue.main.async {
            self.sendSignal?(["t": "cand", "pcId": self.pcId, "c": d])
        }
    }
}
