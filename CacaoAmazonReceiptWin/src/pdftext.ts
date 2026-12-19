// pdf.js の文字（位置つきの断片）を、上から下・左から右の順の「行」にまとめる。
// 同じ高さ（y がほぼ同じ）の断片を 1 行にし、離れているところには空白を入れる。

export interface TextItemLike {
  str?: string;
  transform?: number[];
  width?: number;
  height?: number;
}

export function itemsToText(items: TextItemLike[]): string {
  type Piece = { s: string; x: number; y: number; w: number; h: number };
  const pieces: Piece[] = [];
  for (const it of items) {
    if (!it.str || !it.transform || it.str.trim() === "") continue;
    const h = Math.abs(it.transform[3]) || it.height || 8;
    pieces.push({ s: it.str, x: it.transform[4], y: it.transform[5], w: it.width ?? 0, h });
  }
  // 上（y が大きい）から
  pieces.sort((a, b) => b.y - a.y || a.x - b.x);
  const rows: Piece[][] = [];
  for (const p of pieces) {
    const row = rows[rows.length - 1];
    if (row && Math.abs(row[0].y - p.y) <= Math.max(1.5, Math.min(row[0].h, p.h) * 0.3)) {
      row.push(p);
    } else {
      rows.push([p]);
    }
  }
  const lines: string[] = [];
  for (const row of rows) {
    row.sort((a, b) => a.x - b.x);
    let line = "";
    let end = -Infinity;
    for (const p of row) {
      if (line && p.x - end > p.h * 0.2) line += " ";
      line += p.s;
      end = p.x + p.w;
    }
    lines.push(line.replace(/\s+/g, " ").trim());
  }
  return lines.join("\n");
}

/** pdf.js で PDF を開き、全ページの文字とページ数を返す。getDocument は呼び出し側から渡す（ブラウザと Node で違う） */
export async function pdfText(
  getDocument: (src: object) => { promise: Promise<any> },
  data: Uint8Array,
  opts: object = {},
): Promise<{ text: string; pages: number }> {
  const doc = await getDocument({ data, verbosity: 0, ...opts }).promise;
  try {
    const parts: string[] = [];
    for (let i = 1; i <= doc.numPages; i++) {
      const page = await doc.getPage(i);
      const tc = await page.getTextContent();
      parts.push(itemsToText(tc.items as TextItemLike[]));
      page.cleanup();
    }
    return { text: parts.join("\n"), pages: doc.numPages };
  } finally {
    await doc.destroy();
  }
}
