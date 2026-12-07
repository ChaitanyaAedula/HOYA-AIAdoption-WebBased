param(
    [string]$OutputPath = ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\output\reports\DeploymentStatus.json')))
)

$ErrorActionPreference = "Stop"

$settingsPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\config\deployment-status-settings.psd1'))
if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) { throw "Settings file not found: $settingsPath" }
$settings = Import-PowerShellDataFile -LiteralPath $settingsPath
foreach ($name in "Dev", "Main", "SIT") {
    if ([string]::IsNullOrWhiteSpace([string]$settings.Branches[$name])) { throw "Setting 'Branches.$name' is missing from $settingsPath." }
}
$branches = $settings.Branches
$notDeployed = [string]$settings.NotDeployedText
$pageSize = [Math]::Min([int]$settings.PageSize, 256)
$targetTypes = @($settings.TargetTypes)
$ignoredTypes = @($settings.IgnoredTypes)
$timeZone = [TimeZoneInfo]::FindSystemTimeZoneById([string]$settings.TimeZoneId)

. "$PSScriptRoot\ado-config.ps1"
$orgUrl = "https://dev.azure.com/$Organization"
$projectUrl = "$orgUrl/$([uri]::EscapeDataString($Project))"

function Invoke-Ado {
    param([string]$Uri)
    for ($attempt = 1; $attempt -le 4; $attempt++) {
        try { return Invoke-RestMethod -Uri $Uri -Headers $Headers -Method Get -ErrorAction Stop }
        catch {
            if ($attempt -eq 4) { throw }
            Start-Sleep -Seconds (2 * $attempt)
        }
    }
}

$changesetComments = @{}

# Visual Studio's own merge-candidate list (id -> partially merged). Null when it cannot be read.
function Get-MergeCandidates {
    param([string]$Source, [string]$Target)
    # Runs under Windows PowerShell 5.1 because the Visual Studio TFVC client is .NET Framework only.
    $clientScript = @'
$ErrorActionPreference = "Stop"
$clientPath = 'C:\Program Files\Microsoft Visual Studio\2022\Professional\Common7\IDE\CommonExtensions\Microsoft\TeamFoundation\Team Explorer'
if (-not (Test-Path "$clientPath\Microsoft.TeamFoundation.VersionControl.Client.dll")) {
$clientPath = Get-ChildItem 'C:\Program Files\Microsoft Visual Studio', 'C:\Program Files (x86)\Microsoft Visual Studio' -Recurse -Filter 'Microsoft.TeamFoundation.VersionControl.Client.dll' -ErrorAction SilentlyContinue |
    Select-Object -First 1 -ExpandProperty DirectoryName
}
if (-not $clientPath) { throw "Visual Studio Team Explorer client libraries were not found." }
$json = [Reflection.Assembly]::LoadFrom("$clientPath\Newtonsoft.Json.dll")
[AppDomain]::CurrentDomain.add_AssemblyResolve({ param($sender, $e) if ($e.Name -like 'Newtonsoft.Json*') { return $json } return $null })
foreach ($name in 'Microsoft.VisualStudio.Services.Common', 'Microsoft.VisualStudio.Services.WebApi', 'Microsoft.TeamFoundation.Core.WebApi', 'Microsoft.TeamFoundation.Client', 'Microsoft.TeamFoundation.Common', 'Microsoft.TeamFoundation.VersionControl.Client', 'Microsoft.TeamFoundation.VersionControl.Common') {
    [void][Reflection.Assembly]::LoadFrom("$clientPath\$name.dll")
}
$credential = New-Object Microsoft.VisualStudio.Services.OAuth.VssOAuthAccessTokenCredential($env:ADO_ACCESS_TOKEN)
$credentials = New-Object Microsoft.VisualStudio.Services.Common.VssCredentials($credential)
$collection = New-Object Microsoft.TeamFoundation.Client.TfsTeamProjectCollection([uri]$env:ADO_ORG_URL, $credentials)
$versionControl = $collection.GetService([Microsoft.TeamFoundation.VersionControl.Client.VersionControlServer])
$candidates = $versionControl.GetMergeCandidates($env:ADO_MERGE_SOURCE, $env:ADO_MERGE_TARGET, [Microsoft.TeamFoundation.VersionControl.Client.RecursionType]::Full)
$result = [ordered]@{}
foreach ($candidate in $candidates) { $result[[string]$candidate.Changeset.ChangesetId] = [bool]$candidate.Partial }
$result | ConvertTo-Json -Compress
'@
    try {
        $env:ADO_ACCESS_TOKEN = $TokenValue
        $env:ADO_ORG_URL = $orgUrl
        $env:ADO_MERGE_SOURCE = $Source
        $env:ADO_MERGE_TARGET = $Target
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($clientScript))
        $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded 2>&1
        if ($LASTEXITCODE -ne 0) { throw ($output | Out-String) }
        $candidates = @{}
        foreach ($property in ($output | Out-String | ConvertFrom-Json).PSObject.Properties) { $candidates[[int]$property.Name] = [bool]$property.Value }
        return $candidates
    } catch {
        Write-Warning "Visual Studio merge candidates unavailable for $Target; using the file-level estimate. $($_.Exception.Message)"
        return $null
    } finally {
        $env:ADO_ACCESS_TOKEN = $null
        $env:ADO_ORG_URL = $null
        $env:ADO_MERGE_SOURCE = $null
        $env:ADO_MERGE_TARGET = $null
    }
}

