// CacaoAmazonReceipt Windows 版の画面。Mac 版（SwiftUI）と同じ手順・同じ見え方にしている。
//   ① データの取り寄せ方 → ② zip を読み込む → ③ 年と書類を選ぶ → ④ 領収書 PDF を作る
import { invoke } from "@tauri-apps/api/core";
import { emitTo, listen } from "@tauri-apps/api/event";
import { getCurrentWebview } from "@tauri-apps/api/webview";
import { WebviewWindow } from "@tauri-apps/api/webviewWindow";
import { getCurrentWindow } from "@tauri-apps/api/window";
import type { PreviewMsg } from "./preview.ts";
import { desktopDir, join } from "@tauri-apps/api/path";
import { open, save } from "@tauri-apps/plugin-dialog";
import * as pdfjs from "pdfjs-dist";
import workerUrl from "pdfjs-dist/build/pdf.worker.min.mjs?url";
import { PDFDocument } from "pdf-lib";
import { parseInvoice } from "./parser.ts";
import { pdfText } from "./pdftext.ts";
import { physicalOrders, digitalOrders, type Order } from "./csv.ts";
import {
  type Catalog, type Doc, type Row, emptyCatalog, years, rows as buildRows, checkedDocs, mergeOrders,
  listCSV, signedAmount, isRefund, yen, yearOf, orderURL, receiptURL, REQUEST_URL,
} from "./model.ts";

pdfjs.GlobalWorkerOptions.workerSrc = workerUrl;
const PDFJS_OPTS = { cMapUrl: "/cmaps/", cMapPacked: true, standardFontDataUrl: "/standard_fonts/" };

const $ = <T extends HTMLElement = HTMLElement>(id: string) => document.getElementById(id) as T;

// ---------- 状態 ----------

let catalog: Catalog = emptyCatalog();
let year = localStorage.getItem("year") ?? "";
let show: "all" | "checked" | "unchecked" = "all";
let includeMissing = localStorage.getItem("includeMissing") !== "0";
let search = "";
let sortKey: keyof Row = "date";
let sortDesc = false;
let selection = new Set<string>();
let anchor: string | null = null;
/** チェックを切り替えた行が絞り込みで消えたときに、次に選ぶ行 */
let pendingNext: string | null = null;
let shown: Row[] = [];
let busy = false;
/** 行を選んだら、その PDF を別窓に出す */
let previewOnClick = localStorage.getItem("previewOnClick") !== "0";

// ---------- 保存 ----------

let saveTimer: number | undefined;
function saveCatalog() {
  clearTimeout(saveTimer);
  saveTimer = window.setTimeout(() => {
    invoke("save_catalog", { json: JSON.stringify(catalog) }).catch((e) => message("保存できませんでした", String(e)));
  }, 300);
}

function fixYear() {
  const ys = years(catalog);
  if (!ys.includes(year)) year = ys[0] ?? "";
  localStorage.setItem("year", year);
}

// ---------- 描画 ----------

function render() {
  const empty = Object.keys(catalog.docs).length === 0;
  $("empty").hidden = !empty;
  $("main").hidden = empty;

  const n = checkedDocs(catalog, year).length;
  $("makeLabel").textContent = year ? `${year}年の領収書 PDF を作る…（${n}件）` : "領収書 PDF を作る…";
  $<HTMLButtonElement>("btnMake").disabled = n === 0 || busy;
  $("lastImport").textContent = catalog.lastImport ? "最後の読み込み: " + new Date(catalog.lastImport).toLocaleString("ja-JP") : "";
  $("lastImport").title = catalog.lastSource ?? "";
  if (empty) return;

  // 年
  const sel = $<HTMLSelectElement>("yearSel");
  sel.innerHTML = "";
  for (const y of years(catalog)) {
    const docs = Object.values(catalog.docs).filter((d) => yearOf(d) === y);
    const o = document.createElement("option");
    o.value = y;
    o.textContent = `${y}年（${docs.length}件・チェック ${docs.filter((d) => d.checked).length}）`;
    sel.appendChild(o);
  }
  sel.value = year;
  $<HTMLInputElement>("optMissing").checked = includeMissing;
  document.querySelectorAll<HTMLButtonElement>("#showSeg button").forEach((b) => b.classList.toggle("on", b.dataset.show === show));

  renderTable();
  renderSummary();
}

