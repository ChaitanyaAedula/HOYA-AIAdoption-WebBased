import { useEffect, useLayoutEffect, useState } from "react";
import { NavLink, Outlet, useLocation, useNavigate } from "react-router-dom";

export function Layout() {
  const navigate = useNavigate();
  const location = useLocation();
  const isStatusPage = location.pathname === "/status" || location.pathname === "/deployment-status";
  const [sidebarCollapsed, setSidebarCollapsed] = useState(false);
  const [serverOk, setServerOk] = useState<boolean | null>(null);

  useLayoutEffect(() => {
    if (isStatusPage) setSidebarCollapsed(false);
  }, [isStatusPage]);

  useEffect(() => {
    let timer: ReturnType<typeof setTimeout>;

    async function checkHealth(): Promise<boolean> {
      try {
        const r = await fetch("/api/health", { signal: AbortSignal.timeout(4000) });
        setServerOk(r.ok);
        return r.ok;
      } catch {
        setServerOk(false);
        return false;
      }
    }

    function scheduleNext(isOk: boolean) {
      timer = setTimeout(() => {
        void checkHealth().then((ok) => scheduleNext(ok));
      }, isOk ? 30_000 : 5_000);
    }

    void checkHealth().then((ok) => scheduleNext(ok));
    return () => clearTimeout(timer);
  }, []);

  return (
    <div className={`app-shell${isStatusPage ? " app-shell--status" : ""}`}>
      <aside id="app-sidebar" className="sidebar" hidden={isStatusPage && sidebarCollapsed}>
        <button className="brand" onClick={() => navigate("/")} aria-label="Home">
          <svg
            className="brand-icon"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="2"
            strokeLinecap="round"
            strokeLinejoin="round"
          >
            <path d="M12 3l1.9 5.5L19 10l-5.1 1.5L12 17l-1.9-5.5L5 10l5.1-1.5z" />
            <path d="M19 3v3M19 18v3M21 4.5h-3M21 19.5h-3" />
          </svg>
          <span className="brand-text">HOYA-AI-Adoption</span>
        </button>

        <nav className="sidebar-nav">
          <NavLink to="/" end className={({ isActive }) => (isActive ? "nav-link active" : "nav-link")}>
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <rect x="3" y="3" width="7" height="7" />
              <rect x="14" y="3" width="7" height="7" />
              <rect x="14" y="14" width="7" height="7" />
              <rect x="3" y="14" width="7" height="7" />
            </svg>
            Dashboard
          </NavLink>
          <NavLink to="/status" className={({ isActive }) => (isActive ? "nav-link active" : "nav-link")}>
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <rect x="3" y="3" width="18" height="18" rx="2" />
              <path d="M3 9h18M3 15h18M9 3v18" />
            </svg>
            Daily Status
          </NavLink>
          <NavLink to="/analyzers" className={({ isActive }) => (isActive ? "nav-link active" : "nav-link")}>
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <circle cx="11" cy="11" r="7" />
              <line x1="21" y1="21" x2="16.65" y2="16.65" />
              <path d="M11 8v3l2 2" />
            </svg>
            Analyzers
          </NavLink>
          <NavLink to="/reports" className={({ isActive }) => (isActive ? "nav-link active" : "nav-link")}>
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" />
              <polyline points="14 2 14 8 20 8" />
              <line x1="8" y1="13" x2="16" y2="13" />
              <line x1="8" y1="17" x2="16" y2="17" />
            </svg>
            Reports
          </NavLink>
          <NavLink to="/settings/llm" className={({ isActive }) => (isActive ? "nav-link active" : "nav-link")}>
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
              <path d="M12 3l1.5 4.5L18 9l-4.5 1.5L12 15l-1.5-4.5L6 9l4.5-1.5z" />
              <path d="M19 15l.8 2.2L22 18l-2.2.8L19 21l-.8-2.2L16 18l2.2-.8z" />
              <path d="M5 15l.6 1.7L7.3 17l-1.7.6L5 19.3l-.6-1.7L2.7 17l1.7-.6z" />
            </svg>
            LLM Settings
          </NavLink>
          <NavLink to="/settings/node" className={({ isActive }) => (isActive ? "nav-link active" : "nav-link")}>
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <circle cx="12" cy="12" r="3" />
              <path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z" />
            </svg>
            Settings
          </NavLink>
        </nav>

        <div className="sidebar-footer">HOYA-AI-Adoption v1.0 — local single-user</div>
      </aside>

      <div className="app-content">
        <header className="topbar">
          {isStatusPage && (
            <button
              className="btn btn-ghost btn-sm sidebar-toggle"
              onClick={() => setSidebarCollapsed((previous) => !previous)}
              aria-controls="app-sidebar"
              aria-expanded={!sidebarCollapsed}
              aria-label={sidebarCollapsed ? "Show sidebar" : "Collapse sidebar"}
              title={sidebarCollapsed ? "Show sidebar" : "Collapse sidebar"}
            >
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
                <path d={sidebarCollapsed ? "m9 6 6 6-6 6" : "m15 6-6 6 6 6"} />
              </svg>
            </button>
          )}
          <span
            className={`health-pill${
              serverOk === null ? "" : serverOk ? " health-pill--ok" : " health-pill--err"
            }`}
            title={
              serverOk === null
                ? "Checking server…"
                : serverOk
                ? "Server is running on :8080"
                : "Server not reachable"
            }
          >
            <span
              className={`health-dot${
                serverOk === null ? " health-dot--pending" : serverOk ? " health-dot--ok" : " health-dot--err"
              }`}
            />
            {serverOk === null ? "Checking…" : serverOk ? "Server online" : "Server offline"}
          </span>
        </header>

        <main className={`app-main${isStatusPage ? " app-main--status" : ""}`}>
          <Outlet />
        </main>
      </div>
    </div>
  );
}
