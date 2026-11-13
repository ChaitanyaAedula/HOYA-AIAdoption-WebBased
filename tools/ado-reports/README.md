# ADO report & analyzer scripts

Scripts in this folder are run by the **Reports** page (sidebar → Reports) and the **Analyzers**
page (sidebar → Analyzers) via `pwsh.exe`.

Place these files here:

| File | Purpose |
|---|---|
| `ado-config.ps1` | Azure sign-in (`Connect-AzAccount`), `$Organization`, `$Project` and `$Headers`; dot-sourced by the report and analyzer scripts |
| `SIT-Test-Report.ps1` | Powers the **SIT Test Report** button (Reports page) → `Reports\SIT-Test-Report_<timestamp>.xlsx` |
| `Auto-Release-Note.ps1` | Powers the **Release Notes** button (Reports page) → `Reports\<Pipeline>_<timestamp>.xlsx` and `Reports\<Pipeline>_RelNotes_<timestamp>.docx` |
| `BusinessReqAnalyzer.ps1` | Powers the **Business Requirement Analyzer** button (Analyzers page); interactive Business Requirement fit-gap analysis; saves a Markdown report without changing ADO |
| `defectAnalyser.ps1` | Generates the FUT/SIT defect workbook; assigns every bug a short generic Pattern, with at most 10 per phase |

These names are referenced exactly in `server/src/routes/reports.ts` (`REPORTS`) and
`server/src/routes/analyzers.ts` (`ANALYZERS`).
Report scripts write their output to `./Reports` (using `$PSScriptRoot`); the Reports page lists the
`.xlsx` and `.docx` files there for download. Analyzer scripts write their output to `./Analyzers` the
same way — `BusinessReqAnalyzer.ps1` saves each analysis as a `.md` file there, listed on the Analyzers
page for download.
Anything the script prints with `Write-Host` shows up in the page's live output terminal.

Notes:
- `Auto-Release-Note.ps1` opens a pipeline selection window (`Out-GridView`) on this machine; choose pipelines and click OK.
- The Word release note needs Microsoft Word installed (`Word.Application`).
- `BusinessReqAnalyzer.ps1` opens a requirement selection window and an AI-processing confirmation
  dialog on this machine; both must be run in an STA session, which is how the Analyzers page already
  launches `pwsh.exe` (same as the Reports page). Both windows are `Topmost` and self-activate on load
  so they don't get stuck hidden behind other windows when launched from a background process; the
  requirement search box also debounces its filter (~200ms after you stop typing) instead of
  re-filtering the whole list on every keystroke, so large requirement lists don't make the window
  appear to hang while searching.

To add another report, add an entry to `REPORTS` in `server/src/routes/reports.ts` and drop its script here.
To add another analyzer, add an entry to `ANALYZERS` in `server/src/routes/analyzers.ts` and drop its script here.

Prerequisites: `Install-Module Az.Accounts, ImportExcel -Scope CurrentUser`.

### Business requirement analysis

Start the VS Code Copilot Bridge, then click **Business Requirement Analyzer** → **Generate** on
the **Analyzers** page. To run it standalone instead, start the Copilot Bridge and run from this folder:

```powershell
pwsh -STA -File .\BusinessReqAnalyzer.ps1
```

The script uses `ado-config.ps1` for Azure DevOps sign-in. It lists Business
Requirement work items in a searchable dropdown showing ID, title, area path and
`GAP_ADF`. Type directly in the dropdown to filter these values. Architecture is
**not automatically filtered** because its ADO field
or tag has not been specified; filter the dropdown manually. The selected item
and its immediate parent are analyzed using `BusinessReqAnalyzer-Prompt.md`,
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
   the type-specific criteria, floors and uplifts in `server\Prompts\WRICEF.md`,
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
saves it as `Analyzers\BusinessReqAnalysis_<id>_<title>_<timestamp>.md` (downloadable from the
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

`defectAnalyser.ps1` finalizes FUT and SIT Patterns independently. It sends each phase's labels,
counts, Themes, and representative root-cause evidence to the Copilot Bridge, which assigns short,
generic labels of at most 5 words and 40 characters, with no more than 10 Patterns per phase. Every
bug is assigned a Pattern; when evidence is unavailable or classification fails, it uses the
explicit `Unclear cause` Pattern. Both analysis sheets show P1 critical percentage, Priority and
Bug Type pie/doughnut charts, average days to fix by Priority, Pattern counts with a Pattern ×
Priority table, Area Path and FDS counts, and other phase metrics. The Bugs by Wave chart appears
only in FUT; SIT keeps its FDS × Wave table. Charts are generated by PowerShell.
