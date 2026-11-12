import { promises as fs } from "node:fs";
import { dirname, extname, join, normalize, resolve } from "node:path";

import { projectsRoot, isDir, isFile } from "./app-paths.js";

const TEXT_EXTENSIONS = new Set([
  ".md", ".markdown",
  ".yaml", ".yml",
  ".json",
  ".txt", ".log",
  ".ts", ".js", ".tsx", ".jsx",
  ".css", ".html",
  ".bicep", ".ps1", ".sh",
  ".sql", ".xml", ".csv",
]);

export interface TreeNode {
  name: string;
  path: string;              // projects/-relative
  type: "file" | "directory";
  size?: number;
  children?: TreeNode[];
}

/**
 * Resolve a `projects/`-relative path onto the effective projects root.
 * The leading `projects/` segment is stripped and the remainder is joined under
 * the (override or default) projects root. The result is guarded against
 * traversal so it can never escape that root.
 */
export function resolveProjectsPath(relPath: string, overrideRoot?: string): string {
  const root = resolve(projectsRoot(overrideRoot));
  const stripped = relPath.replace(/\\/g, "/").replace(/^projects\/?/, "");
  const abs = resolve(join(root, stripped));
  if (abs !== root && !normalize(abs).startsWith(normalize(root + "/")) && !normalize(abs).startsWith(normalize(root + "\\"))) {
    throw new Error(`Path traversal detected: ${relPath}`);
  }
  return abs;
}

/** List a directory (projects/-relative). Optionally recurse (flattened). */
export async function listDir(relPath: string, overrideRoot?: string, recursive = false): Promise<TreeNode[]> {
  const abs = resolveProjectsPath(relPath, overrideRoot);
  if (!isDir(abs)) throw new Error(`Not a directory: ${relPath}`);
  const entries = await fs.readdir(abs, { withFileTypes: true });
  const out: TreeNode[] = [];
  for (const e of entries) {
    if (e.name.startsWith(".")) continue;
    if (e.name === "node_modules" || e.name === "dist") continue;
    const childRel = (relPath ? `${relPath.replace(/\/$/, "")}/` : "") + e.name;
    if (e.isDirectory()) {
      if (recursive) {
        const children = await listDir(childRel, overrideRoot, true);
        out.push({ name: e.name, path: childRel, type: "directory" });
        out.push(...children);
      } else {
        out.push({ name: e.name, path: childRel, type: "directory" });
      }
    } else if (e.isFile()) {
      const stat = await fs.stat(resolveProjectsPath(childRel, overrideRoot));
      out.push({ name: e.name, path: childRel, type: "file", size: stat.size });
    }
  }
  out.sort((a, b) => {
    if (a.type !== b.type) return a.type === "directory" ? -1 : 1;
    return a.name.localeCompare(b.name);
  });
  return out;
}

function mimeFor(ext: string): string {
  switch (ext) {
    case ".md":
    case ".markdown": return "text/markdown";
    case ".json":     return "application/json";
    case ".yaml":
    case ".yml":      return "application/yaml";
    case ".html":     return "text/html";
    case ".csv":      return "text/csv";
    default:          return "text/plain";
  }
}

/** Read a text file (projects/-relative). Refuses non-text extensions and large files. */
export async function readTextFile(relPath: string, overrideRoot?: string): Promise<{ content: string; mime: string }> {
  const abs = resolveProjectsPath(relPath, overrideRoot);
  if (!isFile(abs)) throw new Error(`Not a file: ${relPath}`);
  const ext = extname(abs).toLowerCase();
  if (!TEXT_EXTENSIONS.has(ext)) throw new Error(`Refusing to read non-text file: ${relPath}`);
  const stat = await fs.stat(abs);
  if (stat.size > 5 * 1024 * 1024) throw new Error(`File too large (>5 MB): ${relPath}`);
  const content = await fs.readFile(abs, "utf-8");
  return { content, mime: mimeFor(ext) };
}

/** Write a text file (projects/-relative). Guards traversal; refuses non-text extensions. */
export async function writeTextFile(relPath: string, content: string, overrideRoot?: string): Promise<void> {
  const abs = resolveProjectsPath(relPath, overrideRoot);
  const ext = extname(abs).toLowerCase();
  if (!TEXT_EXTENSIONS.has(ext)) throw new Error(`Refusing to write non-text file: ${relPath}`);
  await fs.mkdir(dirname(abs), { recursive: true });
  await fs.writeFile(abs, content, "utf-8");
}

/** Decode a base64 upload and write it under {feature}/input/ (binary-safe). */
export async function writeUploadedFile(
  filename: string,
  contentBase64: string,
  destDirAbs: string,
): Promise<{ name: string; size: number }> {
  const safeName = filename.replace(/[^\w.\-]/g, "_");
  await fs.mkdir(destDirAbs, { recursive: true });
  const buffer = Buffer.from(contentBase64, "base64");
  await fs.writeFile(join(destDirAbs, safeName), buffer);
  return { name: safeName, size: buffer.length };
}
