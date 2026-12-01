import assert from "node:assert/strict";
import { once } from "node:events";
import { readFile, unlink } from "node:fs/promises";
import { createServer } from "node:http";
import { fileURLToPath } from "node:url";
import test from "node:test";
import ExcelJS from "exceljs";
import express from "express";
import { analyzeRfp, analysisPrompt, RFP_PROMPT, RFP_SAMPLE, startRfpRun } from "../src/lib/executor/rfp-executor.js";
import { parseAnalysisResponse, readRfpWorkbook, writeRfpAnalysis, type RowAnalysis } from "../src/lib/rfp-workbook.js";
import { analyzersRouter } from "../src/routes/analyzers.js";
import { streamRouter } from "../src/routes/stream.js";

const prompt = await readFile(RFP_PROMPT, "utf8");

test("builds a compact, complete execution prompt under a conservative context budget", () => {
  const compact = analysisPrompt(prompt);
  assert.ok(compact.length < 12_000);
  assert.ok(Math.ceil(compact.length / 4) < 3_000);
  assert.ok(compact.includes("Case 7"));
  assert.ok(compact.includes("Resilience (staging/retry/alert)"));
  assert.ok(compact.includes("commentary"));
  assert.ok(!compact.includes("Changes in v2.11"));
  assert.ok(!compact.includes("Output Column Formatting"));
});

async function fixture(codes = ["C", "D", "T"]) {
  const workbook = new ExcelJS.Workbook();
  const sheet = workbook.addWorksheet("Requirements '2026' RFP");
  const headers = ["Req #", "Workstream", "Requirement", "Response\nS/C/D/T/N", "Comments", "Response After Peer Review\nS/C/D/T/N", "Comments After Review"];
  sheet.addRow(headers);
  sheet.addRow([]);
  headers.forEach((_, i) => sheet.mergeCells(1, i + 1, 2, i + 1));
  codes.forEach((code, i) => sheet.addRow([`R${i + 1}`, "Finance", `Test requirement ${i + 1}`, code, "", "", ""]));
  sheet.getCell("C3").font = { name: "Calibri", bold: true, color: { argb: "FF123456" } };
  sheet.getColumn("C").width = 61;
  sheet.views = [{ state: "frozen", xSplit: 2, ySplit: 2 }];
  workbook.addWorksheet("Key").addRow(["S", "Standard"]);
  return readRfpWorkbook(Buffer.from(await workbook.xlsx.writeBuffer()));
}

function analysis(row: number, overrides: Partial<RowAnalysis> = {}): RowAnalysis {
  return {
    row, isv: "", valid: "Yes", reason: "", functional: "Standard: General ledger. Setup: Configure dimensions. Process: Finance posts a journal. Outcome: Valid accounts.",
    code: "C", technical: "", observations: [], ...overrides,
  };
}

test("supplied sample maps Peer Review headers and preserves its Key sheet", async () => {
  const doc = await readRfpWorkbook(await readFile(RFP_SAMPLE));
  assert.equal(doc.rows.length, 1);
  assert.deepEqual(doc.inputColumns, [1, 2, 3, 4, 5, 6, 7]);
  assert.deepEqual(doc.countColumns.flat(), Array.from({ length: 15 }, (_, i) => i + 14));
  let calls = 0;
  const logs: string[] = [];
  await analyzeRfp(doc, prompt, async (messages) => {
    calls++;
    assert.ok(Math.ceil(messages.reduce((n, m) => n + m.content.length, 0) / 4) < 5_000);
    return JSON.stringify([analysis(3)]);
  }, new AbortController().signal, (line) => logs.push(line));
  assert.equal(calls, 1);
  assert.ok(logs.some((line) => line.includes("Requirement 1 of 1")));
  const reopened = new ExcelJS.Workbook();
  await reopened.xlsx.load(await doc.workbook.xlsx.writeBuffer());
  assert.equal(reopened.getWorksheet("Key")?.getCell("A1").text, "Code");
  assert.equal(reopened.getWorksheet("WRICEF Summary")?.getCell("G11").text, "OK");
  assert.equal(reopened.getWorksheet("Combined Requirements")?.getCell("L3").text, "C");
});

