import { useEffect, useMemo, useRef, useState } from "react";
import { Link, useParams } from "react-router-dom";
import {
  api,
  fileToBase64,
  type DocType,
  type FileItem,
  type GenerationEntry,
  type RunnerInfo,
} from "../api/client";
import { DocEditor } from "../components/doc-editor";
import { StreamOutput, type StreamLine } from "../components/stream-output";

interface TokenCounts {
  promptTokens: number;
  completionTokens: number;
  totalTokens: number;
}

export function FeatureWorkspace() {
  const { projectName = "", featureName = "" } = useParams();

  // Setup selectors
  const [docTypes, setDocTypes] = useState<DocType[]>([]);
  const [docType, setDocType] = useState<string>("");

  const [runners, setRunners] = useState<RunnerInfo[]>([]);
  const [runner, setRunner] = useState<string>("");
  const [model, setModel] = useState<string>("");

  // Files
  const [inputs, setInputs] = useState<FileItem[]>([]);
  const [generated, setGenerated] = useState<FileItem[]>([]);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [uploading, setUploading] = useState(false);
  const fileInputRef = useRef<HTMLInputElement>(null);

  // Generations
  const [generations, setGenerations] = useState<GenerationEntry[]>([]);

  // Run state
  const [lines, setLines] = useState<StreamLine[]>([]);
  const [running, setRunning] = useState(false);
  const [tokens, setTokens] = useState<TokenCounts | null>(null);
  const [runId, setRunId] = useState<string | null>(null);
  const esRef = useRef<EventSource | null>(null);

  // Doc editor
  const [openDoc, setOpenDoc] = useState<FileItem | null>(null);

  const [error, setError] = useState("");

  // -- Loaders ----------------------------------------------------------------

  function loadFiles() {
    api
      .files(projectName, featureName)
      .then((r) => {
        setInputs(r.inputs);
        setGenerated(r.generated);
      })
      .catch((e) => setError(String(e)));
  }

  function loadGenerations() {
    api
      .generations(projectName, featureName)
      .then((r) => setGenerations(r.entries))
      .catch(() => {});
  }

  useEffect(() => {
    api
      .docTypes()
      .then((r) => {
        setDocTypes(r.docTypes);
        if (r.docTypes.length) {
          setDocType(r.docTypes[0].id);
        }
      })
      .catch((e) => setError(String(e)));

    api
      .runners()
      .then((r) => {
        setRunners(r.runners);
        const first = r.runners.find((x) => x.available) ?? r.runners[0];
        if (first) {
          setRunner(first.id);
          const def = first.models.find((m) => m.default) ?? first.models[0];
          setModel(def?.id ?? "");
        }
      })
      .catch((e) => setError(String(e)));

    loadFiles();
    loadGenerations();

    return () => {
      esRef.current?.close();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [projectName, featureName]);

  const activeRunner = useMemo(() => runners.find((r) => r.id === runner), [runners, runner]);

  // When runner changes, reset the model to its default.
  useEffect(() => {
    if (!activeRunner) return;
    const def = activeRunner.models.find((m) => m.default) ?? activeRunner.models[0];
    setModel(def?.id ?? "");
  }, [activeRunner]);

  // -- File selection ---------------------------------------------------------

  const allFiles = useMemo(() => [...inputs, ...generated], [inputs, generated]);

  function toggle(path: string) {
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(path)) next.delete(path);
      else next.add(path);
      return next;
    });
  }

  function selectAll() {
    setSelected(new Set(allFiles.map((f) => f.path)));
  }

  function clearSelection() {
    setSelected(new Set());
  }

  async function onUpload(e: React.ChangeEvent<HTMLInputElement>) {
    const files = e.target.files;
    if (!files || files.length === 0) return;
    setUploading(true);
    setError("");
    try {
      const payload = await Promise.all(
        Array.from(files).map(async (f) => ({ filename: f.name, content: await fileToBase64(f) })),
      );
      await api.uploadFiles(projectName, featureName, payload);
      loadFiles();
    } catch (err) {
      setError(String(err));
    } finally {
      setUploading(false);
      if (fileInputRef.current) fileInputRef.current.value = "";
    }
  }

  // -- Generation -------------------------------------------------------------

  async function generate() {
    setError("");
    setRunning(true);
    setLines([]);
    setTokens(null);

    try {
      const desc = await api.runCommand({
        project: projectName,
        feature: featureName,
        docType,
        referenceFiles: Array.from(selected),
        runner,
        model: model || undefined,
      });
      setRunId(desc.runId);
      openStream(desc.runId);
    } catch (err) {
      setError(String(err));
      setRunning(false);
    }
  }

  function openStream(id: string) {
    esRef.current?.close();
    const es = api.openStream(id);
    esRef.current = es;

    es.onmessage = (e) => {
      let ev: { kind: StreamLine["kind"]; data?: string; code?: number | null };
      try {
        ev = JSON.parse(e.data);
      } catch {
        return;
      }
      switch (ev.kind) {
        case "stdout":
        case "stderr":
        case "info":
          setLines((prev) => [...prev, { kind: ev.kind, text: ev.data ?? "" }]);
          break;
        case "usage": {
          try {
            const u = JSON.parse(ev.data ?? "{}") as TokenCounts;
            setTokens(u);
            setLines((prev) => [
              ...prev,
              {
                kind: "usage",
                text: `tokens — in ${u.promptTokens} · out ${u.completionTokens} · total ${u.totalTokens}`,
              },
            ]);
          } catch {
            /* ignore malformed usage */
          }
          break;
        }
        case "exit":
          setLines((prev) => [
            ...prev,
            { kind: "info", text: `— run finished (exit ${ev.code ?? 0}) —` },
          ]);
          es.close();
          esRef.current = null;
          setRunning(false);
          loadFiles();
          loadGenerations();
          break;
      }
    };

    es.onerror = () => {
      // If the run already ended the server closes the stream; treat as done.
      es.close();
      esRef.current = null;
      setRunning(false);
      loadFiles();
      loadGenerations();
    };
  }

  async function stop() {
    if (!runId) return;
    try {
      await api.stopRun(runId);
    } catch {
      /* ignore */
    }
  }

  // -- Render -----------------------------------------------------------------

  return (
    <div className="page fade-in">
      <nav className="breadcrumb">
        <Link to="/">Dashboard</Link>
        <span className="breadcrumb-sep">/</span>
        <Link to={`/project/${encodeURIComponent(projectName)}`}>{projectName}</Link>
        <span className="breadcrumb-sep">/</span>
        <span className="breadcrumb-current">{featureName}</span>
      </nav>

      <div className="page-header">
        <div>
          <h1 className="page-title">{featureName}</h1>
          <p className="page-subtitle">Upload references and generate a document.</p>
        </div>
      </div>

      {error && <div className="alert alert--error">{error}</div>}

      <div className="workspace-grid">
        {/* ── Left column: setup + files ── */}
        <div className="col gap-16">
          <div className="card">
            <h2 className="section-title">Document setup</h2>

            <div className="form-group">
              <label className="form-label">Document type</label>
              <select className="input" value={docType} onChange={(e) => setDocType(e.target.value)}>
                {docTypes.map((d) => (
                  <option key={d.id} value={d.id}>
                    {d.label}
                  </option>
                ))}
              </select>
            </div>

            <div className="row">
              <div className="form-group grow">
                <label className="form-label">Runner</label>
                <select className="input" value={runner} onChange={(e) => setRunner(e.target.value)}>
                  {runners.map((r) => (
                    <option key={r.id} value={r.id}>
                      {r.name}
                      {r.available ? "" : " (not configured)"}
                    </option>
                  ))}
                </select>
              </div>
              <div className="form-group grow">
                <label className="form-label">Model</label>
                <select
                  className="input"
                  value={model}
                  onChange={(e) => setModel(e.target.value)}
                  disabled={!activeRunner?.modelSelectable}
                >
                  {activeRunner?.models.map((m) => (
                    <option key={m.id} value={m.id}>
                      {m.label}
                    </option>
                  ))}
                  {activeRunner && activeRunner.models.length === 0 && <option value="">(default)</option>}
                </select>
              </div>
            </div>
          </div>

          <div className="card">
            <div className="section-head">
              <h2 className="section-title no-margin">Reference files</h2>
              <div className="row">
                <button className="btn btn-ghost btn-sm" onClick={selectAll} disabled={allFiles.length === 0}>
                  Select all
                </button>
                <button className="btn btn-ghost btn-sm" onClick={clearSelection} disabled={selected.size === 0}>
                  Clear
                </button>
              </div>
            </div>

            <label className="upload-zone">
              <input
                ref={fileInputRef}
                type="file"
                multiple
                onChange={onUpload}
                style={{ display: "none" }}
              />
              <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                <path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4" />
                <polyline points="17 8 12 3 7 8" />
                <line x1="12" y1="3" x2="12" y2="15" />
              </svg>
              <span>{uploading ? "Uploading…" : "Upload reference files (multiple)"}</span>
            </label>

            {inputs.length > 0 && <div className="file-group-label">Inputs</div>}
            {inputs.map((f) => (
              <label key={f.path} className="file-row">
                <input type="checkbox" checked={selected.has(f.path)} onChange={() => toggle(f.path)} />
                <span className="file-name">{f.name}</span>
                <span className="file-size">{fmtSize(f.size)}</span>
              </label>
            ))}

            {generated.length > 0 && <div className="file-group-label">Generated docs</div>}
            {generated.map((f) => (
              <label key={f.path} className="file-row">
                <input type="checkbox" checked={selected.has(f.path)} onChange={() => toggle(f.path)} />
                <span className="file-name">{f.name}</span>
                <span className="file-size">{fmtSize(f.size)}</span>
              </label>
            ))}

            {allFiles.length === 0 && <p className="hint">No files yet — upload references above.</p>}
            <p className="hint">{selected.size} selected</p>
          </div>

          <div className="card">
            <div className="row">
              {!running ? (
                <button className="btn btn-primary btn-lg grow" onClick={generate} disabled={!runner}>
                  Generate
                </button>
              ) : (
                <button className="btn btn-danger btn-lg grow" onClick={stop}>
                  Stop
                </button>
              )}
            </div>
            {tokens && (
              <div className="token-counter">
                <span className="token-chip token-chip--in">↑ {tokens.promptTokens} in</span>
                <span className="token-chip token-chip--out">↓ {tokens.completionTokens} out</span>
                <span className="token-chip token-chip--total">Σ {tokens.totalTokens} total</span>
              </div>
            )}
          </div>
        </div>

        {/* ── Right column: stream + artifacts + generations ── */}
        <div className="col gap-16">
          <StreamOutput lines={lines} />

          <div className="card">
            <h2 className="section-title">Artifacts</h2>
            {generated.length === 0 ? (
              <p className="hint">No generated documents yet.</p>
            ) : (
              <div className="artifact-list">
                {generated.map((f) => (
                  <div key={f.path} className="artifact-row">
                    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                      <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
                      <polyline points="14 2 14 8 20 8" />
                    </svg>
                    <span className="artifact-name">{f.name}</span>
                    <span className="file-size">{fmtSize(f.size)}</span>
                    <button className="btn btn-ghost btn-sm" onClick={() => setOpenDoc(f)}>
                      Open
                    </button>
                  </div>
                ))}
              </div>
            )}
          </div>

          <div className="card">
            <h2 className="section-title">Generations</h2>
            {generations.length === 0 ? (
              <p className="hint">No runs recorded yet.</p>
            ) : (
              <div className="table-wrap">
                <table className="gen-table">
                  <thead>
                    <tr>
                      <th>Document</th>
                      <th>Runner / Model</th>
                      <th className="num">↑ in</th>
                      <th className="num">↓ out</th>
                      <th className="num">total</th>
                      <th>time</th>
                    </tr>
                  </thead>
                  <tbody>
                    {generations
                      .slice()
                      .reverse()
                      .map((g) => (
                        <tr key={g.id}>
                          <td>
                            {g.title || g.docType}
                            <span className={`result-tag result-tag--${g.result}`}>{g.result}</span>
                          </td>
                          <td className="mono-cell">
                            {g.runner}
                            {g.model ? ` · ${g.model}` : ""}
                          </td>
                          <td className="num">{g.promptTokens}</td>
                          <td className="num">{g.completionTokens}</td>
                          <td className="num strong">{g.totalTokens}</td>
                          <td>{fmtTime(g.ts)}</td>
                        </tr>
                      ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        </div>
      </div>

      {openDoc && (
        <DocEditor
          path={openDoc.path}
          filename={openDoc.name}
          onClose={() => setOpenDoc(null)}
          onSaved={() => loadFiles()}
        />
      )}
    </div>
  );
}

function fmtSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function fmtTime(ts: string): string {
  const d = new Date(ts);
  if (isNaN(d.getTime())) return ts;
  return d.toLocaleString();
}
