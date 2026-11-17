param(
    [Nullable[datetime]]$AsOfDate,
    [string]$OutputPath = ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\output\reports\DailyStatus.json'))),
    [string]$SourceDataPath
)

$ErrorActionPreference = "Stop"

$settingsPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\config\daily-status-settings.psd1'))
if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) { throw "Settings file not found: $settingsPath" }
$settings = Import-PowerShellDataFile -LiteralPath $settingsPath
$requiredFields = @("DevContributor1", "DevContributor2", "DevContributor3", "TdsStatus", "BuildStatus", "SessionStart", "SessionEnd", "OriginalEstimate", "DelayFrom", "DelayReason", "BlockedReason", "FutWave", "FdsReviewGate", "DevelopmentDetails")
$requiredTasks = @("handover", "design", "document", "review", "build", "code", "codeReview", "functional")
foreach ($check in @(
    @($settings, "root", @("TimeZoneId", "NonWorkingDays", "FdsKeyMarker", "Queries", "Tasks", "Fields")),
    @($settings.Queries, "Queries", @("tds", "build", "design")),
    @($settings.Tasks, "Tasks", $requiredTasks),
    @($settings.Fields, "Fields", $requiredFields)
)) {
    $table, $tableName, $tableKeys = $check
    foreach ($tableKey in $tableKeys) {
        if ($table -isnot [hashtable] -or -not $table.ContainsKey($tableKey)) { throw "Setting '$tableName.$tableKey' is missing from $settingsPath." }
    }
}
foreach ($queryKey in @("tds", "build", "design")) {
    foreach ($queryProperty in @("Id", "Name")) {
        if ($settings.Queries[$queryKey] -isnot [hashtable] -or [string]::IsNullOrWhiteSpace([string]$settings.Queries[$queryKey][$queryProperty])) { throw "Setting 'Queries.$queryKey.$queryProperty' is missing from $settingsPath." }
    }
}
foreach ($taskKey in $requiredTasks) {
    foreach ($taskProperty in @("Source", "Prefix")) {
        if ($settings.Tasks[$taskKey] -isnot [hashtable] -or [string]::IsNullOrWhiteSpace([string]$settings.Tasks[$taskKey][$taskProperty])) { throw "Setting 'Tasks.$taskKey.$taskProperty' is missing from $settingsPath." }
    }
    if ($settings.Tasks[$taskKey].Source -notin @("tds", "build")) { throw "Setting 'Tasks.$taskKey.Source' must be 'tds' or 'build'." }
}
$F = $settings.Fields
$nonWorkingDays = @($settings.NonWorkingDays | ForEach-Object { [string]$_ })
$workingDaysPerWeek = 7 - @($nonWorkingDays | Select-Object -Unique).Count
$fdsKeyMarker = [string]$settings.FdsKeyMarker
if ([string]::IsNullOrEmpty($fdsKeyMarker)) { throw "Setting 'FdsKeyMarker' must not be empty." }

