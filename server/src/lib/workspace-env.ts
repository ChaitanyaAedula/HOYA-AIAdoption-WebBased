import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";

/** Settings map parsed from the workspace .env file. */
export type Settings = Record<string, string | undefined>;

/** Alias so providers can `import { type ProjectSettings } from "../workspace-env.js"`. */
export type ProjectSettings = Settings;

/** Resolve an env key: workspace settings first, then process.env. */
export function penv(key: string, settings: Settings): string | undefined {
  return settings[key] ?? process.env[key];
}

const ENV_LINE_RE = /^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/;

/** Parse {projectsRoot}/.env into a key→value map. Tolerates a missing file. */
export function loadWorkspaceEnv(projectsRoot: string): Settings {
  const envPath = join(projectsRoot, ".env");
  const result: Settings = {};
  let text = "";
  try {
    text = readFileSync(envPath, "utf-8");
  } catch {
    return result;
  }
  for (const rawLine of text.split("\n")) {
    const line = rawLine.trim();
    if (!line || line.startsWith("#")) continue;
    const m = ENV_LINE_RE.exec(line);
    if (m) result[m[1]] = m[2];
  }
  return result;
}

/**
 * Merge `patch` into the existing {projectsRoot}/.env and write it back,
 * preserving unrelated keys, comments, and ordering where possible.
 */
export function saveWorkspaceEnv(projectsRoot: string, patch: Record<string, string>): void {
  const envPath = join(projectsRoot, ".env");
  let existing = "";
  try {
    existing = readFileSync(envPath, "utf-8");
  } catch {
    existing = "";
  }

  const lines = existing.length ? existing.split("\n") : [];
  const updated = new Set<string>();

  const newLines = lines.map(line => {
    const m = ENV_LINE_RE.exec(line.trim());
    if (!m) return line;
    const key = m[1];
    if (key in patch) {
      updated.add(key);
      return `${key}=${patch[key]}`;
    }
    return line;
  });

  for (const [key, value] of Object.entries(patch)) {
    if (!updated.has(key)) newLines.push(`${key}=${value}`);
  }

  mkdirSync(projectsRoot, { recursive: true });
  writeFileSync(envPath, newLines.join("\n"), "utf-8");
}
