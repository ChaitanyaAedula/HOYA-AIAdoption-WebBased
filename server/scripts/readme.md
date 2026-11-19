# ADO report & analyzer scripts

Scripts under `server/scripts/` are run by the **Reports**, **Status**, and **Analyzers**
pages in the sidebar via `pwsh.exe`.

```
server/scripts/
├── reports/     auto-deployment-note, auto-release-note, daily-status, car-report-helper, test-report
├── analyzers/   business-req-analyzer (+ business-req-analyzer-prompt.md), defect-analyser
├── config/      ado-settings.psd1 (organization and project) and one settings .psd1 per report; ado-config.ps1 is in reports/
└── stop-ports.js
output/          Generated files: output/reports, output/analyzers and output/projects (git-ignored)
```

| File | Purpose |
|---|---|
| `reports/ado-config.ps1` | Azure sign-in (`Connect-AzAccount`) and `$Headers`; reads `$Organization` and `$Project` from `config/ado-settings.psd1`; dot-sourced by the report and analyzer scripts |
| `config/deployment-settings.psd1` | Non-secret defaults (SharePoint site/list/columns, environments, time zones, titles, wording) read by `auto-deployment-note.ps1` and `auto-release-note.ps1`; command-line parameters override it |
| `config/car-report-settings.psd1` | Settings for `car-report-helper.ps1` only: branch, which PBIs to link (type, excluded states, filter and wave fields, match field, fetched fields) and the FDS ID rules (aliases, special cases, ignored prefixes, fallback), each with its purpose written on its right. Change this file to reuse the report for another project. |
| `config/daily-status-settings.psd1` | Settings for `daily-status.ps1` only: time zone, working week, FDS key marker, the three saved queries, the eight task title prefixes and the 14 custom field names, each with its purpose written on its right. Change this file to reuse the Daily Status page for another project. |
| `config/test-report-settings.psd1` | Settings for `test-report.ps1` only: time zone, the target-date field, cycle suite prefix and filter, default cycle, fallback labels, which outcomes count as passed, failed, blocked, not applicable or executed, the worksheet names and headings, and the output file prefix, each with its purpose written on its right. Change this file to reuse the Test Report for another project. |
| `reports/test-report.ps1` | Powers the **Test Report** button (Reports page) → `output\reports\TestReport_<timestamp>.xlsx`; opens a window to pick a test plan from Azure DevOps (required) |
| `reports/daily-status.ps1` | Powers **Daily Status** between Dashboard and Analyzers; refreshes four Excel-style worksheets from ADO |
| `reports/auto-release-note.ps1` | Powers the **Release Notes** button (Reports page) → `output\reports\<Pipeline>_<timestamp>.xlsx` and `output\reports\<Pipeline>_RelNotes_<timestamp>.docx` (the pipeline name keeps its own spelling, e.g. `HSO_Global_ERP_Main`) |
| `analyzers/business-req-analyzer.ps1` | Powers the **Business Requirement Analyzer** button (Analyzers page); interactive Business Requirement fit-gap analysis; saves a Markdown report without changing ADO |
| `analyzers/defect-analyser.ps1` | Generates the FUT/SIT defect workbook; assigns every bug a short generic Pattern, with at most 10 per phase |

`auto-deployment-note.ps1` reads helper functions from `auto-release-note.ps1` by file name, so keep both in `server/scripts/reports`.

These names are referenced exactly in `server/src/routes/reports.ts` (`REPORTS`) and
`server/src/routes/analyzers.ts` (`ANALYZERS`).
Report scripts write their output to `output/reports` (resolved from `$PSScriptRoot`); the Reports page lists the
`.xlsx` and `.docx` files there for download. Analyzer scripts write their output to `output/analyzers` the
same way — `business-req-analyzer.ps1` saves each analysis as a `.md` file there, listed on the Analyzers
page for download. All generated file names are PascalCase.
Anything the script prints with `Write-Host` shows up in the page's live output terminal.

