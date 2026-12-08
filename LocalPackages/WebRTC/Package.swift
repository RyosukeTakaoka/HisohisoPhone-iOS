// swift-tools-version:5.9
// WebRTC ライブラリを「手元のファイル」から読み込むための小さなパッケージです。
// WebRTC.xcframework は scripts/setup-webrtc.sh でダウンロードして、このフォルダに置きます。
import PackageDescription

let package = Package(
    name: "WebRTC",
    platforms: [.iOS(.v13)],
    products: [
        .library(name: "WebRTC", targets: ["WebRTC"]),
    ],
    targets: [
        .binaryTarget(name: "WebRTC", path: "WebRTC.xcframework"),
    ]
)