function filteredRows(): Row[] {
  let r = buildRows(catalog, year, includeMissing);
  if (show === "checked") r = r.filter((x) => x.checked);
  if (show === "unchecked") r = r.filter((x) => !x.checked);
  const words = search.trim().split(/\s+/).filter((w) => w);
  if (words.length) {
    r = r.filter((x) => {
      const hay = [x.items, x.issuer, x.orderID, x.kind, x.date, x.hasPDF || x.amount ? yen(x.amount) : ""].join(" ").toLowerCase();
      return words.every((w) => hay.includes(w.toLowerCase()));
    });
  }
  const k = sortKey;
  r.sort((a, b) => {
    const va = a[k], vb = b[k];
    let c = typeof va === "number" && typeof vb === "number" ? va - vb
      : typeof va === "boolean" ? Number(va) - Number(vb)
      : String(va).localeCompare(String(vb), "ja");
    if (c === 0) c = a.date.localeCompare(b.date) || a.orderID.localeCompare(b.orderID);
    return sortDesc ? -c : c;
  });
  return r;
}

const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]!);

function renderTable() {
  shown = filteredRows();
  const wrap = $("tableWrap");
  const top = wrap.scrollTop;
  const html: string[] = [];
  for (const r of shown) {
    const cls = [selection.has(r.id) ? "sel" : "", r.hasPDF ? "" : "missing", r.isRefund ? "refund" : ""].join(" ");
    const box = r.hasPDF ? `<input type="checkbox" data-check="${r.id}" ${r.checked ? "checked" : ""} />` : "–";
    const amt = r.hasPDF || r.amount ? yen(r.amount) : "";
    html.push(
      `<tr data-id="${r.id}" class="${cls}"><td class="num">${r.date}</td>` +
      `<td class="kind">${esc(r.kind)}</td><td title="${esc(r.issuer)}">${esc(r.issuer)}</td>` +
      `<td class="c">${box}</td><td title="${esc(r.items)}">${esc(r.items)}</td><td class="r num">${amt}</td><td class="oid">${r.orderID}</td></tr>`,
    );
  }
  $("tbody").innerHTML = html.join("");
  wrap.scrollTop = top;
  // 「チェックあり」「チェックなし」で、切り替えた行が一覧から消えたら、その次の行を選ぶ
  const next = pendingNext;
  pendingNext = null;
  if (next && !shown.some((r) => selection.has(r.id)) && shown.some((r) => r.id === next)) {
    selection = new Set([next]);
    anchor = next;
    const tr = document.querySelector<HTMLElement>(`#tbody tr[data-id="${next}"]`);
    tr?.classList.add("sel");
    tr?.scrollIntoView({ block: "nearest" });
    if (previewOnClick) updatePreview();
  }
  document.querySelectorAll<HTMLElement>("thead th").forEach((th) => {
    th.classList.toggle("sorted", th.dataset.key === sortKey);
    th.classList.toggle("desc", th.dataset.key === sortKey && sortDesc);
  });
}

function renderSummary() {
  const all = Object.values(catalog.docs).filter((d) => yearOf(d) === year);
  const on = all.filter((d) => d.checked);
  const pages = on.reduce((s, d) => s + d.pages, 0);
  const sum = on.reduce((s, d) => s + signedAmount(d), 0);
  $("sumLabel").textContent = `${year}年・チェックした合計`;
  $("sumTotal").textContent = yen(sum);
  $("sumCount").textContent = String(on.length);
  $("sumOf").textContent = `/ ${all.length} 件`;
  $("sumPages").textContent = String(pages);
  const missing = includeMissing ? buildRows(catalog, year, true).filter((r) => !r.hasPDF).length : 0;
  $("missingText").textContent = missing ? `PDF のない注文が ${missing} 件あります（灰色の行。右クリックで Amazon の領収書を開けます）` : "";
  renderDetail();
  // 見出しのチェック: 全部なら ✓、一部なら「－」、なしなら空
  const pdfRows = shown.filter((r) => r.hasPDF);
  const onCount = pdfRows.filter((r) => catalog.docs[r.id]?.checked).length;
  const head = $<HTMLInputElement>("checkAll");
  head.disabled = pdfRows.length === 0;
  head.checked = pdfRows.length > 0 && onCount === pdfRows.length;
  head.indeterminate = onCount > 0 && onCount < pdfRows.length;
  head.title = head.checked ? "表示中のチェックをすべて外す" : "表示中をすべてチェック";
}