function Get-BranchChangesetIds {
    param([string]$Path)
    $ids = [System.Collections.Generic.List[int]]::new()
    $skip = 0
    do {
        $uri = "$projectUrl/_apis/tfvc/changesets?searchCriteria.itemPath=$([uri]::EscapeDataString($Path))&`$top=$pageSize&`$skip=$skip&`$orderby=id%20asc&api-version=7.1"
        $page = @((Invoke-Ado $uri).value)
        foreach ($item in $page) { $ids.Add([int]$item.changesetId); $script:changesetComments[[int]$item.changesetId] = [string]$item.comment }
        $skip += $page.Count
    } while ($page.Count -eq $pageSize)
    return , $ids.ToArray()
}

# Changes of a changeset: path, folder flag and merge sources (cached; Main/SIT changes are read for two purposes).
$changeCache = @{}
$cachePath = Join-Path (Split-Path -Parent $OutputPath) 'DeploymentStatus.changes-cache.json'
$throttle = 8
# Changesets are immutable, so their changes are kept between runs and only new changesets are fetched.
if (Test-Path -LiteralPath $cachePath) {
    try {
        $cached = [IO.File]::ReadAllText($cachePath) | ConvertFrom-Json -AsHashtable
        foreach ($key in $cached.Keys) { $changeCache[[int]$key] = @($cached[$key]) }
        Write-Host "Loaded $($changeCache.Count) cached changesets."
    } catch { $changeCache = @{}; Write-Host "Change cache ignored: $($_.Exception.Message)" }
}

function Initialize-ChangeCache {
    param([int[]]$Ids, [string]$Label)
    $missing = @($Ids | Where-Object { -not $changeCache.ContainsKey($_) })
    if ($missing.Count -eq 0) { return }
    Write-Host "Fetching $($missing.Count) $Label changesets in parallel..."
    $headers = $Headers; $url = $orgUrl; $max = [int]$settings.MaxChangesPerChangeset
    $fetched = $missing | ForEach-Object -ThrottleLimit $throttle -Parallel {
        $id = $_
        $list = [System.Collections.Generic.List[object]]::new()
        $skip = 0
        do {
            $page = $null
            for ($attempt = 1; $attempt -le 4; $attempt++) {
                try { $page = @((Invoke-RestMethod -Uri "$($using:url)/_apis/tfvc/changesets/$id/changes?`$top=100&`$skip=$skip&api-version=7.1" -Headers $using:headers -ErrorAction Stop).value); break }
                catch { if ($attempt -eq 4) { throw }; Start-Sleep -Seconds (2 * $attempt) }
            }
            foreach ($change in $page) {
                $sources = @(@($change.mergeSources) | Where-Object { $_ } | ForEach-Object { @{ serverItem = [string]$_.serverItem; versionFrom = [int]$_.versionFrom; versionTo = [int]$_.versionTo } })
                $list.Add(@{ path = [string]$change.item.path; isFolder = [bool]$change.item.isFolder; mergeSources = $sources })
            }
            $skip += $page.Count
        } while ($page.Count -eq 100 -and $skip -lt $using:max)
        @{ id = $id; changes = $list.ToArray() }
    }
    foreach ($entry in $fetched) { $changeCache[[int]$entry.id] = @($entry.changes) }
    $out = @{}
    foreach ($key in $changeCache.Keys) { $out[[string]$key] = $changeCache[$key] }
    [IO.File]::WriteAllText($cachePath, ($out | ConvertTo-Json -Depth 6 -Compress), (New-Object Text.UTF8Encoding $false))
}

