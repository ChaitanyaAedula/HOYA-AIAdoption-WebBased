import { promises as fs } from "node:fs";
import { extname } from "node:path";
import mammoth from "mammoth";
import ExcelJS from "exceljs";
import { unzipSync } from "fflate";

export type OfficePreview =
  | { kind: "word"; html: string }
  | { kind: "excel"; sheets: Array<{ name: string; rows: string[][] }> }
  | { kind: "pptx"; slides: Array<{ index: number; texts: string[] }> };

export async function readOfficeFile(buffer: Buffer, ext: string): Promise<OfficePreview> {
  switch (ext) {
    case ".docx": {
      const { value } = await mammoth.convertToHtml({ buffer });
      return { kind: "word", html: value };
    }
    case ".xlsx":
    case ".xls": {
      const wb = new ExcelJS.Workbook();
      // ExcelJS types lag behind Node 20's Buffer<ArrayBuffer> — cast at boundary
      await wb.xlsx.load(Buffer.from(buffer) as unknown as Parameters<typeof wb.xlsx.load>[0]);
      const sheets: Array<{ name: string; rows: string[][] }> = [];
      wb.eachSheet(ws => {
        const rows: string[][] = [];
        ws.eachRow({ includeEmpty: false }, row => {
          const vals = row.values as (ExcelJS.CellValue | undefined)[];
          const cells = vals.slice(1).map(c => {
            if (c == null) return "";
            if (typeof c === "object" && "text" in c) return String((c as { text: unknown }).text);
            if (typeof c === "object" && "result" in c) return String((c as { result: unknown }).result);
            return String(c);
          });
          rows.push(cells);
        });
        sheets.push({ name: ws.name, rows });
      });
      return { kind: "excel", sheets };
    }
    case ".pptx": {
      const zip = unzipSync(new Uint8Array(buffer));
      const slideKeys = Object.keys(zip)
        .filter(k => /^ppt\/slides\/slide\d+\.xml$/.test(k))
        .sort((a, b) => {
          const na = parseInt(a.match(/\d+/)?.[0] ?? "0", 10);
          const nb = parseInt(b.match(/\d+/)?.[0] ?? "0", 10);
          return na - nb;
        });
      const slides = slideKeys.map((key, idx) => {
        const xml = new TextDecoder().decode(zip[key]);
        const texts: string[] = [];
        for (const m of xml.matchAll(/<a:t[^>]*>([^<]+)<\/a:t>/g)) {
          const t = m[1].trim();
          if (t) texts.push(t);
        }
        return { index: idx + 1, texts };
      });
      return { kind: "pptx", slides };
    }
    default:
      throw new Error(`Unsupported office format: ${ext}`);
  }
}

/**
 * Extract plain text from a reference file for prompt assembly.
 *  - .docx          → raw text via mammoth
 *  - .xlsx / .xls   → flatten rows to TSV, one sheet after another
 *  - .pptx          → join slide texts
 *  - everything else → utf-8 read
 */
export async function extractText(absPath: string): Promise<string> {
  const ext = extname(absPath).toLowerCase();
  switch (ext) {
    case ".docx": {
      const buffer = await fs.readFile(absPath);
      try {
        const { value } = await mammoth.extractRawText({ buffer });
        return value;
      } catch {
        // Fall back to HTML → stripped tags
        const { value } = await mammoth.convertToHtml({ buffer });
        return value.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
      }
    }
    case ".xlsx":
    case ".xls": {
      const buffer = await fs.readFile(absPath);
      const preview = await readOfficeFile(buffer, ext);
      if (preview.kind !== "excel") return "";
      const parts: string[] = [];
      for (const sheet of preview.sheets) {
        parts.push(`# Sheet: ${sheet.name}`);
        for (const row of sheet.rows) parts.push(row.join("\t"));
        parts.push("");
      }
      return parts.join("\n");
    }
    case ".pptx": {
      const buffer = await fs.readFile(absPath);
      const preview = await readOfficeFile(buffer, ext);
      if (preview.kind !== "pptx") return "";
      const parts: string[] = [];
      for (const slide of preview.slides) {
        parts.push(`# Slide ${slide.index}`);
        parts.push(slide.texts.join("\n"));
        parts.push("");
      }
      return parts.join("\n");
    }
    default:
      return fs.readFile(absPath, "utf-8");
  }
}
