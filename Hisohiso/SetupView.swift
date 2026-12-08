import SwiftUI

/// 入室画面
struct SetupView: View {
    @EnvironmentObject var call: CallManager
    @AppStorage("name") private var name = ""
    @AppStorage("room") private var room = ""
    @AppStorage("mode") private var modeRaw = JoinMode.text.rawValue
    @State private var error = ""

    private var mode: JoinMode { JoinMode(rawValue: modeRaw) ?? .text }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("🤫 ひそひそ電話").font(.largeTitle.bold())
                    Text("となりで家族が寝ていても大丈夫。\n着信音・通知音は一切鳴りません。")
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("あなたの名前").font(.subheadline).foregroundStyle(.secondary)
                    TextField("例:たろう", text: $name)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("合言葉(2人で同じものを入れてね)").font(.subheadline).foregroundStyle(.secondary)
                    HStack {
                        TextField("例:yoru-1208", text: $room)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("🎲") { room = Util.randomRoom() }
                            .buttonStyle(.bordered)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("あなたの参加のしかた(あとで変えられます)").font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        ForEach(JoinMode.allCases) { m in
                            Button {
                                modeRaw = m.rawValue
                            } label: {
                                VStack(spacing: 4) {
                                    Text(m.icon).font(.title)
                                    Text(m.name).font(.headline)
                                    Text(subtitle(m)).font(.caption2).foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity, minHeight: 96)
                                .background(m == mode ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.06))
                                .overlay(RoundedRectangle(cornerRadius: 12)
                                    .stroke(m == mode ? Color.accentColor : Color.white.opacity(0.15)))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Text("🎧 **文字**を選んだ人は、マイクで声を送りません。\n相手の声は**イヤホン/ヘッドホンがつながっているときだけ**流れます。スピーカーからは出ません。\nイヤホンを外すと、すぐに止まります。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .background(Color.white.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Button {
                    join()
                } label: {
                    Text("入る").font(.title3.bold()).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                if !error.isEmpty {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
            }
            .padding(20)
        }
    }

    private func subtitle(_ m: JoinMode) -> String {
        switch m {
        case .text: return "声は出さない\n聞くのはイヤホンで"
        case .voice: return "声で話す"
        case .video: return "顔を見て話す"
        }
    }

    private func join() {
        let r = room.trimmingCharacters(in: .whitespacesAndNewlines)
        guard r.count >= 4 else {
            error = "合言葉は4文字以上にしてね(他の人とかぶらないように)。"
            return
        }
        error = ""
        room = r
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        call.join(name: n.isEmpty ? "ななし" : n, room: r, mode: mode)
    }
}
