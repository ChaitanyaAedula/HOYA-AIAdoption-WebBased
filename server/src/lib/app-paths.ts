import { statSync } from "node:fs";
import { dirname, resolve, join, normalize } from "node:path";
import { fileURLToPath } from "node:url";

// APP_ROOT is the application folder. This file lives in server/src/lib,
// so walk up three levels (lib → src → server) to reach it.
export const APP_ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..", "..", "..");

/** Resolve the projects root: explicit override → PROJECTS_ROOT env → {APP_ROOT}/output/projects. */
export function projectsRoot(override?: string): string {
  return override ?? process.env.PROJECTS_ROOT ?? join(APP_ROOT, "output", "projects");
}

/** Resolve a single project folder under the projects root. */
export function projectRoot(name: string, override?: string): string {
  return join(projectsRoot(override), name);
}

/** True if the given absolute path is a directory. */
export function isDir(p: string): boolean {
  try { return statSync(p).isDirectory(); } catch { return false; }
}

/** True if the given absolute path is a file. */
export function isFile(p: string): boolean {
  try { return statSync(p).isFile(); } catch { return false; }
}

/**
 * Path-safety helper: resolve `relPath` under `root` and ensure the result stays
 * inside `root` (traversal guard). Throws on escape.
 */
export function safeJoin(root: string, relPath: string): string {
  const resolvedRoot = resolve(root);
  const resolved = resolve(resolvedRoot, relPath);
  const rootWithSep = resolvedRoot.endsWith("/") || resolvedRoot.endsWith("\\")
    ? resolvedRoot
    : resolvedRoot + "/";
  const rootWithBackslash = resolvedRoot + "\\";
  if (
    resolved !== resolvedRoot &&
    !normalize(resolved).startsWith(normalize(rootWithSep)) &&
    !normalize(resolved).startsWith(normalize(rootWithBackslash))
  ) {
    throw new Error(`Path traversal denied: ${relPath} resolves outside ${resolvedRoot}.`);
  }
  return resolved;
}