function Get-ChangesetChanges {
    param([int]$Id)
    if ($changeCache.ContainsKey($Id)) { return $changeCache[$Id] }
    $result = [System.Collections.Generic.List[object]]::new()
    $skip = 0
    $maxChanges = [int]$settings.MaxChangesPerChangeset
    do {
        $uri = "$orgUrl/_apis/tfvc/changesets/$Id/changes?`$top=100&`$skip=$skip&api-version=7.1"
        $page = @((Invoke-Ado $uri).value)
        foreach ($change in $page) {
            $result.Add(@{ path = [string]$change.item.path; isFolder = [bool]$change.item.isFolder; mergeSources = @($change.mergeSources) })
        }
        $skip += $page.Count
    } while ($page.Count -eq 100 -and $skip -lt $maxChanges)
    $changeCache[$Id] = $result
    return $result
}

# Hashtable: lower-case item path -> changeset ids that changed it.
function Get-PathIndex {
    param([int[]]$Ids, [string]$Label)
    $index = @{}
    $count = 0
    foreach ($id in $Ids) {
        $count++
        if ($count % 25 -eq 0 -or $count -eq $Ids.Count) { Write-Host "Reading $Label changes ($count of $($Ids.Count))..." }
        foreach ($change in (Get-ChangesetChanges $id)) {
            $key = $change.path.ToLowerInvariant()
            if (-not $index.ContainsKey($key)) { $index[$key] = [System.Collections.Generic.List[int]]::new() }
            if (-not $index[$key].Contains($id)) { $index[$key].Add($id) }
        }
    }
    return $index
}

# Returns a hashtable: source changeset id -> target changesets that merged it.
# Like Visual Studio's changeset tracking, a merge links the latest source changeset inside each merged version range of an item, not every changeset the range spans.
function Get-MergeMap {
    param([int[]]$TargetIds, [int[]]$SourceIds, [hashtable]$SourceIndex, [string]$SourcePath, [string]$Label)
    $map = @{}
    $sourceKeys = @($SourceIndex.Keys)
    $firstTargetId = ($TargetIds | Measure-Object -Minimum).Minimum
    $index = 0
    foreach ($targetId in $TargetIds) {
        $index++
        if ($index % 25 -eq 0 -or $index -eq $TargetIds.Count) { Write-Host "Matching $Label merges ($index of $($TargetIds.Count))..." }
        $covered = [System.Collections.Generic.HashSet[int]]::new()
        if ($targetId -eq $firstTargetId) {
            # The branch's first changeset brings in everything up to the highest version it merged, so every source changeset in that span is linked to it.
            $lowest = [int]::MaxValue; $highest = 0
            foreach ($change in (Get-ChangesetChanges $targetId)) {
                foreach ($source in $change.mergeSources) {
                    if (-not $source -or -not ([string]$source.serverItem).StartsWith($SourcePath, [StringComparison]::OrdinalIgnoreCase)) { continue }
                    $lowest = [Math]::Min($lowest, [int]$source.versionFrom)
                    $highest = [Math]::Max($highest, [int]$source.versionTo)
                }
            }
            foreach ($key in $sourceKeys) { foreach ($sourceId in $SourceIndex[$key]) { if ($sourceId -ge $lowest -and $sourceId -le $highest) { [void]$covered.Add($sourceId) } } }
        } else {
        foreach ($change in (Get-ChangesetChanges $targetId)) {
            foreach ($source in $change.mergeSources) {
                if (-not $source -or -not ([string]$source.serverItem).StartsWith($SourcePath, [StringComparison]::OrdinalIgnoreCase)) { continue }
                $from = [int]$source.versionFrom
                $to = [int]$source.versionTo
                $key = ([string]$source.serverItem).ToLowerInvariant()
                $candidateKeys = @(if ($SourceIndex.ContainsKey($key)) { $key })
                if ($change.isFolder) { $candidateKeys += @($sourceKeys | Where-Object { $_.StartsWith("$key/") }) }
                foreach ($candidate in $candidateKeys) {
                    $latest = $null
                    foreach ($sourceId in $SourceIndex[$candidate]) {
                        if ($sourceId -ge $from -and $sourceId -le $to -and ($null -eq $latest -or $sourceId -gt $latest)) { $latest = $sourceId }
                    }
                    if ($null -ne $latest) { [void]$covered.Add($latest) }
                }
            }
        }
        }
        foreach ($sourceId in $covered) {
            if (-not $map.ContainsKey($sourceId)) { $map[$sourceId] = [System.Collections.Generic.List[int]]::new() }
            $map[$sourceId].Add($targetId)
        }
    }
    $script:partialMerged[$Label] = Get-PartialMerged -TargetIds $TargetIds -FirstTargetId $firstTargetId -SourceIds $SourceIds -SourcePath $SourcePath -Map $map -Candidates $script:candidates[$Label]
    return $map
}