test("derives all three count groups from M, builds cached formulas and reruns without duplicate totals", async () => {
  const doc = await fixture();
  const before = doc.inputColumns.map((c) => doc.sheet.getColumn(c).values);
  const data = [
    analysis(3),
    analysis(4, {
      code: "D", reason: "Valid; custom outputs required.",
      technical: "1. Extension (Business Logic) S x2: <PFX>Validator - validates posting. Driver: two classes.\n2. Integration (Inbound) C x1: Payroll - imports journals. Driver: multi-field mappings.\n3. Analytical Report M x3: Case 4 Power BI - visualises journals. Driver: 15 fields.\nAbsorbs: 0 new tables, 0 table ext, 0 EDT/enum, 0 privileges",
    }),
    analysis(5, { isv: "Vena - planning", valid: "NA", code: "", functional: "" }),
  ];
  writeRfpAnalysis(doc, data);
  assert.deepEqual(doc.countColumns.map((cols) => cols.map((c) => doc.sheet.getCell(4, c).value)), [
    [0, 2, 0, 0, 0], [0, 0, 0, 1, 0], [0, 0, 3, 0, 0],
  ]);
  assert.ok(doc.countColumns.flat().every((c) => doc.sheet.getCell(3, c).value === null && doc.sheet.getCell(5, c).value === null));
  assert.deepEqual(doc.sheet.getCell("O7").value, { formula: "SUM(O3:O5)", result: 2 });
  assert.deepEqual(doc.sheet.getCell("O8").value, { formula: "SUBTOTAL(109,O3:O5)", result: 2 });
  const summary = doc.workbook.getWorksheet("WRICEF Summary")!;
  assert.equal(summary.getCell("D2").value, 3);
  assert.equal(summary.getCell("E6").value, 1);
  assert.match(String(summary.getCell("G11").formula), /'Requirements ''2026'' RFP'!X9/);
  assert.deepEqual(doc.sheet.getCell("N10").value, { formula: "N9+S9+X9", result: 6 });
  assert.deepEqual(doc.inputColumns.map((c) => doc.sheet.getColumn(c).values), before);
  assert.equal(doc.sheet.getColumn("C").width, 61);
  assert.equal(doc.sheet.getCell("C3").font.color?.argb, "FF123456");
  assert.equal(doc.sheet.views[0].state, "frozen");
  const rerun = await readRfpWorkbook(Buffer.from(await doc.workbook.xlsx.writeBuffer()));
  writeRfpAnalysis(rerun, data);
  assert.equal(rerun.sheet.rowCount, 10);
  assert.equal(rerun.workbook.worksheets.filter((s) => s.name === "WRICEF Summary").length, 1);
  assert.equal(rerun.sheet.getCell("M7").text, "Total \u2014 all rows");
});

test("maps reordered inputs by header and clears legacy K/L outputs without altering inputs or prefilled H", async () => {
  const doc = await fixture(["C"]);
  const s = doc.sheet;
  s.getCell("B1").value = "Requirement";
  s.getCell("C1").value = "Workstream";
  s.getCell("B3").value = "Approve journals";
  s.getCell("C3").value = "Finance";
  s.getCell("H1").value = "ISV Provided";
  s.getCell("I1").value = "Valid Analysis?";
  s.getCell("J1").value = "If not Valid? Reason";
  s.getCell("K1").value = "Analysis Response S/C/D/T/N";
  s.getCell("L1").value = "Functional Analysis";
  s.getCell("M1").value = "Technical Analysis";
  s.getCell("H3").value = "Existing value";
  s.getCell("K3").value = "Stale";
  const mapped = await readRfpWorkbook(Buffer.from(await doc.workbook.xlsx.writeBuffer()));
  assert.deepEqual(mapped.inputColumns.slice(0, 3), [1, 3, 2]);
  writeRfpAnalysis(mapped, [analysis(3)]);
  assert.equal(mapped.sheet.getCell("B3").text, "Approve journals");
  assert.equal(mapped.sheet.getCell("K3").text.startsWith("Standard:"), true);
  assert.equal(mapped.sheet.getCell("L3").text, "C");
  assert.equal(mapped.sheet.getCell("H3").text, "Existing value");
});