/** 下の帯の右側: 選んだ行の詳しい内容。選んでいなければ、チェックした書類の内訳 */
function renderDetail() {
  const on = Object.values(catalog.docs).filter((d) => yearOf(d) === year && d.checked);
  const picked = shown.filter((r) => selection.has(r.id));
  const main = $("detailMain"), sub = $("detailSub");
  if (picked.length === 1) {
    const r = picked[0];
    const d = catalog.docs[r.id];
    const cls = r.isRefund ? " refund" : "";
    main.innerHTML =
      `<div class="head"><span class="badge${cls}">${esc(r.hasPDF ? r.kind : "PDF のない注文")}</span>` +
      `<span>${r.date}</span><span class="who">${esc(r.issuer)}</span>` +
      `<span class="amt${cls}">${r.hasPDF || r.amount ? yen(r.amount) : ""}</span></div>` +
      `<div title="${esc(r.items)}">${esc(r.items || "（商品名を読み取れませんでした）")}</div>`;
    sub.textContent = [
      `注文番号 ${r.orderID}`,
      d?.invoiceNo ? `請求書番号 ${d.invoiceNo}` : "",
      r.hasPDF ? `${r.pages} ページ` : "右クリックで Amazon の領収書を開けます",
      r.hasPDF ? "スペースキーでチェックを付ける／外す" : "",
    ].filter(Boolean).join("・");
  } else if (picked.length > 1) {
    const docs = picked.map((r) => catalog.docs[r.id]).filter(Boolean);
    main.innerHTML = `<b style="color:inherit">選んだ ${picked.length} 行</b>　合計 <b>${yen(docs.reduce((s, d) => s + signedAmount(d), 0))}</b>　うちチェックあり ${docs.filter((d) => d.checked).length} 件`;
    sub.textContent = "スペースキーでチェックを切り替えます。1 行だけ選ぶと PDF を別窓に出します。右クリックで Amazon の注文も開けます。";
  } else {
    if (!on.length) {
      main.textContent = "チェックした書類はまだありません。見出しのチェックで、表に出ている行をすべてチェックできます。";
    } else {
      const groups = new Map<string, Doc[]>();
      for (const d of on.filter((d) => !isRefund(d))) groups.set(d.kind, [...(groups.get(d.kind) ?? []), d]);
      const parts = [...groups].sort((a, b) => b[1].length - a[1].length)
        .map(([k, ds]) => `${esc(k)} ${ds.length} 件 ${yen(ds.reduce((s, d) => s + signedAmount(d), 0))}`);
      const refunds = on.filter(isRefund);
      if (refunds.length) parts.push(`<span class="refund">返金 ${refunds.length} 件 −${yen(refunds.reduce((s, d) => s + Math.abs(d.amount ?? 0), 0))}</span>`);
      main.innerHTML = "内訳: " + parts.join("・");
    }
    sub.textContent = "行を選ぶと、ここに商品名や請求書番号を出します。";
  }
}

/** 切り替える行の次（なければ前）の行を覚えておく */
function rememberNext(ids: string[]) {
  const set = new Set(ids);
  const idx = shown.flatMap((r, i) => (set.has(r.id) ? [i] : []));
  if (!idx.length) { pendingNext = null; return; }
  const after = shown.slice(Math.max(...idx) + 1).find((r) => !set.has(r.id));
  const before = shown.slice(0, Math.min(...idx)).reverse().find((r) => !set.has(r.id));
  pendingNext = (after ?? before)?.id ?? null;
}

function setChecked(ids: string[], on: boolean) {
  let changed = false;
  for (const id of ids) {
    const d = catalog.docs[id];
    if (d && d.checked !== on) { d.checked = on; changed = true; }
  }
  if (changed) { saveCatalog(); render(); } else pendingNext = null;
}

// ---------- 知らせ・処理中 ----------

function message(title: string, text: string, reveal?: string) {
  $("msgTitle").textContent = title;
  $("msgText").textContent = text;
  $("msgReveal").hidden = !reveal;
  $("msgCancel").hidden = true;
  const close = () => { $("msg").hidden = true; };
  $("msgReveal").onclick = () => { if (reveal) invoke("reveal", { path: reveal }); close(); };
  $("msgOK").textContent = "OK";
  $("msgOK").onclick = close;
  $("msg").hidden = false;
  $("msgOK").focus();
}

function confirmBox(title: string, text: string, ok: string): Promise<boolean> {
  return new Promise((resolve) => {
    $("msgTitle").textContent = title;
    $("msgText").textContent = text;
    $("msgReveal").hidden = true;
    $("msgCancel").hidden = false;
    $("msgOK").textContent = ok;
    const done = (v: boolean) => { $("msg").hidden = true; resolve(v); };
    $("msgOK").onclick = () => done(true);
    $("msgCancel").onclick = () => done(false);
    $("msg").hidden = false;
    $("msgCancel").focus();
  });
}

