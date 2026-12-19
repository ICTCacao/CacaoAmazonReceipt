// Amazon の「データのリクエスト」に入っている請求書 PDF の文字から、書類の種類・発行者・注文番号・注文日・
// 請求書番号・合計・商品名を読み取る。Mac 版（InvoiceParser.swift）と同じ規則。
// 文字は pdftext.ts が「同じ高さの文字を 1 行」にまとめたもの。
//   - 適格請求書（2023年10月から）: 「注文日 2026-07-11」「合計 JPY 390.00」
//   - 支払い明細書（マーケットプレイス）: 「注文日 2022-10-25」「合計 ￥2,378」
//   - 支払い明細書（デジタル・古い形）: 「注文日: 2023/07/19」「合計: ￥361 ￥36 ￥397」（右端が税込）
//   - 請求書（2016〜2018年）: ラベルだけが並び、値がまとめて並ぶことがある
//   - Audible: 「注文日 25 9 2025」（日 月 年）

export interface ParsedInvoice {
  kind: string;
  issuer: string;
  orderID: string;
  date: string; // yyyy-MM-dd
  invoiceNo: string;
  amount: number | null; // 円（税込の合計）
  items: string;
}

export const KINDS = ["適格返還請求書", "適格請求書", "返金明細書", "支払い明細書", "領収書", "請求書"];

export function parseInvoice(rawText: string): ParsedInvoice {
  const lines = rawText
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l.length > 0);
  const text = rawText + "\n" + labelBlocks(lines).join("\n");
  const r: ParsedInvoice = { kind: "", issuer: "", orderID: "", date: "", invoiceNo: "", amount: null, items: "" };

  // 書類の種類: 先頭の方にある題名（行の中に単独で出ているもの）
  outer: for (const line of lines.slice(0, 8)) {
    for (const k of KINDS) {
      if (line === k || line.startsWith(k + " ") || line.endsWith(" " + k) || line.includes(" " + k + " ")) {
        r.kind = k;
        break outer;
      }
    }
  }
  if (!r.kind) r.kind = KINDS.find((k) => text.includes(k)) ?? "書類";

  r.orderID =
    first(/注文番号[:：]?\s*([0-9A-Z]{3}-\d{7}-\d{7})/, text) ??
    first(/\b([0-9]{3}-\d{7}-\d{7}|D\d{2}-\d{7}-\d{7})\b/, text) ??
    "";

  r.date = dateAfter("注文日", text) ?? dateAfter("(?:請求書発行日|返還請求書発行日|請求日|発行日|返金日)", text) ?? "";

  r.invoiceNo = first(/(?:返還請求書番号|請求書番号|請求番号)[:：]?[ \t]*([A-Za-z0-9][A-Za-z0-9\-_]+)/, text) ?? "";

  // 発行者: 「発行者 ○○」が同じ行にあればそれ。「発行者」だけの行なら次の行。なければ会社名らしい行
  const iss = first(/(?:^|\n)\s*発行者[:：]?[ \t]+(\S[^\n]*)/, text);
  if (iss) {
    r.issuer = iss.trim();
  } else {
    const i = lines.slice(0, 12).findIndex((l) => l === "発行者" || l === "発行者:");
    if (i >= 0 && i + 1 < lines.length) {
      r.issuer = lines[i + 1];
    } else {
      const corp = ["Inc.", "LLC", "Ltd", "合同会社", "株式会社", "有限会社", "GmbH", "S.à r.l."];
      r.issuer = lines.slice(0, 12).find((l) => corp.some((c) => l.includes(c))) ?? "";
    }
  }

  r.amount = amount(lines);
  r.items = items(lines);
  return r;
}

// ---------- 部品 ----------

/** 古い形では「注文日:」「注文番号:」…とラベルだけが続き、そのあとに値が同じ順で並ぶ。組み直して返す */
export function labelBlocks(lines: string[]): string[] {
  const out: string[] = [];
  const isLabel = (l: string) => (l.endsWith(":") || l.endsWith("：")) && [...l].length <= 10;
  let i = 0;
  while (i < lines.length) {
    let j = i;
    while (j < lines.length && isLabel(lines[j])) j++;
    const n = j - i;
    if (n >= 2 && j + n <= lines.length) {
      for (let k = 0; k < n; k++) out.push(lines[i + k] + " " + lines[j + k]);
      i = j + n;
    } else {
      i = Math.max(j, i + 1);
    }
  }
  return out;
}

function first(re: RegExp, s: string): string | null {
  const m = re.exec(s);
  return m && m[1] !== undefined ? m[1] : null;
}

