import ExcelJS from "exceljs";

export const TIERS = ["VS", "S", "M", "C", "VC"] as const;
export const WRICEF_TYPES = [
  "Analytical Report", "Business Document", "Data Entity", "Extension",
  "Integration", "Operational Report", "Workflow",
] as const;
const INPUT_HEADERS = [
  "Req #", "Workstream", "Requirement", "Response S/C/D/T/N", "Comments",
  "Response After Review S/C/D/T/N", "Comments After Review",
];
const OUTPUT_HEADERS = [
  "ISV Provided", "Valid Analysis?", "Reason", "Functional Analysis",
  "Analysis Response S/C/D/T/N", "Technical Analysis",
];
const GROUPS = ["Extensions", "Integrations", "Power BI/Analytical Reports"];
const COLORS = ["375623", "833C0B", "5F497A"];
const LIGHT_COLORS = ["E2EFDA", "FCE4D6", "E4DFEC"];
const CODE_RE = /^[SCDTN]$/;

export interface RequirementRow {
  row: number;
  inputs: string[];
  effectiveCode: string;
  existingIsv: string;
}

export interface RfpWorkbook {
  workbook: ExcelJS.Workbook;
  sheet: ExcelJS.Worksheet;
  rows: RequirementRow[];
  inputColumns: number[];
  outputColumns: number[];
  countColumns: number[][];
  lastRow: number;
  observations: string[];
}

export interface RowAnalysis {
  row: number;
  isv: string;
  valid: "Yes" | "No" | "NA";
  reason: string;
  functional: string;
  code: string;
  technical: string;
  observations: string[];
}

function normalize(value: string): string {
  return value.trim().replace(/\s+/g, " ").replace(/\?$/, "").toLowerCase()
    .replace("after peer review", "after review").replace("if not valid? reason", "reason");
}

export function blank(value: string): boolean {
  return ["", "none", "-", "n/a"].includes(value.trim().toLowerCase());
}

function text(cell: ExcelJS.Cell): string {
  if (cell.type === ExcelJS.ValueType.Formula) {
    throw new Error(`Input ${cell.address} is a formula. Replace input formulas with their values before uploading.`);
  }
  return cell.text.trim();
}

function findHeader(sheet: ExcelJS.Worksheet, header: string): number | undefined {
  const found: number[] = [];
  sheet.getRow(1).eachCell((cell, col) => {
    if (!cell.isMerged || cell.master.address === cell.address) {
      if (normalize(cell.text) === normalize(header)) found.push(col);
    }
  });
  if (found.length > 1) throw new Error(`Duplicate header "${header}" in ${sheet.name}.`);
  return found[0];
}

