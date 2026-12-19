// 取り込んだ書類と注文。Mac 版の Models.swift・Store.swift の一覧まわりと同じ。
import type { Order } from "./csv.ts";

export interface Doc {
  id: string; // PDF の SHA-256
  kind: string;
  issuer: string;
  orderID: string;
  date: string; // 注文日 yyyy-MM-dd
  invoiceNo: string;
  amount: number | null; // 合計（円）。返金の書類は PDF の通り正の数で持つ
  pages: number;
  items: string;
  checked: boolean;
  importedAt: string;
}

export interface Catalog {
  docs: Record<string, Doc>;
  orders: Record<string, Order>;
  lastImport?: string;
  lastSource?: string;
}

export interface Row {
  id: string;
  date: string;
  kind: string;
  issuer: string;
  items: string;
  amount: number;
  orderID: string;
  pages: number;
  checked: boolean;
  hasPDF: boolean;
  isRefund: boolean;
}

export const isRefund = (d: Doc) => d.kind === "返金明細書" || d.kind === "適格返還請求書";
/** 合計に足すときの金額（返金はマイナス） */
export const signedAmount = (d: Doc) => {
  const a = d.amount ?? 0;
  return isRefund(d) ? -Math.abs(a) : a;
};
export const yearOf = (d: Doc) => d.date.slice(0, 4);

export function yen(v: number): string {
  return (v < 0 ? "-¥" : "¥") + Math.abs(v).toLocaleString("ja-JP");
}

export function emptyCatalog(): Catalog {
  return { docs: {}, orders: {} };
}

/** 書類のある年（新しい順） */
export function years(c: Catalog): string[] {
  return [...new Set(Object.values(c.docs).map(yearOf).filter((y) => y))].sort().reverse();
}

export function rows(c: Catalog, year: string, includeMissing: boolean): Row[] {
  const out: Row[] = [];
  const withPDF = new Set<string>();
  for (const d of Object.values(c.docs)) {
    withPDF.add(d.orderID);
    if (yearOf(d) !== year) continue;
    const names = c.orders[d.orderID]?.names ?? [];
    out.push({
      id: d.id, date: d.date, kind: d.kind, issuer: d.issuer,
      items: d.items || names.join(" / "),
      amount: signedAmount(d), orderID: d.orderID, pages: d.pages,
      checked: d.checked, hasPDF: true, isRefund: isRefund(d),
    });
  }
  if (includeMissing) {
    for (const o of Object.values(c.orders)) {
      if (!o.date.startsWith(year) || o.digital || withPDF.has(o.id) || o.status === "Cancelled" || (o.total ?? 0) <= 0) continue;
      out.push({
        id: "order:" + o.id, date: o.date, kind: "PDF なし", issuer: "", items: o.names.join(" / "),
        amount: o.total ?? 0, orderID: o.id, pages: 0, checked: false, hasPDF: false, isRefund: false,
      });
    }
  }
  return out;
}

export function checkedDocs(c: Catalog, year: string): Doc[] {
  return Object.values(c.docs)
    .filter((d) => yearOf(d) === year && d.checked)
    .sort((a, b) => cmp(a.date, b.date) || cmp(a.orderID, b.orderID) || cmp(a.invoiceNo, b.invoiceNo));
}

function cmp(a: string, b: string) {
  return a < b ? -1 : a > b ? 1 : 0;
}

/** 注文の CSV を取り込む（商品名は足し、合計・状態は新しい方） */
export function mergeOrders(c: Catalog, orders: Order[]) {
  for (const o of orders) {
    const old = c.orders[o.id];
    if (!old) { c.orders[o.id] = o; continue; }
    for (const n of o.names) if (!old.names.includes(n)) old.names.push(n);
    if (o.total !== null) old.total = o.total;
    old.status = o.status;
  }
}

/** PDF の並び順どおりの一覧（Excel で開けるよう BOM 付き、改行は CRLF） */
export function listCSV(c: Catalog, docs: Doc[]): string {
  const q = (s: string) => '"' + s.replace(/"/g, '""') + '"';
  const lines = ["No,ページ,注文日,注文番号,書類,発行者,内容,合計,請求書番号"];
  let page = 1;
  docs.forEach((d, i) => {
    const items = d.items || (c.orders[d.orderID]?.names ?? []).join(" / ");
    lines.push([String(i + 1), String(page), d.date, d.orderID, d.kind, q(d.issuer), q(items), String(signedAmount(d)), d.invoiceNo].join(","));
    page += d.pages;
  });
  lines.push(`,,,,,,合計,${docs.reduce((s, d) => s + signedAmount(d), 0)},`);
  return "\uFEFF" + lines.join("\r\n") + "\r\n";
}

export function orderURL(id: string): string {
  return id.startsWith("D")
    ? `https://www.amazon.co.jp/gp/digital/your-account/order-summary.html?orderID=${id}`
    : `https://www.amazon.co.jp/gp/your-account/order-details?orderID=${id}`;
}

export function receiptURL(id: string): string {
  return id.startsWith("D")
    ? `https://www.amazon.co.jp/gp/digital/your-account/order-summary.html?orderID=${id}&print=1`
    : `https://www.amazon.co.jp/gp/css/summary/print.html?orderID=${id}`;
}

export const REQUEST_URL = "https://www.amazon.co.jp/hz/privacy-central/data-requests/preview.html";
