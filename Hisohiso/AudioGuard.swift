import AVFoundation
import WebRTC

/// 音の出口を見張る係。
///
/// - WebRTC の音声エンジンは「手動モード」にしてあり、このクラスが許可したときだけ動きます。
///   (止まっている間は、音も出ないしマイクも使いません)
/// - イヤホン/ヘッドホンの抜き差しを iPhone から教えてもらい、すぐに判断し直します。
final class AudioGuard {
    /// 抜き差しなど、音の出口が変わったときに呼ばれる
    var onRouteChange: (() -> Void)?

    private var observer: NSObjectProtocol?

    init() {
        let session = RTCAudioSession.sharedInstance()
        session.useManualAudio = true   // 勝手に音声エンジンを動かさない
        session.isAudioEnabled = false  // 最初は止めておく

        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.onRouteChange?()
        }
    }

    deinit {
        if let observer = observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// イヤホン・ヘッドホン類がつながっているか
    static var headphonesConnected: Bool {
        let ok: Set<AVAudioSession.Port> = [
            .headphones,      // 有線イヤホン(Lightning / 変換アダプタ)
            .bluetoothA2DP,   // AirPods などの Bluetooth イヤホン
            .bluetoothHFP,    // Bluetooth イヤホン(通話モード)
            .bluetoothLE,     // Bluetooth LE のイヤホン・補聴器
            .usbAudio,        // USB-C イヤホン
        ]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { ok.contains($0.portType) }
    }

    /// 音声エンジンを動かすか、スピーカーに出すかを決める
    func apply(engineOn: Bool, useSpeaker: Bool) {
        let session = RTCAudioSession.sharedInstance()
        if session.isAudioEnabled != engineOn {
            session.isAudioEnabled = engineOn
        }
        guard engineOn else { return }
        // 今の出口を見て、必要なときだけ切り替える(切り替えが次の通知を呼んで無限ループにならないように)
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType }
        let onSpeaker = outputs.contains(.builtInSpeaker)
        guard useSpeaker != onSpeaker else { return }
        session.lockForConfiguration()
        try? session.overrideOutputAudioPort(useSpeaker ? .speaker : .none)
        session.unlockForConfiguration()
    }
}
