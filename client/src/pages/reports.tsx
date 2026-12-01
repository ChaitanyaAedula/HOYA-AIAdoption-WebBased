import { useEffect, useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import { api, type ReportInfo } from "../api/client";
import { StreamOutput, type StreamLine } from "../components/stream-output";

interface ReportFile {
  name: string;
  size: number;
  mtime: string;
}

export function Reports() {
  const navigate = useNavigate();
  const [reports, setReports] = useState<ReportInfo[]>([]);
  const [files, setFiles] = useState<ReportFile[]>([]);
  const [scriptsDir, setScriptsDir] = useState("");
  const [error, setError] = useState("");

  const [lines, setLines] = useState<StreamLine[]>([]);
  const [runningId, setRunningId] = useState<string | null>(null); // which report is running
  const [runId, setRunId] = useState<string | null>(null);
  const esRef = useRef<EventSource | null>(null);

  function load() {
    api
      .reports()
      .then((r) => {
        setReports(r.reports);
        setFiles(r.files);
        setScriptsDir(r.scriptsDir);
      })
      .catch((e) => setError(String(e)));
  }

  useEffect(() => {
    load();
    return () => esRef.current?.close();
  }, []);

  async function run(report: ReportInfo) {
    setError("");
    setLines([]);
    setRunningId(report.id);
    try {
      const d = await api.runReport(report.id);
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
      load(); // pick up the newly written Excel file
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
          <h1 className="page-title">Reports [Automation]</h1>
          <p className="page-subtitle">Pull data from Azure DevOps and export it to Excel and Word.</p>
        </div>
      </div>

      {error && <div className="alert alert--error">{error}</div>}

      <div className="alert alert--info">
        Uses your Azure sign-in (<code>Connect-AzAccount</code>). If no session exists, a sign-in window opens on this
        machine the first time a report runs. Release Notes also opens a pipeline selection window on this machine,
        and Test Report opens a window to pick a test plan from Azure DevOps (required) on this machine.
      </div>

      <div className="cards-grid">
        {reports.map((r) => (
          <div key={r.id} className="card report-card">
            <h2 className="section-title">{r.label}</h2>
            <p className="hint report-card-description">{r.description}</p>
            {!r.available && (
              <p className="hint">
                Script not found — place <code>{r.script}</code> in <code>{scriptsDir}</code>.
              </p>
            )}
            {runningId === r.id ? (
              <button className="btn btn-danger" onClick={stop}>
                Stop
              </button>
            ) : (
              <button
                className="btn btn-primary"
                onClick={() => run(r)}
                disabled={!r.available || runningId !== null}
              >
                Generate
              </button>
            )}
          </div>
        ))}
        <div className="card report-card">
          <h2 className="section-title">Deployment Status</h2>
          <p className="hint report-card-description">
            Track Dev changesets and their linked work items through Main and SIT, and find what is pending deployment.
          </p>
          <button className="btn btn-primary" onClick={() => navigate("/deployment-status")}>
            Open
          </button>
        </div>
      </div>

      <div className="analyzer-output-row">
        <StreamOutput lines={lines} />

        <div className="card">
          <h2 className="section-title">Generated reports</h2>
          {files.length === 0 ? (
            <p className="hint">No reports generated yet.</p>
          ) : (
            <div className="artifact-list">
              {files.map((f) => (
                <div key={f.name} className="artifact-row">
                  <span className="artifact-name">{f.name}</span>
                  <span className="file-size">{new Date(f.mtime).toLocaleString()}</span>
                  <a className="btn btn-ghost btn-sm" href={api.reportFileUrl(f.name)} download>
                    Download
                  </a>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
