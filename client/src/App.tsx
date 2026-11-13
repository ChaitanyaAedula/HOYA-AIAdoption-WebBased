import { BrowserRouter, Navigate, Route, Routes } from "react-router-dom";
import { Layout } from "./components/Layout";
import { ProjectContextProvider } from "./components/ProjectContext";
import { Dashboard } from "./pages/Dashboard";
import { ProjectHome } from "./pages/ProjectHome";
import { FeatureWorkspace } from "./pages/FeatureWorkspace";
import { LLMSetup } from "./pages/LLMSetup";
import { Settings } from "./pages/Settings";
import { Reports } from "./pages/Reports";
import { Analyzers } from "./pages/Analyzers";
import { Status } from "./pages/Status";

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
