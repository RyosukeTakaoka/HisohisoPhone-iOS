import Foundation

/// 参加のしかた
enum JoinMode: String, CaseIterable, Identifiable {
    case text, voice, video

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .text: return "💬"
        case .voice: return "📞"
        case .video: return "📹"
        }
    }

    var name: String {
        switch self {
        case .text: return "文字"
        case .voice: return "電話"
        case .video: return "ビデオ"
        }
    }

    var label: String { "\(icon) \(name)で参加中" }

    /// 声を出す(マイクを使う)モードか
    var talks: Bool { self != .text }
}

/// チャット欄に並ぶ1行
struct ChatItem: Identifiable, Equatable {
    enum Kind { case mine, theirs, system }
    let id = UUID()
    let kind: Kind
    let text: String
    let date: Date
}

enum Util {
    /// 合言葉 → PeerJS 用のID。Web版(index.html の hashRoom)とまったく同じ計算をします。
    static func hashRoom(_ s: String) -> String {
        var h1: UInt32 = 0x811c9dc5
        var h2: UInt32 = 0x01000193
        for scalar in s.unicodeScalars {
            let c = scalar.value
            h1 = (h1 ^ c) &* 16777619
            h2 = (h2 &+ c) &* 2246822519
            h2 = h2 ^ (h2 >> 13)
        }
        return hex8(h1) + hex8(h2)
    }

    private static func hex8(_ v: UInt32) -> String {
        let s = String(v, radix: 16)
        return String(repeating: "0", count: max(0, 8 - s.count)) + s
    }

    static func randomToken(_ length: Int = 10) -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<length).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }

    static func randomRoom() -> String {
        let chars = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return String((0..<8).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }

    static func nowMillis() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}
