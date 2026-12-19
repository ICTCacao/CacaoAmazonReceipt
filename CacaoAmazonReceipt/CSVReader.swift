import Foundation

/// RFC 4180 の CSV を読む（"…" の中の , と改行、"" のエスケープ、先頭の BOM）
enum CSVReader {
    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var it = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = nil
        func next() -> Unicode.Scalar? {
            if let p = pending { pending = nil; return p }
            return it.next()
        }
        while let c = next() {
            if inQuotes {
                if c == "\"" {
                    if let n = next() {
                        if n == "\"" { field.unicodeScalars.append("\"") } else { inQuotes = false; pending = n }
                    } else { inQuotes = false }
                } else {
                    field.unicodeScalars.append(c)
                }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": row.append(field); field = ""
                case "\r": break
                case "\n": row.append(field); rows.append(row); row = []; field = ""
                case "\u{FEFF}": break
                default: field.unicodeScalars.append(c)
                }
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    /// 1 行目を見出しにして、辞書の配列にする
    static func records(_ url: URL) -> [[String: String]] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let all = rows(text)
        guard let head = all.first else { return [] }
        return all.dropFirst().map { r in
            var d: [String: String] = [:]
            for (i, k) in head.enumerated() where i < r.count { d[k] = r[i] }
            return d
        }
    }
}

enum OrderCSV {
    static let utc: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    static let utcFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let jst: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Tokyo")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// CSV の注文日は UTC（2026-12-10T23:30:00Z）なので、日本時間の日付にする
    static func jstDate(_ s: String) -> String {
        if let d = utc.date(from: s) ?? utcFrac.date(from: s) { return jst.string(from: d) }
        return String(s.prefix(10))
    }

    static func number(_ s: String?) -> Int? {
        guard let s, let d = Double(s.replacingOccurrences(of: ",", with: "")) else { return nil }
        return Int(d.rounded())
    }

    static func usable(_ s: String?) -> String? {
        guard let s, !s.isEmpty, s != "Not Available", s != "Not Applicable" else { return nil }
        return s
    }

    /// Order History.csv（物販。商品 1 行ずつなので注文番号でまとめる）
    static func physical(_ url: URL) -> [Order] {
        var byID: [String: Order] = [:]
        var order: [String] = []
        for r in CSVReader.records(url) {
            guard let id = r["Order ID"], !id.isEmpty else { continue }
            if byID[id] == nil {
                byID[id] = Order(id: id, date: jstDate(r["Order Date"] ?? ""), names: [], total: nil,
                                 status: r["Order Status"] ?? "", digital: false)
                order.append(id)
            }
            if let n = usable(r["Product Name"]), !(byID[id]!.names.contains(n)) { byID[id]!.names.append(n) }
            if let t = number(r["Total Amount"]) { byID[id]!.total = (byID[id]!.total ?? 0) + t }
        }
        return order.compactMap { byID[$0] }
    }

    /// Digital Content Orders.csv（Kindle・Prime Video など）
    static func digital(_ url: URL) -> [Order] {
        var byID: [String: Order] = [:]
        for r in CSVReader.records(url) {
            guard let id = r["Order ID"], !id.isEmpty else { continue }
            var o = byID[id] ?? Order(id: id, date: jstDate(r["Order Date"] ?? ""), names: [], total: nil,
                                      status: r["Order Status"] ?? "", digital: true)
            if let n = usable(r["Product Name"]), !o.names.contains(n) { o.names.append(n) }
            byID[id] = o
        }
        return Array(byID.values)
    }
}
