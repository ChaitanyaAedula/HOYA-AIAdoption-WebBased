import { promises as fs } from "node:fs";
import { dirname, join, resolve, normalize } from "node:path";

import { projectsRoot } from "./app-paths.js";

export interface ExtractedFile {
  path: string;      // projects/-relative path as written in the <file> tag
  content: string;
  written: boolean;
  skipped?: string;  // reason if skipped
}

const FILE_BLOCK_RE = /<file\s+path="([^"]+)">([\s\S]*?)<\/file>/gi;

/** Pull every `<file path="…">…</file>` block out of an LLM response. */
export function extractFileBlocks(response: string): Array<{ path: string; content: string }> {
  const results: Array<{ path: string; content: string }> = [];
  let match: RegExpExecArray | null;
  FILE_BLOCK_RE.lastIndex = 0;
  while ((match = FILE_BLOCK_RE.exec(response)) !== null) {
    results.push({
      path: match[1].trim(),
      content: match[2].replace(/^\n/, "").replace(/\n$/, ""), // trim single leading/trailing newline
    });
  }
  return results;
}

/**
 * Extract `<file>` blocks and write them to disk under PROJECTS_ROOT.
 *  - Each path must start with `projects/`; if `project` is given, under `projects/{project}/`.
 *  - `projects/{rest}` is remapped to `{projectsRoot}/{rest}` (the prefix is stripped).
 *  - Resolved paths are guarded against traversal outside the projects root.
 */
export async function writeExtractedFiles(
  response: string,
  project?: string,
  projectsRootOverride?: string,
): Promise<ExtractedFile[]> {
  const root = resolve(projectsRoot(projectsRootOverride));
  const blocks = extractFileBlocks(response);
  const results: ExtractedFile[] = [];

  for (const block of blocks) {
    const relPath = block.path.replace(/\\/g, "/");

    // Whitelist: must be inside projects/
    if (!relPath.startsWith("projects/")) {
      results.push({ path: relPath, content: block.content, written: false, skipped: "path not in projects/" });
      continue;
    }
    // If project is given, must also be under that project
    if (project && !relPath.startsWith(`projects/${project}/`)) {
      results.push({ path: relPath, content: block.content, written: false, skipped: `path not under projects/${project}/` });
      continue;
    }

    // Remap projects/{rest} → {projectsRoot}/{rest}
    const withoutPrefix = relPath.slice("projects/".length);
    const absPath = resolve(join(root, withoutPrefix));

    if (absPath !== root && !normalize(absPath).startsWith(normalize(root + "/")) && !normalize(absPath).startsWith(normalize(root + "\\"))) {
      results.push({ path: relPath, content: block.content, written: false, skipped: "path traversal detected" });
      continue;
    }

    await fs.mkdir(dirname(absPath), { recursive: true });
    await fs.writeFile(absPath, block.content, "utf-8");
    results.push({ path: relPath, content: block.content, written: true });
  }

  return results;
}
