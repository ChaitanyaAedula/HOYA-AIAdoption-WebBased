import { useLayoutEffect, useState } from "react";
import { BrowserRouter, Navigate, Route, Routes } from "react-router-dom";
import { Layout } from "./components/layout";
import { Dashboard } from "./pages/dashboard";
import { ProjectHome } from "./pages/project-home";
import { FeatureWorkspace } from "./pages/feature-workspace";
import { LLMSetup } from "./pages/llm-setup";
import { Settings } from "./pages/settings";
import { Reports } from "./pages/reports";
import { Analyzers } from "./pages/analyzers";
import { DeploymentStatus, Status } from "./pages/status";
import { isTheme, themeStorageKey, type Theme } from "./theme";

export function App() {
  const [themeState, setThemeState] = useState<{ theme: Theme; error: string | null }>(() => {
    try {
      const saved = localStorage.getItem(themeStorageKey);
      if (saved && !isTheme(saved)) {
        console.warn("Unknown saved theme:", saved);
      }
      return { theme: isTheme(saved) ? saved : "classic-light", error: null };
    } catch (error) {
      console.error("Unable to read the saved theme:", error);
      return { theme: "classic-light", error: "Theme preferences could not be read from this browser." };
    }
  });

  useLayoutEffect(() => {
    document.documentElement.dataset.theme = themeState.theme;
  }, [themeState.theme]);

  function changeTheme(theme: Theme) {
    try {
      localStorage.setItem(themeStorageKey, theme);
      setThemeState({ theme, error: null });
    } catch (error) {
      console.error("Unable to save the theme:", error);
      setThemeState({ theme, error: "Theme changed, but this browser could not save your preference." });
    }
  }

  return (
    <BrowserRouter>
      <Routes>
        <Route element={<Layout />}>
          <Route path="/" element={<Dashboard />} />
          <Route path="/project/:projectName" element={<ProjectHome />} />
          <Route path="/project/:projectName/:featureName" element={<FeatureWorkspace />} />
          <Route path="/settings/node" element={<Settings theme={themeState.theme} onThemeChange={changeTheme} themeError={themeState.error} />} />
          <Route path="/settings/llm" element={<LLMSetup />} />
          <Route path="/analyzers" element={<Analyzers />} />
          <Route path="/reports" element={<Reports />} />
          <Route path="/status" element={<Status />} />
          <Route path="/deployment-status" element={<DeploymentStatus />} />
          <Route path="*" element={<Navigate to="/" replace />} />
        </Route>
      </Routes>
    </BrowserRouter>
  );
}
