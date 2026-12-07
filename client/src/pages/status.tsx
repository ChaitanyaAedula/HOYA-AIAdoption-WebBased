import { useEffect, useMemo, useRef, useState } from "react";
import { api, type StatusColumn, type StatusResponse } from "../api/client";

type ValueFilter = "all" | string[];
type TextFilterOperator = "contains" | "doesNotContain" | "beginsWith" | "doesNotBeginWith" | "endsWith" | "doesNotEndWith" | "equals" | "doesNotEqual"
  | "lessThan" | "onOrBefore" | "greaterThan" | "onOrAfter" | "equalTo" | "between" | "isEmpty" | "isNotEmpty"
  | "last7Days" | "last30Days" | "thisWeek" | "thisMonth";
type TextFilter = { operator: TextFilterOperator; value: string; value2?: string };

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
const dateFilterOperators: Array<{ value: TextFilterOperator; label: string }> = [
  { value: "lessThan", label: "Less than" },
  { value: "onOrBefore", label: "On or before" },
  { value: "greaterThan", label: "Greater than" },
  { value: "onOrAfter", label: "On or after" },
  { value: "equalTo", label: "Equal to" },
  { value: "between", label: "Between" },
  { value: "isEmpty", label: "Is empty" },
  { value: "isNotEmpty", label: "Is not empty" },
  { value: "last7Days", label: "Last 7 days" },
  { value: "last30Days", label: "Last 30 days" },
  { value: "thisWeek", label: "This week" },
  { value: "thisMonth", label: "This month" },
];
const operatorsWithoutInput: TextFilterOperator[] = ["isEmpty", "isNotEmpty", "last7Days", "last30Days", "thisWeek", "thisMonth"];

function isFilterActive(filter: TextFilter): boolean {
  if (operatorsWithoutInput.includes(filter.operator)) return true;
  if (filter.operator === "between") return filter.value.trim().length > 0 && (filter.value2 ?? "").trim().length > 0;
  return filter.value.trim().length > 0;
}

function describeFilter(filter: TextFilter): string {
  const label = [...textFilterOperators, ...dateFilterOperators].find((item) => item.value === filter.operator)?.label.toLocaleLowerCase() ?? "";
  if (operatorsWithoutInput.includes(filter.operator)) return label;
  if (filter.operator === "between") return `${label} ${filter.value} and ${filter.value2}`;
  return `${label} "${filter.value}"`;
}

// Dates are compared in Singapore time, matching the report timestamps.
const singaporeToday = () => new Date().toLocaleDateString("en-CA", { timeZone: "Asia/Singapore" });
function addDays(isoDate: string, days: number): string {
  const date = new Date(`${isoDate}T00:00:00Z`);
  date.setUTCDate(date.getUTCDate() + days);
  return date.toISOString().slice(0, 10);
}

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
  const today = singaporeToday();
  switch (filter.operator) {
    case "contains": return text.includes(term);
    case "doesNotContain": return !text.includes(term);
    case "beginsWith": return text.startsWith(term);
    case "doesNotBeginWith": return !text.startsWith(term);
    case "endsWith": return text.endsWith(term);
    case "doesNotEndWith": return !text.endsWith(term);
    case "equals": return text === term;
    case "doesNotEqual": return text !== term;
    // Dates are yyyy-MM-dd strings, so string comparison is chronological; blank dates never match a date comparison.
    case "lessThan": return text !== "" && text < term;
    case "onOrBefore": return text !== "" && text <= term;
    case "greaterThan": return text !== "" && text > term;
    case "onOrAfter": return text !== "" && text >= term;
    case "equalTo": return text === term;
    case "between": {
      const other = (filter.value2 ?? "").trim();
      const [from, to] = term <= other ? [term, other] : [other, term];
      return text !== "" && text >= from && text <= to;
    }
    case "isEmpty": return text === "";
    case "isNotEmpty": return text !== "";
    case "last7Days": return text !== "" && text >= addDays(today, -6) && text <= today;
    case "last30Days": return text !== "" && text >= addDays(today, -29) && text <= today;
    case "thisWeek": {
      const start = addDays(today, -((new Date(`${today}T00:00:00Z`).getUTCDay() + 6) % 7));
      return text !== "" && text >= start && text <= addDays(start, 6);
    }
    case "thisMonth": return text !== "" && text.startsWith(today.slice(0, 7));
  }
}

// The first two data columns stay in view next to the row number while scrolling sideways.
const frozenClass = (index: number) => (index < 2 ? `status-frozen status-frozen-${index + 1}` : undefined);

