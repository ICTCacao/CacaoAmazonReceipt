import { test } from "node:test";
import assert from "node:assert/strict";
import { parseInvoice } from "../src/parser.ts";

test("適格請求書", () => {
  const r = parseInvoice("適格請求書\n発行者 Amazon.com Sales, Inc.\n請求書発行日 2026-07-11\n請求書番号 AIS-INV-JP-2026-1\n合計 JPY 390.00\n注文日 2026-07-11\n注文番号 D01-1234567-7654321\n購入明細\n内容 数量 価格 税率 価格 小計\nãµã³ãã«åç»ãµã¼ãã¹ 1 355.00 10% 390.00 390.00\nASIN: B000000000");
  assert.equal(r.kind, "適格請求書");
  assert.equal(r.issuer, "Amazon.com Sales, Inc.");
  assert.equal(r.date, "2026-07-11");
  assert.equal(r.orderID, "D01-1234567-7654321");
  assert.equal(r.amount, 390);
});

test("古い請求書（ラベルと値が分かれている）", () => {
  const r = parseInvoice("請求書\nAmazon.com Int'l Sales, Inc.\n注文日:\n提供日:\n注文番号:\n請求日:\n請求番号:\n2016/09/27\n2016/09/27\n503-1111111-2222222\n2016/09/27\nAIS-INV-JP-2016-1000001\n1 テスト用ソフト Ver.1 [ダウンロード] ￥5,200 8% ￥416 ￥5,616 ￥5,616\n合計: ￥5,200 ￥416 ￥5,616");
  assert.equal(r.date, "2016-09-27");
  assert.equal(r.invoiceNo, "AIS-INV-JP-2016-1000001");
  assert.equal(r.amount, 5616);
  assert.equal(r.items, "テスト用ソフト Ver.1 [ダウンロード]");
});

test("Audible（日 月 年）", () => {
  assert.equal(parseInvoice("適格請求書\n注文日 25 9 2025\n合計 JPY 1,500.00").date, "2025-09-25");
});
