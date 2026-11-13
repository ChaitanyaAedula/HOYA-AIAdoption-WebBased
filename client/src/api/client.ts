// HOYA-AI-Adoption API client — typed wrappers for every endpoint in SPEC §10.
// Every request injects X-Projects-Root from localStorage["afd:projectsRoot"].

const BASE = "/api";

function wsHeaders(extra?: Record<string, string>): Record<string, string> {
  const p = localStorage.getItem("afd:projectsRoot");
  const base: Record<string, string> = p ? { "X-Projects-Root": p } : {};
  return extra ? { ...base, ...extra } : base;
}

async function getJson<T>(path: string, extraHeaders?: Record<string, string>): Promise<T> {
  const r = await fetch(`${BASE}${path}`, { headers: wsHeaders(extraHeaders) });
  if (!r.ok) throw new Error(await errMessage(r));
  return r.json() as Promise<T>;
}

async function postJson<TRes, TBody>(
  path: string,
  body: TBody,
  extraHeaders?: Record<string, string>,
): Promise<TRes> {
  const r = await fetch(`${BASE}${path}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", ...wsHeaders(extraHeaders) },
    body: JSON.stringify(body),
  });
  if (!r.ok) throw new Error(await errMessage(r));
  return r.json() as Promise<TRes>;
}

async function errMessage(r: Response): Promise<string> {
  let body: unknown;
  try {
    body = await r.json();
  } catch {
    /* ignore */
  }
  if (body && typeof body === "object" && body !== null && "error" in body) {
    return String((body as { error: unknown }).error);
  }
  return `HTTP ${r.status}`;
}

// -- Types (from SPEC) -------------------------------------------------------

export interface ProjectSummary {
  name: string;
  description?: string;
  features: number;
  created?: string;
}

export interface FeatureInfo {
  name: string;
  created?: string;
  docCount: number;
}

export interface FileItem {
  name: string;
  path: string; // projects/-relative
  size: number;
  mtime?: string;
}

export interface GenerationEntry {
  id: string;
  docType: string;
  title?: string;
  ts: string;
  runner: string;
  model: string | null;
  promptTokens: number;
  completionTokens: number;
  totalTokens: number;
  durationMs: number;
  result: "completed" | "failed" | "stopped";
  files: string[];
}

export interface RunnerModel {
  id: string;
  label: string;
  default?: boolean;
}

export interface RunnerInfo {
  id: "copilot-bridge" | "github-copilot" | "azure-openai" | "claude" | "openai";
  name: string;
  description: string;
  available: boolean;
  mode: "llm-direct";
  models: RunnerModel[];
  modelSelectable: boolean;
  notes?: string[];
}

export interface ConfigMap {
  LLM_PROVIDER?: string;
  AZURE_OPENAI_ENDPOINT?: string;
  AZURE_OPENAI_DEPLOYMENT?: string;
  AZURE_OPENAI_API_VERSION?: string;
  AZURE_OPENAI_MAX_TOKENS?: string;
  AZURE_OPENAI_API_KEY?: string;
  ANTHROPIC_MODEL?: string;
  ANTHROPIC_MAX_TOKENS?: string;
  ANTHROPIC_API_KEY?: string;
  OPENAI_MODEL?: string;
  OPENAI_MAX_TOKENS?: string;
  OPENAI_API_KEY?: string;
  COPILOT_BRIDGE_URL?: string;
  COPILOT_BRIDGE_MODEL_FAMILY?: string;
  GITHUB_COPILOT_MODEL?: string;
  GITHUB_TOKEN?: string;
  [key: string]: string | undefined;
}

export interface ConnectionsInfo {
  adoOrganization?: string;
  adoProject?: string;
  sharePointSiteUrl?: string;
  changesetLibraryName?: string;
}

export interface TreeNode {
  name: string;
  path: string;
  type: "file" | "directory";
  size?: number;
}

export interface DocType {
  id: string;
  label: string;
  filename: string;
}

export interface RunBody {
  project: string;
  feature: string;
  docType: string;
  contextNote?: string;
  referenceFiles: string[]; // projects/-relative paths
  runner?: string;
  model?: string;
}

export interface HealthInfo {
  ok: boolean;
  provider: string;
  defaultProjectsRoot: string;
  workspaceEnv: string;
}

export interface RunDescriptor {
  runId: string;
  startedAt: string;
  runner: string;
  model: string | null;
}

export interface UploadFile {
  filename: string;
  content: string; // base64
}

export interface StatusColumn {
  key: string;
  label: string;
  filterLabel?: string;
  format: "text" | "percent";
}

export interface StatusSheet {
  id: string;
  name: string;
  columns: StatusColumn[];
  headerRows: { cells: { label: string; rowSpan: number; colSpan: number }[] }[];
  rows: { values: Record<string, string | number | null>; issues: Record<string, string> }[];
}

export interface DailyStatus {
  schemaVersion: 1;
  generatedAt: string;
  asOfDate: string;
  source: string;
  issueRowCount: number;
  warnings: string[];
  sheets: StatusSheet[];
}

export interface StatusResponse {
  report: DailyStatus | null;
  run: {
    runId: string;
    startedAt: string;
    endedAt: string | null;
    exitCode: number | null;
    lines: { kind: string; text: string }[];
  } | null;
}

// -- API object --------------------------------------------------------------

export const api = {
  dailyStatus: () => getJson<StatusResponse>("/reports/status"),
  refreshDailyStatus: () =>
    postJson<{ runId: string; startedAt: string }, Record<string, never>>("/reports/status/refresh", {}),
  // Health & config
  health: () => getJson<HealthInfo>("/health"),

  getConfig: () => getJson<{ config: ConfigMap; workspaceEnv: string }>("/config"),
  connections: () => getJson<ConnectionsInfo>("/config/connections"),
  saveConfig: (config: Partial<ConfigMap>) =>
    postJson<{ ok: boolean; message: string }, Partial<ConfigMap>>("/config", config),
  testConfig: (provider: string, settings?: Record<string, string>) =>
    postJson<{ ok: boolean; provider: string; message: string }, { provider: string; settings?: Record<string, string> }>(
      "/config/test",
      { provider, settings },
    ),

  // Runners
  runners: () => getJson<{ runners: RunnerInfo[] }>("/runners"),

  // Doc types
  docTypes: () => getJson<{ docTypes: DocType[] }>("/doc-types"),

  // Projects & features
  projects: () => getJson<{ projects: ProjectSummary[] }>("/projects"),
  createProject: (name: string, description?: string) =>
    postJson<{ ok: boolean; name: string }, { name: string; description?: string }>("/projects", {
      name,
      description,
    }),
  project: (name: string) =>
    getJson<{ name: string; description?: string; created?: string; features: string[] }>(
      `/projects/${encodeURIComponent(name)}`,
    ),
  features: (name: string) =>
    getJson<{ features: FeatureInfo[] }>(`/projects/${encodeURIComponent(name)}/features`),
  createFeature: (name: string, featureName: string) =>
    postJson<{ ok: boolean; feature: string }, { featureName: string }>(
      `/projects/${encodeURIComponent(name)}/features`,
      { featureName },
    ),

  uploadFiles: (name: string, feature: string, files: UploadFile[]) =>
    postJson<{ ok: boolean; written: string[] }, { files: UploadFile[] }>(
      `/projects/${encodeURIComponent(name)}/features/${encodeURIComponent(feature)}/upload`,
      { files },
    ),

  files: (name: string, feature: string) =>
    getJson<{ inputs: FileItem[]; generated: FileItem[] }>(
      `/projects/${encodeURIComponent(name)}/features/${encodeURIComponent(feature)}/files`,
    ),

  generations: (name: string, feature: string) =>
    getJson<{ entries: GenerationEntry[] }>(
      `/projects/${encodeURIComponent(name)}/features/${encodeURIComponent(feature)}/generations`,
    ),

  // Commands (generation)
  runCommand: (body: RunBody) => postJson<RunDescriptor, RunBody>("/commands/run", body),
  stopRun: (runId: string) =>
    postJson<{ ok: boolean }, Record<string, never>>(`/commands/${encodeURIComponent(runId)}/stop`, {}),

  // Docs (view/edit)
  docContent: (path: string) =>
    getJson<{ path: string; content: string; mime: string }>(
      `/docs/content?path=${encodeURIComponent(path)}`,
    ),
  docsTree: (root: string, recursive?: boolean) =>
    getJson<{ root: string; nodes: TreeNode[] }>(
      `/docs/tree?root=${encodeURIComponent(root)}${recursive ? "&recursive=true" : ""}`,
    ),
  saveDoc: (path: string, content: string) =>
    postJson<{ ok: boolean; path: string }, { path: string; content: string }>("/docs/save", {
      path,
      content,
    }),

  // SSE stream
  openStream(runId: string): EventSource {
    return new EventSource(`${BASE}/stream/${encodeURIComponent(runId)}`);
  },

  // ADO reports (PowerShell scripts)
  reports: () =>
    getJson<{
      scriptsDir: string;
      reports: ReportInfo[];
      files: Array<{ name: string; size: number; mtime: string }>;
    }>("/reports"),
  runReport: (reportId: string) =>
    postJson<{ runId: string; startedAt: string }, { reportId: string }>("/reports/run", { reportId }),
  reportFileUrl: (name: string) => `${BASE}/reports/files/${encodeURIComponent(name)}`,

  // Analyzers (PowerShell scripts)
  analyzers: () =>
    getJson<{
      scriptsDir: string;
      analyzers: AnalyzerInfo[];
      files: Array<{ name: string; size: number; mtime: string }>;
    }>("/analyzers"),
  runAnalyzer: (analyzerId: string, model?: string) =>
    postJson<{ runId: string; startedAt: string }, { analyzerId: string; model?: string }>("/analyzers/run", {
      analyzerId,
      model,
    }),
  analyzerFileUrl: (name: string) => `${BASE}/analyzers/files/${encodeURIComponent(name)}`,
  analyzerGenerations: () => getJson<{ entries: AnalyzerGenerationEntry[] }>("/analyzers/generations"),
};

export interface ReportInfo {
  id: string;
  label: string;
  description: string;
  script: string;
  available: boolean;
}

export interface AnalyzerInfo {
  id: string;
  label: string;
  description: string;
  script: string;
  available: boolean;
}

export interface AnalyzerGenerationEntry {
  id: string;
  title: string;
  ts: string;
  runner: string;
  model: string | null;
  promptTokens: number;
  completionTokens: number;
  totalTokens: number;
  durationMs: number;
  result: "completed" | "failed" | "stopped";
}

// Helper: convert a File to base64 (no data: prefix).
export function fileToBase64(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve((reader.result as string).split(",")[1] ?? "");
    reader.onerror = () => reject(new Error(`Failed to read file: ${file.name}`));
    reader.readAsDataURL(file);
  });
}

// Helper: slugify a display name the same way the server expects.
export function slugify(name: string): string {
  return name
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9-_]+/g, "-")
    .replace(/-+/g, "-")
    .replace(/^-+|-+$/g, "");
}