# Applies Visual Studio's merge-candidate rule: a source changeset is merged only when every one of its files is covered by a target's merge range.
# Fully covered -> merged; some covered -> partial; none covered -> not merged. Changesets linked by the first target's range rule count as merged.
function Get-PartialMerged {
    param([int[]]$TargetIds, [int]$FirstTargetId, [int[]]$SourceIds, [string]$SourcePath, [hashtable]$Map, $Candidates)
    $ranges = @{}
    foreach ($targetId in $TargetIds) {
        if ($targetId -eq $FirstTargetId) { continue }
        foreach ($change in (Get-ChangesetChanges $targetId)) {
            foreach ($source in $change.mergeSources) {
                if (-not $source) { continue }
                $key = ([string]$source.serverItem).ToLowerInvariant()
                if (-not $ranges.ContainsKey($key)) { $ranges[$key] = [System.Collections.Generic.List[object]]::new() }
                $ranges[$key].Add(@([int]$source.versionFrom, [int]$source.versionTo, $targetId))
            }
        }
    }
    $partial = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($sourceId in $SourceIds) {
        if ($Map.ContainsKey($sourceId) -and $Map[$sourceId].Contains($FirstTargetId)) { continue }
        $merged = 0; $unmerged = 0
        $targets = [System.Collections.Generic.SortedSet[int]]::new()
        foreach ($change in (Get-ChangesetChanges $sourceId)) {
            if ($change.isFolder -or -not $change.path.StartsWith($SourcePath, [StringComparison]::OrdinalIgnoreCase)) { continue }
            $key = $change.path.ToLowerInvariant()
            $first = $null
            while ($key) {
                if ($ranges.ContainsKey($key)) { foreach ($range in $ranges[$key]) { if ($range[1] -ge $sourceId -and ($null -eq $first -or $range[2] -lt $first)) { $first = $range[2] } } }
                $cut = $key.LastIndexOf('/')
                $key = if ($cut -gt 0) { $key.Substring(0, $cut) } else { "" }
            }
            if ($null -ne $first) { $merged++; [void]$targets.Add($first) } else { $unmerged++ }
        }
        if ($merged + $unmerged -eq 0) { continue }
        if ($null -ne $Candidates) {
            # Visual Studio decides: listed = not merged (or partial when flagged); unlisted = merged.
            if ($Candidates.ContainsKey($sourceId)) {
                if ($Candidates[$sourceId] -and $merged -gt 0) { $Map[$sourceId] = [System.Collections.Generic.List[int]]::new($targets); [void]$partial.Add($sourceId) }
                elseif ($Candidates[$sourceId]) { [void]$Map.Remove($sourceId); [void]$partial.Add($sourceId) }
                else { [void]$Map.Remove($sourceId) }
            } elseif ($merged -gt 0) { $Map[$sourceId] = [System.Collections.Generic.List[int]]::new($targets) }
            continue
        }
        if ($merged -eq 0) { [void]$Map.Remove($sourceId); continue }
        $Map[$sourceId] = [System.Collections.Generic.List[int]]::new($targets)
        if ($unmerged -gt 0) { [void]$partial.Add($sourceId) }
    }
    return , $partial
}
$workItemCache = @{}
function Get-WorkItems {
    param([int[]]$Ids)
    $missing = @($Ids | Where-Object { -not $workItemCache.ContainsKey($_) } | Select-Object -Unique)
    for ($i = 0; $i -lt $missing.Count; $i += 200) {
        $batch = $missing[$i..([Math]::Min($i + 199, $missing.Count - 1))]
        $uri = "$projectUrl/_apis/wit/workitems?ids=$($batch -join ',')&`$expand=relations&errorPolicy=omit&api-version=7.1"
        foreach ($item in @((Invoke-Ado $uri).value)) { if ($item) { $workItemCache[[int]$item.id] = $item } }
    }
}

