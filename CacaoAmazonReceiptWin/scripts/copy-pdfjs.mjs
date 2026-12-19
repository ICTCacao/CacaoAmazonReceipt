// pdf.js の文字の対応表（cmaps）と標準フォントを public/ に写す（ビルドに入れて、ネットにつながずに読めるように）
import { cpSync, mkdirSync } from "node:fs";
for (const d of ["cmaps", "standard_fonts"]) {
  mkdirSync("public/" + d, { recursive: true });
  cpSync("node_modules/pdfjs-dist/" + d, "public/" + d, { recursive: true });
}