function ymd(y: string, m: string, d: string): string | null {
  const yy = Number(y), mm = Number(m), dd = Number(d);
  if (!yy || mm < 1 || mm > 12 || dd < 1 || dd > 31) return null;
  return `${String(yy).padStart(4, "0")}-${String(mm).padStart(2, "0")}-${String(dd).padStart(2, "0")}`;
}

/** 「ラベル 2026-07-11」「ラベル: 2023/07/19」「ラベル 2023年7月19日」「ラベル 25 9 2025」 */
function dateAfter(label: string, s: string): string | null {
  let m = new RegExp(label + "[:：]?\\s*(\\d{4})\\s*[-/年.]\\s*(\\d{1,2})\\s*[-/月.]\\s*(\\d{1,2})").exec(s);
  if (m) return ymd(m[1], m[2], m[3]);
  m = new RegExp(label + "[:：]?\\s*(\\d{1,2}) (\\d{1,2}) (\\d{4})").exec(s);
  if (m) return ymd(m[3], m[2], m[1]);
  return null;
}

const MONEY = /(?:JPY\s*|[￥¥]\s*)(-?\s?[\d,]+(?:\.\d+)?)|(-?[\d,]+(?:\.\d+)?)\s*円/g;

export function money(line: string): number[] {
  const out: number[] = [];
  for (const m of line.matchAll(MONEY)) {
    const raw = (m[1] ?? m[2] ?? "").replace(/[,\s]/g, "");
    const v = Number(raw);
    if (raw !== "" && Number.isFinite(v)) out.push(Math.round(v));
  }
  return out;
}

/** 最初の「合計」の行の、いちばん右の金額（古い形は 税抜・税・税込 と並ぶので、右端が税込） */
function amount(lines: string[]): number | null {
  const label = /(?:^|\s)(合計|ご請求額|返金額)[:：]?(?=\s|$|[￥¥]|JPY)/;
  for (let i = 0; i < lines.length; i++) {
    const m = label.exec(lines[i]);
    if (!m) continue;
    const after = lines[i].slice(m.index + m[0].length);
    const v = money(after);
    if (v.length) return v[v.length - 1];
    if (i + 1 < lines.length) {
      const n = money(lines[i + 1]);
      if (n.length) return n[n.length - 1];
    }
  }
  return null;
}

const HEADER_WORDS = new Set(["内容", "数量", "価格", "税抜", "税込", "税率", "小計", "JPY", "(税抜)", "(税込)", "消費税", "合計", "単価", "商品"]);

/** 「購入明細」「返品明細」などの見出しの下にある、最初の商品名 */
function items(lines: string[]): string {
  const start = lines.findIndex((l) => l.endsWith("明細") && [...l].length <= 8);
  if (start < 0) {
    // 古い形: 「1 ãµã³ãã«éä¿¡ ￥361 10% ￥36 ￥397 ￥397」の 1 行に数量・商品名・金額が並ぶ
    for (const line of lines) {
      if (line.startsWith("合計")) continue;
      const name = first(/^\d+\s+([^￥¥]+?)\s+-?[￥¥]-?[\d,]+/, line);
      if (name) return name;
    }
    return "";
  }
  const out: string[] = [];
  const nums = /\s+\d+\s+-?[￥¥]?-?[\d,]+(\.\d+)?\s+\d+%.*$/;
  let sawNums = false;
  for (const line of lines.slice(start + 1)) {
    const words = line.split(" ").filter((w) => w.length > 0);
    if (out.length === 0 && words.length > 0 && words.every((w) => HEADER_WORDS.has(w))) continue;
    if (line.startsWith("合計") || line.startsWith("ASIN") || line.startsWith("税率")) break;
    // 「2 ￥1,081 10% …」のような数量・金額だけの行に来たら終わり
    if (out.length > 0 && words.length > 0 && /^\d+$/.test(words[0]) && money(line).length > 0) break;
    let l = line;
    let end = false;
    // 1 行目の右に「1 ￥2,199 8% …」が並ぶことがある。2 つ目の商品の行（配送料など）なら終わり
    if (nums.test(l)) {
      if (sawNums) break;
      l = l.replace(nums, "");
      sawNums = true;
    }
    // ASIN だけの行
    if (out.length > 0 && /^\|?\s*[A-Z0-9]{10}$/.test(l)) break;
    // 「… | B000000000」（ASIN）で商品名が終わる
    if (/\s*\|\s*[A-Z0-9]{10}.*$/.test(l)) { l = l.replace(/\s*\|\s*[A-Z0-9]{10}.*$/, ""); end = true; }
    else if (/\s*\|\s*$/.test(l)) { l = l.replace(/\s*\|\s*$/, ""); end = true; }
    out.push(l);
    if (end || out.length >= 3) break;
  }
  const s = out.join("");
  return s.trim();
}
