// 全 PDF を pdf.js で読み、Mac 版（PDFKit）の結果 parsed.json と突き合わせる。
// 使い方: node --experimental-strip-types test/compare.ts <parsed.json>
import { getDocument } from "pdfjs-dist/legacy/build/pdf.mjs";
import { readFileSync, writeFileSync } from "node:fs";
import { pdfText } from "../src/pdftext.ts";
import { parseInvoice } from "../src/parser.ts";
const base = process.argv[2];
const mac = JSON.parse(readFileSync(base, "utf8"));
const dir = base.replace(/[^/]*$/, "");
const opts = { cMapUrl: "node_modules/pdfjs-dist/cmaps/", cMapPacked: true, standardFontDataUrl: "node_modules/pdfjs-dist/standard_fonts/" };
const diff: Record<string, any[]> = {};
const out: any[] = [];
for (const m of mac) {
  const { text, pages } = await pdfText(getDocument as any, new Uint8Array(readFileSync(dir + m.f)), opts);
  const r = parseInvoice(text);
  out.push({ f: m.f, ...r, pages, text });
  const pairs: [string, any, any][] = [["kind", m.kind, r.kind], ["issuer", m.issuer, r.issuer], ["order", m.order, r.orderID], ["date", m.date, r.date], ["no", m.no, r.invoiceNo], ["amount", m.amount, r.amount], ["pages", m.pages, pages], ["items", m.items, r.items]];
  for (const [k, a, b] of pairs) if (a !== b) (diff[k] ??= []).push([m.f.split("/").pop(), a, b]);
}
writeFileSync(dir + "parsed-win.json", JSON.stringify(out));
for (const [k, v] of Object.entries(diff)) { console.log(`${k}: ${v.length}件ちがう`); for (const x of v.slice(0, 4)) console.log("   ", JSON.stringify(x)); }
console.log("全", mac.length, "件");
