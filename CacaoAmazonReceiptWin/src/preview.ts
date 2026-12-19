// PDF の別窓（Mac 版の PDFPreview と同じ役目）。本体の窓で選んだ行の PDF を pdf.js で描く。
// 本体からは "preview-show" で { id, title } か { message, title } を受け取る。
import { invoke } from "@tauri-apps/api/core";
import { emitTo, listen } from "@tauri-apps/api/event";
import { getCurrentWindow } from "@tauri-apps/api/window";
import * as pdfjs from "pdfjs-dist";
import workerUrl from "pdfjs-dist/build/pdf.worker.min.mjs?url";

pdfjs.GlobalWorkerOptions.workerSrc = workerUrl;
const PDFJS_OPTS = { cMapUrl: "/cmaps/", cMapPacked: true, standardFontDataUrl: "/standard_fonts/" };

export type PreviewMsg = { id?: string; title: string; message?: string };

const $ = (id: string) => document.getElementById(id)!;
const win = getCurrentWindow();
let doc: pdfjs.PDFDocumentProxy | null = null;
let currentID: string | null = null;
let zoom = 1;          // 幅に合わせた大きさに対する倍率
let token = 0;         // 速く送ったとき、古い描画を捨てる

async function show(m: PreviewMsg) {
  win.setTitle(m.title).catch(() => {});
  if (!m.id) {
    currentID = null;
    doc?.destroy();
    doc = null;
    $("pvPages").innerHTML = "";
    $("pvInfo").textContent = "";
    note(m.message ?? "");
    return;
  }
  if (m.id === currentID) return;
  currentID = m.id;
  const my = ++token;
  try {
    const buf = await invoke<ArrayBuffer>("read_pdf", { id: m.id });
    if (my !== token) return;
    const d = await pdfjs.getDocument({ data: new Uint8Array(buf), verbosity: 0, ...PDFJS_OPTS }).promise;
    if (my !== token) { d.destroy(); return; }
    doc?.destroy();
    doc = d;
    note("");
    $("pvInfo").textContent = `${d.numPages} ページ`;
    await draw(true);
  } catch (e) {
    if (my === token) { $("pvPages").innerHTML = ""; note("PDF を読めませんでした\n" + String(e)); }
  }
}

function note(text: string) {
  $("pvNote").textContent = text;
  $("pvNote").hidden = !text;
  $("pvPages").hidden = !!text;
}

/** 全ページを描く。幅に合わせた大きさ × zoom。画面の解像度に合わせてくっきり描く */
async function draw(toTop = false) {
  if (!doc) return;
  const my = token;
  const box = $("pvPages");
  const width = Math.max(200, box.clientWidth - 32);
  const dpr = window.devicePixelRatio || 1;
  const frag = document.createDocumentFragment();
  for (let i = 1; i <= doc.numPages; i++) {
    const page = await doc.getPage(i);
    if (my !== token) return;
    const base = page.getViewport({ scale: 1 });
    const vp = page.getViewport({ scale: (width / base.width) * zoom });
    const canvas = document.createElement("canvas");
    canvas.width = Math.floor(vp.width * dpr);
    canvas.height = Math.floor(vp.height * dpr);
    canvas.style.width = `${Math.floor(vp.width)}px`;
    canvas.style.height = `${Math.floor(vp.height)}px`;
    await page.render({ canvas, viewport: vp, transform: dpr !== 1 ? [dpr, 0, 0, dpr, 0, 0] : undefined }).promise;
    if (my !== token) return;
    frag.appendChild(canvas);
  }
  const top = box.scrollTop;
  box.replaceChildren(frag);
  box.scrollTop = toTop ? 0 : top;
}

function setZoom(z: number) {
  zoom = Math.min(4, Math.max(0.4, z));
  $("pvFit").classList.toggle("on", zoom === 1);
  draw();
}

let resizeTimer: number | undefined;
window.addEventListener("resize", () => {
  clearTimeout(resizeTimer);
  resizeTimer = window.setTimeout(() => draw(), 150);
});
$("pvIn").onclick = () => setZoom(zoom * 1.25);
$("pvOut").onclick = () => setZoom(zoom / 1.25);
$("pvFit").onclick = () => setZoom(1);
$("pvOpen").onclick = () => { if (currentID) invoke("open_pdf", { id: currentID }); };
$("pvFit").classList.add("on");
document.addEventListener("keydown", (e) => {
  if (!(e.ctrlKey || e.metaKey)) return;
  if (e.key === "+" || e.key === "=" || e.key === ";") { e.preventDefault(); setZoom(zoom * 1.25); }
  else if (e.key === "-") { e.preventDefault(); setZoom(zoom / 1.25); }
  else if (e.key === "0") { e.preventDefault(); setZoom(1); }
});
$("pvPages").addEventListener("wheel", (e) => {
  if (!e.ctrlKey) return;
  e.preventDefault();
  setZoom(zoom * (e.deltaY < 0 ? 1.1 : 1 / 1.1));
}, { passive: false });
document.addEventListener("contextmenu", (e) => e.preventDefault());

// 置いた場所と大きさを覚える（次に開くとき本体がこれを使う）
async function remember() {
  try {
    const f = await win.scaleFactor();
    const p = (await win.outerPosition()).toLogical(f);
    const s = (await win.innerSize()).toLogical(f);
    localStorage.setItem("previewFrame", JSON.stringify({ x: p.x, y: p.y, w: s.width, h: s.height }));
  } catch { /* 最小化中など */ }
}
let frameTimer: number | undefined;
const rememberSoon = () => { clearTimeout(frameTimer); frameTimer = window.setTimeout(remember, 300); };
win.onMoved(rememberSoon);
win.onResized(rememberSoon);

// 準備ができたら、本体に今の行を送ってもらう
listen<PreviewMsg>("preview-show", (e) => show(e.payload)).then(() => emitTo("main", "preview-ready", null));