/** ボタンを並べて選ばせる。押したボタンの番号（0 から）、閉じたら -1 */
function chooseBox(title: string, text: string, buttons: string[]): Promise<number> {
  return new Promise((resolve) => {
    $("msgTitle").textContent = title;
    $("msgText").textContent = text;
    const row = $("msgOK").parentElement!;
    const saved = [...row.children] as HTMLElement[];
    saved.forEach((b) => (b.hidden = true));
    const made = buttons.map((label, i) => {
      const b = document.createElement("button");
      b.textContent = label;
      if (i === 0) b.className = "primary";
      b.onclick = () => done(i);
      row.appendChild(b);
      return b;
    });
    const esc = (e: KeyboardEvent) => { if (e.key === "Escape") done(-1); };
    document.addEventListener("keydown", esc, true);
    function done(i: number) {
      document.removeEventListener("keydown", esc, true);
      made.forEach((b) => b.remove());
      saved.forEach((b) => (b.hidden = false));
      $("msgReveal").hidden = true;
      $("msgCancel").hidden = true;
      $("msg").hidden = true;
      resolve(i);
    }
    $("msg").hidden = false;
    made[0]?.focus();
  });
}

/** 一覧に出す内容（PDF の商品名。なければ CSV の商品名） */
function displayItems(d: Doc): string {
  return (d.items || (catalog.orders[d.orderID]?.names ?? []).join(" / ")).trim();
}

/** チェックを外す。同じ内容の書類がほかにもチェックされていれば（年をまたいで）、まとめて外すかを聞く */
async function uncheck(ids: string[]) {
  const docIDs = ids.filter((id) => catalog.docs[id]?.checked);
  if (!docIDs.length) return;
  const idSet = new Set(docIDs);
  const keys = new Set(docIDs.map((id) => displayItems(catalog.docs[id])).filter((k) => k));
  const others = Object.values(catalog.docs).filter((d) => d.checked && !idSet.has(d.id) && keys.has(displayItems(d)));
  if (!others.length) { setChecked(docIDs, false); return; }
  const names = [...keys].sort();
  const shownNames = names.slice(0, 3).map((n) => `「${n.slice(0, 40)}」`).join("\n") + (names.length > 3 ? `\nほか ${names.length - 3} 種類` : "");
  const byYear = new Map<string, number>();
  for (const d of others) byYear.set(yearOf(d), (byYear.get(yearOf(d)) ?? 0) + 1);
  const years = [...byYear].sort((a, b) => b[0].localeCompare(a[0])).map(([y, n]) => `${y}年 ${n} 件`).join("・");
  const r = await chooseBox(`同じ内容の書類が、ほかに ${others.length} 件チェックされています`,
    `${shownNames}\n\n（${years}）\nこれらのチェックもすべて外しますか？`, ["すべて外す", "これだけ外す", "やめる"]);
  if (r === 0) setChecked([...docIDs, ...others.map((d) => d.id)], false);
  else if (r === 1) setChecked(docIDs, false);
  else render(); // 押したチェックの印を元に戻す
}

function setBusy(text: string | null, progress = 0) {
  busy = text !== null;
  $("busy").hidden = !busy;
  if (text !== null) {
    $("busyText").textContent = text;
    $<HTMLProgressElement>("busyBar").value = progress;
  }
  $<HTMLButtonElement>("btnImport").disabled = busy;
}

// ---------- ② 読み込む ----------

async function chooseZip() {
  const r = await open({ multiple: true, title: "Amazon のデータ（Your Orders.zip）を選ぶ", filters: [{ name: "Amazon のデータ（zip）", extensions: ["zip"] }] });
  if (r) await importPaths(Array.isArray(r) ? r : [r]);
}

async function chooseFolder() {
  const r = await open({ multiple: true, directory: true, title: "展開した Amazon のデータのフォルダを選ぶ" });
  if (r) await importPaths(Array.isArray(r) ? r : [r]);
}