function Resolve-WorkItem {
    param([int]$Id)
    Get-WorkItems @($Id)
    $item = $workItemCache[$Id]
    for ($level = 0; $item -and $targetTypes -notcontains [string]$item.fields.'System.WorkItemType' -and $level -lt [int]$settings.MaxParentLevels; $level++) {
        $parentLink = @($item.relations) | Where-Object { $_ -and $_.rel -eq 'System.LinkTypes.Hierarchy-Reverse' } | Select-Object -First 1
        if (-not $parentLink) { break }
        $parentId = [int](([string]$parentLink.url -split '/')[-1])
        Get-WorkItems @($parentId)
        if (-not $workItemCache.ContainsKey($parentId)) { break }
        $item = $workItemCache[$parentId]
    }
    return $item
}

function Format-Day {
    param($Value)
    if ([string]::IsNullOrWhiteSpace([string]$Value)) { return "" }
    $instant = [DateTimeOffset]::Parse([string]$Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal)
    return [TimeZoneInfo]::ConvertTime($instant, $timeZone).ToString("yyyy-MM-dd")
}

Write-Host "Listing Dev changesets..."
$devIds = Get-BranchChangesetIds $branches.Dev
Write-Host "Found $($devIds.Count) Dev changesets. Listing Main and SIT changesets..."
$mainIds = Get-BranchChangesetIds $branches.Main
$sitIds = Get-BranchChangesetIds $branches.SIT

Initialize-ChangeCache $devIds "Dev"
Initialize-ChangeCache $mainIds "Main"
Initialize-ChangeCache $sitIds "SIT"
$partialMerged = @{}
$candidates = @{
    Main = Get-MergeCandidates $branches.Dev $branches.Main
    SIT  = Get-MergeCandidates $branches.Main $branches.SIT
}
$devToMain = Get-MergeMap -TargetIds $mainIds -SourceIds $devIds -SourceIndex (Get-PathIndex $devIds "Dev") -SourcePath $branches.Dev -Label "Main"
$mainToSit = Get-MergeMap -TargetIds $sitIds -SourceIds $mainIds -SourceIndex (Get-PathIndex $mainIds "Main") -SourcePath $branches.Main -Label "SIT"

Write-Host "Reading linked work items..."
$linkedByChangeset = @{}
$headers = $Headers; $url = $orgUrl
$links = $devIds | ForEach-Object -ThrottleLimit $throttle -Parallel {
    $id = $_
    for ($attempt = 1; $attempt -le 4; $attempt++) {
        try {
            $r = Invoke-RestMethod -Uri "$($using:url)/_apis/tfvc/changesets/$id/workItems?api-version=7.1" -Headers $using:headers -ErrorAction Stop
            return @{ id = $id; ids = @($r.value | ForEach-Object { [int]$_.id }) }
        } catch { if ($attempt -eq 4) { throw }; Start-Sleep -Seconds (2 * $attempt) }
    }
}
foreach ($link in $links) { $linkedByChangeset[[int]$link.id] = @($link.ids) }
Get-WorkItems @($linkedByChangeset.Values | ForEach-Object { $_ })

