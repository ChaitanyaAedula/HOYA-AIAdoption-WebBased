import { useEffect, useState } from "react";
import { api, type ConnectionsInfo } from "../api/client";
import { isTheme, themes, type Theme } from "../theme";

interface Props {
  theme: Theme;
  onThemeChange: (theme: Theme) => void;
  themeError: string | null;
}

export function Settings({ theme, onThemeChange, themeError }: Props) {
  const [connections, setConnections] = useState<ConnectionsInfo>({});

  useEffect(() => {
    api
      .connections()
      .then(setConnections)
      .catch(() => {});
  }, []);

  return (
    <div className="page fade-in">
      <div className="page-header">
        <div>
          <h1 className="page-title">Settings</h1>
          <p className="page-subtitle">Manage local configuration for this node.</p>
        </div>
      </div>

      <div className="card">
        <h2 className="section-title">Appearance</h2>
        <div className="form-group">
          <label className="form-label" htmlFor="theme">Theme</label>
          <select
            id="theme"
            className="input"
            value={theme}
            onChange={(event) => {
              if (isTheme(event.target.value)) onThemeChange(event.target.value);
            }}
          >
            {themes.map((option) => (
              <option key={option.id} value={option.id}>{option.label}</option>
            ))}
          </select>
          <p className="hint">Changes apply immediately and are saved in this browser.</p>
          {themeError && <p className="alert alert--error" role="alert">{themeError}</p>}
        </div>
      </div>

      <div className="card col gap-16">
        <div>
          <h2 className="section-title">Connected systems</h2>
          <p className="hint">
            Read-only, for reference. These are configured in <code>server/scripts/config</code>
            (<code>ado-settings.psd1</code> and <code>deployment-settings.psd1</code>), not editable here.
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
