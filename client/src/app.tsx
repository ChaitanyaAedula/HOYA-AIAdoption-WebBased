import { BrowserRouter, Navigate, Route, Routes } from "react-router-dom";
import { Layout } from "./components/layout";
import { ProjectContextProvider } from "./components/project-context";
import { Dashboard } from "./pages/dashboard";
import { ProjectHome } from "./pages/project-home";
import { FeatureWorkspace } from "./pages/feature-workspace";
import { LLMSetup } from "./pages/llm-setup";
import { Settings } from "./pages/settings";
import { Reports } from "./pages/reports";
import { Analyzers } from "./pages/analyzers";
import { Status } from "./pages/status";

export function App() {
  return (
    <ProjectContextProvider>
      <BrowserRouter>
        <Routes>
          <Route element={<Layout />}>
            <Route path="/" element={<Dashboard />} />
            <Route path="/project/:projectName" element={<ProjectHome />} />
            <Route path="/project/:projectName/:featureName" element={<FeatureWorkspace />} />
            <Route path="/settings/node" element={<Settings />} />
            <Route path="/settings/llm" element={<LLMSetup />} />
            <Route path="/analyzers" element={<Analyzers />} />
            <Route path="/reports" element={<Reports />} />
            <Route path="/status" element={<Status />} />
            <Route path="*" element={<Navigate to="/" replace />} />
          </Route>
        </Routes>
      </BrowserRouter>
    </ProjectContextProvider>
  );
}