export async function readRfpWorkbook(buffer: Buffer): Promise<RfpWorkbook> {
  const workbook = new ExcelJS.Workbook();
  await workbook.xlsx.load(new Uint8Array(buffer).buffer);
  const candidates = workbook.worksheets.filter((s) => findHeader(s, "Req #") !== undefined);
  if (candidates.length !== 1) throw new Error("Provide exactly one requirements sheet with a 'Req #' header in row 1.");
  const sheet = candidates[0];
  const inputColumns = INPUT_HEADERS.map((h) => {
    const col = findHeader(sheet, h);
    if (col === undefined) throw new Error(`Missing input column: ${h}. Use the sample workbook's two header rows.`);
    return col;
  });
  const used = new Set(inputColumns);
  let next = Math.max(7, ...inputColumns) + 1;
  function allocate(header: string, width = 1): number {
    const found = findHeader(sheet, header);
    if (found !== undefined) {
      for (let i = 0; i < width; i++) {
        if (used.has(found + i)) throw new Error(`Overlapping input/output columns at ${header}.`);
        used.add(found + i);
      }
      return found;
    }
    while (Array.from({ length: width }, (_, i) => next + i).some((c) => used.has(c) || sheet.getCell(1, c).text)) next++;
    const start = next;
    for (let i = 0; i < width; i++) used.add(next++);
    return start;
  }
  // Rewrite the historical K/L layout without ever moving input columns.
  const legacy = inputColumns.every((c) => c <= 7) &&
    (findHeader(sheet, OUTPUT_HEADERS[4]) === 11 || findHeader(sheet, OUTPUT_HEADERS[3]) === 12 ||
      (findHeader(sheet, OUTPUT_HEADERS[4]) === undefined && findHeader(sheet, OUTPUT_HEADERS[5]) !== undefined));
  const outputColumns = legacy ? OUTPUT_HEADERS.map((_, i) => i + 8) : OUTPUT_HEADERS.map((h) => allocate(h));
  if (legacy) outputColumns.forEach((c) => used.add(c));
  const countColumns = GROUPS.map((h) => {
    const start = allocate(h, 5);
    const existing = findHeader(sheet, h) !== undefined;
    if (existing && TIERS.some((tier, i) => normalize(sheet.getCell(2, start + i).text) !== normalize(tier))) {
      throw new Error(`${h} must have VS, S, M, C, VC subheaders in row 2.`);
    }
    return TIERS.map((_, i) => start + i);
  });
  const rows: RequirementRow[] = [];
  const ids = new Set<string>();
  const observations: string[] = [];
  for (let r = 3; r <= sheet.rowCount; r++) {
    const id = text(sheet.getCell(r, inputColumns[0]));
    if (blank(id)) continue;
    if (ids.has(id)) throw new Error(`Duplicate Req # "${id}" at row ${r}. Each requirement needs a unique key.`);
    ids.add(id);
    const inputs = inputColumns.map((c) => text(sheet.getCell(r, c)));
    if (blank(inputs[2])) throw new Error(`Requirement is empty at row ${r} (${id}).`);
    const effectiveCode = (blank(inputs[5]) ? inputs[3] : inputs[5]).trim()[0]?.toUpperCase() ?? "";
    if (!CODE_RE.test(effectiveCode)) throw new Error(`Invalid response at row ${r} (${id}). Use S, C, D, T or N.`);
    const existingIsv = text(sheet.getCell(r, outputColumns[0]));
    if (existingIsv) observations.push(`${id}: existing ISV Provided value retained.`);
    rows.push({ row: r, inputs, effectiveCode, existingIsv });
  }
  if (!rows.length) throw new Error("The workbook has no requirements. Enter requirements from row 3.");
  return { workbook, sheet, rows, inputColumns, outputColumns, countColumns, lastRow: rows[rows.length - 1].row, observations };
}

export function parseAnalysisResponse(raw: string, rows: RequirementRow[]): RowAnalysis[] {
  const parsed: unknown = JSON.parse(raw.trim().replace(/^```(?:json)?\s*/i, "").replace(/\s*```$/, ""));
  if (!Array.isArray(parsed) || parsed.length !== rows.length) throw new Error("AI response must contain exactly one JSON result per requested row.");
  const expected = new Set(rows.map((r) => r.row));
  return parsed.map((item: unknown) => {
    if (typeof item !== "object" || item === null) throw new Error("AI returned an invalid row result.");
    const value = item as Record<string, unknown>;
    if (typeof value.row !== "number" || !expected.delete(value.row)) throw new Error("AI returned a missing, duplicate or unexpected row number.");
    const { isv, reason, functional, code, technical } = value;
    if ([isv, reason, functional, code, technical].some((v) => typeof v !== "string")) {
      throw new Error(`AI result row ${value.row}: all cell values must be strings.`);
    }
    if (value.valid !== "Yes" && value.valid !== "No" && value.valid !== "NA") throw new Error(`AI result row ${value.row}: invalid validity.`);
    if (!Array.isArray(value.observations) || value.observations.some((v) => typeof v !== "string")) {
      throw new Error(`AI result row ${value.row}: observations must be a string array.`);
    }
    return {
      row: value.row, isv: requiredString(isv), valid: value.valid, reason: requiredString(reason),
      functional: requiredString(functional), code: requiredString(code), technical: requiredString(technical),
      observations: value.observations.filter((v): v is string => typeof v === "string"),
    };
  });
}

function requiredString(value: unknown): string {
  if (typeof value !== "string") throw new Error("AI returned a non-string cell value.");
  return value;
}

interface SizedObject {
  type: typeof WRICEF_TYPES[number];
  tier: number;
  qty: number;
}

