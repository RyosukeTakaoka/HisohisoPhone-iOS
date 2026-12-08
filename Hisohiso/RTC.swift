import Foundation
import WebRTC

/// WebRTC(端末どうしを直接つなぐ仕組み)の共通設定と道具
enum RTC {
    static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                        decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    /// Web版と同じ中継サーバー設定(PeerJS の無料 STUN/TURN)
    static func configuration() -> RTCConfiguration {
        let c = RTCConfiguration()
        c.iceServers = [
            RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"]),
            RTCIceServer(urlStrings: ["turn:eu-0.turn.peerjs.com:3478", "turn:us-0.turn.peerjs.com:3478"],
                         username: "peerjs", credential: "peerjsp"),
        ]
        c.continualGatheringPolicy = .gatherContinually
        return c
    }

    static func emptyConstraints() -> RTCMediaConstraints {
        RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    }

    static func makePeerConnection(delegate: RTCPeerConnectionDelegate) -> RTCPeerConnection? {
        let pc: RTCPeerConnection? = factory.peerConnection(with: configuration(),
                                                            constraints: emptyConstraints(),
                                                            delegate: delegate)
        return pc
    }

    // MARK: - JSON との変換(Web版と同じ形)

    static func sdpTypeString(_ t: RTCSdpType) -> String {
        switch t {
        case .offer: return "offer"
        case .answer: return "answer"
        default: return "pranswer"
        }
    }

    static func dict(from sdp: RTCSessionDescription) -> [String: Any] {
        ["type": sdpTypeString(sdp.type), "sdp": sdp.sdp]
    }

    static func sdp(from obj: Any?) -> RTCSessionDescription? {
        guard let o = obj as? [String: Any],
              let t = o["type"] as? String,
              let s = o["sdp"] as? String else { return nil }
        let type: RTCSdpType
        switch t {
        case "offer": type = .offer
        case "answer": type = .answer
        default: return nil
        }
        return RTCSessionDescription(type: type, sdp: s)
    }

    static func dict(from c: RTCIceCandidate) -> [String: Any] {
        var d: [String: Any] = ["candidate": c.sdp, "sdpMLineIndex": Int(c.sdpMLineIndex)]
        if let mid = c.sdpMid { d["sdpMid"] = mid }
        return d
    }

    static func candidate(from obj: Any?) -> RTCIceCandidate? {
        guard let o = obj as? [String: Any],
              let s = o["candidate"] as? String, !s.isEmpty else { return nil }
        let index = (o["sdpMLineIndex"] as? NSNumber)?.int32Value ?? 0
        return RTCIceCandidate(sdp: s, sdpMLineIndex: index, sdpMid: o["sdpMid"] as? String)
    }
}
