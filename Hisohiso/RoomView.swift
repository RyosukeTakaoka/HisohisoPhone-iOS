import SwiftUI

/// 通話画面
struct RoomView: View {
    @EnvironmentObject var call: CallManager
    @State private var text = ""
    @State private var confirmLeave = false
    @FocusState private var inputFocused: Bool

    private let chips = ["笑", "うんうん", "わかる", "それな", "え!?", "まじか", "👍", "😂", "おやすみ"]

    var body: some View {
        VStack(spacing: 0) {
            topBar
            videoArea
            controls
            banner
            chatList
            if call.partnerTyping {
                Text("\(call.partnerName.isEmpty ? "相手" : call.partnerName)さんが入力中…")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }
            chipRow
            composer
        }
        .confirmationDialog("退出しますか?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("退出する", role: .destructive) { call.leave() }
            Button("キャンセル", role: .cancel) {}
        }
    }

    // MARK: - 上のバー

    private var topBar: some View {
        HStack(spacing: 8) {
            Circle().fill(call.connected ? Color.green : Color.orange).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(statusText).font(.subheadline).lineLimit(2)
                if call.connected, let p = call.partnerMode {
                    Text("相手: \(p.label)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let url = call.inviteURL {
                ShareLink(item: url) { Image(systemName: "link") }
                    .buttonStyle(.bordered)
            }
            Button("退出") { confirmLeave = true }
                .buttonStyle(.bordered)
                .tint(.red)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.05))
    }

    private var statusText: String {
        guard call.connected else { return call.status }
        var s = "\(call.partnerName.isEmpty ? "相手" : call.partnerName)さんとつながっています"
        let anyoneTalks = call.myMode.talks || (call.partnerMode?.talks ?? false)
        if anyoneTalks && !call.mediaConnected { s += "(音声準備中…)" }
        return s
    }

    // MARK: - 映像

    @ViewBuilder
    private var videoArea: some View {
        let showRemote = call.connected && call.partnerMode == .video
        let showLocal = call.myMode == .video
        if showRemote || showLocal {
            ZStack(alignment: .bottomTrailing) {
                if showRemote {
                    VideoView(track: call.remoteVideoTrack)
                        .frame(maxWidth: .infinity)
                        .frame(height: 260)
                } else {
                    Color.black.frame(height: 140)
                }
                if showLocal {
                    VideoView(track: call.localVideoTrack, mirror: call.frontCamera, fill: true)
                        .frame(width: 96, height: 128)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.3)))
                        .padding(8)
                }
            }
            .background(Color.black)
        }
    }

    // MARK: - 操作ボタン

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("参加のしかた", selection: Binding(get: { call.myMode }, set: { call.switchMode($0) })) {
                ForEach(JoinMode.allCases) { m in Text("\(m.icon) \(m.name)").tag(m) }
            }
            .pickerStyle(.segmented)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        call.setListen(!call.listenOn)
                    } label: {
                        Label(call.listenOn ? "声を聞く: ON" : "声を聞く: OFF",
                              systemImage: call.listenOn ? "ear.fill" : "ear")
                    }
                    .buttonStyle(.bordered)
                    .tint(call.listenOn ? .green : .gray)

                    if call.myMode.talks {
                        Button {
                            call.toggleMic()
                        } label: {
                            Label(call.micOn ? "マイク ON" : "マイク OFF",
                                  systemImage: call.micOn ? "mic.fill" : "mic.slash.fill")
                        }
                        .buttonStyle(.bordered)
                        .tint(call.micOn ? .blue : .red)

                        if !call.headphonesConnected {
                            Button {
                                call.toggleSpeaker()
                            } label: {
                                Label(call.speakerOn ? "スピーカー" : "受話口",
                                      systemImage: call.speakerOn ? "speaker.wave.2.fill" : "iphone")
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if call.myMode == .video {
                        Button {
                            call.flipCamera()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            Label(call.headphonesConnected ? "イヤホン/ヘッドホン: つながっています" : "イヤホン/ヘッドホン: つながっていません",
                  systemImage: call.headphonesConnected ? "headphones" : "headphones.circle")
                .font(.caption)
                .foregroundStyle(call.headphonesConnected ? Color.green : Color.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - 案内

    @ViewBuilder
    private var banner: some View {
        let partnerTalks = call.connected && (call.partnerMode?.talks ?? false)
        if partnerTalks && call.myMode == .text {
            if !call.listenOn {
                notice("🎧 相手は声で話しています。イヤホンをつけて「声を聞く」をONにしてね。")
            } else if !call.headphonesConnected {
                notice("🔇 イヤホン/ヘッドホンが見つからないので、相手の声は止めています。つなぐと自動で流れます(スピーカーからは出しません)。")
            }
        }
    }

    private func notice(_ s: String) -> some View {
        Text(s)
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.accentColor.opacity(0.18))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 12)
    }

    // MARK: - チャット

    private var chatList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(call.items) { item in
                        row(item).id(item.id)
                    }
                }
                .padding(12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: call.items.count) {
                if let last = call.items.last {
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: ChatItem) -> some View {
        switch item.kind {
        case .system:
            Text(item.text)
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        case .mine, .theirs:
            let mine = item.kind == .mine
            HStack {
                if mine { Spacer(minLength: 48) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.text)
                    Text(item.date, style: .time).font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(mine ? Color.accentColor.opacity(0.45) : Color.white.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                if !mine { Spacer(minLength: 48) }
            }
        }
    }

    private var chipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(chips, id: \.self) { c in
                    Button(c) { call.sendChat(c) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            TextField("メッセージ", text: $text, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
                .focused($inputFocused)
                .onChange(of: text) { call.userIsTyping() }
            Button("送信") { send() }
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.05))
    }

    private func send() {
        call.sendChat(text)
        text = ""
    }
}
