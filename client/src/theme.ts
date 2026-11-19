export const themes = [
  { id: "classic-light", label: "Classic Light (default)" },
  { id: "sky-blue", label: "Sky Blue" },
  { id: "lavender", label: "Soft Lavender" },
  { id: "sage", label: "Sage Green" },
  { id: "peach", label: "Warm Peach" },
  { id: "dark-first", label: "Dark-first (original)" },
  { id: "dark", label: "Dark (high contrast)" },
  { id: "dark-teal", label: "Dark Teal" },
  { id: "dark-ocean", label: "Ocean Blue" },
  { id: "dark-emerald", label: "Emerald" },
  { id: "dark-amber", label: "Warm Amber" },
  { id: "dark-rose", label: "Rose" },
] as const;

export type Theme = (typeof themes)[number]["id"];

export const themeStorageKey = "hoya:theme";

export function isTheme(value: string | null): value is Theme {
  return themes.some((theme) => theme.id === value);
}