test("T pass-through needs no AI with existing ISV or empty commentary; product extraction uses a short prompt", async () => {
  const local = await fixture(["T"]);
  await analyzeRfp(local, prompt, async () => assert.fail("No AI call expected"), new AbortController().signal, () => {});
  assert.equal(local.sheet.getCell("H3").text, "ISV not named - third-party capability");
  assert.equal(local.sheet.getCell("I3").text, "NA");
  assert.equal(local.sheet.getCell("L3").value, null);
  const extraction = await fixture(["T"]);
  extraction.rows[0].inputs[4] = "Vena planning via FnO actuals export";
  await analyzeRfp(extraction, prompt, async (messages) => {
    assert.ok(messages[0].content.length < 4000);
    return JSON.stringify([analysis(3, { isv: "Vena - planning", valid: "NA", code: "", functional: "", observations: ["FnO export is unsized scope."] })]);
  }, new AbortController().signal, () => {});
  assert.equal(extraction.sheet.getCell("H3").text, "Vena - planning");
  assert.ok(extraction.observations.some((o) => o.includes("unsized scope")));
});

test("batches semantic analysis and supplies previous sized objects without sending formatting/history", async () => {
  const doc = await fixture(Array.from({ length: 9 }, () => "D"));
  let calls = 0;
  await analyzeRfp(doc, prompt, async (messages) => {
    calls++;
    const body = JSON.parse(messages[1].content);
    assert.equal(body.requestedRows.length, calls === 1 ? 8 : 1);
    assert.equal(body.earlierSizedObjects.length, calls === 1 ? 0 : 4);
    assert.ok(messages[1].content.length <= 12_000);
    assert.ok(!messages[0].content.includes("**Changes in v2.11**"));
    assert.ok(!messages[0].content.includes("## 10. Output Column Formatting"));
    assert.ok(messages[0].content.includes("Resilience (staging/retry/alert)"));
    assert.ok(messages[0].content.includes("Case 7"));
    return JSON.stringify(body.requestedRows.map((row: { row: number }) => analysis(row.row, {
      code: "D", reason: "Valid; custom validation.",
      technical: `1. Extension (Business Logic) M x1: <PFX>Validator${row.row} - validates posting. Driver: three classes.`,
    })));
  }, new AbortController().signal, () => {});
  assert.equal(calls, 2);
});

test("rejects a single requirement that exceeds the bounded provider payload without calling AI", async () => {
  const doc = await fixture(["C"]);
  doc.rows[0].inputs[2] = "Requirement text ".repeat(1_000);
  let calls = 0;
  await assert.rejects(() => analyzeRfp(doc, prompt, async () => {
    calls++;
    return "[]";
  }, new AbortController().signal, () => {}), /too large for a single AI request/);
  assert.equal(calls, 0);
});

test("interleaved third-party rows do not fragment semantic AI batches", async () => {
  const doc = await fixture(["C", "T", "C", "T"]);
  doc.rows.filter((r) => r.effectiveCode === "T").forEach((r) => { r.inputs[4] = "Vena planning"; });
  const batches: number[][] = [];
  await analyzeRfp(doc, prompt, async (messages) => {
    const body = JSON.parse(messages[1].content);
    batches.push(body.requestedRows.map((r: { row: number }) => r.row));
    return JSON.stringify(body.requestedRows.map((r: { row: number; effectiveCode: string }) =>
      r.effectiveCode === "T"
        ? analysis(r.row, { isv: "Vena - planning", valid: "NA", code: "", functional: "" })
        : analysis(r.row)));
  }, new AbortController().signal, () => {});
  assert.deepEqual(batches, [[4, 6], [3, 5]]);
});

test("rejects malformed or contradictory results and aborts without retrying", async () => {
  const doc = await fixture(["D"]);
  assert.throws(() => parseAnalysisResponse(JSON.stringify([analysis(4)]), doc.rows), /unexpected row/);
  assert.throws(() => parseAnalysisResponse(JSON.stringify([{ ...analysis(3), observations: null }]), doc.rows), /observations/);
  assert.throws(() => writeRfpAnalysis(doc, [analysis(3, { code: "D", reason: "Valid; missing connector.", technical: "1. Integration (Inbound) M x1: Payroll - imports journals." })]), /Driver/);
  const invalid = await fixture(["C"]);
  assert.throws(() => writeRfpAnalysis(invalid, [analysis(3, { code: "D" })]), /validity disagrees/);
  const t = await fixture(["T"]);
  assert.throws(() => writeRfpAnalysis(t, [analysis(3)]), /pass-through/);
  const controller = new AbortController();
  let calls = 0;
  const stopped = await fixture(["C"]);
  await assert.rejects(() => analyzeRfp(stopped, prompt, async () => {
    calls++;
    controller.abort(new Error("Stopped"));
    return JSON.stringify([analysis(3)]);
  }, controller.signal, () => {}), /Stopped/);
  assert.equal(calls, 1);
  const failed = await fixture(["C"]);
  calls = 0;
  await assert.rejects(() => analyzeRfp(failed, prompt, async () => {
    calls++;
    throw new Error("Provider unavailable");
  }, new AbortController().signal, () => {}), /Provider unavailable/);
  assert.equal(calls, 1);
});