type QuickOption = { id: string; label: string; test: (values: Record<string, string | number | null>) => boolean };
type StatusViewProps = {
  title: string;
  initialSheetId: string;
  load: () => Promise<StatusResponse>;
  startRefresh: () => Promise<unknown>;
  // Single-select preset; choosing an option shows rows even without other filters.
  quickFilter?: { label: string; options: QuickOption[]; sitStateFilter?: string[] };
  // Value filters applied on open, keyed by sheet id then column key.
  initialFilters?: Record<string, Record<string, string[]>>;
};

const SHOW_ALL = "show-all";
const deploymentQuickFilter = {
  label: "Deployment",
  // State values preset only while "Pending for SIT deployment" is selected.
  sitStateFilter: [JSON.stringify("Done"), JSON.stringify("Ready For SIT Deployment")],
  options: [
    { id: SHOW_ALL, label: "Show all", test: () => true },
    { id: "pending-main", label: "Pending for FUT deployment", test: (values) => values.main === "Not deployed" || values.partialMain === "Yes" },
    // Bug/state restrictions are preset as editable value filters (see initialFilters), not part of this rule.
    { id: "pending-sit", label: "Pending for SIT deployment", test: (values) => values.sit === "Not deployed" || values.partialSit === "Yes" },
  ],
} satisfies StatusViewProps["quickFilter"];

export function Status() {
  return <StatusView title="Daily Status [Automation]" initialSheetId="tds" load={api.dailyStatus} startRefresh={api.refreshDailyStatus} />;
}

export function DeploymentStatus() {
  return (
    <StatusView
      title="Deployment Status [Automation]"
      initialSheetId="deployment"
      initialFilters={{ deployment: { type: [JSON.stringify("Bug")], state: deploymentQuickFilter.sitStateFilter } }}
      load={api.deploymentStatus}
      startRefresh={api.refreshDeploymentStatus}
      quickFilter={deploymentQuickFilter}
    />
  );
}