$fields = $settings.Fields
$rows = [System.Collections.Generic.List[object]]::new()
foreach ($devId in $devIds) {
    $workItems = @()
    foreach ($linkedId in $linkedByChangeset[$devId]) {
        $resolved = Resolve-WorkItem $linkedId
        if (-not $resolved -or $ignoredTypes -contains [string]$resolved.fields.'System.WorkItemType') { continue }
        $workItems += $resolved
    }
    if ($workItems.Count -eq 0) { $workItems = @($null) }

    # One row per Dev -> Main -> SIT path; a changeset is repeated, never combined.
    $paths = [System.Collections.Generic.List[object]]::new()
    $mains = @(if ($devToMain.ContainsKey($devId)) { $devToMain[$devId] } else { $null })
    foreach ($mainId in $mains) {
        $sits = @(if ($null -ne $mainId -and $mainToSit.ContainsKey($mainId)) { $mainToSit[$mainId] } else { $null })
        foreach ($sitId in $sits) {
            $paths.Add(@{
                main = if ($null -ne $mainId) { [string]$mainId } else { $notDeployed }
                sit  = if ($null -ne $sitId) { [string]$sitId } else { $notDeployed }
                partialMain = if ($partialMerged["Main"].Contains($devId)) { "Yes" } else { "No" }
                partialSit = if ($null -ne $mainId -and $partialMerged["SIT"].Contains([int]$mainId)) { "Yes" } else { "No" }
            })
        }
    }

    foreach ($workItem in $workItems) {
        foreach ($path in $paths) {
            $f = if ($workItem) { $workItem.fields } else { $null }
            $values = [ordered]@{
                adoId = if ($workItem) { [string]$workItem.id } else { "" }
                type  = if ($f) { [string]$f.'System.WorkItemType' } else { "" }
                title = if ($f) { [string]$f.'System.Title' } else { "" }
                areaPath = if ($f) { [string]$f.'System.AreaPath' } else { "" }
                state = if ($f) { [string]$f.'System.State' } else { "" }
                buildStatus = if ($f) { [string]$f.($fields.BuildStatus) } else { "" }
                fdsId = if ($f) { [string]$f.($fields.FDSID) } else { "" }
                rootCause = if ($f) { [string]$f.($fields.RootCause) } else { "" }
                created = if ($f) { Format-Day $f.($fields.CreatedDate) } else { "" }
                closed = if ($f) { Format-Day $f.($fields.ClosedDate) } else { "" }
                dev = [string]$devId
                main = $path.main
                sit = $path.sit
                partialMain = $path.partialMain
                partialSit = $path.partialSit
                comment = [string]$changesetComments[[int]$devId]
            }
            $rows.Add(@{ values = $values; issues = @{} })
        }
    }
}

$labels = [ordered]@{
    adoId = "ADO ID"; type = "Work Item Type"; title = "Title"; areaPath = "Area Path"; state = "State"; buildStatus = "Build Status"
        fdsId = "FDS ID"; rootCause = "Root Cause"; created = "Created Date"; closed = "Closed Date"; dev = "Dev"; main = "Main"; sit = "SIT"; partialMain = "Partially Merged to Main"; partialSit = "Partially Merged to SIT"; comment = "Dev Check-in Comment"
}
$columns = foreach ($key in $labels.Keys) { @{ key = $key; label = $labels[$key]; format = $(if ($key -in "created", "closed") { "date" } else { "text" }) } }
$top = @(
    foreach ($key in "adoId", "type", "title", "areaPath", "state", "buildStatus", "fdsId", "rootCause", "created", "closed") { @{ label = $labels[$key]; rowSpan = 2; colSpan = 1 } }
    @{ label = "Changeset"; rowSpan = 1; colSpan = 3 }
    foreach ($key in "partialMain", "partialSit", "comment") { @{ label = $labels[$key]; rowSpan = 2; colSpan = 1 } }
)
$bottom = @(foreach ($key in "dev", "main", "sit") { @{ label = $labels[$key]; rowSpan = 1; colSpan = 1 } })
$sheet = @{
    id = "deployment"; name = "Deployment Status"; columns = @($columns); rows = @($rows.ToArray())
    headerRows = @(@{ cells = $top }, @{ cells = $bottom })
}
$report = @{
    schemaVersion = 1;     generatedAt = [TimeZoneInfo]::ConvertTime([DateTimeOffset]::UtcNow, $timeZone).ToString("o")
        asOfDate = [TimeZoneInfo]::ConvertTime([DateTimeOffset]::UtcNow, $timeZone).ToString("yyyy-MM-dd"); source = "Azure DevOps TFVC: $($branches.Dev)"
    warnings = @(); issueRowCount = 0; sheets = @($sheet)
}

$OutputPath = [IO.Path]::GetFullPath($OutputPath)
$folder = Split-Path -Parent $OutputPath
[IO.Directory]::CreateDirectory($folder) | Out-Null
$temporaryPath = Join-Path $folder ("DeploymentStatus_" + [guid]::NewGuid().ToString("N") + ".tmp")
try {
    [IO.File]::WriteAllText($temporaryPath, ($report | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $temporaryPath -Destination $OutputPath -Force
}
finally {
    if (Test-Path -LiteralPath $temporaryPath) { Remove-Item -LiteralPath $temporaryPath }
}
Write-Host "Published $($rows.Count) deployment rows to $OutputPath."
