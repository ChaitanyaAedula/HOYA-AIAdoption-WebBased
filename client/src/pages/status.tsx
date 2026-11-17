import { useEffect, useMemo, useRef, useState } from "react";
import { api, type StatusColumn, type StatusResponse } from "../api/client";

type ValueFilter = "all" | string[];
type TextFilterOperator = "contains" | "doesNotContain" | "beginsWith" | "doesNotBeginWith" | "endsWith" | "doesNotEndWith" | "equals" | "doesNotEqual";
type TextFilter = { operator: TextFilterOperator; value: string };

const textFilterOperators: Array<{ value: TextFilterOperator; label: string }> = [
  { value: "contains", label: "Contains" },
  { value: "doesNotContain", label: "Does not contain" },
  { value: "beginsWith", label: "Begins with" },
  { value: "doesNotBeginWith", label: "Does not begin with" },
  { value: "endsWith", label: "Ends with" },
  { value: "doesNotEndWith", label: "Does not end with" },
  { value: "equals", label: "Equals" },
  { value: "doesNotEqual", label: "Does not equal" },
];

function displayValue(value: string | number | null | undefined, column: StatusColumn): string {
  if (value === null || value === undefined || value === "") return "";
  if (column.format === "percent" && typeof value === "number") {
    return `${(value * 100).toLocaleString(undefined, { maximumFractionDigits: 2 })}%`;
  }
  return String(value);
}

function matchesTextFilter(value: string, filter: TextFilter): boolean {
  const text = value.toLocaleLowerCase();
  const term = filter.value.trim().toLocaleLowerCase();
  switch (filter.operator) {
    case "contains": return text.includes(term);
    case "doesNotContain": return !text.includes(term);
    case "beginsWith": return text.startsWith(term);
    case "doesNotBeginWith": return !text.startsWith(term);
    case "endsWith": return text.endsWith(term);
    case "doesNotEndWith": return !text.endsWith(term);
    case "equals": return text === term;
    case "doesNotEqual": return text !== term;
  }
}

