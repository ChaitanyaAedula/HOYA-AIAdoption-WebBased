# Runs under Windows PowerShell 5.1 (the Visual Studio TFVC client is .NET Framework only).
# Prints JSON {"<changesetId>": <true if partially merged>} with the changesets Visual Studio's Merge Wizard lists as not yet merged from Source into Target.
param(
    [Parameter(Mandatory)][string]$OrgUrl,
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Target,
    [string]$ClientPath
)
$ErrorActionPreference = "Stop"
if (-not $ClientPath) {
    $ClientPath = Get-ChildItem 'C:\Program Files\Microsoft Visual Studio', 'C:\Program Files (x86)\Microsoft Visual Studio' -Recurse -Filter 'Microsoft.TeamFoundation.VersionControl.Client.dll' -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty DirectoryName
}
if (-not $ClientPath) { throw "Visual Studio Team Explorer client libraries were not found." }
if ([string]::IsNullOrWhiteSpace($env:ADO_ACCESS_TOKEN)) { throw "ADO_ACCESS_TOKEN is not set." }

$json = [Reflection.Assembly]::LoadFrom("$ClientPath\Newtonsoft.Json.dll")
[AppDomain]::CurrentDomain.add_AssemblyResolve({ param($sender, $e) if ($e.Name -like 'Newtonsoft.Json*') { return $json } return $null })
foreach ($name in 'Microsoft.VisualStudio.Services.Common', 'Microsoft.VisualStudio.Services.WebApi', 'Microsoft.TeamFoundation.Core.WebApi', 'Microsoft.TeamFoundation.Client', 'Microsoft.TeamFoundation.Common', 'Microsoft.TeamFoundation.VersionControl.Client', 'Microsoft.TeamFoundation.VersionControl.Common') {
    [void][Reflection.Assembly]::LoadFrom("$ClientPath\$name.dll")
}

$credential = New-Object Microsoft.VisualStudio.Services.OAuth.VssOAuthAccessTokenCredential($env:ADO_ACCESS_TOKEN)
$credentials = New-Object Microsoft.VisualStudio.Services.Common.VssCredentials($credential)
$collection = New-Object Microsoft.TeamFoundation.Client.TfsTeamProjectCollection([uri]$OrgUrl, $credentials)
$versionControl = $collection.GetService([Microsoft.TeamFoundation.VersionControl.Client.VersionControlServer])
$candidates = $versionControl.GetMergeCandidates($Source, $Target, [Microsoft.TeamFoundation.VersionControl.Client.RecursionType]::Full)

$result = [ordered]@{}
foreach ($candidate in $candidates) { $result[[string]$candidate.Changeset.ChangesetId] = [bool]$candidate.Partial }
$result | ConvertTo-Json -Compress
