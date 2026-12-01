import { useEffect, useRef, useState } from "react";
import { api, fileToBase64, type AnalyzerInfo, type AnalyzerGenerationEntry, type UploadFile } from "../api/client";
import { StreamOutput, type StreamLine } from "../components/stream-output";

interface AnalyzerFile {
  name: string;
  size: number;
  mtime: string;
}

export function Analyzers() {
  const [analyzers, setAnalyzers] = useState<AnalyzerInfo[]>([]);
  const [files, setFiles] = useState<AnalyzerFile[]>([]);
  const [scriptsDir, setScriptsDir] = useState("");
  const [error, setError] = useState("");

  const [lines, setLines] = useState<StreamLine[]>([]);
  const [runningId, setRunningId] = useState<string | null>(null); // which analyzer is running
  const [runId, setRunId] = useState<string | null>(null);
  const [generations, setGenerations] = useState<AnalyzerGenerationEntry[]>([]);
  const esRef = useRef<EventSource | null>(null);
  const rfpFileRef = useRef<HTMLInputElement | null>(null);
  const [rfpUpload, setRfpUpload] = useState<UploadFile | null>(null);
  const [rfpModalOpen, setRfpModalOpen] = useState(false);
  const [rfpProgress, setRfpProgress] = useState({
    processed: 0,
    total: 0,
    percent: 0,
    label: "Preparing workbook",
  });

  function load() {
    api
      .analyzers()
      .then((r) => {
        setAnalyzers(r.analyzers);
        setFiles(r.files);
        setScriptsDir(r.scriptsDir);
      })
      .catch((e) => setError(String(e)));
  }

  function loadGenerations() {
    api
      .analyzerGenerations()
      .then((r) => setGenerations(r.entries))
      .catch(() => {});
  }

  useEffect(() => {
    load();
    loadGenerations();
    return () => esRef.current?.close();
  }, []);

  async function run(analyzer: AnalyzerInfo, file?: UploadFile) {
    setError("");
    setLines([]);
    if (analyzer.id === "rfp-requirement-analyzer") {
      setRfpProgress({ processed: 0, total: 0, percent: 0, label: "Preparing workbook" });
    }
    setRunningId(analyzer.id);
    try {
      const d = await api.runAnalyzer(analyzer.id, undefined, file);
      setRfpUpload(null);
      setRfpModalOpen(false);
      setRunId(d.runId);
      openStream(d.runId);
    } catch (err) {
      setError(String(err));
      setRunningId(null);
    }
  }

  async function selectRfp(file: File | undefined) {
    if (!file) return;
    setError("");
    setRfpUpload(null);
    if (!/\.xlsx$/i.test(file.name) || file.size > 10 * 1024 * 1024) {
      setError("Select an Excel .xlsx RFP Requirement Document (maximum 10 MB).");
      return;
    }
    try {
      setRfpUpload({ filename: file.name, content: await fileToBase64(file) });
    } catch (err) {
      setError(String(err));
    }
  }

  function openStream(id: string) {
    esRef.current?.close();
    const es = api.openStream(id);
    esRef.current = es;

    function done() {
      es.close();
      esRef.current = null;
      setRunningId(null);
      load(); // pick up any newly written analysis file
      // The server appends to the generations log asynchronously right as the run closes, so a
      // short delay avoids a race where this refresh beats that write to disk.
      setTimeout(loadGenerations, 500);
    }

    es.onmessage = (e) => {
      let ev: { kind: StreamLine["kind"]; data?: string; code?: number | null };
      try {
        ev = JSON.parse(e.data);
      } catch {
        return;
      }
      if (ev.kind === "exit") {
        setRfpProgress((current) => ({ ...current, percent: ev.code == null ? current.percent : 100, label: ev.code == null ? "Stopped" : "Workbook complete" }));
        setLines((prev) => [...prev, { kind: "info", text: ev.code == null ? "— stopped —" : `— finished (exit ${ev.code}) —` }]);
        done();
      } else {
        if (ev.data?.startsWith("RFP_PROGRESS|")) {
          const [, processed, total, percent, ...labelParts] = ev.data.split("|");
          setRfpProgress({
            processed: Number(processed),
            total: Number(total),
            percent: Number(percent),
            label: labelParts.join("|") || "Processing requirements",
          });
        } else {
          setLines((prev) => [...prev, { kind: ev.kind, text: ev.data ?? "" }]);
        }
      }
    };
    es.onerror = () => {
      setError("The live connection was lost. The analyzer may still be running; refresh to check generated analyses.");
      done();
    };
  }

  async function stop() {
    if (runId) await api.stopRun(runId).catch((err) => setError(String(err)));
  }

  return (
    <div className="page fade-in">
      <div className="page-header">
        <div>
          <h1 className="page-title">Analyzers [Automation + AI]</h1>
          <p className="page-subtitle">Analyse RFP Excel requirements or Azure DevOps work items.</p>
        </div>
      </div>

      {error && <div className="alert alert--error">{error}</div>}

      <div className="alert alert--info">
        Azure DevOps analyzers use your Azure sign-in (<code>Connect-AzAccount</code>). If no session exists, a sign-in window opens on this
        machine the first time an analyzer runs. Some analyzers may open selection or AI-processing confirmation
        windows on this machine. The RFP analyzer uses an uploaded workbook and Copilot Bridge; no Azure DevOps sign-in is needed.
      </div>

      {runningId === "rfp-requirement-analyzer" && (
        <div className="rfp-progress-card" aria-live="polite">
          <div className="rfp-progress-heading">
            <div>
              <strong>Overall Progress</strong>
              <span className="rfp-progress-percent">{rfpProgress.percent}%</span>
            </div>
            <span className="rfp-progress-label">
              {rfpProgress.total
                ? `${rfpProgress.processed}/${rfpProgress.total} requirements`
                : "Preparing workbook"}
            </span>
          </div>
          <div
            className="rfp-progress-track"
            role="progressbar"
            aria-label="RFP requirement analysis progress"
            aria-valuemin={0}
            aria-valuemax={100}
            aria-valuenow={rfpProgress.percent}
          >
            <div className="rfp-progress-fill" style={{ width: `${rfpProgress.percent}%` }} />
          </div>
          <div className="rfp-progress-detail">{rfpProgress.label}</div>
        </div>
      )}

      <input
        ref={rfpFileRef}
        type="file"
        accept=".xlsx,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        aria-label="RFP Requirement Document (only Excel .xlsx is allowed)"
        hidden
        onChange={(e) => {
          void selectRfp(e.target.files?.[0]);
          e.target.value = "";
        }}
      />

      <div className="cards-grid">
        {analyzers.map((a) => (
          <div key={a.id} className="card report-card">
            <h2 className="section-title">{a.label}</h2>
            <p className="hint report-card-description" style={{ whiteSpace: "pre-line" }}>{a.description}</p>
            {a.id === "rfp-requirement-analyzer" && (
              <p>
                <a className="btn btn-ghost btn-sm" href={api.rfpSampleUrl()} download>Download sample Excel</a>
              </p>
            )}
            {!a.available && (
              <p className="hint">
                {a.id === "rfp-requirement-analyzer"
                  ? "The RFP prompt or sample workbook is missing from the server installation."
                  : <>Script not found — place <code>{a.script}</code> in <code>{scriptsDir}</code>.</>}
              </p>
            )}
            {runningId === a.id ? (
              <button className="btn btn-danger" onClick={stop}>
                Stop
              </button>
            ) : (
              <button
                className="btn btn-primary"
                onClick={() => {
                  if (a.id === "rfp-requirement-analyzer") {
                    setRfpUpload(null);
                    setRfpModalOpen(true);
                  } else {
                    void run(a);
                  }
                }}
                disabled={!a.available || runningId !== null}
              >
                Generate
              </button>
            )}
          </div>
        ))}
      </div>

      {rfpModalOpen && (
        <div
          className="modal-overlay"
          role="presentation"
          onMouseDown={(e) => {
            if (e.target === e.currentTarget) {
              setRfpModalOpen(false);
              setRfpUpload(null);
            }
          }}
        >
          <div
            className="modal rfp-upload-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="rfp-upload-title"
            aria-describedby="rfp-upload-description"
          >
            <div className="modal-header">
              <h2 id="rfp-upload-title" className="section-title">RFP Requirement Analyzer</h2>
              <button
                type="button"
                className="btn btn-ghost btn-sm"
                aria-label="Close"
                onClick={() => {
                  setRfpModalOpen(false);
                  setRfpUpload(null);
                }}
              >
                Close
              </button>
            </div>
            <div className="rfp-upload-body">
              <p id="rfp-upload-description" className="hint">
                Select a completed RFP workbook. Only Excel <strong>.xlsx</strong> files are allowed.
              </p>
              <div className="rfp-file-row">
                {rfpUpload ? (
                  <div className="rfp-selected-file" aria-live="polite">
                    <strong>Selected:</strong> {rfpUpload.filename}
                  </div>
                ) : (
                  <div className="rfp-selected-file rfp-selected-file--empty">No Excel file selected</div>
                )}
                <button
                  type="button"
                  className="btn btn-primary rfp-browse-button"
                  onClick={() => rfpFileRef.current?.click()}
                  disabled={runningId !== null}
                >
                  Browse
                </button>
              </div>
              <p className="hint rfp-consent">
                Clicking OK sends workbook requirement data to Copilot Bridge and its AI provider.
                Workbook processing is automated; AI usage is recorded in Generations.
              </p>
            </div>
            <div className="rfp-upload-actions">
              <button
                type="button"
                className="btn btn-ghost"
                onClick={() => {
                  setRfpModalOpen(false);
                  setRfpUpload(null);
                }}
              >
                Cancel
              </button>
              <button
                type="button"
                className="btn btn-primary"
                disabled={!rfpUpload || runningId !== null}
                onClick={() => {
                  const analyzer = analyzers.find((a) => a.id === "rfp-requirement-analyzer");
                  if (analyzer && rfpUpload) void run(analyzer, rfpUpload);
                }}
              >
                OK
              </button>
            </div>
          </div>
        </div>
      )}

      <div className="analyzer-output-row">
        <StreamOutput lines={lines} />

        <div className="card">
          <h2 className="section-title">Generated analyses</h2>
          {files.length === 0 ? (
            <p className="hint">No analyses generated yet.</p>
          ) : (
            <div className="artifact-list">
              {files.map((f) => (
                <div key={f.name} className="artifact-row">
                  <span className="artifact-name">{f.name}</span>
                  <span className="file-size">{new Date(f.mtime).toLocaleString()}</span>
                  <a className="btn btn-ghost btn-sm" href={api.analyzerFileUrl(f.name)} download>
                    Download
                  </a>
                </div>
              ))}
            </div>
          )}
        </div>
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
                        {g.title}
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
  );
}

function fmtTime(ts: string): string {
  const d = new Date(ts);
  if (isNaN(d.getTime())) return ts;
  return d.toLocaleString();
}
