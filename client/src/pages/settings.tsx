import { useEffect, useState } from "react";
import { api, type ConnectionsInfo } from "../api/client";
import { useProjectContext } from "../components/project-context";

export function Settings() {
  const { workspacePath, setWorkspacePath } = useProjectContext();

  const [pathDraft, setPathDraft] = useState(workspacePath);
  const [defaultRoot, setDefaultRoot] = useState("");
  const [connections, setConnections] = useState<ConnectionsInfo>({});

  useEffect(() => {
    api
      .health()
      .then((h) => setDefaultRoot(h.defaultProjectsRoot ?? ""))
      .catch(() => {});
    api
      .connections()
      .then(setConnections)
      .catch(() => {});
  }, []);

  useEffect(() => {
    setPathDraft(workspacePath);
  }, [workspacePath]);

  function saveWorkspace() {
    setWorkspacePath(pathDraft.trim());
  }

  return (
    <div className="page fade-in">
      <div className="page-header">
        <div>
          <h1 className="page-title">Settings</h1>
          <p className="page-subtitle">Manage local configuration for this node.</p>
        </div>
      </div>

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

      <div className="card col gap-16">
        <div>
          <h2 className="section-title">Connected systems</h2>
          <p className="hint">
            Read-only, for reference. These are configured in <code>server/scripts/config</code>
            (<code>ado-config.ps1</code> and <code>deployment-settings.psd1</code>), not editable here.
          </p>
        </div>
        <div className="row">
          <div className="form-group grow">
            <label className="form-label">ADO organization</label>
            <input className="input" value={connections.adoOrganization ?? ""} readOnly disabled />
          </div>
          <div className="form-group grow">
            <label className="form-label">ADO project</label>
            <input className="input" value={connections.adoProject ?? ""} readOnly disabled />
          </div>
        </div>
        <div className="row">
          <div className="form-group grow">
            <label className="form-label">SharePoint site</label>
            <input className="input" value={connections.sharePointSiteUrl ?? ""} readOnly disabled />
          </div>
          <div className="form-group grow">
            <label className="form-label">Changeset library name</label>
            <input className="input" value={connections.changesetLibraryName ?? ""} readOnly disabled />
          </div>
        </div>
      </div>
    </div>
  );
}
