import Foundation

/// 取り込んだ書類（請求書 PDF 1 枚）。PDF の中身の SHA-256 を id にして、同じものは二度入れない。
struct Doc: Codable, Identifiable, Hashable {
    var id: String          // SHA-256（ファイル名にも使う）
    var kind: String        // 適格請求書・支払い明細書・返金明細書・適格返還請求書・請求書
    var issuer: String
    var orderID: String
    var date: String        // 注文日 yyyy-MM-dd
    var invoiceNo: String
    var amount: Int?        // 合計（円）。返金の書類は PDF の通り正の数で持つ
    var pages: Int
    var items: String       // PDF から読んだ商品名
    var checked: Bool = false
    var importedAt: Date = Date()

    var isRefund: Bool { kind == "返金明細書" || kind == "適格返還請求書" }
    /// 合計に足すときの金額（返金はマイナス）
    var signedAmount: Int { let a = amount ?? 0; return isRefund ? -abs(a) : a }
    var year: String { String(date.prefix(4)) }
}

/// CSV（Order History.csv・Digital Content Orders.csv）から読んだ注文
struct Order: Codable, Hashable {
    var id: String
    var date: String        // 日本時間の注文日 yyyy-MM-dd
    var names: [String]
    var total: Int?
    var status: String
    var digital: Bool
}

struct Catalog: Codable {
    var docs: [String: Doc] = [:]
    var orders: [String: Order] = [:]
    var lastImport: Date?
    var lastSource: String?
}

/// 一覧の 1 行。書類のほかに、PDF のない注文（灰色・選べない）も並べる
struct Row: Identifiable, Hashable {
    var id: String
    var date: String
    var kind: String
    var issuer: String
    var items: String
    var amount: Int
    var orderID: String
    var pages: Int
    var checked: Bool
    var hasPDF: Bool
    var isRefund: Bool

    var amountText: String { hasPDF || amount != 0 ? yen(amount) : "" }
    var checkedSort: Int { checked ? 1 : 0 }
}

func yen(_ v: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    return "¥" + (f.string(from: NSNumber(value: v)) ?? "\(v)")
}
