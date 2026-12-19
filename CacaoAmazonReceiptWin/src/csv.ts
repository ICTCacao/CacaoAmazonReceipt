// 注文の一覧（Order History.csv・Digital Content Orders.csv）を読む。Mac 版の CSVReader.swift と同じ。

export interface Order {
  id: string;
  date: string; // 日本時間の注文日 yyyy-MM-dd
  names: string[];
  total: number | null;
  status: string;
  digital: boolean;
}

/** RFC 4180 の CSV（"…" の中の , と改行、"" のエスケープ、先頭の BOM） */
export function csvRows(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let field = "";
  let inQuotes = false;
  const s = text.charCodeAt(0) === 0xfeff ? text.slice(1) : text;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (inQuotes) {
      if (c === '"') {
        if (s[i + 1] === '"') { field += '"'; i++; } else inQuotes = false;
      } else field += c;
    } else if (c === '"') inQuotes = true;
    else if (c === ",") { row.push(field); field = ""; }
    else if (c === "\r") { /* 飛ばす */ }
    else if (c === "\n") { row.push(field); rows.push(row); row = []; field = ""; }
    else field += c;
  }
  if (field !== "" || row.length > 0) { row.push(field); rows.push(row); }
  return rows;
}

export function csvRecords(text: string): Record<string, string>[] {
  const all = csvRows(text);
  const head = all[0] ?? [];
  return all.slice(1).map((r) => {
    const d: Record<string, string> = {};
    head.forEach((k, i) => { if (i < r.length) d[k] = r[i]; });
    return d;
  });
}

/** CSV の注文日は UTC（2026-12-10T23:30:00Z）なので、日本時間の日付にする */
export function jstDate(s: string): string {
  const t = Date.parse(s);
  if (Number.isNaN(t)) return s.slice(0, 10);
  return new Date(t + 9 * 3600 * 1000).toISOString().slice(0, 10);
}

function num(s: string | undefined): number | null {
  if (s === undefined) return null;
  const v = Number(s.replace(/,/g, ""));
  return s.trim() !== "" && Number.isFinite(v) ? Math.round(v) : null;
}

function usable(s: string | undefined): string | null {
  if (!s || s === "Not Available" || s === "Not Applicable") return null;
  return s;
}

/** Order History.csv（物販。商品 1 行ずつなので注文番号でまとめる） */
export function physicalOrders(text: string): Order[] {
  const byID = new Map<string, Order>();
  for (const r of csvRecords(text)) {
    const id = r["Order ID"];
    if (!id) continue;
    let o = byID.get(id);
    if (!o) {
      o = { id, date: jstDate(r["Order Date"] ?? ""), names: [], total: null, status: r["Order Status"] ?? "", digital: false };
      byID.set(id, o);
    }
    const n = usable(r["Product Name"]);
    if (n && !o.names.includes(n)) o.names.push(n);
    const t = num(r["Total Amount"]);
    if (t !== null) o.total = (o.total ?? 0) + t;
  }
  return [...byID.values()];
}

/** Digital Content Orders.csv（Kindle・Prime Video など） */
export function digitalOrders(text: string): Order[] {
  const byID = new Map<string, Order>();
  for (const r of csvRecords(text)) {
    const id = r["Order ID"];
    if (!id) continue;
    let o = byID.get(id);
    if (!o) {
      o = { id, date: jstDate(r["Order Date"] ?? ""), names: [], total: null, status: r["Order Status"] ?? "", digital: true };
      byID.set(id, o);
    }
    const n = usable(r["Product Name"]);
    if (n && !o.names.includes(n)) o.names.push(n);
  }
  return [...byID.values()];
}
