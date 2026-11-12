import { useEffect, useState } from "react";
import { useNavigate } from "react-router-dom";
import { api, type ProjectSummary } from "../api/client";
import { useProjectContext } from "../components/ProjectContext";

export function Dashboard() {
  const navigate = useNavigate();
  const { workspacePath, setWorkspacePath } = useProjectContext();

  const [pathDraft, setPathDraft] = useState(workspacePath);
  const [defaultRoot, setDefaultRoot] = useState("");
  const [projects, setProjects] = useState<ProjectSummary[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");

  // New-project form
  const [newName, setNewName] = useState("");
  const [newDesc, setNewDesc] = useState("");
  const [creating, setCreating] = useState(false);
  const [createErr, setCreateErr] = useState("");

  useEffect(() => {
    api
      .health()
      .then((h) => setDefaultRoot(h.defaultProjectsRoot ?? ""))
      .catch(() => {});
  }, []);

  useEffect(() => {
    setPathDraft(workspacePath);
  }, [workspacePath]);

  function loadProjects() {
    setLoading(true);
    setError("");
    api
      .projects()
      .then((r) => setProjects(r.projects))
      .catch((e) => setError(String(e)))
      .finally(() => setLoading(false));
  }

  useEffect(() => {
    loadProjects();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [workspacePath]);

  function saveWorkspace() {
    setWorkspacePath(pathDraft.trim());
  }

  async function createProject(e: React.FormEvent) {
    e.preventDefault();
    if (!newName.trim()) return;
    setCreating(true);
    setCreateErr("");
    try {
      const r = await api.createProject(newName.trim(), newDesc.trim() || undefined);
      setNewName("");
      setNewDesc("");
      loadProjects();
      navigate(`/project/${encodeURIComponent(r.name)}`);
    } catch (err) {
      setCreateErr(String(err));
    } finally {
      setCreating(false);
    }
  }

  return (
    <div className="page fade-in">
      <div className="page-header">
        <div>
          <h1 className="page-title">Dashboard</h1>
          <p className="page-subtitle">Generate design documents from reference files and context.</p>
        </div>
      </div>

      {/* Workspace path banner */}
      <div className="card workspace-banner">
        <label className="form-label">Projects folder</label>
        <div className="row">
          <input
            className="input"
            value={pathDraft}
            onChange={(e) => setPathDraft(e.target.value)}
            onKeyDown={(e) => e.key === "Enter" && saveWorkspace()}
            placeholder={defaultRoot ? `Default: ${defaultRoot}` : "e.g. C:\\Users\\you\\projects"}
            spellCheck={false}
          />
          <button className="btn btn-primary" onClick={saveWorkspace}>
            Save
          </button>
          {defaultRoot && (
            <button className="btn btn-ghost" onClick={() => setPathDraft(defaultRoot)} title="Use server default">
              Use default
            </button>
          )}
        </div>
        <p className="hint">
          Stored locally and sent as <code>X-Projects-Root</code> on every request.
          {defaultRoot && (
            <>
              {" "}
              Server default: <code>{defaultRoot}</code>
            </>
          )}
        </p>
      </div>

      {/* New project */}
      <div className="card">
        <h2 className="section-title">New project</h2>
        <form className="col gap-12" onSubmit={createProject}>
          <div className="form-group">
            <label className="form-label">Name</label>
            <input
              className="input"
              value={newName}
              onChange={(e) => setNewName(e.target.value)}
              placeholder="e.g. Acme CRM Rollout"
            />
          </div>
          <div className="form-group">
            <label className="form-label">Description (optional)</label>
            <input
              className="input"
              value={newDesc}
              onChange={(e) => setNewDesc(e.target.value)}
              placeholder="Short description"
            />
          </div>
          {createErr && <div className="alert alert--error">{createErr}</div>}
          <div>
            <button className="btn btn-primary" type="submit" disabled={creating || !newName.trim()}>
              {creating ? "Creating…" : "Create project"}
            </button>
          </div>
        </form>
      </div>

      {/* Projects grid */}
      <h2 className="section-title">Projects</h2>
      {loading ? (
        <div className="empty-state">
          <div className="loading-spinner" />
        </div>
      ) : error ? (
        <div className="alert alert--error">{error}</div>
      ) : projects.length === 0 ? (
        <div className="empty-state">
          <p className="empty-state-title">No projects yet</p>
          <p className="empty-state-desc">Create your first project above to get started.</p>
        </div>
      ) : (
        <div className="cards-grid">
          {projects.map((p) => (
            <div
              key={p.name}
              className="card card--clickable project-card"
              onClick={() => navigate(`/project/${encodeURIComponent(p.name)}`)}
            >
              <div className="project-card-icon">
                <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.5">
                  <path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z" />
                </svg>
              </div>
              <div className="project-card-name">{p.name}</div>
              {p.description && <div className="project-card-desc">{p.description}</div>}
              <div className="project-card-meta">
                <span className="badge">
                  {p.features} feature{p.features === 1 ? "" : "s"}
                </span>
              </div>
              <div className="project-card-hint">Open project →</div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