Notes:
- `auto-release-note.ps1` opens one selection window on this machine with a pipeline dropdown and a
  checkbox list of that pipeline's last 10 successful runs; the run list stays empty until a pipeline is
  chosen. Both a pipeline and at least one run are required to continue. All selected runs are combined
  into one Excel report and one Word release note.
- `auto-release-note.ps1` also looks up the selected changesets in the same SharePoint
  `HOYA-ChangesetLibrary` list `auto-deployment-note.ps1` uses, and adds their Known issues /
  Prerequisites into the Word release note (sections 3 and 4). Use `-SkipSharePointLookup` to turn this
  off; a lookup failure only logs a warning and the report still generates without it.
- The Word release note needs Microsoft Word installed (`Word.Application`).
- `business-req-analyzer.ps1` opens a requirement selection window and an AI-processing confirmation
  dialog on this machine; both must be run in an STA session, which is how the Analyzers page already
  launches `pwsh.exe` (same as the Reports page). Both windows are `Topmost` and self-activate on load
  so they don't get stuck hidden behind other windows when launched from a background process; the
  requirement search box also debounces its filter (~200ms after you stop typing) instead of
  re-filtering the whole list on every keystroke, so large requirement lists don't make the window
  appear to hang while searching.

To add another report, add an entry to `REPORTS` in `server/src/routes/reports.ts` and drop its script here.
To add another analyzer, add an entry to `ANALYZERS` in `server/src/routes/analyzers.ts` and drop its script here.

Prerequisites: `Install-Module Az.Accounts, ImportExcel -Scope CurrentUser`.

### Daily Status dashboard

Open **Daily Status** (between **Dashboard** and **Analyzers**) and select **Refresh**
when you need updated ADO data. The bottom worksheet tabs are
**TDS Tracker**, **Build Tracker**, **Status**, and **Mini Status**.
The first two combine each original extract with its calculated tracker, ending
with the calculated **Status** column; the four trailing task-marker fields are
not displayed. The task-title lookups used by the summary sheets are unchanged. The hidden
Excel validation sheet is not a report tab. Search and combine field/value filters
at the top right; choices come from the full current worksheet, including calculated
fields and blanks. The **Filter values** dropdown supports checkbox multi-selection:
values within one field are combined with OR, while different fields and search
are combined with AND. **All values** explicitly includes every value for that
field, including new values after refresh, without removing other field filters.
Unchecking an individual value while All values is selected keeps the other current
values selected. **Clear selection** clears only the current field.
Every sheet starts with no data rows displayed. Select filter values, choose
**All values**, or enter a nonblank search to show rows; selecting a field alone
does not show data. Clearing the last filter/search makes the sheet empty again.
Filters and searches are independent per tab, retained when switching tabs, and
remain applied after refresh. The snapshot is still loaded for filter choices,
but data rows are not rendered until a filter or search is explicitly applied.
**Hide filters** folds the controls out of the way to maximize the output;
**Show filters** restores them without losing any selections.

The Status page uses the full available width and height, with compact controls,
sticky table headings, and bottom sheet tabs. Its sidebar starts collapsed; use
the arrow at the top left to show or collapse it. **Expand worksheet** uses the
entire browser content area while keeping filters and tabs visible; exit with
**Exit expanded view** or Escape. Other pages keep their existing layout.
Explanatory panels and refresh logs are hidden; failures remain visible and
individual missing-input cells retain their warning tooltips.

Build Tracker includes **FDSReviewGate_ADF** and **DevelopmentDetails_ADF** before
its calculated columns. These two fields are fetched with the Build Tracker query
and reused by work item ID in the summaries: Review Gate feeds
Status and Mini Status, and Development Details feeds Mini Status's Remarks.
There is no separate Design Extract tab. Its underlying query still determines the
summary row scope/order and other base fields; it no longer fetches these two fields
separately. An unmatched work item ID fails
the refresh explicitly rather than mixing data from different items.