async function importPaths(paths: string[]) {
  if (busy || paths.length === 0) return;
  setBusy("zip を読んでいます…");
  const un = await listen<number>("scan-progress", (e) => setBusy(`zip を読んでいます… PDF ${e.payload} 件`, 0));
  try {
    const scan = await invoke<{ found: number; new_ids: string[]; csvs: { name: string; text: string }[] }>("scan_sources", {
      paths, known: Object.keys(catalog.docs),
    });
    un();
    if (scan.found === 0) {
      setBusy(null);
      message("請求書の PDF が見つかりませんでした。",
        "Amazon の「データのリクエスト」で「Your Orders」（注文）を選んでダウンロードした zip を読み込んでください。\n中の「Additional Data/Retail.TransactionalInvoicing…」というフォルダに PDF が入っています。");
      return;
    }
    const orders: Order[] = [];
    for (const c of scan.csvs) {
      orders.push(...(c.name === "Order History.csv" ? physicalOrders(c.text) : digitalOrders(c.text)));
    }
    const byOrder = new Map(orders.map((o) => [o.id, o]));

    // PDF を読み取る（4 つずつ並べて）
    const newDocs: Doc[] = [];
    const ids = [...scan.new_ids];
    const total = ids.length;
    let done = 0;
    const failed: string[] = [];
    const worker = async () => {
      while (ids.length) {
        const id = ids.shift()!;
        try {
          const buf = await invoke<ArrayBuffer>("read_pdf", { id });
          const { text, pages } = await pdfText(pdfjs.getDocument as any, new Uint8Array(buf), PDFJS_OPTS);
          const p = parseInvoice(text);
          const date = p.date || byOrder.get(p.orderID)?.date || "";
          newDocs.push({ id, kind: p.kind, issuer: p.issuer, orderID: p.orderID, date, invoiceNo: p.invoiceNo,
            amount: p.amount, pages, items: p.items, checked: false, importedAt: new Date().toISOString() });
        } catch (e) {
          failed.push(id.slice(0, 8) + ": " + e);
        }
        done++;
        if (done % 10 === 0 || done === total) setBusy(`読み取っています… ${done} / ${total}`, done / Math.max(total, 1));
      }
    };
    await Promise.all([worker(), worker(), worker(), worker()]);

    for (const d of newDocs) catalog.docs[d.id] = d;
    mergeOrders(catalog, orders);
    catalog.lastImport = new Date().toISOString();
    catalog.lastSource = paths.map((p) => p.split(/[\\/]/).pop()).join(", ");
    const newYears = [...new Set(newDocs.map(yearOf))].sort().reverse();
    if (newDocs.length && !years(catalog).includes(year)) year = newYears[0];
    fixYear();
    saveCatalog();
    setBusy(null);
    render();

    let text = `PDF を ${scan.found} 件見つけ、新しい書類 ${newDocs.length} 件を取り込みました。`;
    if (scan.found > newDocs.length + failed.length) text += `\n（${scan.found - newDocs.length - failed.length} 件は前に取り込んだものと同じでした）`;
    if (orders.length) text += `\n注文の一覧（CSV）から ${orders.length} 件の注文を読みました。`;
    if (newYears.length) text += `\n新しく入った年: ${newYears.map((y) => y + "年").join("・")}`;
    if (failed.length) text += `\n\n読めなかった PDF が ${failed.length} 件あります:\n` + failed.slice(0, 5).join("\n");
    message("読み込みました", text);
  } catch (e) {
    un();
    setBusy(null);
    message("読み込めませんでした", String(e) + "\n\nダウンロードが途中で止まっていないか確かめて、もう一度ダウンロードしてください。");
  }
}

// ---------- ④ PDF を作る ----------

async function makePDF() {
  if (busy) return;
  const docs = checkedDocs(catalog, year);
  if (!docs.length) {
    message("書類が選ばれていません", "一覧で、PDF に入れる書類にチェックを付けてください。");
    return;
  }
  const withCSV = await confirmBox(`${year}年の領収書 PDF を作ります`,
    `チェックした書類 ${docs.length} 件を、注文日の順に 1 つの PDF にします。\n一覧の CSV（PDF と同じ名前＋「一覧」）も一緒に保存しますか？`, "CSV も保存する");
  const path = await save({
    title: `${year}年の領収書 PDF を保存`,
    defaultPath: await join(await desktopDir(), `amazon${year}PDF.pdf`),
    filters: [{ name: "PDF", extensions: ["pdf"] }],
  });
  if (!path) return;
  setBusy("PDF を作っています…");
  try {
    const out = await PDFDocument.create();
    for (let i = 0; i < docs.length; i++) {
      const buf = await invoke<ArrayBuffer>("read_pdf", { id: docs[i].id });
      const src = await PDFDocument.load(buf, { ignoreEncryption: true });
      for (const p of await out.copyPages(src, src.getPageIndices())) out.addPage(p);
      if (i % 10 === 0) setBusy(`PDF を作っています… ${i + 1} / ${docs.length}`, (i + 1) / docs.length);
    }
    const base = path.split(/[\\/]/).pop()!.replace(/\.pdf$/i, "");
    out.setTitle(base);
    out.setCreator("CacaoAmazonReceipt");
    out.setProducer("CacaoAmazonReceipt");
    const bytes = await out.save();
    await invoke("write_file", bytes, { headers: { path: encodeURIComponent(path) } });
    if (withCSV) {
      const csvPath = path.replace(/\.pdf$/i, "") + "一覧.csv";
      await invoke("write_text", { path: csvPath, text: listCSV(catalog, docs) });
    }
    setBusy(null);
    const sum = docs.reduce((s, d) => s + signedAmount(d), 0);
    message("PDF を作りました", `${base}.pdf\n書類 ${docs.length} 件・${out.getPageCount()} ページ・合計 ${yen(sum)}（注文日の順）`, path);
  } catch (e) {
    setBusy(null);
    message("PDF を作れませんでした", String(e));
  }
}