function StatusView({ title, initialSheetId, load: loadReport, startRefresh, quickFilter, initialFilters }: StatusViewProps) {
  const [data, setData] = useState<StatusResponse>({ report: null, run: null });
  const [activeId, setActiveId] = useState(initialSheetId);
  const [quickSelected, setQuickSelected] = useState("pending-sit");
  const [filters, setFilters] = useState<Record<string, Record<string, ValueFilter>>>(initialFilters ?? {});
  const [textFilters, setTextFilters] = useState<Record<string, Record<string, TextFilter>>>({});
  const [filterColumns, setFilterColumns] = useState<Record<string, string>>({});
  const [searches, setSearches] = useState<Record<string, string>>({});
  const [expanded, setExpanded] = useState(false);
  const [filtersHidden, setFiltersHidden] = useState(false);
  const [hiddenColumns, setHiddenColumns] =   useState<string[]>(["areaPath", "buildStatus"]);
  const [error, setError] = useState("");
  const [loading, setLoading] = useState(true);
  const [starting, setStarting] = useState(false);
  const [doneNotice, setDoneNotice] = useState("");
  const wasRunning = useRef(false);
  const mounted = useRef(true);
  const loadingRef = useRef(false);
  const valuesMenuRef = useRef<HTMLDetailsElement>(null);
  const sheet = data.report?.sheets.find((item) => item.id === activeId);
  const hiddenLabels = new Set((sheet?.columns ?? []).filter((column) => hiddenColumns.includes(column.key)).map((column) => column.label));
  const running = !!data.run && !data.run.endedAt;
  const activeFilters = filters[activeId] ?? {};
  const activeTextFilters = textFilters[activeId] ?? {};
  const search = searches[activeId] ?? "";
  const hasFilter = Object.keys(activeFilters).length > 0 ||
    Object.values(activeTextFilters).some(isFilterActive) || search.trim().length > 0 ||
    quickSelected !== "";

  async function load() {
    if (loadingRef.current) return;
    loadingRef.current = true;
    try {
      const result = await loadReport();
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
      await startRefresh();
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
        value2: update.value2 ?? next[key]?.value2 ?? "",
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
  const isDateColumn = selectedColumn?.format === "date";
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
    const quickOption = quickFilter?.options.find((option) => option.id === quickSelected);
    return sheet.rows.filter((row) =>
      (!quickOption || quickOption.test(row.values)) &&
      Object.entries(activeFilters).every(([key, value]) => value === "all" || value.includes(JSON.stringify(row.values[key] ?? null))) &&
      Object.entries(activeTextFilters).every(([key, filter]) => {
        const column = sheet.columns.find((item) => item.key === key);
        return !isFilterActive(filter) || !column || matchesTextFilter(displayValue(row.values[key], column), filter);
      }) &&
      (!term || sheet.columns.some((column) => displayValue(row.values[column.key], column).toLocaleLowerCase().includes(term))),
    );
  }, [sheet, activeFilters, activeTextFilters, search, hasFilter, quickFilter, quickSelected]);
  const failed = !!data.run?.endedAt && data.run.exitCode !== 0;

  useEffect(() => {
    if (wasRunning.current && !running && data.run?.endedAt && data.run.exitCode === 0) {
      const seconds = Math.max(0, Math.round((Date.parse(data.run.endedAt) - Date.parse(data.run.startedAt)) / 1000));
      const took = seconds >= 60 ? `${Math.floor(seconds / 60)} min ${seconds % 60} sec` : `${seconds} sec`;
      setDoneNotice(`Refresh completed at ${new Date(data.run.endedAt).toLocaleTimeString()} (took ${took}).`);
    }
    if (running) setDoneNotice("");
    wasRunning.current = running;
  }, [running, data.run]);
  return (
    <div className={`page status-page${expanded ? " status-page--expanded" : ""}`}>
      <div className="page-header">
        <div>
          <h1 className="page-title">{title}</h1>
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
      {doneNotice && (
        <div className="alert" role="status" style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <span>{doneNotice}</span>
          <button className="btn btn-ghost btn-sm" onClick={() => setDoneNotice("")} aria-label="Close message">&times;</button>
        </div>
      )}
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
              {quickFilter && (
                <label>{quickFilter.label}
                  <select value={quickSelected} onChange={(event) => {
                    const id = event.target.value;
                    setQuickSelected(id);
                    if (quickFilter?.sitStateFilter) {
                      setFilter("state", id === "pending-sit" ? quickFilter.sitStateFilter : undefined);
                    }
                  }}>
                    <option value="">Select...</option>
                    {quickFilter.options.map((option) => <option key={option.id} value={option.id}>{option.label}</option>)}
                  </select>
                </label>
              )}
              <label>Search this sheet
                <input value={search} onChange={(event) => setSearches((previous) => ({ ...previous, [activeId]: event.target.value }))} placeholder="Search any cell..." />
              </label>
              <label>Filter field
                <select value={selectedColumn?.key ?? ""} onChange={(event) => setFilterColumns((previous) => ({ ...previous, [activeId]: event.target.value }))}>
                  {sheet.columns.map((column) => <option key={column.key} value={column.key}>{column.filterLabel ?? column.label}</option>)}
                </select>
              </label>
              <label>{isDateColumn ? "Date match" : "Text match"}
                <select
                  aria-label={isDateColumn ? "Date filter operator" : "Text filter operator"}
                  value={selectedTextFilter?.operator ?? (isDateColumn ? "equalTo" : "contains")}
                  onChange={(event) => { if (selectedColumn) setTextFilter(selectedColumn.key, { operator: event.target.value as TextFilterOperator }); }}
                >
                  {(isDateColumn ? dateFilterOperators : textFilterOperators).map((operator) => <option key={operator.value} value={operator.value}>{operator.label}</option>)}
                </select>
              </label>
              {!(isDateColumn && operatorsWithoutInput.includes(selectedTextFilter?.operator ?? "equalTo")) && (
                <label>{isDateColumn ? (selectedTextFilter?.operator === "between" ? "From" : "Date filter") : "Text filter"}
                  <input
                    type={isDateColumn ? "date" : "text"}
                    aria-label={isDateColumn ? "Date filter value" : "Text filter value"}
                    value={selectedTextFilter?.value ?? ""}
                    onChange={(event) => {
                      if (!selectedColumn) return;
                      setTextFilter(selectedColumn.key, isDateColumn && !selectedTextFilter
                        ? { operator: "equalTo", value: event.target.value }
                        : { value: event.target.value });
                    }}
                    placeholder="Enter text..."
                  />
                </label>
              )}
              {isDateColumn && selectedTextFilter?.operator === "between" && (
                <label>To
                  <input
                    type="date"
                    aria-label="Date filter end value"
                    value={selectedTextFilter.value2 ?? ""}
                    onChange={(event) => { if (selectedColumn) setTextFilter(selectedColumn.key, { value2: event.target.value }); }}
                  />
                </label>
              )}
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
                setQuickSelected("");
              }}>
                Clear filters
              </button>
            </div>
            {(Object.keys(activeFilters).length > 0 || Object.values(activeTextFilters).some(isFilterActive)) && (
              <div className="status-filter-chips">
                {Object.entries(activeFilters).map(([key, value]) => {
                  const column = sheet.columns.find((item) => item.key === key);
                  return column && (
                    <span className="status-filter-chip" key={key}>
                      <button
                        className="btn btn-ghost btn-sm"
                        title="Edit selected values"
                        onClick={() => {
                          setFilterColumns((previous) => ({ ...previous, [activeId]: key }));
                          setTimeout(() => { if (valuesMenuRef.current) valuesMenuRef.current.open = true; }, 0);
                        }}
                      >
                        {column.filterLabel ?? column.label}: {value === "all" ? "All values" : value.length === 1
                          ? displayValue(JSON.parse(value[0]) as string | number | null, column) || "(Blank)"
                          : `${value.length} selected`}
                      </button>
                      <button className="btn btn-ghost btn-sm" onClick={() => setFilter(key, undefined)} title="Remove filter" aria-label="Remove filter">&times;</button>
                    </span>
                  );
                })}
                {Object.entries(activeTextFilters).map(([key, filter]) => {
                  const column = sheet.columns.find((item) => item.key === key);
                  return column && isFilterActive(filter) && (
                    <button className="btn btn-ghost btn-sm" key={`text-${key}`} onClick={() => clearTextFilter(key)} title="Remove text filter">
                        {column.filterLabel ?? column.label} {describeFilter(filter)} &times;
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
              <details className="status-values-dropdown status-columns-menu">
                <summary aria-label="Show or hide columns">
                  Columns{hiddenColumns.length ? ` (${hiddenColumns.length} hidden)` : ""}
                </summary>
                <div className="status-values-menu" role="group" aria-label="Show or hide columns">
                  {sheet.columns.map((column, columnIndex) => columnIndex < 2 ? null : (
                    <label key={column.key} className="status-value-option">
                      <input
                        type="checkbox"
                        checked={!hiddenColumns.includes(column.key)}
                        onChange={() => setHiddenColumns((current) => current.includes(column.key) ? current.filter((key) => key !== column.key) : [...current, column.key])}
                      />
                      <span>{column.label}</span>
                    </label>
                  ))}
                </div>
              </details>
              <button type="button" onClick={() => {
                const shownColumns = sheet.columns.filter((column) => !hiddenColumns.includes(column.key));
                const esc = (text: string) => text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
                const head = shownColumns.map((column) => `<th>${esc(column.label)}</th>`).join("");
                const body = visibleRows.map((row) => `<tr>${shownColumns.map((column) =>
                  `<td>${esc(displayValue(row.values[column.key], column))}</td>`).join("")}</tr>`).join("");
                const html = `<html xmlns:x="urn:schemas-microsoft-com:office:excel"><head><meta charset="utf-8"></head><body><table border="1"><thead><tr>${head}</tr></thead><tbody>${body}</tbody></table></body></html>`;
                const url = URL.createObjectURL(new Blob(["\ufeff", html], { type: "application/vnd.ms-excel;charset=utf-8" }));
                const link = document.createElement("a");
                link.href = url;
                link.download = `${sheet.name.replace(/[^\w-]+/g, "_")}.xls`;
                link.click();
                URL.revokeObjectURL(url);
              }}>Export to Excel</button>
            </div>
            <div className="status-grid-scroll" role="region" aria-label={`${sheet.name} worksheet`} tabIndex={0}>
              <table className="status-grid">
                <thead>
                  {sheet.headerRows.length ? sheet.headerRows.map((row, index) => (
                    <tr key={index}>
                      {index === 0 && <th rowSpan={sheet.headerRows.length} scope="col" className="status-row-number">#</th>}
                      {row.cells.map((cell, cellIndex) => (
                        <th key={cellIndex} rowSpan={cell.rowSpan} colSpan={cell.colSpan} scope={cell.colSpan > 1 ? "colgroup" : "col"} className={`${index === 0 ? frozenClass(cellIndex) ?? "" : ""} ${hiddenLabels.has(cell.label) ? "status-col-hidden" : ""}`.trim() || undefined}>
                          {cell.label}
                        </th>
                      ))}
                    </tr>
                  )) : (
                    <tr>
                      <th scope="col" className="status-row-number">#</th>
                      {sheet.columns.map((column, columnIndex) => <th key={column.key} scope="col" className={`${frozenClass(columnIndex) ?? ""} ${hiddenColumns.includes(column.key) ? "status-col-hidden" : ""}`.trim() || undefined}>{column.label}</th>)}
                    </tr>
                  )}
                </thead>
                <tbody>
                  {visibleRows.map((row, index) => (
                    <tr key={index}>
                      <th scope="row" className="status-row-number">{index + 1}</th>
                      {sheet.columns.map((column, columnIndex) => {
                        const text = displayValue(row.values[column.key], column);
                        const issue = row.issues[column.key];
                        const tone = text === "Delayed" ? " status-cell--delayed" : text === "On Track" ? " status-cell--on-track" : "";
                        return (
                          <td key={column.key} className={`${issue ? "status-cell--issue" : ""}${tone} ${frozenClass(columnIndex) ?? ""} ${hiddenColumns.includes(column.key) ? "status-col-hidden" : ""}`.trim()} title={issue ?? text} tabIndex={issue ? 0 : undefined}>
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
            {(data.report?.sheets.length ?? 0) > 1 && <div className="status-sheet-tabs" role="tablist" aria-label="Report worksheets">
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
            </div>}
          </div>
        </>
      )}
    </div>
  );
}