export function Status() {
  const [data, setData] = useState<StatusResponse>({ report: null, run: null });
  const [activeId, setActiveId] = useState("tds");
  const [filters, setFilters] = useState<Record<string, Record<string, ValueFilter>>>({});
  const [textFilters, setTextFilters] = useState<Record<string, Record<string, TextFilter>>>({});
  const [filterColumns, setFilterColumns] = useState<Record<string, string>>({});
  const [searches, setSearches] = useState<Record<string, string>>({});
  const [expanded, setExpanded] = useState(false);
  const [filtersHidden, setFiltersHidden] = useState(false);
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);
  const [starting, setStarting] = useState(false);
  const mounted = useRef(true);
  const loadingRef = useRef(false);
  const valuesMenuRef = useRef<HTMLDetailsElement>(null);
  const sheet = data.report?.sheets.find((item) => item.id === activeId);
  const running = !!data.run && !data.run.endedAt;
  const activeFilters = filters[activeId] ?? {};
  const activeTextFilters = textFilters[activeId] ?? {};
  const search = searches[activeId] ?? "";
  const hasFilter = Object.keys(activeFilters).length > 0 ||
    Object.values(activeTextFilters).some((filter) => filter.value.trim().length > 0) || search.trim().length > 0;

  async function load() {
    if (loadingRef.current) return;
    loadingRef.current = true;
    try {
      const result = await api.dailyStatus();
      if (mounted.current) {
        setData(result);
        setError("");
      }
    } catch (err) {
      if (mounted.current) setError(String(err));
    } finally {
      loadingRef.current = false;
      if (mounted.current) setLoading(false);
    }
  }

  useEffect(() => {
    mounted.current = true;
    void load();
    return () => {
      mounted.current = false;
    };
  }, []);

  useEffect(() => {
    if (!running) return;
    const timer = setInterval(() => { void load(); }, 2500);
    return () => clearInterval(timer);
  }, [running]);

  useEffect(() => {
    if (!expanded) return;
    function exitExpanded(event: KeyboardEvent) {
      if (event.key === "Escape") setExpanded(false);
    }
    window.addEventListener("keydown", exitExpanded);
    return () => window.removeEventListener("keydown", exitExpanded);
  }, [expanded]);

  useEffect(() => {
    function closeOutside(event: PointerEvent) {
      const menu = valuesMenuRef.current;
      if (menu && event.target instanceof Node && !menu.contains(event.target)) menu.open = false;
    }
    function closeOnEscape(event: KeyboardEvent) {
      const menu = valuesMenuRef.current;
      if (event.key === "Escape" && menu?.open) {
        menu.open = false;
        menu.querySelector("summary")?.focus();
        event.preventDefault();
        event.stopPropagation();
      }
    }
    document.addEventListener("pointerdown", closeOutside);
    document.addEventListener("keydown", closeOnEscape);
    return () => {
      document.removeEventListener("pointerdown", closeOutside);
      document.removeEventListener("keydown", closeOnEscape);
    };
  }, []);

  async function refresh() {
    setStarting(true);
    setError("");
    try {
      await api.refreshDailyStatus();
      await load();
    } catch (err) {
      if (mounted.current) setError(String(err));
    } finally {
      if (mounted.current) setStarting(false);
    }
  }

  async function stop() {
    if (!data.run) return;
    try {
      await api.stopRun(data.run.runId);
      await load();
    } catch (err) { setError(String(err)); }
  }

  function setFilter(key: string, value: ValueFilter | undefined) {
    setFilters((previous) => {
      const next = { ...previous[activeId] };
      if (value === undefined || (Array.isArray(value) && value.length === 0)) delete next[key];
      else next[key] = value;
      return { ...previous, [activeId]: next };
    });
  }

  function setTextFilter(key: string, update: Partial<TextFilter>) {
    setTextFilters((previous) => {
      const next = { ...previous[activeId] };
      next[key] = {
        operator: update.operator ?? next[key]?.operator ?? "contains",
        value: update.value ?? next[key]?.value ?? "",
      };
      return { ...previous, [activeId]: next };
    });
  }

  function clearTextFilter(key: string) {
    setTextFilters((previous) => {
      const next = { ...previous[activeId] };
      delete next[key];
      return { ...previous, [activeId]: next };
    });
  }

  const selectedColumn = sheet?.columns.find((column) => column.key === filterColumns[activeId]) ?? sheet?.columns[0];
  const selectedValues = selectedColumn ? activeFilters[selectedColumn.key] : undefined;
  const selectedTextFilter = selectedColumn ? activeTextFilters[selectedColumn.key] : undefined;
  useEffect(() => {
    if (valuesMenuRef.current) valuesMenuRef.current.open = false;
  }, [activeId, selectedColumn?.key]);

  const options = useMemo(() => {
    if (!sheet || !selectedColumn) return [];
    return [...new Set(sheet.rows.map((row) => JSON.stringify(row.values[selectedColumn.key] ?? null)))]
      .sort((a, b) => String(JSON.parse(a) ?? "").localeCompare(String(JSON.parse(b) ?? ""), undefined, { numeric: true }));
  }, [sheet, selectedColumn]);
  const visibleRows = useMemo(() => {
    if (!sheet || !hasFilter) return [];
    const term = search.trim().toLocaleLowerCase();
    return sheet.rows.filter((row) =>
      Object.entries(activeFilters).every(([key, value]) => value === "all" || value.includes(JSON.stringify(row.values[key] ?? null))) &&
      Object.entries(activeTextFilters).every(([key, filter]) => {
        const column = sheet.columns.find((item) => item.key === key);
        return !filter.value.trim() || !column || matchesTextFilter(displayValue(row.values[key], column), filter);
      }) &&
      (!term || sheet.columns.some((column) => displayValue(row.values[column.key], column).toLocaleLowerCase().includes(term))),
    );
  }, [sheet, activeFilters, activeTextFilters, search, hasFilter]);
  const failed = !!data.run?.endedAt && data.run.exitCode !== 0;

  return (
    <div className={`page status-page${expanded ? " status-page--expanded" : ""}`}>
      <div className="page-header">
        <div>
          <h1 className="page-title">Daily Status [Automation]</h1>
        </div>
        <div className="status-actions">
          <span className="status-run-state" role="status">
            {loading ? "Loading..." : running || starting ? "Refresh in progress." : ""}
          </span>
          <button
            className="btn btn-ghost btn-sm"
            aria-controls="status-filters"
            aria-expanded={!filtersHidden}
            onClick={() => setFiltersHidden((previous) => !previous)}
          >
            {filtersHidden ? "Show filters" : "Hide filters"}
          </button>
          <button className="btn btn-ghost btn-sm" aria-pressed={expanded} onClick={() => setExpanded((previous) => !previous)}>
            {expanded ? "Exit expanded view" : "Expand worksheet"}
          </button>
          {running && <button className="btn btn-danger" onClick={() => void stop()}>Stop</button>}
          <button className="btn btn-primary" onClick={() => void refresh()} disabled={loading || running || starting}>
            Refresh
          </button>
        </div>
      </div>
      {error && <div className="alert alert--error" role="alert">{error}</div>}
      {failed && (
        <div className="alert alert--error" role="alert">
          Refresh failed or was stopped. {data.report ? "The previous data is unchanged." : "No data is available."}
        </div>
      )}
      {!loading && !data.report && <p className="hint">Select Refresh to load the worksheets.</p>}
      {sheet && (
        <>
          {!filtersHidden && <section id="status-filters" className="card status-filters" aria-label="Worksheet filters">
            <div className="status-filter-fields">
              <label>Search this sheet
                <input value={search} onChange={(event) => setSearches((previous) => ({ ...previous, [activeId]: event.target.value }))} placeholder="Search any cell..." />
              </label>
              <label>Filter field
                <select value={selectedColumn?.key ?? ""} onChange={(event) => setFilterColumns((previous) => ({ ...previous, [activeId]: event.target.value }))}>
                  {sheet.columns.map((column) => <option key={column.key} value={column.key}>{column.filterLabel ?? column.label}</option>)}
                </select>
              </label>
              <label>Text match
                <select
                  aria-label="Text filter operator"
                  value={selectedTextFilter?.operator ?? "contains"}
                  onChange={(event) => { if (selectedColumn) setTextFilter(selectedColumn.key, { operator: event.target.value as TextFilterOperator }); }}
                >
                  {textFilterOperators.map((operator) => <option key={operator.value} value={operator.value}>{operator.label}</option>)}
                </select>
              </label>
              <label>Text filter
                <input
                  aria-label="Text filter value"
                  value={selectedTextFilter?.value ?? ""}
                  onChange={(event) => { if (selectedColumn) setTextFilter(selectedColumn.key, { value: event.target.value }); }}
                  placeholder="Enter text..."
                />
              </label>
              <div className="status-value-filter">
                <span>Filter values</span>
                <details className="status-values-dropdown" ref={valuesMenuRef}>
                  <summary aria-label="Filter values">
                    {selectedValues === "all" ? "All values" : selectedValues?.length ? `${selectedValues.length} selected` : "Select values..."}
                  </summary>
                  <div className="status-values-menu" role="group" aria-label="Available filter values">
                    <label className="status-value-option">
                      <input
                        type="checkbox"
                        checked={selectedValues === "all"}
                        onChange={(event) => { if (selectedColumn) setFilter(selectedColumn.key, event.target.checked ? "all" : undefined); }}
                      />
                      <span>All values</span>
                    </label>
                    {options.map((option) => (
                      <label className="status-value-option" key={option}>
                        <input
                          type="checkbox"
                          checked={selectedValues === "all" || (selectedValues?.includes(option) ?? false)}
                          onChange={(event) => {
                            if (!selectedColumn) return;
                            const current = selectedValues === "all" ? options : selectedValues ?? [];
                            const next = event.target.checked ? [...current, option] : current.filter((value) => value !== option);
                            setFilter(selectedColumn.key, next.length === options.length && options.length > 0 ? "all" : next);
                          }}
                        />
                        <span>{selectedColumn ? displayValue(JSON.parse(option) as string | number | null, selectedColumn) || "(Blank)" : ""}</span>
                      </label>
                    ))}
                    <button className="btn btn-ghost btn-sm" onClick={() => { if (selectedColumn) setFilter(selectedColumn.key, undefined); }}>
                      Clear selection
                    </button>
                  </div>
                </details>
              </div>
              <button className="btn btn-ghost btn-sm" onClick={() => { if (selectedColumn) clearTextFilter(selectedColumn.key); }}>
                Clear text filter
              </button>
              <button className="btn btn-ghost btn-sm" onClick={() => {
                setFilters((previous) => ({ ...previous, [activeId]: {} }));
                setTextFilters((previous) => ({ ...previous, [activeId]: {} }));
                setSearches((previous) => ({ ...previous, [activeId]: "" }));
              }}>
                Clear filters
              </button>
            </div>
            {(Object.keys(activeFilters).length > 0 || Object.values(activeTextFilters).some((filter) => filter.value.trim().length > 0)) && (
              <div className="status-filter-chips">
                {Object.entries(activeFilters).map(([key, value]) => {
                  const column = sheet.columns.find((item) => item.key === key);
                  return column && (
                    <button className="btn btn-ghost btn-sm" key={key} onClick={() => setFilter(key, undefined)} title="Remove filter">
                      {column.filterLabel ?? column.label}: {value === "all" ? "All values" : value.length === 1
                        ? displayValue(JSON.parse(value[0]) as string | number | null, column) || "(Blank)"
                        : `${value.length} selected`} &times;
                    </button>
                  );
                })}
                {Object.entries(activeTextFilters).map(([key, filter]) => {
                  const column = sheet.columns.find((item) => item.key === key);
                  const operator = textFilterOperators.find((item) => item.value === filter.operator);
                  return column && filter.value.trim() && (
                    <button className="btn btn-ghost btn-sm" key={`text-${key}`} onClick={() => clearTextFilter(key)} title="Remove text filter">
                        {column.filterLabel ?? column.label} {operator?.label.toLocaleLowerCase()} "{filter.value}" &times;
                    </button>
                  );
                })}
              </div>
            )}
          </section>}
          <div className="status-workbook">
            <div className="status-sheet-caption">
              <h2>{sheet.name}</h2>
              {hasFilter && <span>{visibleRows.length} rows</span>}
            </div>
            <div className="status-grid-scroll" role="region" aria-label={`${sheet.name} worksheet`} tabIndex={0}>
              <table className="status-grid">
                <thead>
                  {sheet.headerRows.length ? sheet.headerRows.map((row, index) => (
                    <tr key={index}>
                      {index === 0 && <th rowSpan={sheet.headerRows.length} scope="col" className="status-row-number">#</th>}
                      {row.cells.map((cell, cellIndex) => (
                        <th key={cellIndex} rowSpan={cell.rowSpan} colSpan={cell.colSpan} scope={cell.colSpan > 1 ? "colgroup" : "col"}>
                          {cell.label}
                        </th>
                      ))}
                    </tr>
                  )) : (
                    <tr>
                      <th scope="col" className="status-row-number">#</th>
                      {sheet.columns.map((column) => <th key={column.key} scope="col">{column.label}</th>)}
                    </tr>
                  )}
                </thead>
                <tbody>
                  {visibleRows.map((row, index) => (
                    <tr key={index}>
                      <th scope="row" className="status-row-number">{index + 1}</th>
                      {sheet.columns.map((column) => {
                        const text = displayValue(row.values[column.key], column);
                        const issue = row.issues[column.key];
                        const tone = text === "Delayed" ? " status-cell--delayed" : text === "On Track" ? " status-cell--on-track" : "";
                        return (
                          <td key={column.key} className={`${issue ? "status-cell--issue" : ""}${tone}`} title={issue ?? text} tabIndex={issue ? 0 : undefined}>
                            {text || (issue ? "Needs data" : "")}
                          </td>
                        );
                      })}
                    </tr>
                  ))}
                  {!visibleRows.length && <tr><td colSpan={sheet.columns.length + 1}>
                    {hasFilter ? "No rows match the current filters." : "Apply a filter to show data."}
                  </td></tr>}
                </tbody>
              </table>
            </div>
            <div className="status-sheet-tabs" role="tablist" aria-label="Report worksheets">
              {data.report?.sheets.map((item) => (
                <button
                  key={item.id}
                  role="tab"
                  aria-selected={activeId === item.id}
                  className={activeId === item.id ? "status-sheet-tab active" : "status-sheet-tab"}
                  onClick={() => setActiveId(item.id)}
                >
                  {item.name}
                </button>
              ))}
            </div>
          </div>
        </>
      )}
    </div>
  );
}