// ---------- メニュー ----------

type MenuItem = { label: string; run: () => void; disabled?: boolean } | "-";

function showMenu(x: number, y: number, items: MenuItem[]) {
  const m = $("menu");
  m.innerHTML = "";
  for (const it of items) {
    if (it === "-") { m.appendChild(document.createElement("hr")); continue; }
    const b = document.createElement("button");
    b.textContent = it.label;
    b.disabled = !!it.disabled;
    b.onclick = () => { hideMenu(); it.run(); };
    m.appendChild(b);
  }
  m.hidden = false;
  const r = m.getBoundingClientRect();
  m.style.left = Math.min(x, window.innerWidth - r.width - 8) + "px";
  m.style.top = Math.min(y, window.innerHeight - r.height - 8) + "px";
}
function hideMenu() { $("menu").hidden = true; }

function rowMenu(x: number, y: number) {
  const ids = [...selection];
  const docIDs = ids.filter((id) => catalog.docs[id]);
  const orders = [...new Set(ids.map((id) => catalog.docs[id]?.orderID ?? (id.startsWith("order:") ? id.slice(6) : "")).filter((o) => o))];
  const items: MenuItem[] = [];
  if (docIDs.length) {
    items.push({ label: "チェックを付ける", run: () => setChecked(docIDs, true) });
    items.push({ label: "チェックを外す", run: () => uncheck(docIDs) });
    items.push("-");
    items.push({ label: "PDF を別窓で見る", run: () => updatePreview(new Set([docIDs[0]]), true), disabled: docIDs.length !== 1 });
    items.push({ label: "PDF を既定のアプリで開く", run: () => openPDFs(docIDs) });
  }
  if (orders.length === 1) {
    const o = orders[0];
    if (items.length) items.push("-");
    items.push({ label: "Amazon で注文を開く", run: () => invoke("open_url", { url: orderURL(o) }) });
    items.push({ label: "Amazon の領収書を開く", run: () => invoke("open_url", { url: receiptURL(o) }) });
    items.push({ label: "注文番号をコピー", run: () => navigator.clipboard.writeText(o) });
  }
  if (items.length) showMenu(x, y, items);
}

// ---------- PDF の別窓 ----------

let previewMsg: PreviewMsg | null = null;
let previewOpening = false;

/** 選んだ 1 行の PDF を別窓に出す。open が false なら、窓が開いているときだけ書き換える */
async function updatePreview(ids: Set<string> = selection, open = true) {
  if (ids.size !== 1) return;
  const id = [...ids][0];
  const d = catalog.docs[id];
  previewMsg = d
    ? { id, title: `${d.date}　${d.kind}　${d.issuer}　${yen(signedAmount(d))}` }
    : { title: "PDF のない注文", message: "この注文には PDF がありません。\n右クリックで Amazon の領収書を開けます。" };
  const w = await WebviewWindow.getByLabel("preview");
  if (w) { emitTo("preview", "preview-show", previewMsg); return; }
  if (!open || !d || previewOpening) return;
  // 窓がないときは作る。中身は、窓の準備ができてから（preview-ready）送る
  previewOpening = true;
  const main = getCurrentWindow();
  let frame: { x?: number; y?: number; w: number; h: number } = { w: 640, h: 860 };
  try {
    const saved = JSON.parse(localStorage.getItem("previewFrame") ?? "null");
    if (saved && saved.w > 200 && saved.h > 200) frame = saved;
    else {
      const f = await main.scaleFactor();
      const p = (await main.outerPosition()).toLogical(f);
      const s = (await main.outerSize()).toLogical(f);
      frame = { x: p.x + s.width + 8, y: p.y, w: 640, h: Math.max(600, Math.min(s.height, 900)) };
    }
  } catch { /* 決まった大きさで出す */ }
  const pw = new WebviewWindow("preview", {
    url: "preview.html", title: previewMsg.title,
    width: frame.w, height: frame.h, x: frame.x, y: frame.y, center: frame.x === undefined,
    minWidth: 320, minHeight: 360, focus: false,
  });
  pw.once("tauri://created", () => {
    previewOpening = false;
    main.setFocus().catch(() => {});   // 一覧のキー操作を続けられるよう、本体にフォーカスを戻す
  });
  pw.once("tauri://error", (e) => { previewOpening = false; console.error(e); });
}