test("validates missing columns, invalid codes and duplicate IDs before AI; honors review response precedence", async () => {
  const missing = await fixture(["C"]);
  missing.sheet.getCell("G1").value = "Wrong header";
  await assert.rejects(async () => readRfpWorkbook(Buffer.from(await missing.workbook.xlsx.writeBuffer())), /Missing input column: Comments After Review/);
  const precedence = await fixture(["T", "D"]);
  precedence.sheet.getCell("F3").value = "c - configuration";
  precedence.sheet.getCell("D4").value = "X";
  await assert.rejects(async () => readRfpWorkbook(Buffer.from(await precedence.workbook.xlsx.writeBuffer())), /Invalid response/);
  precedence.sheet.getCell("F4").value = "T";
  const valid = await readRfpWorkbook(Buffer.from(await precedence.workbook.xlsx.writeBuffer()));
  assert.deepEqual(valid.rows.map((r) => r.effectiveCode), ["C", "T"]);
  precedence.sheet.getCell("A4").value = "R1";
  await assert.rejects(async () => readRfpWorkbook(Buffer.from(await precedence.workbook.xlsx.writeBuffer())), /Duplicate Req/);
  assert.throws(() => analysisPrompt("bad prompt"), /missing required/);
});

test("analyzer API lists RFP first, serves the exact sample, and rejects non-Excel or invalid workbooks", async () => {
  const app = express();
  app.use(express.json({ limit: "25mb" }));
  app.use("/api/analyzers", analyzersRouter);
  app.use("/api/stream", streamRouter);
  const server = createServer(app);
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const address = server.address();
  assert.ok(address && typeof address !== "string");
  const base = `http://127.0.0.1:${address.port}/api/analyzers`;
  let generatedFile: URL | undefined;
  try {
    const list = await (await fetch(base)).json();
    assert.equal(list.analyzers[0].id, "rfp-requirement-analyzer");
    assert.equal(list.analyzers[0].available, true);
    assert.deepEqual(list.analyzers.slice(1).map((a: { id: string }) => a.id), ["business-req-analyzer", "defect-analyzer"]);
    const sample = await fetch(`${base}/rfp/sample`);
    assert.equal(sample.status, 200);
    assert.match(sample.headers.get("content-disposition")!, /RFP_Requirements_Sample.xlsx/);
    assert.deepEqual(Buffer.from(await sample.arrayBuffer()), await readFile(fileURLToPath(new URL("../templates/RFP_Requirements_Sample.xlsx", import.meta.url))));
    for (const file of [undefined, { filename: "input.csv", content: "aGVsbG8=" }, { filename: "input.xlsx", content: "invalid" }, { filename: "input.xlsx", content: "aGVsbG8=" }]) {
      const response = await fetch(`${base}/run`, {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ analyzerId: "rfp-requirement-analyzer", file }),
      });
      assert.equal(response.status, 400);
      assert.ok((await response.json()).error);
    }
    const localDoc = await fixture(["T"]);
    const run = startRfpRun(localDoc, "rfp-local-test.xlsx", "unused-model", {});
    await once(run.emitter, "close");
    const outputName = `rfp-local-test_${run.runId.slice(0, 8)}_SA_Analysis.xlsx`;
    generatedFile = new URL(`../../output/analyzers/${outputName}`, import.meta.url);
    assert.equal(run.exitCode, 0);
    const download = await fetch(`${base}/files/${outputName}`);
    assert.equal(download.status, 200);
    const downloaded = new ExcelJS.Workbook();
    await downloaded.xlsx.load(await download.arrayBuffer());
    assert.equal(downloaded.worksheets[0].getCell("I3").text, "NA");
    assert.equal(downloaded.getWorksheet("WRICEF Summary")?.getCell("G11").text, "OK");
    const stream = await (await fetch(`http://127.0.0.1:${address.port}/api/stream/${run.runId}`)).text();
    assert.match(stream, /"kind":"exit".*"code":0/);
    assert.match(stream, /0 AI request/);
    assert.match(stream, /\\"runner\\":\\"local\\"/);
  } finally {
    if (generatedFile) await unlink(generatedFile);
    server.close();
    await once(server, "close");
  }
});
