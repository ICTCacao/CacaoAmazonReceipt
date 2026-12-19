import SwiftUI

/// ① Amazon のデータのリクエストのしかた
struct GuideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("① Amazon のデータを取り寄せる")
                    .font(.title2.bold())
                Spacer()
            }
            .padding([.horizontal, .top], 24)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Amazon の注文履歴の画面では、領収書をまとめてダウンロードできません。\n代わりに「データのリクエスト」で注文データを取り寄せると、**全期間の請求書 PDF**（適格請求書・支払い明細書・返金明細書）がまとめて届きます。")
                        .fixedSize(horizontal: false, vertical: true)

                    step(1, "ブラウザで Amazon.co.jp にログインし、「データのリクエスト」のページを開きます。") {
                        Button {
                            openURL(Actions.requestURL)
                        } label: {
                            Label("データのリクエストのページを開く", systemImage: "safari")
                        }
                        .controlSize(.large)
                        Text("ページの名前や場所は Amazon 側で変わることがあります。開けないときは、Amazon のヘルプで「データのリクエスト」を検索してください。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    step(2, "取り寄せるデータの種類で **「Your Orders」（注文）** を選び、「リクエストを送信」を押します。") {
                        Text("「すべてのデータ」を選ぶと、関係のないデータまで届いて大きくなります。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    step(3, "Amazon から届く確認のメールを開き、中の **確認のボタン（リンク）** を押します（本人の確認）。") {
                        Text("これを押さないと、準備が始まりません。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    step(4, "準備ができると、Amazon.co.jp から件名 **「データリクエスト」** のメールが届きます（「データ開示リクエストの処理が完了したことをご連絡します」）。黄色い **「データのダウンロード」** ボタンから zip をダウンロードします。") {
                        Text("届くまで数時間〜数日かかります。年が明けたら早めにリクエストしておくと安心です。\nダウンロードできるのは、メールが届いてから **90日間** です。データが多いと zip がいくつかに分かれます。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    step(5, "ダウンロードした zip を、このアプリの窓にドラッグします（いくつでもまとめて入れられます）。") {
                        Text("zip のままで大丈夫です。展開済みのフォルダでも読めます。\n前に読み込んだものと同じ PDF は、二度入りません。毎年、全期間の zip をそのまま入れてください。")
                            .font(.callout).foregroundStyle(.secondary)
                    }

                    GroupBox("ダウンロードした zip の中身") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Additional Data/Retail.TransactionalInvoicing.…/*.pdf … 請求書 PDF（これを使います）")
                            Text("Your Amazon Orders/Order History.csv … 注文の一覧（商品名と、PDF のない注文を出すのに使います）")
                            Text("Your Amazon Orders/Digital Content Orders.csv … Kindle・Prime Video などの注文")
                        }
                        .font(.callout.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                    }

                    GroupBox("PDF に入らない注文") {
                        Text("マーケットプレイスの出品者によっては、請求書 PDF が zip に入っていないことがあります。一覧で「PDF なし」と灰色で出るので、右クリック →「Amazon の領収書を開く」から、ブラウザで印刷（PDF に保存）してください。")
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(4)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }

            Divider()
            HStack {
                Spacer()
                Button("閉じる") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 640, height: 640)
    }

    @ViewBuilder
    func step<Content: View>(_ n: Int, _ text: LocalizedStringKey, @ViewBuilder _ more: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.accentColor))
            VStack(alignment: .leading, spacing: 8) {
                Text(text).fixedSize(horizontal: false, vertical: true)
                more()
            }
        }
    }
}
