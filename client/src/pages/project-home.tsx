import { useEffect, useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import { api, type FeatureInfo } from "../api/client";

export function ProjectHome() {
  const { projectName = "" } = useParams();
  const navigate = useNavigate();

  const [description, setDescription] = useState<string | undefined>();
  const [features, setFeatures] = useState<FeatureInfo[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");

  const [newFeature, setNewFeature] = useState("");
  const [creating, setCreating] = useState(false);
  const [createErr, setCreateErr] = useState("");

  function load() {
    setLoading(true);
    setError("");
    Promise.all([api.project(projectName), api.features(projectName)])
      .then(([p, f]) => {
        setDescription(p.description);
        setFeatures(f.features);
      })
      .catch((e) => setError(String(e)))
      .finally(() => setLoading(false));
  }

  useEffect(() => {
    load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [projectName]);

  async function createFeature(e: React.FormEvent) {
    e.preventDefault();
    if (!newFeature.trim()) return;
    setCreating(true);
    setCreateErr("");
    try {
      const r = await api.createFeature(projectName, newFeature.trim());
      setNewFeature("");
      navigate(`/project/${encodeURIComponent(projectName)}/${encodeURIComponent(r.feature)}`);
    } catch (err) {
      setCreateErr(String(err));
    } finally {
      setCreating(false);
    }
  }

  return (
    <div className="page fade-in">
      <nav className="breadcrumb">
        <Link to="/">Dashboard</Link>
        <span className="breadcrumb-sep">/</span>
        <span className="breadcrumb-current">{projectName}</span>
      </nav>

      <div className="page-header">
        <div>
          <h1 className="page-title">{projectName}</h1>
          {description && <p className="page-subtitle">{description}</p>}
        </div>
      </div>

      <div className="card">
        <h2 className="section-title">New feature</h2>
        <form className="row" onSubmit={createFeature}>
          <input
            className="input"
            value={newFeature}
            onChange={(e) => setNewFeature(e.target.value)}
            placeholder="e.g. Customer Onboarding"
          />
          <button className="btn btn-primary" type="submit" disabled={creating || !newFeature.trim()}>
            {creating ? "Creating…" : "Create feature"}
          </button>
        </form>
        {createErr && <div className="alert alert--error" style={{ marginTop: 12 }}>{createErr}</div>}
      </div>

      <h2 className="section-title">Features</h2>
      {loading ? (
        <div className="empty-state">
          <div className="loading-spinner" />
        </div>
      ) : error ? (
        <div className="alert alert--error">{error}</div>
      ) : features.length === 0 ? (
        <div className="empty-state">
          <p className="empty-state-title">No features yet</p>
          <p className="empty-state-desc">Create a feature above to start generating documents.</p>
        </div>
      ) : (
        <div className="cards-grid">
          {features.map((f) => (
            <div
              key={f.name}
              className="card card--clickable feature-card"
              onClick={() => navigate(`/project/${encodeURIComponent(projectName)}/${encodeURIComponent(f.name)}`)}
            >
              <div className="feature-card-icon">
                <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.5">
                  <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
                  <polyline points="14 2 14 8 20 8" />
                </svg>
              </div>
              <div className="feature-card-name">{f.name}</div>
              <div className="feature-card-meta">
                <span className="badge">
                  {f.docCount} doc{f.docCount === 1 ? "" : "s"}
                </span>
              </div>
              <div className="project-card-hint">Open feature →</div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