function parseObjects(technical: string): SizedObject[] {
  if (/^No additional objects [\u2014-] sized under .+\(.+\)\.\s*$/.test(technical)) return [];
  const objects: SizedObject[] = [];
  for (const line of technical.split(/\r?\n/).filter((s) => s.trim())) {
    if (/^(Assumption|Absorbs):/.test(line)) continue;
    const match = /^\d+\.\s+(Extension \((?:New Form|Form Extension|Business Logic)\)|Integration \((?:Inbound|Outbound|Bidirectional)\)|Workflow|Data Entity|Operational Report|Analytical Report|Business Document)\s+(VS|VC|S|M|C)\s*[\u00d7x]\s*(\d+):\s*(.+)$/.exec(line);
    if (!match || !/\bDriver:\s*\S/.test(match[4])) throw new Error(`Invalid WRICEF object line: ${line}. Use the supplied prompt's numbered Type Tier xQty format with Driver:.`);
    const qty = Number(match[3]);
    if (!Number.isSafeInteger(qty) || qty < 1) throw new Error("WRICEF quantities must be positive integers.");
    const type = match[1].split(" (")[0] as SizedObject["type"];
    objects.push({ type, tier: TIERS.indexOf(match[2] as typeof TIERS[number]), qty });
  }
  if (!objects.length) throw new Error("A D row needs sized objects or a 'No additional objects - sized under <Req #> (<object>).' reference.");
  return objects;
}

const thin: Partial<ExcelJS.Border> = { style: "thin", color: { argb: "FF000000" } };
const border: Partial<ExcelJS.Borders> = { top: thin, bottom: thin, left: thin, right: thin };

function style(cell: ExcelJS.Cell, fill?: string, bold = false): void {
  cell.font = { name: "Arial", size: 10, bold, color: { argb: fill && COLORS.includes(fill) ? "FFFFFFFF" : "FF000000" } };
  cell.alignment = { vertical: "top", horizontal: "center", wrapText: true };
  cell.border = border;
  if (fill) cell.fill = { type: "pattern", pattern: "solid", fgColor: { argb: `FF${fill}` } };
}

function unmergeWhere(sheet: ExcelJS.Worksheet, predicate: (row: number, col: number) => boolean): void {
  for (const range of [...sheet.model.merges]) {
    const [start, end] = range.split(":").map((address) => sheet.getCell(address));
    if (predicate(Number(start.row), Number(start.col)) || predicate(Number(end.row), Number(end.col))) sheet.unMergeCells(range);
  }
}

function letter(sheet: ExcelJS.Worksheet, col: number): string {
  return sheet.getColumn(col).letter;
}

