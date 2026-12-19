import Foundation

/// Amazon の「データのリクエスト」に入っている請求書 PDF（Retail.TransactionalInvoicing.*.pdf）の文字から、
/// 書類の種類・発行者・注文番号・注文日・請求書番号・合計・商品名を読み取る。
/// 書式が何通りかある（年や発行者で違う）ので、どれでも読めるようにしている。
///   - 適格請求書（2023年10月から）: 「注文日 2026-07-11」「合計 JPY 390.00」
///   - 支払い明細書（マーケットプレイス）: 「注文日 2022-10-25」「合計 ￥2,378」
///   - 支払い明細書（デジタル・古い形）: 「注文日: 2023/07/19」「合計: ￥361 ￥36 ￥397」
///   - Audible: 「注文日 25 9 2025」（日 月 年）
struct ParsedInvoice {
    var kind = ""
    var issuer = ""
    var orderID = ""
    var date = ""          // yyyy-MM-dd
    var invoiceNo = ""
    var amount: Int?       // 円（税込の合計）
    var items = ""
}

enum InvoiceParser {
    static let kinds = ["適格返還請求書", "適格請求書", "返金明細書", "支払い明細書", "領収書", "請求書"]

    static func parse(_ rawText: String) -> ParsedInvoice {
        let lines = rawText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let text = rawText + "\n" + labelBlocks(lines).joined(separator: "\n")
        var r = ParsedInvoice()

        // 書類の種類: 先頭の方にある題名
        for line in lines.prefix(8) {
            if let k = kinds.first(where: { line == $0 || line.hasPrefix($0) }) { r.kind = k; break }
        }
        if r.kind.isEmpty {
            r.kind = kinds.first(where: { text.contains($0) }) ?? "書類"
        }

        // 注文番号（物販 123-1234567-1234567、デジタル D01-1234567-1234567）
        r.orderID = first(#"注文番号[:：]?\s*([0-9A-Z]{3}-\d{7}-\d{7})"#, text)
            ?? first(#"\b([0-9]{3}-\d{7}-\d{7}|D\d{2}-\d{7}-\d{7})\b"#, text) ?? ""

        // 日付: 注文日 → 請求書発行日・請求日・発行日 の順に探す
        r.date = date(after: "注文日", text)
            ?? date(after: "(?:請求書発行日|返還請求書発行日|請求日|発行日|返金日)", text) ?? ""

        r.invoiceNo = first(#"(?:返還請求書番号|請求書番号|請求番号)[:：]?[ \t]*([A-Za-z0-9][A-Za-z0-9\-_]+)"#, text) ?? ""

        // 発行者: 「発行者 ○○」が同じ行にあればそれ。なければ会社名らしい行
        if let v = first(#"(?m)^\s*発行者[:：]?[ \t]+(\S.*)$"#, text) {
            r.issuer = v.trimmingCharacters(in: .whitespaces)
        } else if let i = lines.prefix(12).firstIndex(where: { $0 == "発行者" || $0 == "発行者:" }), i + 1 < lines.count {
            r.issuer = lines[i + 1]
        } else if let line = lines.prefix(12).first(where: { l in
            ["Inc.", "LLC", "Ltd", "合同会社", "株式会社", "有限会社", "GmbH", "S.à r.l."].contains { l.contains($0) }
        }) {
            r.issuer = line
        }

        r.amount = amount(lines)
        r.items = items(lines)
        return r
    }

    // MARK: - 部品

    /// 古い形では「注文日:」「注文番号:」…とラベルだけが続き、そのあとに値が同じ順で並ぶ。
    /// 「注文日: 2016/09/27」のような行に組み直して返す。
    static func labelBlocks(_ lines: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < lines.count {
            var j = i
            while j < lines.count, lines[j].hasSuffix(":") || lines[j].hasSuffix("："), lines[j].count <= 10 { j += 1 }
            let n = j - i
            if n >= 2, j + n <= lines.count {
                for k in 0..<n { out.append(lines[i + k] + " " + lines[j + k]) }
                i = j + n
            } else {
                i = max(j, i + 1)
            }
        }
        return out
    }

    static func first(_ pattern: String, _ s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1, let rg = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[rg])
    }

    static func groups(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
        }
    }

    /// 「ラベル 2026-07-11」「ラベル: 2023/07/19」「ラベル 2023年7月19日」「ラベル 25 9 2025」
    static func date(after label: String, _ s: String) -> String? {
        if let g = groups(label + #"[:：]?\s*(\d{4})\s*[-/年.]\s*(\d{1,2})\s*[-/月.]\s*(\d{1,2})"#, s) {
            return ymd(g[0], g[1], g[2])
        }
        if let g = groups(label + #"[:：]?\s*(\d{1,2}) (\d{1,2}) (\d{4})"#, s) {
            return ymd(g[2], g[1], g[0])
        }
        return nil
    }

    static func ymd(_ y: String, _ m: String, _ d: String) -> String? {
        guard let yy = Int(y), let mm = Int(m), let dd = Int(d), (1...12).contains(mm), (1...31).contains(dd) else { return nil }
        return String(format: "%04d-%02d-%02d", yy, mm, dd)
    }

    static let moneyRe = try! NSRegularExpression(pattern: #"(?:JPY\s*|[￥¥]\s*)(-?\s?[\d,]+(?:\.\d+)?)|(-?[\d,]+(?:\.\d+)?)\s*円"#)

    static func money(in line: String) -> [Int] {
        moneyRe.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { m in
            let idx = m.range(at: 1).location != NSNotFound ? 1 : 2
            guard let rg = Range(m.range(at: idx), in: line) else { return nil }
            let raw = line[rg].replacingOccurrences(of: ",", with: "").replacingOccurrences(of: " ", with: "")
            return Double(raw).map { Int($0.rounded()) }
        }
    }

    /// 最初の「合計」の行の、いちばん右の金額（古い形は 税抜・税・税込 と並ぶので、右端が税込）
    static func amount(_ lines: [String]) -> Int? {
        for (i, line) in lines.enumerated() where line.hasPrefix("合計") || line.hasPrefix("ご請求額") || line.hasPrefix("返金額") {
            if let v = money(in: line).last { return v }
            if i + 1 < lines.count, let v = money(in: lines[i + 1]).last { return v }
        }
        return nil
    }

    static let headerWords: Set<String> = ["内容", "数量", "価格", "税抜", "税込", "税率", "小計", "JPY", "(税抜)", "(税込)", "消費税", "合計", "単価", "商品"]

    /// 「購入明細」「返品明細」などの見出しの下にある、最初の商品名
    static func items(_ lines: [String]) -> String {
        guard let start = lines.firstIndex(where: { $0.hasSuffix("明細") && $0.count <= 8 }) else {
            // 古い形: 「1 ãµã³ãã«éä¿¡ ￥361 10% ￥36 ￥397 ￥397」の1行に数量・商品名・金額が並ぶ
            for line in lines where !line.hasPrefix("合計") {
                if let name = first(#"^\d+\s+([^￥¥]+?)\s+-?[￥¥]-?[\d,]+"#, line) { return name }
            }
            return ""
        }
        var out: [String] = []
        for line in lines[(start + 1)...] {
            let words = line.split(separator: " ").map(String.init)
            if out.isEmpty, !words.isEmpty, words.allSatisfy({ headerWords.contains($0) }) { continue }
            if line.hasPrefix("合計") || line.hasPrefix("ASIN") || line.hasPrefix("税率") { break }
            // 「2 ￥1,081 10% …」のような数量・金額の行に来たら終わり
            if let f = words.first, Int(f) != nil, !money(in: line).isEmpty, out.isEmpty == false { break }
            out.append(line)
            if out.count >= 3 { break }
        }
        var s = out.joined()
        // 「… | B000000000」「… 1 355.00 10% 390.00 390.00」を落とす
        if let r = s.range(of: #"\s*\|\s*[A-Z0-9]{10}.*$"#, options: .regularExpression) { s.removeSubrange(r) }
        if let r = s.range(of: #"\s*\|\s*$"#, options: .regularExpression) { s.removeSubrange(r) }
        if let r = s.range(of: #"\s+\d+\s+[￥¥]?-?[\d,]+(\.\d+)?\s+\d+%.*$"#, options: .regularExpression) { s.removeSubrange(r) }
        return s.trimmingCharacters(in: .whitespaces)
    }
}
