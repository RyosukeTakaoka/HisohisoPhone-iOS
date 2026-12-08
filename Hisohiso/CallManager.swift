import AVFoundation
import CoreMedia
import SwiftUI
import UIKit
import WebRTC

/// アプリ全体の司令塔。
/// 仕組みは Web版(index.html)と同じなので、iPhoneアプリ同士でも、アプリとWeb版の組み合わせでも話せます。
final class CallManager: ObservableObject {
    // MARK: - 画面に出す状態

    @Published var inRoom = false
    @Published var status = "相手を待っています…"
    @Published var connected = false
    @Published var mediaConnected = false
    @Published var partnerName = ""
    @Published var partnerMode: JoinMode?
    @Published var myMode: JoinMode = .text
    @Published var micOn = true
    @Published var listenOn = false
    @Published var speakerOn = true
    @Published var headphonesConnected = AudioGuard.headphonesConnected
    @Published var frontCamera = true
    @Published var items: [ChatItem] = []
    @Published var partnerTyping = false
    @Published var localVideoTrack: RTCVideoTrack?
    @Published var remoteVideoTrack: RTCVideoTrack?

    private(set) var room = ""
    private var myName = ""

    // MARK: - 中身

    private let audio = AudioGuard()
    private let token = Util.randomToken(12)
    private var myNum = 0                  // 1 = 先に入った人, 2 = 後から入った人
    private var server: PeerServerClient?
    private var connectingServer: PeerServerClient?
    private var link: DataLink?            // つながっている相手
    private var pendingLinks: [String: DataLink] = [:]
    private var media: MediaLink?
    private var remoteAudioTrack: RTCAudioTrack?
    private var localAudioTrack: RTCAudioTrack?
    private var videoSource: RTCVideoSource?
    private var capturer: RTCCameraVideoCapturer?
    private var cameraRunning = false
    private var lastSeen = Date()
    private var left = true
    private var retryWork: DispatchWorkItem?
    private var pingTimer: Timer?
    private var typingWork: DispatchWorkItem?
    private var lastTypingSent = Date.distantPast
    private var serverAttempt = 0

    init() {
        audio.onRouteChange = { [weak self] in self?.refreshAudio() }
    }

    // MARK: - 入室・退出

