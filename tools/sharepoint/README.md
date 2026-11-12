# SharePoint List Export

Exports items from a SharePoint Online list to CSV using interactive browser sign-in, including MFA. This is a standalone script, not an AILite Reports-page integration. It does not support on-premises SharePoint or unattended jobs.

## Connection details needed

- Site URL, for example `https://contoso.sharepoint.com/sites/Operations` (not the list-view URL).
- List display name or GUID, for example `Requests`.
- Application (client) ID of an Entra ID app registered for PnP interactive delegated sign-in in your tenant. The app must have a supported public-client redirect URI such as `http://localhost`, and appropriate delegated SharePoint read permissions (commonly `AllSites.Read`), with consent according to tenant policy. Ask your Microsoft 365 administrator for an approved app/client ID; a client ID alone does not grant access.
- A work account with read access to that site and list. Sign in directly in the browser; do not share passwords, tokens, or client secrets.
- Optional: column internal names and a destination CSV path. Display names can differ from internal names; the list column settings URL exposes the internal name in its `Field` parameter.

## Run

Use PowerShell 7.4.6 or newer (`pwsh`), not Windows PowerShell 5.1. Install the dependency once:

```powershell
Install-Module PnP.PowerShell -Scope CurrentUser
```

From the repository root:

```powershell
.\tools\sharepoint\Auto-Deployment-Note.ps1 `
    -SiteUrl 'https://contoso.sharepoint.com/sites/Operations' `
    -ListName 'Requests' `
    -ClientId '11111111-2222-3333-4444-555555555555' `
    -OutputPath "$HOME\Downloads\Requests.csv"
```

The default columns are `ID`, `Title`, `Created`, and `Modified`. Select other columns using their internal names:

```powershell
.\tools\sharepoint\Auto-Deployment-Note.ps1 `
    -SiteUrl 'https://contoso.sharepoint.com/sites/Operations' `
    -ListName 'Requests' `
    -ClientId '11111111-2222-3333-4444-555555555555' `
    -Fields 'ID','Title','Status','AssignedTo' `
    -OutputPath "$HOME\Downloads\Requests.csv"
```

Items are fetched in pages of 500. Only items visible to the signed-in user are exported. Complex values such as person, lookup, and multi-value fields are serialized as JSON inside their CSV cells. Attachments are not downloaded. Empty lists produce a CSV with column headers only. The destination directory must already exist; an existing destination file is overwritten. A failed export can leave a partial CSV, so use the file only after the script reports success. Treat exported data as sensitive, and import untrusted list content as text in spreadsheet applications to avoid formula execution.

For `Access denied` errors, check both the app's consented permissions and your account's list access. For invalid-field errors, check column internal names. Tenant policies may block interactive authentication even when these settings are correct.