All fetching, joins, and calculations live in `daily-status.ps1`. The API only runs
that script and serves its JSON snapshot; the browser formats the resulting cells.
No Excel installation or ImportExcel module is needed for this dashboard.
It uses `ado-config.ps1` and the verified IDs of these saved queries in that project:

- `Design(TDD) PBIs - Status Reporting`
- `Design(Build) PBIs - Status Reporting`
- `Build PBIs(Excl Integrations)`

The query IDs, task title prefixes, custom field names, time zone and working week are in
`config/daily-status-settings.psd1` (each with its purpose on its right). If a query is recreated
or the configured project changes, update its ID there. Looking up the verified IDs
directly avoids traversing every unrelated saved-query folder on each refresh.

The script resolves custom fields through ADO field metadata and retrieves all query
IDs in batches of 200 using each query's `asOf` timestamp. Flat, one-hop, and tree
queries are supported; linked query results include parents and tasks once each,
in first-seen query order, matching the workbook's flat export. Rich-text ADO fields
are displayed as decoded text with paragraph breaks, not HTML markup. It only reads ADO.
Missing/inaccessible queries, ambiguous field names, inaccessible items, or API failures
fail the refresh explicitly. A successful refresh atomically replaces
`output\reports\DailyStatus.json` (ignored by Git). Failed/stopped refreshes leave the last
successful snapshot unchanged, with a failure message. The snapshot retains its
original timestamp internally. A running refresh survives navigation while the server is running.

Workbook calculation rules:

- Actual completion is completed work / revised original estimate, with the workbook's
  `IFERROR(...,0)` behavior for blank/zero estimates.
- Expected completion uses inclusive `NETWORKDAYS` (Monday-Friday, no holiday list),
  zero before the start and one after the target date. The calculation date defaults
  to today in Singapore; the snapshot records that date.
- Summary lookups use the text after `FDS_` and case-insensitive wildcard task-title
  matching, returning the first matching query row as Excel does. Multiple matches
  are recorded as warnings in the snapshot.
- Completed FDS handover delay uses calendar-day actual-minus-planned finish.
  Other completed stages have zero delay, matching the workbook. Incomplete stages
  use `MAX(0, NETWORKDAYS(planned finish, today)-1)`.
- As approved, Area Path comes from Design Extract instead of the broken `#REF!`,
  and Build Status is always live instead of retaining the one manual override.
  Missing dates, reversed date ranges, zero-weekday ranges, and unmatched tasks are
  flagged, not turned into fictitious dates or an "On Track" result. No effort-based
  bandwidth rule is invented: the workbook status compares expected vs actual work.

Standalone:

```powershell
pwsh -NoProfile -File .\server\scripts\reports\daily-status.ps1
```

For offline verification, pass `-SourceDataPath <snapshot.json> -AsOfDate 2026-11-13
-OutputPath <result.json>`. The snapshot has `tds`, `build`, and `design` arrays of
objects keyed by the original extract headers, with ISO calendar dates. Offline mode
does not sign in or call ADO and is explicitly labeled in its output. Build rows
referenced by Design Extract must include `FDSReviewGate_ADF` and
`DevelopmentDetails_ADF` keys (null is allowed); these override any values supplied
in the design array.

### Business requirement analysis

When selecting **Not available**, use the microphone **Speak** button to dictate into the manual
requirement text box using Windows voice typing (Windows+H). Review and edit the transcription
before choosing Analyze; the existing 100-character minimum still applies. Stop dictation using
the Windows voice typing controls. This uses no paid speech API in the app, but requires supported
Windows voice typing, microphone permission, and potentially internet access. Windows controls the
speech service and language support; AI analysis still uses the configured model provider.

Start the VS Code Copilot Bridge, then click **Business Requirement Analyzer** → **Generate** on
the **Analyzers** page. To run it standalone instead, start the Copilot Bridge and run from the repository root:

```powershell
pwsh -STA -File .\server\scripts\analyzers\business-req-analyzer.ps1
```

The script uses `ado-config.ps1` for Azure DevOps sign-in. It lists Business
Requirement work items in a searchable dropdown showing ID, title, area path and
`GAP_ADF`. Type directly in the dropdown to filter these values. Architecture is
**not automatically filtered** because its ADO field
or tag has not been specified; filter the dropdown manually. The selected item
and its immediate parent are analyzed using `business-req-analyzer-prompt.md`,
which directs the model to:
1. Restate the requirement in its own words from the available fields.
2. Write Fit/Gap as prose covering the whole requirement, not field citations.
3. Recommend the **best, most practical** application-only Workaround
   option(s) (config/setup/master data) — not an exhaustive list, and merged
   when multiple ideas address the same part of the gap. There is no ADO
   workaround field, so this is the model's judgment, not retrieved data.
4. In a new **Customization Required** section (between Workaround and
   Complexity Assessment), decide **Option 1** and **Option 2**: Option 1 is
   based on the best Workaround — **Not Required** (workaround fully closes
   the gap), **Partially Required** (workaround covers part; name the WRICEF
   type/subtype for the specific remainder), or skipped entirely if no
   workaround exists. Option 2 is always separately described — a **full
   customization alternative** (a complete workaround-free build) naming its
   WRICEF type/subtype(s) — and becomes the only answer when no workaround
   exists at all.
5. For Complexity, rate every piece named in Customization Required (the
   Option 1 remainder, if any, and the Option 2 full alternative) against
   the type-specific criteria, floors and uplifts in `server\prompts\WRICEF.md`,
   presenting the two routes as separate paragraphs (without the Option 1/2
   labels) and stating a definite tier for each rather than defaulting to
   "Undetermined". It then renders a **WRICEF Objects by Complexity** table
   (WRICEF type rows × complexity-tier columns, with row/column totals) built
   from the Option 2 object counts, so this output can be rolled up across
   multiple requirement analyses.
6. Judge whether that customization would affect standard D365 posting or
   execution behavior.

The script asks for confirmation before sending their contents to Copilot
Bridge, which may forward them to a model provider. It displays the response,
saves it as `output\analyzers\BusinessReqAnalysis_<id>_<Title>_<timestamp>.md` (downloadable from the
Analyzers page), and does not update ADO. The saved file keeps the model's Markdown as-is, including
any tables (e.g. **WRICEF Objects by Complexity**); paste those tables into Excel, or use Excel's
Data > Get Data > From File > From Markdown (or a Markdown-to-Excel converter), to turn them into a
worksheet — there is no direct `.xlsx` export.
The console shows milestone-based progress (not a time estimate). If a step
fails, the error includes the last progress percentage and stage; cancellation
or an empty requirement list does not report a completed analysis.

The defaults are local bridge `http://127.0.0.1:3131` and model `gpt-4o`;
override them using `-BridgeUrl` and `-Model`. The bridge URL must be local.
The ADO fields `GAP_ADF` and `Businessjustification_ADF` must resolve uniquely.
Missing parent links and missing field values are identified in the AI input;
inaccessible parent items stop the run rather than producing a partial analysis.

### Defect bug analysis

`defect-analyser.ps1` finalizes FUT and SIT Patterns independently. It sends each phase's labels,
counts, Themes, and representative root-cause evidence to the Copilot Bridge, which assigns short,
generic labels of at most 5 words and 40 characters, with no more than 10 Patterns per phase. Every
bug is assigned a Pattern; when evidence is unavailable or classification fails, it uses the
explicit `Unclear cause` Pattern. Both analysis sheets show P1 critical percentage, Priority and
Bug Type pie/doughnut charts, average days to fix by Priority, Pattern counts with a Pattern ×
Priority table, Area Path and FDS counts, and other phase metrics. The Bugs by Wave chart appears
only in FUT; SIT keeps its FDS × Wave table. Charts are generated by PowerShell.
