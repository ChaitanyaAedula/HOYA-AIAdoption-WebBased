# ADO report scripts

Scripts in this folder are run by the **Reports** page (sidebar → Reports) via `powershell.exe`.

Place these files here:

| File | Purpose |
|---|---|
| `ado-config.ps1` | Azure sign-in (`Connect-AzAccount`), `$Organization`, `$Project` and `$Headers`; dot-sourced by both report scripts |
| `SIT-Test-Report.ps1` | Powers the **SIT Test Report** button → `Reports\SIT-Test-Report_<timestamp>.xlsx` |
| `Auto-Release-Note.ps1` | Powers the **Release Notes** button → `Reports\<Pipeline>_<timestamp>.xlsx` and `Reports\<Pipeline>_RelNotes_<timestamp>.docx` |

These names are referenced exactly in `server/src/routes/reports.ts` (`REPORTS`).
Scripts write their output to `./Reports` (using `$PSScriptRoot`); the Reports page lists the `.xlsx` and `.docx` files there for download.
Anything the script prints with `Write-Host` shows up in the page's live output terminal.

Notes:
- `Auto-Release-Note.ps1` opens a pipeline selection window (`Out-GridView`) on this machine; choose pipelines and click OK.
- The Word release note needs Microsoft Word installed (`Word.Application`).

To add another report, add an entry to `REPORTS` in `server/src/routes/reports.ts` and drop its script here.

Prerequisites: `Install-Module Az.Accounts, ImportExcel -Scope CurrentUser`.