async function closePreview() {
  (await WebviewWindow.getByLabel("preview"))?.close();
}

function openPDFs(ids: string[]) {
  for (const id of ids.filter((i) => catalog.docs[i]).slice(0, 20)) invoke("open_pdf", { id });
}

function moreMenu() {
  const b = $("btnMenu").getBoundingClientRect();
  showMenu(b.left - 180, b.bottom + 4, [
    { label: "展開したフォルダを読み込む…", run: chooseFolder, disabled: busy },
    "-",
    { label: "Amazon のデータのリクエストを開く", run: () => invoke("open_url", { url: REQUEST_URL }) },
    { label: "取り込んだデータの場所を開く", run: async () => invoke("reveal", { path: await join(await invoke<string>("data_dir"), "catalog.json") }) },
    "-",
    {
      label: "取り込んだデータをすべて消す…", disabled: busy || Object.keys(catalog.docs).length === 0,
      run: async () => {
        const ok = await confirmBox("取り込んだデータをすべて消しますか？",
          "このアプリに取り込んだ PDF と、チェックの状態が消えます。作った PDF や、ダウンロードした zip は消えません。", "消す");
        if (!ok) return;
        await invoke("erase_all");
        catalog = emptyCatalog();
        selection.clear();
        fixYear();
        render();
      },
    },
  ]);
}

// ---------- 一覧の操作 ----------

function selectRow(id: string, e: MouseEvent) {
  if (e.shiftKey && anchor) {
    const a = shown.findIndex((r) => r.id === anchor);
    const b = shown.findIndex((r) => r.id === id);
    if (a >= 0 && b >= 0) {
      if (!e.ctrlKey && !e.metaKey) selection.clear();
      for (let i = Math.min(a, b); i <= Math.max(a, b); i++) selection.add(shown[i].id);
    }
  } else if (e.ctrlKey || e.metaKey) {
    if (selection.has(id)) selection.delete(id); else selection.add(id);
    anchor = id;
  } else {
    selection = new Set([id]);
    anchor = id;
  }
  document.querySelectorAll<HTMLTableRowElement>("#tbody tr").forEach((tr) => tr.classList.toggle("sel", selection.has(tr.dataset.id!)));
  renderDetail();
  if (previewOnClick) updatePreview();
}

