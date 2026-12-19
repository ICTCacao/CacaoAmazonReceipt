# CacaoAmazonReceipt

Amazon.co.jp の「データのリクエスト」でダウンロードした **Your Orders.zip** から、
**年ごとの領収書（請求書）PDF を 1 つにまとめる** Mac アプリです。確定申告・電子帳簿保存法の保存用に使います。

Amazon の注文履歴の画面では、領収書を 1 件ずつしか保存できません。
「データのリクエスト」で注文データを取り寄せると、zip の中に**全期間の請求書 PDF**（適格請求書・支払い明細書・返金明細書・適格返還請求書）が入っています。
このアプリは、その PDF を読み取り、年と書類を選んで、注文日の順に 1 つの PDF にします。

## 使い方

1. **データの取り寄せ方**（①、⌘?）
   Amazon.co.jp にログインして「データのリクエスト」のページを開き、「Your Orders」（注文）を選んで送信します。
   確認のメールのリンクを押すと準備が始まり、件名「データリクエスト」のメールが届きます。
   「データのダウンロード」ボタンから zip をダウンロードします（ダウンロードできるのは 90 日間）。
2. **zip を読み込む**（②、⌘O）
   ダウンロードした zip を窓か Dock のアイコンにドラッグします。いくつでも、展開したフォルダでも読めます。
   中の `Additional Data/Retail.TransactionalInvoicing.*/*.pdf` を読み取り、アプリの中に取り込みます。
   同じ PDF は二度入らないので、**毎年、全期間の zip をそのまま入れて大丈夫**です。
3. **年と書類を選ぶ**（③）
   年を選ぶと、その年の書類が注文日の順に並びます（注文日・書類・発行者・内容・合計・注文番号）。
   PDF に入れるものにチェックを付けます。
   - 絞り込み（商品名・発行者・注文番号、空白区切りで AND）→ 表の見出しのチェックで、表に出ている行をすべてチェック／すべて外す
   - 行を選んでスペースキーでチェックを切り替え（複数行も可）
   - 行を選ぶと、その PDF を別窓に表示する（上の「選んだ行の PDF を別窓に出す」で切り替え。↑↓キーで送れる）。ダブルクリックでプレビュー.app（Windows 版は既定のアプリ）で開く。右クリックで「Amazon で注文を開く」「Amazon の領収書を開く」
   - **チェックは覚えておく**ので、来年に全期間の zip を読み込み直しても、前に選んだ分はそのまま
4. **領収書 PDF を作る**（④、⌘S）
   チェックした書類を注文日の順に 1 つの PDF にします（既定の名前は `amazon2026PDF.pdf`）。
   「一覧の CSV も一緒に保存する」で、PDF の並び順どおりの一覧（ページ・注文日・注文番号・発行者・内容・合計・請求書番号）も保存します。

返金明細書・適格返還請求書は、合計の計算ではマイナスとして数えます。

## PDF のない注文

マーケットプレイスの出品者によっては、請求書 PDF が zip に入っていないことがあります。
「PDF のない注文も出す」にしておくと、`Order History.csv` にあって PDF のない注文が灰色で並びます（キャンセルと 0 円は除く）。
右クリック →「Amazon の領収書を開く」で、ブラウザで印刷（PDF に保存）してください。

## 読み取る書式

| 書類 | 例 |
|---|---|
| 適格請求書（2023 年 10 月から） | `注文日 2026-07-11`、`合計 JPY 390.00` |
| 支払い明細書（マーケットプレイス） | `注文日 2022-10-25`、`合計 ￥2,378` |
| 支払い明細書（デジタル・古い形） | `注文日: 2023/07/19`、`合計: ￥361 ￥36 ￥397`（右端が税込） |
| 請求書（2016〜2018 年） | ラベルが並んだあとに値がまとめて並ぶ |
| Audible | `注文日 25 9 2025`（日 月 年） |

2026 年 12 月の zip（2016〜2026 年、2,506 件）で、注文番号・日付・金額・発行者を全件読み取れることを確かめています。
商品名が PDF から読めないものは、CSV の商品名で補います。

## Windows 版

`CacaoAmazonReceiptWin/`（Tauri 2 + TypeScript）。Mac 版と同じ手順（① 〜 ④）・同じ見た目（カカオ色）で、Windows 10 / 11（x64・ARM64）で使えます。

- zip の中身は Rust 側で直接読みます（展開しない）。PDF の文字は pdf.js、結合は pdf-lib で行います。
- 読み取りの規則（`src/parser.ts`）は Mac 版の `InvoiceParser.swift` と同じです。
  2,506 件で、書類の種類・発行者・注文番号・日付・請求書番号・金額・ページ数が Mac 版と全件一致することを確かめています
  （`test/compare.ts`。商品名は折り返しの扱いで十数件だけ違う）。
- zip は窓にドラッグするほか、exe のアイコンに落としても読めます。
- 行を選ぶと、その PDF を別窓（`preview.html`、pdf.js で描画）に出します。Mac 版と同じく、別窓を出してもフォーカスは一覧に残り、↑↓キーで送れます。別窓は拡大・縮小（Ctrl＋ホイール、Ctrl＋＋／−／0）と「アプリで開く」ができ、置いた場所と大きさを覚えます。
- 取り込んだデータは `%APPDATA%\com.ictcacao.cacaoamazonreceiptwin\` に置きます（Mac 版とは別。それぞれで読み込む）。
- 配布物は `./CacaoAmazonReceiptWin/make-dist.sh [x64|arm64]`（Mac 上で cargo-xwin によるクロスビルド）。`dist/` に setup.exe と zip ができます。
  版は `./CacaoAmazonReceiptWin/bump-version.sh` で Mac 版（`project.yml`）にそろえます。
  署名していないので、初回は SmartScreen の「詳細情報」→「実行」。
- テスト: `cd CacaoAmazonReceiptWin && npm test`

## データの置き場所

`~/Library/Application Support/CacaoAmazonReceipt/`

- `pdf/<SHA-256>.pdf` … 取り込んだ PDF（元の zip を消しても残る）
- `catalog.json` … 読み取った項目とチェックの状態

「ファイル」→「取り込んだデータをすべて消す…」で消せます（作った PDF・zip は消えません）。

## 動かす条件

- Mac 版: macOS 14 以降。Windows 版: Windows 10 / 11（WebView2）
- ネットワークには接続しません（Amazon のページは、右クリックのメニューからブラウザで開くだけ）

## ビルド

```bash
xcodegen generate
xcodebuild -project CacaoAmazonReceipt.xcodeproj -scheme CacaoAmazonReceipt -configuration Release -derivedDataPath build build
```

配布用:

```bash
./bump-version.sh                    # 1.0.0 → 1.0.1
xcodegen generate && xcodebuild ...  # 上と同じ
cp -R build/Build/Products/Release/CacaoAmazonReceipt.app dist/
./make-dmg.sh                        # dist/CacaoAmazonReceipt-<版>.dmg
```

アイコンは `swift icon/make-icon.swift icon/CacaoAmazonReceipt-1024.png` で描き、`sips` で各サイズにしています。
