import { useEffect, useRef, useState } from "react";
import { api, type AnalyzerInfo, type AnalyzerGenerationEntry } from "../api/client";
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

  async function run(analyzer: AnalyzerInfo) {
    setError("");
    setLines([]);
    setRunningId(analyzer.id);
    try {
      const d = await api.runAnalyzer(analyzer.id);
      setRunId(d.runId);
      openStream(d.runId);
    } catch (err) {
      setError(String(err));
      setRunningId(null);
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
        setLines((prev) => [...prev, { kind: "info", text: `— finished (exit ${ev.code ?? 0}) —` }]);
        done();
      } else {
        setLines((prev) => [...prev, { kind: ev.kind, text: ev.data ?? "" }]);
      }
    };
    es.onerror = done;
  }

  async function stop() {
    if (runId) await api.stopRun(runId).catch(() => {});
  }

  return (
    <div className="page fade-in">
      <div className="page-header">
        <div>
          <h1 className="page-title">Analyzers [Automation + AI]</h1>
          <p className="page-subtitle">Run AI-assisted analysis against Azure DevOps work items.</p>
        </div>
      </div>

      {error && <div className="alert alert--error">{error}</div>}

      <div className="alert alert--info">
        Uses your Azure sign-in (<code>Connect-AzAccount</code>). If no session exists, a sign-in window opens on this
        machine the first time an analyzer runs. Some analyzers may open selection or AI-processing confirmation
        windows on this machine.
      </div>

      <div className="cards-grid">
        {analyzers.map((a) => (
          <div key={a.id} className="card report-card">
            <h2 className="section-title">{a.label}</h2>
            <p className="hint report-card-description">{a.description}</p>
            {!a.available && (
              <p className="hint">
                Script not found — place <code>{a.script}</code> in <code>{scriptsDir}</code>.
              </p>
            )}
            {runningId === a.id ? (
              <button className="btn btn-danger" onClick={stop}>
                Stop
              </button>
            ) : (
              <button
                className="btn btn-primary"
                onClick={() => run(a)}
                disabled={!a.available || runningId !== null}
              >
                Generate
              </button>
            )}
          </div>
        ))}
      </div>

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