function bind() {
  $("btnGuide").onclick = $("btnGuide2").onclick = () => { $("guide").hidden = false; };
  $("btnGuideClose").onclick = () => { $("guide").hidden = true; };
  $("btnOpenRequest").onclick = () => invoke("open_url", { url: REQUEST_URL });
  $("btnImport").onclick = $("btnImport2").onclick = chooseZip;
  $("btnFolder2").onclick = chooseFolder;
  $("btnMake").onclick = makePDF;
  $("btnMenu").onclick = (e) => { e.stopPropagation(); moreMenu(); };

  $<HTMLSelectElement>("yearSel").onchange = (e) => {
    year = (e.target as HTMLSelectElement).value;
    localStorage.setItem("year", year);
    selection.clear();
    render();
  };
  document.querySelectorAll<HTMLButtonElement>("#showSeg button").forEach((b) => {
    b.onclick = () => { show = b.dataset.show as typeof show; render(); };
  });
  $<HTMLInputElement>("optMissing").onchange = (e) => {
    includeMissing = (e.target as HTMLInputElement).checked;
    localStorage.setItem("includeMissing", includeMissing ? "1" : "0");
    render();
  };
  $<HTMLInputElement>("optPreview").checked = previewOnClick;
  $<HTMLInputElement>("optPreview").onchange = (e) => {
    previewOnClick = (e.target as HTMLInputElement).checked;
    localStorage.setItem("previewOnClick", previewOnClick ? "1" : "0");
    if (previewOnClick) updatePreview(); else closePreview();
  };
  listen("preview-ready", () => { if (previewMsg) emitTo("preview", "preview-show", previewMsg); });
  // 本体を閉じたら、別窓も閉じる
  getCurrentWindow().onCloseRequested(() => closePreview());
  $<HTMLInputElement>("search").oninput = (e) => { search = (e.target as HTMLInputElement).value; renderTable(); renderSummary(); };

  $("checkAll").onclick = (e) => {
    e.stopPropagation();
    const ids = shown.filter((r) => r.hasPDF).map((r) => r.id);
    const allOn = ids.length > 0 && ids.every((id) => catalog.docs[id]?.checked);
    setChecked(ids, !allOn);
    renderSummary();
  };

  document.querySelectorAll<HTMLElement>("thead th").forEach((th) => {
    th.onclick = (e) => {
      if ((e.target as HTMLElement).id === "checkAll") return;
      const k = th.dataset.key as keyof Row;
      if (sortKey === k) sortDesc = !sortDesc; else { sortKey = k; sortDesc = false; }
      renderTable();
    };
  });

  const tbody = $("tbody");
  tbody.addEventListener("click", (e) => {
    const t = e.target as HTMLElement;
    const tr = t.closest("tr");
    if (!tr) return;
    const id = tr.dataset.id!;
    if (t instanceof HTMLInputElement && t.dataset.check) {
      // 選んでいる行のチェックを押したときは、選んでいる行すべてに効かせる
      const targets = selection.has(id) && selection.size > 1 ? [...selection] : [id];
      if (selection.has(id)) rememberNext(targets);
      if (t.checked) setChecked(targets, true); else uncheck(targets);
      return;
    }
    selectRow(id, e);
  });
  tbody.addEventListener("dblclick", (e) => {
    const tr = (e.target as HTMLElement).closest("tr");
    if (tr && !(e.target instanceof HTMLInputElement)) openPDFs([tr.dataset.id!]);
  });
  tbody.addEventListener("contextmenu", (e) => {
    e.preventDefault();
    const tr = (e.target as HTMLElement).closest("tr");
    if (!tr) return;
    if (!selection.has(tr.dataset.id!)) selectRow(tr.dataset.id!, e);
    rowMenu(e.clientX, e.clientY);
  });

  document.addEventListener("click", (e) => { if (!$("menu").contains(e.target as Node)) hideMenu(); });
  document.addEventListener("contextmenu", (e) => { if (!(e.target as HTMLElement).closest("input")) e.preventDefault(); });
  document.addEventListener("keydown", (e) => {
    const inField = (e.target as HTMLElement).closest("input[type=search], select");
    if (e.key === "Escape") { hideMenu(); if (!$("guide").hidden) $("guide").hidden = true; return; }
    if (e.key === "F1") { e.preventDefault(); $("guide").hidden = false; return; }
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "o") { e.preventDefault(); chooseZip(); return; }
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "s") { e.preventDefault(); makePDF(); return; }
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "f") { e.preventDefault(); $("search").focus(); return; }
    if (inField || busy || !$("msg").hidden || !$("guide").hidden) return;
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "a") {
      e.preventDefault();
      selection = new Set(shown.map((r) => r.id));
      renderTable();
      renderDetail();
      return;
    }
    if (e.key === " ") {
      const ids = [...selection].filter((id) => catalog.docs[id]);
      if (!ids.length) return;
      e.preventDefault();
      rememberNext(ids);
      if (ids.every((id) => catalog.docs[id].checked)) uncheck(ids); else setChecked(ids, true);
      return;
    }
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      const i = shown.findIndex((r) => r.id === anchor);
      const j = Math.max(0, Math.min(shown.length - 1, i + (e.key === "ArrowDown" ? 1 : -1)));
      if (!shown[j]) return;
      selectRow(shown[j].id, new MouseEvent("click", { shiftKey: e.shiftKey }));
      if (!e.shiftKey) anchor = shown[j].id;
      document.querySelector(`#tbody tr[data-id="${shown[j].id}"]`)?.scrollIntoView({ block: "nearest" });
    }
  });

  // 窓へのドラッグ＆ドロップ
  getCurrentWebview().onDragDropEvent((e) => {
    const p = e.payload;
    if (p.type === "enter" || p.type === "over") { $("dropHint").hidden = false; document.body.classList.add("dragging"); }
    else { $("dropHint").hidden = true; document.body.classList.remove("dragging"); }
    if (p.type === "drop") {
      const usable = p.paths.filter((x) => /\.zip$/i.test(x) || !/\.[^\\/]+$/.test(x));
      if (usable.length) importPaths(usable);
      else message("読み込めないファイルです", "Amazon からダウンロードした zip（Your Orders.zip）か、それを展開したフォルダを入れてください。");
    }
  });
}

// ---------- 起動 ----------

async function start() {
  bind();
  try {
    const json = await invoke<string | null>("load_catalog");
    if (json) catalog = { ...emptyCatalog(), ...JSON.parse(json) };
  } catch (e) {
    message("前のデータを読めませんでした", String(e));
  }
  fixYear();
  render();
  // exe のアイコンに zip を落として起動したとき
  const paths = await invoke<string[]>("startup_paths").catch(() => [] as string[]);
  if (paths.length) importPaths(paths);
}

start();
