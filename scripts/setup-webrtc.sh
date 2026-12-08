#!/bin/bash
# WebRTC ライブラリ(stasel/WebRTC 158.0.0)をダウンロードして LocalPackages/WebRTC に置きます。
# Xcode の自動ダウンロードが止まってしまう問題を避けるためのスクリプトです。
set -euo pipefail
cd "$(dirname "$0")/.."

URL="https://github.com/stasel/WebRTC/releases/download/158.0.0/WebRTC-M158.xcframework.zip"
# stasel/WebRTC 158.0.0 の Package.swift に書かれている正しいチェックサム
SHA256="dd26ba28fb9c8dbc82f4be3085e8d112a4e2a4e654e1786a9977a748c24c4912"
DEST="LocalPackages/WebRTC"

if [ -d "$DEST/WebRTC.xcframework" ]; then
  echo "✅ WebRTC.xcframework はもうあります。何もしません。"
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "⬇️  WebRTC をダウンロードしています(約44MB)…"
curl -L --fail -o "$TMP/webrtc.zip" "$URL"

echo "🔍 ファイルが壊れていないか確認しています…"
echo "$SHA256  $TMP/webrtc.zip" | shasum -a 256 -c -

echo "📦 展開しています…"
unzip -q "$TMP/webrtc.zip" -d "$TMP/unzipped"
FOUND="$(find "$TMP/unzipped" -maxdepth 3 -type d -name 'WebRTC.xcframework' | head -1)"
if [ -z "$FOUND" ]; then
  echo "❌ zip の中に WebRTC.xcframework が見つかりませんでした。" >&2
  exit 1
fi
mv "$FOUND" "$DEST/"
echo "✅ 完了しました: $DEST/WebRTC.xcframework"
