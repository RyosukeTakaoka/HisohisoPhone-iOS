# 🤫 ひそひそ電話(iPhone版)

となりで家族が寝ていても、友達と「どうでもいい会話」を楽しむための iPhone アプリです。
Web版([RyosukeTakaoka/Phone](https://github.com/RyosukeTakaoka/Phone))と同じ仕組みでつながるので、**アプリの人とWeb版の人でも話せます**。

## できること

- 参加のしかたを1人ずつ選べます。途中で切り替えることもできます
  - 💬 **文字**:マイクで声を送りません
  - 📞 **電話**:声で話します
  - 📹 **ビデオ**:顔を見ながら話します
- **着信音・通知音は一切鳴りません**(着信の仕組み自体を入れていません)
- **文字モードの安全装置**
  - 相手の声は「イヤホン/ヘッドホンがつながっている」かつ「声を聞く:ON」のときだけ流れます
  - イヤホンを外した瞬間に自動で止まります。スピーカーからは出しません
  - イヤホンがつながっていないときは、音声の仕組みそのものを止めています
- 電話/ビデオモードの音は、イヤホンがあればイヤホンから、なければスピーカー(または受話口)から出ます
- 画面を消したりほかのアプリに切り替えたりしても、音声が動いている間は通話が続きます(バックグラウンドオーディオ)

## Mac でビルドする手順

必要なもの:**Xcode 16 以上**、Apple Developer アカウント

1. ターミナルで、クローンと WebRTC ライブラリのダウンロードをする(Xcode の自動ダウンロードが止まることがあるので、スクリプトで取ってきます)
   ```bash
   cd ~/Desktop
   git clone https://github.com/RyosukeTakaoka/HisohisoPhone-iOS.git
   cd HisohisoPhone-iOS
   ./scripts/setup-webrtc.sh
   open Hisohiso.xcodeproj
   ```
2. `setup-webrtc.sh` は WebRTC(stasel/WebRTC 158.0.0、約44MB)をダウンロードし、ファイルが壊れていないかチェックしてから `LocalPackages/WebRTC/` に置きます
3. 左の一覧で一番上の「Hisohiso」→ TARGETS「Hisohiso」→「Signing & Capabilities」を開く
   - **Team**:自分のチームを選ぶ
   - **Bundle Identifier**:`com.ryosuketakaoka.hisohiso` のままで大丈夫です。「使えない」と言われたら、末尾を変えてください(例:`.hisohiso2`)
4. iPhone をケーブルでつなぎ、上の実行先で自分の iPhone を選んで ▶︎(実行)

## TestFlight(内部テスト)で友達に配る手順

1. [App Store Connect](https://appstoreconnect.apple.com/) →「アプリ」→「+」→「新規App」
   - プラットフォーム:iOS / 名前:例「ひそひそ電話」(ほかのアプリと同じ名前は使えません) / バンドルID:手順3のもの / SKU:何でもOK(例 `hisohiso`)
2. Xcode で、実行先を **Any iOS Device (arm64)** にして、メニュー **Product → Archive**
3. 出てきた Organizer で **Distribute App → TestFlight Internal Only**(または App Store Connect)→ Upload
4. App Store Connect の「TestFlight」タブで、ビルドの処理が終わるまで待つ(10〜30分くらい)
   - 「輸出コンプライアンス(暗号化)」について聞かれたら、内容を確認して回答してください。このアプリの暗号化は、WebRTC が使う標準的な通信の暗号化だけです
5. **友達を内部テスターにする**
   - App Store Connect の「ユーザとアクセス」で、友達の Apple ID のメールアドレスを「ユーザ」として招待する(役割は一番弱いもので大丈夫です。例:カスタマーサポート)
   - 友達がメールの招待を承認する
   - 「TestFlight」タブ →「内部テスト」のグループに友達を追加する
6. 友達の iPhone に「TestFlight」アプリを入れると、ひそひそ電話をインストールできるようになります

## 使い方

1. 名前と **合言葉**(2人で同じもの)を入れる
2. 参加のしかたを選んで「入る」
3. 文字モードの人は、イヤホンをつけてから「声を聞く」を ON にする

## しくみ(開発メモ)

| ファイル | 役割 |
|---|---|
| `CallManager.swift` | 司令塔。入室・接続・モード切り替え・チャット |
| `AudioGuard.swift` | **音の安全装置**。イヤホンの抜き差しを見張り、WebRTC の音声エンジンを手動でオン/オフする |
| `PeerServerClient.swift` | PeerJS の無料サーバー(0.peerjs.com)と WebSocket で話す。相手探しにだけ使います |
| `DataLink.swift` | 文字・合図の通り道。PeerJS のデータ接続(serialization: json)と同じ形式なので、Web版とつながります |
| `MediaLink.swift` | 声・映像の通り道。音声と映像の枠を最初に作り、モード変更では中身を入れ替えるだけにしています |
| `SetupView.swift` / `RoomView.swift` | 画面 |

- 合言葉はハッシュ化して、ID `hisohiso-v1-<ハッシュ>-1` / `-2` にします。先に入った人が `-1` になります(Web版と同じ計算です)
- 文字モードでは、マイクの音を相手に送りません(送信する音声トラックがありません)
- 文字モードで相手の声を聞いている間は、iPhone の仕組み上、画面右上にマイク使用中の表示が出ることがあります。ただし、あなたの声は相手に送られません