export function writeRfpAnalysis(doc: RfpWorkbook, analyses: RowAnalysis[]): void {
  const { workbook, sheet, rows, inputColumns, outputColumns: out, countColumns: groups, lastRow } = doc;
  if (analyses.length !== rows.length || new Set(analyses.map((a) => a.row)).size !== rows.length ||
    analyses.some((a) => !rows.some((r) => r.row === a.row))) throw new Error("Analysis rows do not match the workbook.");
  const allOutputs = [...out, ...groups.flat()];
  const headerStyles = out.map((c, i) => normalize(sheet.getCell(1, c).text) === normalize(OUTPUT_HEADERS[i])
    ? { style: structuredClone(sheet.getCell(1, c).style), width: sheet.getColumn(c).width }
    : undefined);
  const groupStyles = groups.map((cols, g) => normalize(sheet.getCell(1, cols[0]).text) === normalize(GROUPS[g])
    ? cols.map((c) => ({
      top: structuredClone(sheet.getCell(1, c).style), sub: structuredClone(sheet.getCell(2, c).style), width: sheet.getColumn(c).width,
    }))
    : undefined);
  // Clear only generated cells, including previous totals, without touching input cells or the Key sheet.
  unmergeWhere(sheet, (r, c) => allOutputs.includes(c) && (r <= 2 || r > lastRow));
  const oldLast = Math.max(sheet.rowCount, lastRow + 5);
  for (let r = 3; r <= oldLast; r++) {
    for (const c of allOutputs) {
      if (c === out[0] && r <= lastRow) continue;
      sheet.getCell(r, c).value = null;
    }
  }
  out.forEach((c, i) => {
    sheet.mergeCells(1, c, 2, c);
    const cell = sheet.getCell(1, c);
    cell.value = OUTPUT_HEADERS[i].replace(" S/C/D/T/N", "\nS/C/D/T/N");
    style(cell, "7F6000", true);
    cell.font.color = { argb: "FFFFFFFF" };
    sheet.getColumn(c).width = [30, 13, 30, 45, 12, 50][i];
    const previous = headerStyles[i];
    if (previous) {
      cell.style = previous.style;
      sheet.getColumn(c).width = previous.width;
    }
  });
  groups.forEach((cols, g) => {
    sheet.mergeCells(1, cols[0], 1, cols[4]);
    cols.forEach((c, i) => {
      sheet.getColumn(c).width = 6;
      style(sheet.getCell(1, c), COLORS[g], true);
      sheet.getCell(2, c).value = TIERS[i];
      style(sheet.getCell(2, c), COLORS[g], true);
    });
    sheet.getCell(1, cols[0]).value = GROUPS[g];
    if (g === 2) sheet.getCell(1, cols[0]).font = { name: "Arial", size: 10, color: { argb: "FF000000" } };
    groupStyles[g]?.forEach((previous, i) => {
      sheet.getCell(1, cols[i]).style = previous.top;
      sheet.getCell(2, cols[i]).style = previous.sub;
      sheet.getColumn(cols[i]).width = previous.width;
    });
  });
  const totals = groups.map(() => TIERS.map(() => 0));
  const summaryCounts = WRICEF_TYPES.map(() => TIERS.map(() => 0));
  const results = new Map(analyses.map((a) => [a.row, a]));
  for (const row of rows) {
    const a = results.get(row.row)!;
    const fail = (message: string): never => { throw new Error(`Row ${row.row} (${row.inputs[0]}): ${message}`); };
    if (row.effectiveCode !== "T" && a.code !== "T" && a.isv && !row.existingIsv) a.isv = "";
    const isv = row.existingIsv || a.isv;
    let objects: SizedObject[] = [];
    if (row.effectiveCode === "T") {
      if (!isv || a.valid !== "NA" || [a.reason, a.functional, a.code, a.technical].some(Boolean)) fail("effective-T rows must be pass-through (H and I=NA only).");
    } else {
      if (!CODE_RE.test(a.code) || a.valid === "NA" || !a.functional) fail("analysis needs a valid final code, validity and functional analysis.");
      if ((a.valid === "Yes") !== (a.code === row.effectiveCode)) fail("validity disagrees with effective/final classification.");
      if (a.valid === "No" && !a.reason.includes(`Recommend ${a.code}.`)) fail("invalid analysis needs a matching 'Recommend X.' reason.");
      if (a.valid === "Yes" && a.code === "D" && !a.reason.startsWith("Valid;")) fail("valid D needs a 'Valid;' reason.");
      if (a.code === "T" && (!isv || !a.reason)) fail("reclassified T needs an ISV and reason.");
      if (a.code !== "T" && a.isv && !row.existingIsv) fail("ISV Provided must be blank except on T rows.");
      if (a.functional.split(/\s+/).length > 90) fail("functional analysis exceeds 90 words.");
      if (a.code === "D") {
        if (a.technical.split(/\s+/).length > 150) fail("technical analysis exceeds 150 words.");
        if (/\b(customization|configuration|conversion)\b/i.test(a.technical)) fail("technical analysis uses a prohibited type term.");
        objects = parseObjects(a.technical);
        const reference = /^No additional objects [\u2014-] sized under (.+?) \(/.exec(a.technical)?.[1];
        if (reference) {
          const previous = rows.find((r) => r.inputs[0] === reference && r.row < row.row);
          if (!previous || results.get(previous.row)?.code !== "D" ||
            !parseObjects(results.get(previous.row)!.technical).length) fail("covered-elsewhere reference must point to an earlier sized D row.");
        }
      } else if (a.technical) fail("technical analysis must be blank on non-D rows.");
    }
    const values = [isv, a.valid, a.reason, a.functional, a.code, a.technical];
    out.forEach((c, i) => {
      const cell = sheet.getCell(row.row, c);
      if (i !== 0 || !row.existingIsv) cell.value = values[i] || null;
      style(cell);
      if ([0, 2, 3, 5].includes(i)) cell.alignment.horizontal = "left";
      if (i === 0 && !row.existingIsv && isv) {
        cell.value = { richText: isv.split("; ").flatMap((entry, n) => {
          const split = entry.indexOf(" - ");
          return [
            { text: `${n ? "; " : ""}${split < 0 ? entry : entry.slice(0, split)}`, font: { name: "Arial", size: 10, bold: true } },
            { text: split < 0 ? "" : entry.slice(split), font: { name: "Arial", size: 10 } },
          ];
        }) };
      }
    });
    const counts = groups.map(() => TIERS.map(() => 0));
    for (const object of objects) {
      const g = object.type === "Integration" ? 1 : object.type === "Analytical Report" ? 2 : 0;
      counts[g][object.tier] += object.qty;
      totals[g][object.tier] += object.qty;
      summaryCounts[WRICEF_TYPES.indexOf(object.type)][object.tier] += object.qty;
    }
    groups.forEach((cols, g) => cols.forEach((c, t) => {
      const cell = sheet.getCell(row.row, c);
      cell.value = a.code === "D" ? counts[g][t] : null;
      style(cell);
      cell.numFmt = "0";
    }));
    doc.observations.push(...a.observations.map((o) => `${row.inputs[0]}: ${o}`));
    if (/Assumption:/.test(a.technical)) doc.observations.push(`${row.inputs[0]}: ${a.technical.split("\n").filter((l) => l.startsWith("Assumption:")).join(" ")}`);
  }
  const t = lastRow + 2;
  ["Total \u2014 all rows", "Total \u2014 visible rows (filtered)", "Group total", "Grand total \u2014 WRICEF objects"].forEach((label, i) => {
    const cell = sheet.getCell(t + i, out[5]);
    cell.value = label;
    style(cell, "F2F2F2", true);
    cell.alignment.horizontal = "right";
  });
  groups.forEach((cols, g) => {
    cols.forEach((c, tier) => {
      const col = letter(sheet, c);
      for (let i = 0; i < 2; i++) {
        const cell = sheet.getCell(t + i, c);
        cell.value = { formula: i === 0 ? `SUM(${col}3:${col}${lastRow})` : `SUBTOTAL(109,${col}3:${col}${lastRow})`, result: totals[g][tier] };
        style(cell, LIGHT_COLORS[g], true);
        cell.numFmt = "0";
      }
    });
    sheet.mergeCells(t + 2, cols[0], t + 2, cols[4]);
    const cell = sheet.getCell(t + 2, cols[0]);
    cell.value = { formula: `SUM(${letter(sheet, cols[0])}${t}:${letter(sheet, cols[4])}${t})`, result: totals[g].reduce((a, b) => a + b, 0) };
    style(cell, LIGHT_COLORS[g], true);
  });
  // Count groups need not be adjacent when the input uses a custom column order.
  const grand = sheet.getCell(t + 3, groups[0][0]);
  grand.value = { formula: groups.map((cols) => `${letter(sheet, cols[0])}${t + 2}`).join("+"), result: totals.flat().reduce((a, b) => a + b, 0) };
  style(grand, "7F6000", true);
  grand.font.color = { argb: "FFFFFFFF" };
  if (groups.flat().every((c, i, cols) => i === 0 || c === cols[i - 1] + 1)) sheet.mergeCells(t + 3, groups[0][0], t + 3, groups[2][4]);
  for (const c of [out[5], ...groups.flat()]) {
    sheet.getCell(t, c).border = { ...border, top: { style: "double", color: { argb: "FF000000" } } };
  }
  sheet.autoFilter = { from: { row: 2, column: Math.min(...inputColumns) }, to: { row: lastRow, column: Math.max(...allOutputs, ...inputColumns) } };
  workbook.calcProperties.fullCalcOnLoad = true;
  const oldSummary = workbook.getWorksheet("WRICEF Summary");
  if (oldSummary) workbook.removeWorksheet(oldSummary.id);
  const summary = workbook.addWorksheet("WRICEF Summary");
  summary.addRow(["WRICEF Type", "1. Very Simple", "2. Simple", "3. Medium", "4. Complex", "5. Very Complex", "Total"]);
  WRICEF_TYPES.forEach((type, i) => {
    const r = i + 2;
    summary.addRow([type, ...summaryCounts[i], { formula: `SUM(B${r}:F${r})`, result: summaryCounts[i].reduce((a, b) => a + b, 0) }]);
  });
  summary.getCell("A9").value = "Total";
  for (let c = 2; c <= 7; c++) {
    const col = letter(summary, c);
    summary.getCell(9, c).value = { formula: `SUM(${col}2:${col}8)`, result: c === 7 ? totals.flat().reduce((a, b) => a + b, 0) : summaryCounts.reduce((sum, values) => sum + values[c - 2], 0) };
  }
  const groupTotal = (g: number) => `'${sheet.name.replace(/'/g, "''")}'!${letter(sheet, groups[g][0])}${t + 2}`;
  for (let g = 0; g < 3; g++) for (let tier = 0; tier < 5; tier++) {
    const written = rows.reduce((sum, row) => sum + Number(sheet.getCell(row.row, groups[g][tier]).value ?? 0), 0);
    const byType = summaryCounts.reduce((sum, values, i) => {
      const typeGroup = WRICEF_TYPES[i] === "Analytical Report" ? 2 : WRICEF_TYPES[i] === "Integration" ? 1 : 0;
      return sum + (typeGroup === g ? values[tier] : 0);
    }, 0);
    if (written !== totals[g][tier] || written !== byType) throw new Error("WRICEF summary does not match the written analysis counts.");
  }
  summary.getCell("A11").value = "Check vs analysis sheet";
  summary.getCell("G11").value = { formula: `IF(AND(G2=${groupTotal(2)},G6=${groupTotal(1)},G3+G4+G5+G7+G8=${groupTotal(0)}),"OK","MISMATCH")`, result: "OK" };
  summary.getCell("G11").font = { name: "Arial", size: 10, bold: true, color: { argb: "FF375623" } };
  for (let r = 1; r <= 9; r++) for (let c = 1; c <= 7; c++) style(summary.getCell(r, c), r === 1 ? "7F6000" : r === 9 || c === 7 ? "F2F2F2" : undefined, r === 1 || r === 9 || c === 1 || c === 7);
  summary.getRow(1).eachCell((cell) => { cell.font.color = { argb: "FFFFFFFF" }; });
  summary.getColumn(1).width = 24;
  for (let c = 2; c <= 7; c++) summary.getColumn(c).width = 14;
  const oldNotes = workbook.getWorksheet("RFP Analysis Notes");
  if (oldNotes) workbook.removeWorksheet(oldNotes.id);
  const notes = workbook.addWorksheet("RFP Analysis Notes");
  notes.addRow(["Run summary", "Value"]);
  notes.addRow(["Rows processed", rows.length]);
  notes.addRow(["T pass-through", rows.filter((r) => r.effectiveCode === "T").length]);
  notes.addRow(["Valid", analyses.filter((a) => a.valid === "Yes").length]);
  notes.addRow(["Not valid", analyses.filter((a) => a.valid === "No").length]);
  notes.addRow(["Column mapping", [...INPUT_HEADERS.map((h, i) => `${h}: ${letter(sheet, inputColumns[i])}`), ...OUTPUT_HEADERS.map((h, i) => `${h}: ${letter(sheet, out[i])}`), ...GROUPS.map((h, i) => `${h}: ${groups[i].map((c) => letter(sheet, c)).join(", ")}`)].join("; ")]);
  for (const a of analyses) {
    const row = rows.find((r) => r.row === a.row)!;
    if (a.valid === "No") notes.addRow(["Reclassified", `${row.inputs[0]}: ${row.effectiveCode} -> ${a.code}`]);
  }
  for (const observation of doc.observations) notes.addRow(["Observation", observation]);
  notes.columns = [{ width: 25 }, { width: 100 }];
  notes.eachRow((row) => row.eachCell((cell) => { style(cell); cell.alignment.horizontal = "left"; }));
}
