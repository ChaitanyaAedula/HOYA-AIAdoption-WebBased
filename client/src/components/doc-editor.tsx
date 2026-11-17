import { useEffect, useState } from "react";
import { api } from "../api/client";
import { MarkdownView } from "./markdown-view";

interface Props {
  path: string; // projects/-relative
  filename: string;
  onClose: () => void;
  onSaved?: () => void;
}

export function DocEditor({ path, filename, onClose, onSaved }: Props) {
  const [mode, setMode] = useState<"view" | "edit">("view");
  const [content, setContent] = useState("");
  const [original, setOriginal] = useState("");
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");

  const dirty = content !== original;

  useEffect(() => {
    let cancelled = false;
    setLoading(true);
    setError("");
    api
      .docContent(path)
      .then((r) => {
        if (cancelled) return;
        setContent(r.content);
        setOriginal(r.content);
      })
      .catch((e) => !cancelled && setError(String(e)))
      .finally(() => !cancelled && setLoading(false));
    return () => {
      cancelled = true;
    };
  }, [path]);

  async function save() {
    setSaving(true);
    setError("");
    try {
      await api.saveDoc(path, content);
      setOriginal(content);
      onSaved?.();
    } catch (e) {
      setError(String(e));
    } finally {
      setSaving(false);
    }
  }

  return (
    <div className="modal-overlay" onClick={(e) => e.target === e.currentTarget && onClose()}>
      <div className="modal doc-editor">
        <div className="modal-header">
          <div className="doc-editor-title">
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
              <polyline points="14 2 14 8 20 8" />
            </svg>
            <span>{filename}</span>
            {dirty && <span className="dirty-dot" title="Unsaved changes" />}
          </div>
          <div className="row">
            <div className="toggle">
              <button
                className={`toggle-btn${mode === "view" ? " toggle-btn--active" : ""}`}
                onClick={() => setMode("view")}
              >
                View
              </button>
              <button
                className={`toggle-btn${mode === "edit" ? " toggle-btn--active" : ""}`}
                onClick={() => setMode("edit")}
              >
                Edit
              </button>
            </div>
            <button className="btn btn-primary" onClick={save} disabled={saving || !dirty}>
              {saving ? "Saving…" : "Save"}
            </button>
            <button className="btn-icon" onClick={onClose} aria-label="Close">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                <line x1="18" y1="6" x2="6" y2="18" />
                <line x1="6" y1="6" x2="18" y2="18" />
              </svg>
            </button>
          </div>
        </div>

        {error && <div className="alert alert--error">{error}</div>}

        <div className="doc-editor-body">
          {loading ? (
            <div className="empty-state">
              <div className="loading-spinner" />
            </div>
          ) : mode === "view" ? (
            <MarkdownView source={content} />
          ) : (
            <textarea
              className="doc-editor-textarea"
              value={content}
              onChange={(e) => setContent(e.target.value)}
              spellCheck={false}
            />
          )}
        </div>
      </div>
    </div>
  );
}