    func join(name: String, room: String, mode: JoinMode) {
        self.myName = name
        self.room = room
        self.left = false
        self.myNum = 0
        self.items = []
        self.partnerName = ""
        self.partnerMode = nil
        self.inRoom = true
        UIApplication.shared.isIdleTimerDisabled = true   // 通話中は画面を消さない
        system("合言葉「\(room)」の部屋に入りました。着信音・通知音は鳴りません。")

        requestPermissions(for: mode) { [weak self] granted in
            guard let self = self, !self.left else { return }
            let actual: JoinMode = granted ? mode : .text
            if !granted && mode != .text {
                self.system("マイク/カメラが使えないので、文字モードで参加します(設定アプリで許可できます)。")
            }
            self.myMode = actual
            self.listenOn = actual.talks
            self.updateLocalMedia()
            self.refreshAudio()
            self.serverAttempt = 0
            self.startServer()
            self.pingTimer?.invalidate()
            self.pingTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                self?.tick()
            }
        }
    }

    func leave() {
        left = true
        retryWork?.cancel()
        pingTimer?.invalidate()
        pingTimer = nil
        if let link = link {
            link.onClose = nil
            link.sayGoodbyeAndClose()
        }
        link = nil
        for (_, l) in pendingLinks { l.onClose = nil; l.close() }
        pendingLinks = [:]
        closeMedia()
        connectingServer?.close()
        connectingServer = nil
        server?.close()
        server = nil
        stopCamera()
        localAudioTrack = nil
        localVideoTrack = nil
        connected = false
        partnerMode = nil
        partnerTyping = false
        audio.apply(engineOn: false, useSpeaker: false)
        UIApplication.shared.isIdleTimerDisabled = false
        inRoom = false
    }

    /// アプリが前面に戻ったとき
    func becameActive() {
        guard inRoom, !left else { return }
        if server == nil && connectingServer == nil { reconnectServer() }
        if myNum == 2 && link == nil { scheduleRetry(after: 0.5) }
        refreshAudio()
    }

    // MARK: - 操作

    func switchMode(_ mode: JoinMode) {
        guard mode != myMode else { return }
        requestPermissions(for: mode) { [weak self] granted in
            guard let self = self else { return }
            guard granted else {
                self.system("マイク/カメラの許可がないため切り替えできませんでした。")
                return
            }
            self.myMode = mode
            // 文字モードにしたら、念のため相手の声は止める(イヤホンをつけ直してからONにしてもらう)
            self.listenOn = mode.talks
            self.updateLocalMedia()
            self.link?.send(["t": "mode", "mode": mode.rawValue])
            self.refreshAudio()
        }
    }

    func setListen(_ on: Bool) {
        listenOn = on
        refreshAudio()
    }

    func toggleMic() {
        micOn.toggle()
        localAudioTrack?.isEnabled = micOn
    }

    func toggleSpeaker() {
        speakerOn.toggle()
        refreshAudio()
    }

    func flipCamera() {
        frontCamera.toggle()
        if myMode == .video { startCamera() }
    }

    func sendChat(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let link = link, link.isOpen else {
            system("まだ相手がいないので送れません。")
            return
        }
        link.send(["t": "chat", "text": text, "ts": Util.nowMillis()])
        items.append(ChatItem(kind: .mine, text: text, date: Date()))
    }

    func userIsTyping() {
        guard Date().timeIntervalSince(lastTypingSent) > 2 else { return }
        lastTypingSent = Date()
        link?.send(["t": "typing"])
    }

    var inviteURL: URL? {
        let encoded = room.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? room
        return URL(string: "https://ryosuketakaoka.github.io/Phone/#room=\(encoded)")
    }

    // MARK: - 音の安全装置

    /// 相手の声を流してよいか
    private var shouldPlayRemote: Bool {
        guard connected, let partner = partnerMode, partner.talks, listenOn else { return false }
        if myMode == .text {
            // 文字モード: イヤホン/ヘッドホンがつながっているときだけ。スピーカーからは絶対に出さない。
            return headphonesConnected
        }
        return true
    }

    func refreshAudio() {
        headphonesConnected = AudioGuard.headphonesConnected
        let play = shouldPlayRemote
        remoteAudioTrack?.isEnabled = play
        // 音声エンジンは「自分が話す」か「相手の声を流してよい」ときだけ動かす
        let engineOn = inRoom && !left && (myMode.talks || play)
        let useSpeaker = myMode.talks && speakerOn && !headphonesConnected
        audio.apply(engineOn: engineOn, useSpeaker: useSpeaker)
    }

    // MARK: - マイク・カメラ

    private func requestPermissions(for mode: JoinMode, _ done: @escaping (Bool) -> Void) {
        guard mode.talks else { done(true); return }
        AVAudioSession.sharedInstance().requestRecordPermission { micOK in
            DispatchQueue.main.async {
                guard micOK else { done(false); return }
                guard mode == .video else { done(true); return }
                AVCaptureDevice.requestAccess(for: .video) { camOK in
                    DispatchQueue.main.async { done(camOK) }
                }
            }
        }
    }

    private func updateLocalMedia() {
        if myMode.talks {
            if localAudioTrack == nil {
                let source = RTC.factory.audioSource(with: RTC.emptyConstraints())
                localAudioTrack = RTC.factory.audioTrack(with: source, trackId: "audio0")
            }
            localAudioTrack?.isEnabled = micOn
        } else {
            // 文字モード: マイクは一切使わない
            localAudioTrack?.isEnabled = false
            localAudioTrack = nil
        }
        if myMode == .video { startCamera() } else { stopCamera() }
        media?.refreshLocalTracks()
    }

    private func currentLocalTracks() -> (RTCAudioTrack?, RTCVideoTrack?) {
        let a = myMode.talks ? localAudioTrack : nil
        let v = myMode == .video ? localVideoTrack : nil
        return (a, v)
    }

    private func startCamera() {
        if videoSource == nil {
            let source = RTC.factory.videoSource()
            videoSource = source
            capturer = RTCCameraVideoCapturer(delegate: source)
            localVideoTrack = RTC.factory.videoTrack(with: source, trackId: "video0")
        }
        guard let capturer = capturer else { return }
        let devices = RTCCameraVideoCapturer.captureDevices()
        let position: AVCaptureDevice.Position = frontCamera ? .front : .back
        guard let device = devices.first(where: { $0.position == position }) ?? devices.first else { return }
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        let target: Int32 = 640
        let best = formats.min { a, b in
            let wa = CMVideoFormatDescriptionGetDimensions(a.formatDescription).width
            let wb = CMVideoFormatDescriptionGetDimensions(b.formatDescription).width
            return abs(wa - target) < abs(wb - target)
        }
        guard let format = best else { return }
        let maxFps = format.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 30
        capturer.startCapture(with: device, format: format, fps: Int(min(maxFps, 30))) { _ in }
        cameraRunning = true
    }

    private func stopCamera() {
        guard cameraRunning else { return }
        cameraRunning = false
        capturer?.stopCapture { }
    }

    // MARK: - サーバー(相手さがし)

    private func idFor(_ n: Int) -> String { "hisohiso-v1-\(Util.hashRoom(room))-\(n)" }

    private enum OpenResult { case opened, taken, failed }

    private func openServer(as n: Int, _ done: @escaping (OpenResult) -> Void) {
        let c = PeerServerClient(id: idFor(n), token: token)
        connectingServer = c
        var finished = false
        let finish: (OpenResult) -> Void = { [weak self] r in
            guard !finished else { return }
            finished = true
            if r != .opened { c.onEvent = nil }
            if self?.connectingServer === c { self?.connectingServer = nil }
            done(r)
        }
        c.onEvent = { [weak self, weak c] event in
            guard let self = self, let c = c else { return }
            switch event {
            case .open:
                self.server = c
                self.myNum = n
                c.onEvent = { [weak self, weak c] ev in
                    guard let self = self, let c = c else { return }
                    self.handleServerEvent(ev, from: c)
                }
                finish(.opened)
            case .idTaken: finish(.taken)
            case .closed: finish(.failed)
            case .message: break
            }
        }
        c.connect()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            if !finished { c.close(); finish(.failed) }
        }
    }

    private func startServer() {
        guard !left else { return }
        status = "サーバーに接続中…"
        openServer(as: 1) { [weak self] r1 in
            guard let self = self, !self.left else { return }
            switch r1 {
            case .opened: self.serverReady()
            case .failed: self.serverFailed()
            case .taken:
                self.openServer(as: 2) { r2 in
                    guard !self.left else { return }
                    switch r2 {
                    case .opened: self.serverReady()
                    case .failed: self.serverFailed()
                    case .taken:
                        // 2つとも使用中 = 前の接続がサーバーに残っている(数十秒で消えます)
                        self.serverAttempt += 1
                        if self.serverAttempt <= 30 {
                            self.status = "前の接続が残っています。少し待っています…(\(self.serverAttempt))"
                            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.startServer() }
                        } else {
                            self.status = "この合言葉の部屋はいっぱいです。別の合言葉を使ってね。"
                        }
                    }
                }
            }
        }
    }

    private func serverReady() {
        if !connected { status = "相手を待っています…" }
        if myNum == 2 { connectToHost() }
    }

    private func serverFailed() {
        status = "サーバーにつながりません。電波を確認してね。再試行中…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self = self, !self.left else { return }
            if self.myNum == 0 { self.startServer() } else { self.reconnectServer() }
        }
    }

    /// サーバーとの接続だけが切れたとき、同じ番号でつなぎ直す(相手との会話はそのまま続く)
    private func reconnectServer() {
        guard !left, server == nil, connectingServer == nil else { return }
        guard myNum != 0 else { startServer(); return }
        openServer(as: myNum) { [weak self] r in
            guard let self = self, !self.left else { return }
            if r == .opened {
                self.serverReady()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.reconnectServer() }
            }
        }
    }

    private func handleServerEvent(_ event: PeerServerClient.Event, from c: PeerServerClient) {
        guard c === server else { return }
        switch event {
        case .closed:
            server = nil
            if !left { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.reconnectServer() } }
        case .message(let m):
            handleServerMessage(m)
        default:
            break
        }
    }

    private func handleServerMessage(_ m: [String: Any]) {
        let type = m["type"] as? String ?? ""
        let src = m["src"] as? String ?? ""
        let payload = m["payload"] as? [String: Any] ?? [:]
        let partnerId = idFor(myNum == 1 ? 2 : 1)

        switch type {
        case "OFFER":
            // 同じ部屋の相手からの接続だけ受け付ける
            guard src == partnerId, payload["type"] as? String == "data",
                  let cid = payload["connectionId"] as? String,
                  let sdp = RTC.sdp(from: payload["sdp"]),
                  let server = server else { return }
            let l = DataLink(remoteId: src, connectionId: cid, server: server)
            pendingLinks[cid] = l
            setup(l)
            l.startAsAnswerer(offer: sdp)
        case "ANSWER":
            guard let cid = payload["connectionId"] as? String,
                  let sdp = RTC.sdp(from: payload["sdp"]) else { return }
            linkFor(cid)?.handleAnswer(sdp)
        case "CANDIDATE":
            guard let cid = payload["connectionId"] as? String,
                  let cand = RTC.candidate(from: payload["candidate"]) else { return }
            linkFor(cid)?.handleCandidate(cand)
        case "EXPIRE":
            // 相手(先に入った人)がまだいない → 少ししたらもう一度
            if myNum == 2 && link == nil { scheduleRetry(after: 3) }
        default:
            break
        }
    }

    private func linkFor(_ cid: String) -> DataLink? {
        if let l = pendingLinks[cid] { return l }
        if let l = link, l.connectionId == cid { return l }
        return nil
    }

    // MARK: - 相手との接続

    private func connectToHost() {
        guard !left, myNum == 2, link == nil else { return }
        guard let server = server, server.isOpen else { scheduleRetry(after: 3); return }
        for (_, l) in pendingLinks { l.onClose = nil; l.close() }
        pendingLinks = [:]
        let cid = "dc_" + Util.randomToken(12)
        let l = DataLink(remoteId: idFor(1), connectionId: cid, server: server)
        pendingLinks[cid] = l
        setup(l)
        l.startAsOfferer()
        // 10秒つながらなければやり直す
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak l] in
            guard let self = self, let l = l, !l.isOpen, self.pendingLinks[cid] === l else { return }
            l.onClose = nil
            l.close()
            self.pendingLinks[cid] = nil
            self.scheduleRetry(after: 1)
        }
    }

    private func scheduleRetry(after seconds: Double) {
        guard !left, myNum == 2 else { return }
        retryWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.connectToHost() }
        retryWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    private func setup(_ l: DataLink) {
        l.onOpen = { [weak self] l in self?.linkOpened(l) }
        l.onMessage = { [weak self] l, m in
            guard let self = self, l === self.link else { return }
            self.lastSeen = Date()
            self.handleData(m)
        }
        l.onClose = { [weak self] l in self?.linkClosed(l) }
    }

    private func linkOpened(_ l: DataLink) {
        pendingLinks[l.connectionId] = nil
        let old = link
        link = l
        if let old = old, old !== l {
            old.onClose = nil
            old.close()
        }
        retryWork?.cancel()
        lastSeen = Date()
        connected = true
        status = "つながりました!"
        l.send(["t": "hello", "name": myName, "mode": myMode.rawValue])
        if myNum == 1 { startMedia() }   // 先に入った人が声・映像の接続を始める
        refreshAudio()
    }

    private func linkClosed(_ l: DataLink) {
        pendingLinks[l.connectionId] = nil
        guard l === link else { return }
        link = nil
        connected = false
        closeMedia()
        partnerMode = nil
        partnerTyping = false
        system("\(partnerName.isEmpty ? "相手" : partnerName)さんが抜けました。戻ってくるのを待っています。")
        status = "相手を待っています…"
        refreshAudio()
        if myNum == 2 { scheduleRetry(after: 2) }
    }

    /// 相手が急に消えた(電池切れなど)ときに気づくための合図
    private func tick() {
        guard let link = link, link.isOpen else { return }
        link.send(["t": "ping"])
        if Date().timeIntervalSince(lastSeen) > 25 { link.close() }
    }

    // MARK: - 声・映像

    private func makeMedia(pcId: String) -> MediaLink {
        closeMedia()
        let m = MediaLink(pcId: pcId)
        m.sendSignal = { [weak self] msg in self?.link?.send(msg) }
        m.localTracks = { [weak self] in self?.currentLocalTracks() ?? (nil, nil) }
        m.onRemoteTracks = { [weak self, weak m] audioTrack, videoTrack in
            guard let self = self, let m = m, m === self.media else { return }
            self.remoteAudioTrack = audioTrack
            self.remoteVideoTrack = videoTrack
            self.refreshAudio()
        }
        m.onIceState = { [weak self, weak m] state in
            guard let self = self, let m = m, m === self.media else { return }
            self.mediaConnected = (state == .connected || state == .completed)
            if state == .failed && self.myNum == 1 { m.makeOffer(iceRestart: true) }
        }
        media = m
        return m
    }

    private func startMedia() {
        let m = makeMedia(pcId: Util.randomToken(10))
        m.startAsCaller()
    }

    private func closeMedia() {
        remoteAudioTrack?.isEnabled = false
        remoteAudioTrack = nil
        remoteVideoTrack = nil
        media?.close()
        media = nil
        mediaConnected = false
    }

    // MARK: - 受け取ったデータ

    private func handleData(_ m: [String: Any]) {
        let t = m["t"] as? String ?? ""
        switch t {
        case "hello":
            partnerName = String((m["name"] as? String ?? "相手").prefix(20))
            partnerMode = JoinMode(rawValue: m["mode"] as? String ?? "") ?? .text
            system("\(partnerName)さんが来ました(\(partnerMode?.label ?? ""))")
            refreshAudio()
        case "mode":
            partnerMode = JoinMode(rawValue: m["mode"] as? String ?? "") ?? .text
            system("\(partnerName)さんが「\(partnerMode?.name ?? "")」に切り替えました")
            refreshAudio()
        case "chat":
            let text = String((m["text"] as? String ?? "").prefix(2000))
            var date = Date()
            if let ts = m["ts"] as? NSNumber { date = Date(timeIntervalSince1970: ts.doubleValue / 1000) }
            items.append(ChatItem(kind: .theirs, text: text, date: date))
            partnerTyping = false
        case "typing":
            partnerTyping = true
            typingWork?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.partnerTyping = false }
            typingWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
        case "desc":
            guard let pcId = m["pcId"] as? String, let sdp = RTC.sdp(from: m["d"]) else { return }
            if sdp.type == .offer {
                if media == nil || media?.pcId != pcId { _ = makeMedia(pcId: pcId) }
                media?.handleOffer(sdp)
            } else if media?.pcId == pcId {
                media?.handleAnswer(sdp)
            }
        case "cand":
            guard let pcId = m["pcId"] as? String, pcId == media?.pcId,
                  let cand = RTC.candidate(from: m["c"]) else { return }
            media?.handleCandidate(cand)
        default:
            break
        }
    }

    private func system(_ text: String) {
        items.append(ChatItem(kind: .system, text: text, date: Date()))
    }
}
