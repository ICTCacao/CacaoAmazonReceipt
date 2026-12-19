import { test } from "node:test";
import assert from "node:assert/strict";
import { csvRows, jstDate, physicalOrders } from "../src/csv.ts";

test("CSV: 引用符・改行・BOM", () => {
  assert.deepEqual(csvRows('\uFEFFa,"b,c","d ""e"""\r\n1,"x\ny",3\n'), [["a", "b,c", 'd "e"'], ["1", "x\ny", "3"]]);
});

test("注文日は日本時間にする", () => {
  assert.equal(jstDate("2026-12-10T23:30:00Z"), "2026-12-11");
  assert.equal(jstDate("2026-12-10T14:59:59Z"), "2026-12-10");
});

test("物販の注文は注文番号でまとめ、合計を足す", () => {
  const o = physicalOrders('Order ID,Order Date,Order Status,Product Name,Total Amount\n1,2026-01-01T00:00:00Z,Closed,A,"1,000"\n1,2026-01-01T00:00:00Z,Closed,B,500\n');
  assert.equal(o.length, 1);
  assert.deepEqual(o[0].names, ["A", "B"]);
  assert.equal(o[0].total, 1500);
});
