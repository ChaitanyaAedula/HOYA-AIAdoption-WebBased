import { createContext, useCallback, useContext, useMemo, useState } from "react";

interface Ctx {
  workspacePath: string;
  setWorkspacePath: (path: string) => void;
}

const ProjectCtx = createContext<Ctx | null>(null);

export function ProjectContextProvider({ children }: { children: React.ReactNode }) {
  const [workspacePath, setWsRaw] = useState<string>(
    () => localStorage.getItem("afd:projectsRoot") ?? "",
  );

  const setWorkspacePath = useCallback((path: string) => {
    if (path) localStorage.setItem("afd:projectsRoot", path);
    else localStorage.removeItem("afd:projectsRoot");
    setWsRaw(path);
  }, []);

  const value = useMemo(
    () => ({ workspacePath, setWorkspacePath }),
    [workspacePath, setWorkspacePath],
  );

  return <ProjectCtx.Provider value={value}>{children}</ProjectCtx.Provider>;
}

export function useProjectContext(): Ctx {
  const ctx = useContext(ProjectCtx);
  if (!ctx) throw new Error("useProjectContext must be used inside ProjectContextProvider");
  return ctx;
}