if ($null -eq $AsOfDate) {
    $AsOfDate = [TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([DateTimeOffset]::Now, [string]$settings.TimeZoneId).Date
}
$AsOfDate = ([datetime]$AsOfDate).Date
$warnings = [System.Collections.Generic.List[string]]::new()
$networkDays = {
    param([datetime]$Start, [datetime]$End)
    $sign = 1
    if ($End.Date -lt $Start.Date) {
        $swap = $Start; $Start = $End; $End = $swap; $sign = -1
    }
    $days = ($End.Date - $Start.Date).Days + 1
    $count = [math]::Floor($days / 7) * $workingDaysPerWeek
    for ($i = 0; $i -lt ($days % 7); $i++) {
        $day = $Start.AddDays($i).DayOfWeek
        if ($day.ToString() -notin $nonWorkingDays) { $count++ }
    }
    return $sign * $count
}

$tdsHeaders = @(
    "ID", "Work Item Type", "Title", "Assigned To", $F.DevContributor1, $F.DevContributor2,
    "State", $F.TdsStatus, "Start Date", "Target Date", $F.SessionStart, $F.SessionEnd,
    "Area Path", $F.OriginalEstimate, "Completed Work", "Remaining Work",
    $F.DelayFrom, $F.DelayReason, $F.BlockedReason, $F.FutWave
)
$buildDesignHeaders = @($F.FdsReviewGate, $F.DevelopmentDetails)
$buildHeaders = @(
    "ID", "Work Item Type", "Title", "Assigned To", $F.DevContributor1, $F.DevContributor2,
    $F.DevContributor3, "State", $F.BuildStatus, "Start Date", "Target Date",
    $F.SessionStart, $F.SessionEnd, "Area Path", $F.OriginalEstimate,
    "Completed Work", "Remaining Work", $F.DelayFrom, $F.DelayReason, $F.BlockedReason, $F.FutWave
) + $buildDesignHeaders
$designHeaders = @("ID", "Title", "Area Path", $F.FdsReviewGate, $F.FutWave, "Assigned To", $F.DevelopmentDetails)
$queryDefinitions = @(
    @{ key = "tds"; id = [string]$settings.Queries.tds.Id; name = [string]$settings.Queries.tds.Name; headers = $tdsHeaders },
    @{ key = "build"; id = [string]$settings.Queries.build.Id; name = [string]$settings.Queries.build.Name; headers = $buildHeaders },
    @{ key = "design"; id = [string]$settings.Queries.design.Id; name = [string]$settings.Queries.design.Name; headers = @($designHeaders | Where-Object { $_ -notin $buildDesignHeaders }) }
)
$sources = @{}
$queryInfo = [System.Collections.Generic.List[object]]::new()

if ($SourceDataPath) {
    # Offline snapshots use the same extract column names; no ADO sign-in or writes.
    $snapshot = Get-Content -LiteralPath $SourceDataPath -Raw | ConvertFrom-Json -AsHashtable
    foreach ($definition in $queryDefinitions) {
        if (-not $snapshot.ContainsKey($definition.key)) { throw "Snapshot is missing '$($definition.key)'." }
        $sources[$definition.key] = @($snapshot[$definition.key])
    }
    $sourceLabel = "Offline snapshot"
}
else {
    . "$PSScriptRoot\..\config\ado-config.ps1"
    $baseUri = "https://dev.azure.com/$([uri]::EscapeDataString($Organization))/$([uri]::EscapeDataString($Project))/_apis/wit"
    Write-Host "Resolving the saved queries' ADO fields..."
    $fields = @( (Invoke-RestMethod -Uri "$baseUri/fields?api-version=7.1" -Headers $Headers -TimeoutSec 60).value )
    $knownFields = @{
        "ID" = "System.Id"; "Work Item Type" = "System.WorkItemType"; "Title" = "System.Title"
        "Assigned To" = "System.AssignedTo"; "State" = "System.State"; "Area Path" = "System.AreaPath"
        "Start Date" = "Microsoft.VSTS.Scheduling.StartDate"; "Target Date" = "Microsoft.VSTS.Scheduling.TargetDate"
        "Completed Work" = "Microsoft.VSTS.Scheduling.CompletedWork"; "Remaining Work" = "Microsoft.VSTS.Scheduling.RemainingWork"
    }
    $fieldMap = @{}
    foreach ($header in @(($tdsHeaders + $buildHeaders + $designHeaders) | Select-Object -Unique)) {
        if ($knownFields.ContainsKey($header)) {
            $matches = @($fields | Where-Object referenceName -EQ $knownFields[$header])
        }
        else {
            $matches = @($fields | Where-Object {
                $_.name -eq $header -or $_.referenceName -eq $header -or $_.referenceName.EndsWith(".$header", [StringComparison]::OrdinalIgnoreCase)
            })
        }
        if ($matches.Count -ne 1) { throw "ADO field '$header' must resolve uniquely; found $($matches.Count) matches." }
        $fieldMap[$header] = $matches[0]
    }
    foreach ($definition in $queryDefinitions) {
        Write-Host "Refreshing $($definition.name)..."
        $query = Invoke-RestMethod -Uri "$baseUri/wiql/$($definition.id)?api-version=7.1" -Headers $Headers -TimeoutSec 60
        if ($query.queryType -eq "flat") {
            $ids = @($query.workItems | ForEach-Object { [int]$_.id })
        }
        elseif ($query.queryType -in @("oneHop", "tree")) {
            # Excel's flat export includes both parent PBIs and their linked tasks.
            $orderedIds = [System.Collections.Generic.List[int]]::new()
            $seenIds = [System.Collections.Generic.HashSet[int]]::new()
            foreach ($relation in $query.workItemRelations) {
                foreach ($item in @($relation.source, $relation.target)) {
                    if ($null -ne $item -and $seenIds.Add([int]$item.id)) { $orderedIds.Add([int]$item.id) }
                }
            }
            $ids = @($orderedIds.ToArray())
        }
        else { throw "Unsupported query type '$($query.queryType)' for '$($definition.name)'." }
        $items = @{}
        for ($offset = 0; $offset -lt $ids.Count; $offset += 200) {
            $last = [math]::Min($offset + 199, $ids.Count - 1)
            $body = @{
                ids = @($ids[$offset..$last])
                fields = @($definition.headers | ForEach-Object { $fieldMap[$_].referenceName })
                asOf = $query.asOf
                errorPolicy = "Fail"
            } | ConvertTo-Json -Depth 6
            $batch = Invoke-RestMethod -Uri "$baseUri/workitemsbatch?api-version=7.1" -Method Post -Headers $Headers -ContentType "application/json" -Body $body -TimeoutSec 60
            foreach ($item in $batch.value) { $items[[int]$item.id] = $item }
        }
        $rows = [System.Collections.Generic.List[object]]::new()
        foreach ($id in $ids) {
            if (-not $items.ContainsKey($id)) { throw "ADO did not return work item $id. The previous report has not been replaced." }
            $row = [ordered]@{}
            foreach ($header in $definition.headers) {
                $field = $fieldMap[$header]
                $value = $items[$id].fields.($field.referenceName)
                if ($null -ne $value -and $field.type -eq "dateTime") {
                    $value = ([DateTimeOffset]::Parse([string]$value)).ToString("yyyy-MM-dd")
                }
                elseif ($null -ne $value -and $field.type -eq "html") {
                    $text = [regex]::Replace([string]$value, "(?i)<br\s*/?>|</(?:p|div|li|tr|h[1-6])\s*>", "`n")
                    $value = [System.Net.WebUtility]::HtmlDecode([regex]::Replace($text, "<[^>]+>", "")).Trim()
                }
                elseif ($null -ne $value -and $value -isnot [string] -and $value.PSObject.Properties["displayName"]) {
                    $value = [string]$value.displayName
                }
                elseif ($null -ne $value -and $value -isnot [ValueType] -and $value -isnot [string]) {
                    throw "Unsupported value for ADO field '$header' on work item $id."
                }
                $row[$header] = $value
            }
            $rows.Add($row)
        }
        $sources[$definition.key] = @($rows.ToArray())
        $queryInfo.Add(@{ name = $definition.name; id = $definition.id; asOf = $query.asOf; count = $ids.Count })
    }
    $sourceLabel = "Azure DevOps"
}

$buildItemsById = @{}
foreach ($buildItem in $sources.build) {
    $id = [int]$buildItem["ID"]
    if ($buildItemsById.ContainsKey($id)) { throw "Duplicate work item $id in Build Tracker." }
    $buildItemsById[$id] = $buildItem
}
foreach ($designItem in $sources.design) {
    $id = [int]$designItem["ID"]
    if (-not $buildItemsById.ContainsKey($id)) {
        throw "Design work item $id is missing from the Build Tracker query. Review Gate and Development Details cannot be sourced from Build Tracker."
    }
    $buildItem = $buildItemsById[$id]
    foreach ($header in $buildDesignHeaders) {
        if (-not $buildItem.Contains($header)) { throw "Build Tracker work item $id is missing the '$header' field in the source snapshot." }
        $designItem[$header] = $buildItem[$header]
    }
}

$sheets = [System.Collections.Generic.List[object]]::new()
foreach ($definition in $queryDefinitions[0..1]) {
    $isTds = $definition.key -eq "tds"
    $calculatedHeaders = @("% Actual work Completed", "(today - start date)/(finish date- start date)", "% Expected Work completed", "Status (If remaining work more than bandwidth)")
    $headers = @($definition.headers) + $calculatedHeaders
    $columns = @($headers | ForEach-Object {
        @{ key = $_; label = $_; format = $(if ($_ -in $calculatedHeaders[0..2]) { "percent" } else { "text" }) }
    })
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($source in $sources[$definition.key]) {
        $values = [ordered]@{}
        $issues = @{}
        foreach ($header in $definition.headers) { $values[$header] = $source[$header] }
        $estimate = $source[$F.OriginalEstimate]
        $completed = $source["Completed Work"]
        # IFERROR(completed / estimate, 0), including Excel's blank-as-zero arithmetic.
        $actual = if ($null -ne $estimate -and [double]$estimate -ne 0) { [double]$completed / [double]$estimate } else { 0 }
        $values[$calculatedHeaders[0]] = $actual
        $start = $source["Start Date"]
        $finish = $source["Target Date"]
        $ratio = $null; $expected = $null
        if ($start -and $finish) {
            $startDate = [datetime]::Parse([string]$start).Date
            $finishDate = [datetime]::Parse([string]$finish).Date
            if ($finishDate -lt $startDate) {
                $issues[$calculatedHeaders[1]] = "Target Date is before Start Date."
            }
            else {
                $denominator = & $networkDays $startDate $finishDate
                if ($denominator -ne 0) { $ratio = (& $networkDays $startDate $AsOfDate) / $denominator }
                else { $issues[$calculatedHeaders[1]] = "The planned date range contains no weekdays." }
                if ($AsOfDate -lt $startDate) { $expected = 0 }
                elseif ($AsOfDate -gt $finishDate) { $expected = 1 }
                else { $expected = $ratio }
            }
        }
        else { $issues[$calculatedHeaders[1]] = "Start Date or Target Date is missing." }
        $values[$calculatedHeaders[1]] = $ratio
        $values[$calculatedHeaders[2]] = $expected
        $values[$calculatedHeaders[3]] = if ($null -eq $expected) { "Needs data" } elseif ($expected -gt $actual) { "Delayed" } else { "On Track" }
        if ($null -eq $expected) {
            $issues[$calculatedHeaders[2]] = $issues[$calculatedHeaders[1]]
            $issues[$calculatedHeaders[3]] = $issues[$calculatedHeaders[1]]
        }
        $rows.Add(@{ values = $values; issues = $issues })
    }
    $sheets.Add(@{ id = $definition.key; name = $(if ($isTds) { "TDS Tracker" } else { "Build Tracker" }); columns = $columns; rows = @($rows.ToArray()); headerRows = @() })
}
$statusLabels = @(
    "Title", "FDS Name", "Area Path", "FDS Review Gate", "Wave", "PIC",
    "Status", "Start Date", "Finish Date", "Start Date", "Finish Date", "Delay(In Days)", "Delay reason",
    "Status", "Start Date", "Finish Date", "Start Date", "Finish Date", "Delay(In Days)", "Delay Reason",
    "Status", "Start Date", "Finish Date", "Start Date", "Finish Date", "Delay(In Days)", "Delay Reason",
    "Status", "Start Date", "Finish Date", "Start Date", "Finish Date", "Delay(In Days)", "Delay Reason"
)
$statusKeys = @("A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z", "AA", "AB", "AC", "AD", "AE", "AF", "AG", "AH")
$statusColumns = for ($i = 0; $i -lt $statusKeys.Count; $i++) {
    $group = if ($i -lt 6) { "" } elseif ($i -lt 13) { "FDS Handover" } elseif ($i -lt 20) { "TDS" } elseif ($i -lt 27) { "Build & UT" } else { "Handover to Functional" }
    $subgroup = if ($statusKeys[$i] -in @("H", "I", "O", "P", "V", "W", "AC", "AD")) { "Planned" } elseif ($statusKeys[$i] -in @("J", "K", "Q", "R", "X", "Y", "AE", "AF")) { "Actual" } else { "" }
    @{ key = $statusKeys[$i]; label = $statusLabels[$i]; filterLabel = (@($group, $subgroup, $statusLabels[$i]) | Where-Object { $_ }) -join " - "; format = "text" }
}
$headerTop = [System.Collections.Generic.List[object]]::new()
foreach ($label in $statusLabels[0..5]) { $headerTop.Add(@{ label = $label; rowSpan = 3; colSpan = 1 }) }
foreach ($group in @(
    @("FDS Handover to Dev Team", "FDS Handover Delay?"),
    @("TDS(Including Review)", "TDS Delay?"),
    @("Build & UT(Including Review)", "Build Delay?"),
    @("Handover to Functional for FUT", "Handover to Functional Delay?")
)) {
    $headerTop.Add(@{ label = $group[0]; rowSpan = 1; colSpan = 5 })
    $headerTop.Add(@{ label = $group[1]; rowSpan = 1; colSpan = 2 })
}
$headerMiddle = [System.Collections.Generic.List[object]]::new()
$headerBottom = [System.Collections.Generic.List[object]]::new()
for ($i = 0; $i -lt 4; $i++) {
    foreach ($cell in @(
        @{ label = "Status"; rowSpan = 2; colSpan = 1 },
        @{ label = "Planned"; rowSpan = 1; colSpan = 2 },
        @{ label = "Actual"; rowSpan = 1; colSpan = 2 },
        @{ label = "Delay(In Days)"; rowSpan = 2; colSpan = 1 },
        @{ label = "Delay Reason"; rowSpan = 2; colSpan = 1 }
    )) { $headerMiddle.Add($cell) }
    foreach ($label in @("Start Date", "Finish Date", "Start Date", "Finish Date")) {
        $headerBottom.Add(@{ label = $label; rowSpan = 1; colSpan = 1 })
    }
}
$statusRows = [System.Collections.Generic.List[object]]::new()
$miniRows = [System.Collections.Generic.List[object]]::new()
foreach ($design in $sources.design) {
    $values = [ordered]@{}
    foreach ($key in $statusKeys) { $values[$key] = $null }
    $issues = @{}
    $title = [string]$design["Title"]
    $keyIndex = $title.IndexOf($fdsKeyMarker, [StringComparison]::Ordinal)
    $fds = if ($keyIndex -ge 0) { $title.Substring($keyIndex + $fdsKeyMarker.Length) } else { $null }
    $values.A = $title; $values.B = $fds; $values.C = $design["Area Path"]
    $values.D = $design[$F.FdsReviewGate]; $values.E = $design[$F.FutWave]; $values.F = $design["Assigned To"]
    if (-not $fds) { $issues.B = "Title has no $fdsKeyMarker lookup key." }
    $lookups = @{}
    foreach ($lookup in @($requiredTasks | ForEach-Object {
        @{ key = $_; source = [string]$settings.Tasks[$_].Source; prefix = [string]$settings.Tasks[$_].Prefix }
    })) {
        # Excel XLOOKUP wildcard mode: case-insensitive, first match, suffix anchored.
        $pattern = "^.*$([regex]::Escape($lookup.prefix)).*$([regex]::Escape([string]$fds))$"
        $matches = @(if ($fds) { $sources[$lookup.source] | Where-Object { [string]$_["Title"] -imatch $pattern } })
        $lookups[$lookup.key] = if ($matches.Count -gt 0) { $matches[0] } else { $null }
        if ($matches.Count -gt 1) { $warnings.Add("$($design['ID']): multiple '$($lookup.prefix)' matches; the first query result is used, as in Excel.") }
    }
    $mappings = @{
        G = @("handover", "State"); H = @("handover", "Start Date"); I = @("handover", "Target Date")
        J = @("handover", $F.SessionStart); K = @("handover", $F.SessionEnd)
        N = @("design", $F.TdsStatus); O = @("document", "Start Date"); P = @("review", "Target Date")
        Q = @("document", $F.SessionStart); R = @("review", $F.SessionEnd)
        U = @("build", $F.BuildStatus); V = @("code", "Start Date"); W = @("codeReview", "Target Date")
        X = @("code", $F.SessionStart); Y = @("codeReview", $F.SessionEnd)
        AB = @("functional", "State"); AC = @("functional", "Start Date"); AD = @("functional", "Target Date")
        AE = @("functional", $F.SessionStart); AF = @("functional", $F.SessionEnd)
    }
    foreach ($key in $mappings.Keys) {
        $mapping = $mappings[$key]
        $match = $lookups[$mapping[0]]
        if ($null -eq $match) { $issues[$key] = "No matching $($mapping[0]) task for this FDS key." }
        else { $values[$key] = $match[$mapping[1]] }
    }
    foreach ($delay in @(
        @{ planned = "I"; actual = "K"; days = "L"; reason = "M"; lookup = "handover"; completedDifference = $true },
        @{ planned = "P"; actual = "R"; days = "S"; reason = "T"; lookup = "review"; completedDifference = $false },
        @{ planned = "W"; actual = "Y"; days = "Z"; reason = "AA"; lookup = "codeReview"; completedDifference = $false },
        @{ planned = "AD"; actual = "AF"; days = "AG"; reason = "AH"; lookup = "functional"; completedDifference = $false }
    )) {
        $planned = $values[$delay.planned]; $actual = $values[$delay.actual]
        if ($actual -and -not $delay.completedDifference) { $days = 0 }
        elseif (-not $planned) {
            $days = $null
            $issues[$delay.days] = "Planned finish date is missing; delay cannot be calculated."
            $issues[$delay.reason] = $issues[$delay.days]
        }
        elseif ($actual) {
            $days = [math]::Max(0, ([datetime]::Parse([string]$actual).Date - [datetime]::Parse([string]$planned).Date).Days)
        }
        else {
            $days = [math]::Max(0, (& $networkDays ([datetime]::Parse([string]$planned).Date) $AsOfDate) - 1)
        }
        $values[$delay.days] = $days
        if ($null -ne $days -and $days -ne 0) {
            $match = $lookups[$delay.lookup]
            if ($null -ne $match) { $values[$delay.reason] = $match[$F.DelayReason] }
        }
    }
    $statusRows.Add(@{ values = $values; issues = $issues })
    $mini = [ordered]@{
        A = $values.A; B = $values.B; C = $values.D; D = $values.E; E = $values.F
        F = $values.G; G = $values.N; H = $values.U; I = $values.AD
        J = $design[$F.DevelopmentDetails]; K = $values.C; L = $values.AB
    }
    $miniIssues = @{}
    foreach ($pair in @(@("B", "B"), @("F", "G"), @("G", "N"), @("H", "U"), @("I", "AD"), @("L", "AB"))) {
        if ($issues.ContainsKey($pair[1])) { $miniIssues[$pair[0]] = $issues[$pair[1]] }
    }
    $miniRows.Add(@{ values = $mini; issues = $miniIssues })
}
$sheets.Add(@{
    id = "status"; name = "Status"; columns = @($statusColumns); rows = @($statusRows.ToArray())
    headerRows = @(
        @{ cells = @($headerTop.ToArray()) },
        @{ cells = @($headerMiddle.ToArray()) },
        @{ cells = @($headerBottom.ToArray()) }
    )
})
$miniLabels = @("Title", "FDS Name", "FDS Review Gate", "Wave", "PIC", "FDS Handover to Dev Team", "TDS(Including Review)", "Build & UT(Including Review)", "Build Closure Date", "Remarks", "Area Path", "Handover to Functional for FUT")
$miniColumns = for ($i = 0; $i -lt $miniLabels.Count; $i++) {
    @{ key = $statusKeys[$i]; label = $miniLabels[$i]; format = "text" }
}
$sheets.Add(@{ id = "mini"; name = "Mini Status"; columns = @($miniColumns); rows = @($miniRows.ToArray()); headerRows = @() })

$issueCount = 0
foreach ($sheet in $sheets) {
    foreach ($row in $sheet.rows) { if ($row.issues.Count -gt 0) { $issueCount++ } }
}
$report = @{
    schemaVersion = 1; generatedAt = [DateTimeOffset]::Now.ToString("o")
    asOfDate = $AsOfDate.ToString("yyyy-MM-dd"); source = $sourceLabel
    queries = @($queryInfo.ToArray()); warnings = @($warnings.ToArray())
    issueRowCount = $issueCount; sheets = @($sheets.ToArray())
}
$OutputPath = [IO.Path]::GetFullPath($OutputPath)
$folder = Split-Path -Parent $OutputPath
[IO.Directory]::CreateDirectory($folder) | Out-Null
$temporaryPath = Join-Path $folder ("DailyStatus_" + [guid]::NewGuid().ToString("N") + ".tmp")
try {
    $report | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $temporaryPath -Encoding utf8
    Move-Item -LiteralPath $temporaryPath -Destination $OutputPath -Force
}
finally {
    if (Test-Path -LiteralPath $temporaryPath) { Remove-Item -LiteralPath $temporaryPath }
}
Write-Host "Published four worksheets to $OutputPath ($issueCount rows have data warnings)."