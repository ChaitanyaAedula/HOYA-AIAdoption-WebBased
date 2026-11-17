# ============================================================
# SCRIPT: test-report.ps1
# ============================================================

# ============================================================
# 1. LOAD CONFIGURATION
# ============================================================

$SettingsPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\config\test-report-settings.psd1'))
if (!(Test-Path -LiteralPath $SettingsPath -PathType Leaf)) { throw "Settings file not found: $SettingsPath" }
$TestReportSettings = Import-PowerShellDataFile -LiteralPath $SettingsPath
foreach ($Check in @(
    @($TestReportSettings, 'root', @('TimeZoneId', 'TargetDateFieldName', 'CycleSuitePrefix', 'CycleSuiteNamePattern', 'DefaultCycleLabel', 'UnassignedLabel', 'UnnamedSuiteLabel', 'Statuses', 'Sheets', 'Titles', 'OutputFilePrefix')),
    @($TestReportSettings.Statuses, 'Statuses', @('Passed', 'Failed', 'Blocked', 'NotApplicable', 'OtherExecuted')),
    @($TestReportSettings.Sheets, 'Sheets', @('OverallProgress', 'AreaProgress', 'E2EProgress', 'ProgressSource')),
    @($TestReportSettings.Titles, 'Titles', @('Overall', 'Area'))
)) {
    $CheckTable, $CheckName, $CheckKeys = $Check
    foreach ($CheckKey in $CheckKeys) {
        if ($CheckTable -isnot [hashtable] -or !$CheckTable.ContainsKey($CheckKey)) { throw "Setting '$CheckName.$CheckKey' is missing from $SettingsPath." }
    }
}
foreach ($RequiredText in @(
    @('TimeZoneId', $TestReportSettings.TimeZoneId), @('TargetDateFieldName', $TestReportSettings.TargetDateFieldName),
    @('DefaultCycleLabel', $TestReportSettings.DefaultCycleLabel), @('UnassignedLabel', $TestReportSettings.UnassignedLabel),
    @('UnnamedSuiteLabel', $TestReportSettings.UnnamedSuiteLabel), @('OutputFilePrefix', $TestReportSettings.OutputFilePrefix),
    @('Sheets.OverallProgress', $TestReportSettings.Sheets.OverallProgress), @('Sheets.AreaProgress', $TestReportSettings.Sheets.AreaProgress),
    @('Sheets.E2EProgress', $TestReportSettings.Sheets.E2EProgress), @('Sheets.ProgressSource', $TestReportSettings.Sheets.ProgressSource),
    @('Titles.Overall', $TestReportSettings.Titles.Overall), @('Titles.Area', $TestReportSettings.Titles.Area)
)) {
    if ([string]::IsNullOrWhiteSpace([string]$RequiredText[1])) { throw "Setting '$($RequiredText[0])' must not be empty in $SettingsPath." }
}
$SheetNameList = @($TestReportSettings.Sheets.OverallProgress, $TestReportSettings.Sheets.AreaProgress, $TestReportSettings.Sheets.E2EProgress, $TestReportSettings.Sheets.ProgressSource)
if (@($SheetNameList | Select-Object -Unique).Count -ne 4) { throw "The four names in 'Sheets' must be different (see $SettingsPath)." }
foreach ($SheetNameCheck in $SheetNameList) {
    if ([string]$SheetNameCheck -match '[\\/?*:\[\]]' -or ([string]$SheetNameCheck).Length -gt 31) { throw "Sheet name '$SheetNameCheck' is not valid for Excel (max 31 characters, none of \ / ? * : [ ])." }
}
function ConvertTo-StatusList {
    param($Values)
    return @($Values | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ })
}
$PassedStatuses = @(ConvertTo-StatusList $TestReportSettings.Statuses.Passed)
$FailedStatuses = @(ConvertTo-StatusList $TestReportSettings.Statuses.Failed)
$BlockedStatuses = @(ConvertTo-StatusList $TestReportSettings.Statuses.Blocked)
$NotApplicableStatuses = @(ConvertTo-StatusList $TestReportSettings.Statuses.NotApplicable)
$ExecutedStatuses = @($PassedStatuses + $FailedStatuses + $BlockedStatuses + $NotApplicableStatuses + @(ConvertTo-StatusList $TestReportSettings.Statuses.OtherExecuted))

. "$PSScriptRoot\..\config\ado-config.ps1"


# ============================================================
# 2. CONFIGURATION
# ============================================================

$ApiVersion = "7.1"

$Cycle1OverallProgressSheet = [string]$TestReportSettings.Sheets.OverallProgress
$Cycle1AreaProgressSheet    = [string]$TestReportSettings.Sheets.AreaProgress
$Cycle1E2EProgressSheet     = [string]$TestReportSettings.Sheets.E2EProgress


# ============================================================
# 3. REPORT TIME ZONE
# ============================================================

$ReportTimeZone = [System.TimeZoneInfo]::FindSystemTimeZoneById(
    [string]$TestReportSettings.TimeZoneId
)

$ReportToday = [System.TimeZoneInfo]::ConvertTime(
    [DateTimeOffset]::Now,
    $ReportTimeZone
).Date


# ============================================================
# 4. OUTPUT FILE
# ============================================================

$ReportTimestamp = Get-Date -Format "yyyyMMdd_HHmmss"

$ReportsFolder = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\output\reports'))

if (!(Test-Path $ReportsFolder)) {
    New-Item `
        -Path $ReportsFolder `
        -ItemType Directory `
        -Force | Out-Null
}

$OutputFile = Join-Path `
    $ReportsFolder `
    "$($TestReportSettings.OutputFilePrefix)_$ReportTimestamp.xlsx"

$TempFile = "$OutputFile.tmp.xlsx"


# ============================================================
# 5. IMPORT EXCEL MODULE
# ============================================================

if (!(Get-Module -ListAvailable -Name ImportExcel)) {

    throw @"
ImportExcel module is not installed.

Please run:

Install-Module ImportExcel -Scope CurrentUser
"@
}

Import-Module ImportExcel -ErrorAction Stop


# ============================================================
# 6. JSON PARSER
# ============================================================

function ConvertFrom-AdoJson {

    param(
        [Parameter(Mandatory)]
        [string]$Json
    )

    try {

        return (
            $Json |
            ConvertFrom-Json `
                -ErrorAction Stop
        )
    }
    catch {
        throw "Unable to parse ADO JSON: $($_.Exception.Message)"
    }
}


# ============================================================
# 7. ADO GET REQUEST
# ============================================================

function Invoke-AdoGet {

    param(
        [Parameter(Mandatory)]
        [string]$Uri
    )

    try {

        $Response = Invoke-WebRequest `
            -Uri $Uri `
            -Headers $Headers `
            -Method Get `
            -UseBasicParsing `
            -ErrorAction Stop

        $Data = ConvertFrom-AdoJson -Json $Response.Content

        $ContinuationToken = $null

        $ContinuationHeader =
            $Response.Headers["x-ms-continuationtoken"]

        if (
            $null -ne $ContinuationHeader -and
            -not [string]::IsNullOrWhiteSpace(
                [string]$ContinuationHeader
            )
        ) {
            $ContinuationToken =
                [string]$ContinuationHeader
        }

        return [PSCustomObject]@{
            Data              = $Data
            ContinuationToken = $ContinuationToken
        }
    }
    catch {

        throw "ADO API request failed: $($_.Exception.Message)"
    }
}


# ============================================================
# 8. GET COLLECTION
# ============================================================

function Get-Collection {

    param(
        $ResponseData
    )

    if ($null -eq $ResponseData) {
        return @()
    }

    if ($ResponseData -is [System.Collections.IDictionary]) {

        if ($ResponseData.Contains("value")) {
            return @($ResponseData["value"])
        }
    }

    if ($ResponseData.PSObject.Properties["value"]) {
        return @($ResponseData.value)
    }

    return @($ResponseData)
}


# ============================================================
# 9. GET OBJECT VALUE
# ============================================================

function Get-ObjectValue {

    param(
        $Object,
        [string]$PropertyName
    )

    if ($null -eq $Object) {
        return $null
    }

    if ($Object -is [System.Collections.IDictionary]) {
        return $Object[$PropertyName]
    }

    $Property =
        $Object.PSObject.Properties[$PropertyName]

    if ($Property) {
        return $Property.Value
    }

    return $null
}


# ============================================================
# 10. GET IDENTITY NAME
# ============================================================

function Get-IdentityName {

    param(
        $Identity
    )

    if ($null -eq $Identity) {
        return ""
    }

    if ($Identity -is [string]) {
        return [string]$Identity
    }

    $DisplayName =
        Get-ObjectValue `
            -Object $Identity `
            -PropertyName "displayName"

    if ($DisplayName) {
        return [string]$DisplayName
    }

    $UniqueName =
        Get-ObjectValue `
            -Object $Identity `
            -PropertyName "uniqueName"

    if ($UniqueName) {
        return [string]$UniqueName
    }

    return ""
}


# ============================================================
# 11. GET WORK ITEM FIELD
# ============================================================

function Get-FieldValue {

    param(
        $WorkItem,
        [string]$FieldName
    )

    if ($null -eq $WorkItem) {
        return $null
    }

    $Fields =
        Get-ObjectValue `
            -Object $WorkItem `
            -PropertyName "fields"

    if ($null -eq $Fields) {
        return $null
    }

    if ($Fields -is [System.Collections.IDictionary]) {
        return $Fields[$FieldName]
    }

    $Property =
        $Fields.PSObject.Properties[$FieldName]

    if ($Property) {
        return $Property.Value
    }

    return $null
}


# ============================================================
# 12. VALIDATE ADO DATE
# ============================================================

function Test-ValidAdoDate {

    param(
        $Value
    )

    if ($null -eq $Value) {
        return $false
    }

    $DateText = [string]$Value

    if ([string]::IsNullOrWhiteSpace($DateText)) {
        return $false
    }

    $DateText = $DateText.Trim()

    if (
        $DateText -eq "0001-01-01" -or
        $DateText -like "0001-01-01T*" -or
        $DateText -like "0001-01-01 *"
    ) {
        return $false
    }

    if (
        $DateText -eq "0000-00-00" -or
        $DateText -like "0000-00-00*"
    ) {
        return $false
    }

    return $true
}


# ============================================================
# 13. CONVERT TO REPORT TIME ZONE DATE
# ============================================================

function ConvertTo-ReportTimeZoneDate {

    param(
        $Value
    )

    if (!(Test-ValidAdoDate -Value $Value)) {
        return ""
    }

    $DateText = ([string]$Value).Trim()

    try {

        $DateTimeOffset =
            [System.DateTimeOffset]::Parse(
                $DateText,
                [System.Globalization.CultureInfo]::InvariantCulture,
                [System.Globalization.DateTimeStyles]::AssumeUniversal
            )

        $ReportDateTime =
            [System.TimeZoneInfo]::ConvertTime(
                $DateTimeOffset,
                $ReportTimeZone
            )

        return $ReportDateTime.ToString(
            "yyyy-MM-dd",
            [System.Globalization.CultureInfo]::InvariantCulture
        )
    }
    catch {
        return ""
    }
}


# ============================================================
# 14. CONVERT TO REPORT DATE
# ============================================================

function ConvertTo-ReportDate {

    param(
        $DateValue
    )

    if (!(Test-ValidAdoDate -Value $DateValue)) {
        return $null
    }

    $DateText = ([string]$DateValue).Trim()

    try {

        return [datetime]::ParseExact(
            $DateText,
            "yyyy-MM-dd",
            [System.Globalization.CultureInfo]::InvariantCulture
        ).Date
    }
    catch {
        return $null
    }
}


# ============================================================
# 15. GET VALID EXECUTION DATE
# ============================================================

function Get-ValidExecutionDate {

    param(
        $Row
    )

    if ($null -eq $Row) {
        return $null
    }

    if (-not (Test-CompletedExecutionStatus $Row.ExecutionStatus)) {
        return $null
    }

    $ExecutionDateText =
        [string]$Row.LastResultExecutionDate

    if (!(Test-ValidAdoDate -Value $ExecutionDateText)) {
        return $null
    }

    return (
        ConvertTo-ReportDate `
            -DateValue $ExecutionDateText
    )
}


# ============================================================
# 16. NORMALIZE EXECUTION STATUS
# ============================================================

function Get-NormalizedExecutionStatus {

    param(
        [string]$Status
    )

    if ([string]::IsNullOrWhiteSpace($Status)) {
        return ""
    }

    return $Status.Trim().ToLowerInvariant()
}


# ============================================================
# CHECK COMPLETED EXECUTION STATUS
# ============================================================

function Test-CompletedExecutionStatus {

    param(
        [string]$Status
    )

    $NormalizedStatus =
        Get-NormalizedExecutionStatus $Status

    return $NormalizedStatus -in $ExecutedStatuses
}


# ============================================================
# 17. CHECK NOT APPLICABLE STATUS
# ============================================================

function Test-NotApplicableStatus {

    param(
        [string]$Status
    )

    $NormalizedStatus =
        Get-NormalizedExecutionStatus $Status

    return $NormalizedStatus -in $NotApplicableStatuses
}


# The progress source sheet and its Excel formulas use the fixed words passed / failed / blocked / not applicable.
function Get-ReportStatus {

    param(
        [string]$Status
    )

    $NormalizedStatus =
        Get-NormalizedExecutionStatus $Status

    if ($NormalizedStatus -in $PassedStatuses) { return "passed" }
    if ($NormalizedStatus -in $FailedStatuses) { return "failed" }
    if ($NormalizedStatus -in $BlockedStatuses) { return "blocked" }
    if ($NormalizedStatus -in $NotApplicableStatuses) { return "not applicable" }
    return $NormalizedStatus
}


# ============================================================
# 18. GET SUITE HIERARCHY
# ============================================================

function Get-SuiteHierarchy {

    param(
        [Parameter(Mandatory)]
        [int]$CurrentSuiteId,

        [Parameter(Mandatory)]
        [int]$RootSuiteId,

        [Parameter(Mandatory)]
        $SuiteLookup
    )

    $Hierarchy = @()

    $CurrentId = $CurrentSuiteId
    $ReachedRoot = $false
    $Depth = 0

    while (
        $CurrentId -gt 0 -and
        $Depth -lt 50
    ) {

        $Depth++

        if (
            -not $SuiteLookup.ContainsKey(
                [string]$CurrentId
            )
        ) {
            break
        }

        $CurrentSuite =
            $SuiteLookup[[string]$CurrentId]

        $Hierarchy += $CurrentSuite

        if ($CurrentId -eq $RootSuiteId) {

            $ReachedRoot = $true
            break
        }

        $ParentSuite =
            Get-ObjectValue `
                -Object $CurrentSuite `
                -PropertyName "parentSuite"

        $ParentId = 0

        if ($ParentSuite) {

            $ParentIdValue =
                Get-ObjectValue `
                    -Object $ParentSuite `
                    -PropertyName "id"

            if ($ParentIdValue) {
                $ParentId = [int]$ParentIdValue
            }
        }

        if ($ParentId -le 0) {
            break
        }

        $CurrentId = $ParentId
    }

    if (!$ReachedRoot) {
        return $null
    }

    [array]::Reverse($Hierarchy)

    $Level1 = ""
    $Level2 = ""
    $Level3 = ""

    if ($Hierarchy.Count -ge 2) {

        $Level1 =
            [string](
                Get-ObjectValue `
                    -Object $Hierarchy[1] `
                    -PropertyName "name"
            )
    }

    if ($Hierarchy.Count -ge 3) {

        $Level2 =
            [string](
                Get-ObjectValue `
                    -Object $Hierarchy[2] `
                    -PropertyName "name"
            )
    }

    return [PSCustomObject]@{
        Level1 = $Level1
        Level2 = $Level2
        Level3 = $(if ($Hierarchy.Count -ge 4) {
            [string](Get-ObjectValue $Hierarchy[3] "name")
        } else { $Level3 })
    }
}


# ============================================================
# 21. CYCLE 1 E2E LEVEL 2 PROGRESS DATA
# ============================================================

function Get-Cycle1E2EProgressData {

    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [array]$Cycle1Rows
    )

    # Single pass over the rows, grouping and counting per Level2 suite at once — the previous
    # version re-scanned the full row collection once per suite label just to build the group, then
    # four more times per label (Passed/Failed/Blocked/NotApplicable), an O(labels x rows) cost.
    $Counts = [ordered]@{}

    foreach ($Row in $Cycle1Rows) {

        $Level2 =
            if ([string]::IsNullOrWhiteSpace([string]$Row.TestSuiteLevel2)) {
                [string]$TestReportSettings.UnassignedLabel
            }
            else {
                [string]$Row.TestSuiteLevel2
            }

        if (!$Counts.Contains($Level2)) {
            $Counts[$Level2] = [ordered]@{
                Total         = 0
                Passed        = 0
                Failed        = 0
                Blocked       = 0
                NotApplicable = 0
            }
        }

        $Bucket = $Counts[$Level2]
        $Bucket.Total++

        $RowStatus = Get-NormalizedExecutionStatus $Row.ExecutionStatus
        if ($RowStatus -in $PassedStatuses) { $Bucket.Passed++ }
        elseif ($RowStatus -in $FailedStatuses) { $Bucket.Failed++ }
        elseif ($RowStatus -in $BlockedStatuses) { $Bucket.Blocked++ }
        if (Test-NotApplicableStatus $Row.ExecutionStatus) { $Bucket.NotApplicable++ }
    }

    $ProgressRows = [System.Collections.Generic.List[object]]::new()

    foreach ($Level2Suite in ($Counts.Keys | Sort-Object)) {

        $Bucket = $Counts[$Level2Suite]

        $Executed =
            $Bucket.Passed +
            $Bucket.Failed +
            $Bucket.Blocked +
            $Bucket.NotApplicable

        $ProgressRows.Add([PSCustomObject][ordered]@{
            E2EProcessLevel2 = $Level2Suite
            Total            = $Bucket.Total
            Executed         = $Executed
            Passed           = $Bucket.Passed
            Failed           = $Bucket.Failed
            Blocked          = $Bucket.Blocked
            NotApplicable    = $Bucket.NotApplicable
            Pending          = $Bucket.Total - $Executed
        })
    }

    return $ProgressRows.ToArray()
}


# ============================================================
# 21. PROJECT URL
# ============================================================

function Get-ProgressActivity {

    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Rows
    )

    # Only dates / date+area pairs that have a planned or executed test are returned.
    $DateActivity = @{}
    $PairActivity = @{}
    $E2ENames = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($Row in $Rows) {
        if ($null -eq $Row) { continue }
        $Area = [string]$Row.AreaPath
        if ([string]::IsNullOrWhiteSpace($Area)) { $Area = [string]$TestReportSettings.UnassignedLabel }
        $E2E = [string]$Row.TestSuiteLevel2
        if ([string]::IsNullOrWhiteSpace($E2E)) { $E2E = [string]$TestReportSettings.UnassignedLabel }
        $null = $E2ENames.Add($E2E)
        foreach ($Date in @((ConvertTo-ReportDate $Row.TargetDate), (Get-ValidExecutionDate $Row))) {
            if ($null -eq $Date -or $Date.Year -le 1900) { continue }
            $DateKey = $Date.Date.ToString('yyyy-MM-dd')
            $DateActivity[$DateKey] = $Date.Date
            $PairActivity["$DateKey|$Area"] = [PSCustomObject]@{ Date = $Date.Date; Area = $Area }
        }
    }
    $Dates = @($DateActivity.Values | Sort-Object)
    return [PSCustomObject]@{
        Dates = $Dates
        Pairs = @($PairActivity.Values | Sort-Object Date, Area)
        E2ENames = @($E2ENames | Sort-Object)
    }
}

function Get-ProgressLayoutData {

    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Rows
    )

    $Activity = Get-ProgressActivity -Rows $Rows
    $Metrics = [ordered]@{
        Planned = 0
        Executed = 0
        PlannedToDate = 0
        ExecutedToDate = 0
        PassedToDate = 0
        FailedToDate = 0
        BlockedToDate = 0
        NotApplicableToDate = 0
        Variance = 0
        ProgressPercent = 0
    }
    $OverallRows = New-Object 'System.Collections.Generic.List[object]'
    $AreaRows = New-Object 'System.Collections.Generic.List[object]'
    foreach ($Date in $Activity.Dates) {
        $Overall = [ordered]@{ Date = $Date }
        foreach ($Name in $Metrics.Keys) { $Overall[$Name] = $Metrics[$Name] }
        $OverallRows.Add([PSCustomObject]$Overall)
    }
    foreach ($Pair in $Activity.Pairs) {
        $AreaRow = [ordered]@{ Date = $Pair.Date; Area = $Pair.Area }
        foreach ($Name in $Metrics.Keys) { $AreaRow[$Name] = $Metrics[$Name] }
        $AreaRows.Add([PSCustomObject]$AreaRow)
    }
    return [PSCustomObject]@{
        Overall = $OverallRows.ToArray()
        Area = $AreaRows.ToArray()
    }
}

function Get-PlanCycleSuites {

    param(
        [Parameter(Mandatory)]$Plan,
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Suites
    )

    $PlanRoot = Get-ObjectValue $Plan 'rootSuite'
    $PlanRootId = [int](Get-ObjectValue $PlanRoot 'id')
    if ($PlanRootId -le 0) {
        throw "The selected test plan does not contain a root suite ID."
    }

    $CycleSuites = @(
        $Suites |
        Where-Object {
            $Parent = Get-ObjectValue $_ 'parentSuite'
            [int](Get-ObjectValue $Parent 'id') -eq $PlanRootId
        } |
        Where-Object {
            [string]::IsNullOrWhiteSpace([string]$TestReportSettings.CycleSuiteNamePattern) -or
            [string](Get-ObjectValue $_ 'name') -match [string]$TestReportSettings.CycleSuiteNamePattern
        } |
        Sort-Object { [string](Get-ObjectValue $_ 'name') }, { [int](Get-ObjectValue $_ 'id') }
    )
    if ($CycleSuites.Count -eq 0) {
        throw "No execution suites were found directly under test plan root suite $PlanRootId."
    }

    return $CycleSuites
}

function Get-SuiteProgressCountFormula {

    param(
        [Parameter(Mandatory)][string]$Criteria
    )

    return "IF(`$B`$3=`"All`",COUNTIFS($Criteria),COUNTIFS(ProgressSuites,`$B`$3,$Criteria))"
}

function Get-SuiteProgressListFormula {

    param(
        [Parameter(Mandatory)][string]$ListName,
        [Parameter(Mandatory)][int]$Index,
        [string]$CountName
    )

    $Lookup = "INDEX($ListName,$Index,MATCH(`$B`$3,ProgressSuiteOptions,0))"
    $Formula = "IFERROR(IF($Lookup=0,`"`",$Lookup),`"`")"
    if ($CountName) {
        # The row right after the last list entry becomes the Total row.
        $Formula = "IF($Index=INDEX($CountName,1,MATCH(`$B`$3,ProgressSuiteOptions,0))+1,`"Total`",$Formula)"
    }
    return $Formula
}

function Set-SuiteProgressFormulas {

    param(
        [Parameter(Mandatory)]$ExcelPackage,
        [Parameter(Mandatory)][System.Collections.IDictionary]$ReportsBySuite,
        [Parameter(Mandatory)][array]$RootSuites,
        [Parameter(Mandatory)][datetime]$ReportDate,
        [Parameter(Mandatory)][string]$OverallSheetName,
        [Parameter(Mandatory)][string]$AreaSheetName,
        [Parameter(Mandatory)][string]$E2ESheetName
    )

    $Workbook = $ExcelPackage.Workbook
    $Source = $Workbook.Worksheets.Add([string]$TestReportSettings.Sheets.ProgressSource)
    $Source.Cells["A1"].Value = "Suite"
    $Source.Cells["B1"].Value = "TargetDate"
    $Source.Cells["C1"].Value = "ExecutionDate"
    $Source.Cells["D1"].Value = "Area"
    $Source.Cells["E1"].Value = "E2E"
    $Source.Cells["F1"].Value = "Status"
    $Source.Cells["J1"].Value = $ReportDate.Date.ToOADate()
    $Source.Cells["H1"].Value = "All"
    $SourceRow = 2
    $OptionRow = 2

    foreach ($Suite in $RootSuites) {
        $SuiteLabel = $Suite.Label
        $Source.Cells[$OptionRow, 8].Value = $SuiteLabel
        $OptionRow++

        foreach ($Point in @($ReportsBySuite[[string]$Suite.id])) {
            if ($null -eq $Point) { continue }
            $TargetDate = ConvertTo-ReportDate $Point.TargetDate
            $ExecutionDate = Get-ValidExecutionDate $Point
            $Status = Get-ReportStatus $Point.ExecutionStatus
            $Area = [string]$Point.AreaPath
            $E2E = [string]$Point.TestSuiteLevel2
            if ([string]::IsNullOrWhiteSpace($Area)) { $Area = [string]$TestReportSettings.UnassignedLabel }
            if ([string]::IsNullOrWhiteSpace($E2E)) { $E2E = [string]$TestReportSettings.UnassignedLabel }

            $Source.Cells[$SourceRow, 1].Value = $SuiteLabel
            $Source.Cells[$SourceRow, 2].Value = $(if ($TargetDate) { $TargetDate.ToOADate() } else { 0 })
            $Source.Cells[$SourceRow, 3].Value = $(if ($ExecutionDate) { $ExecutionDate.ToOADate() } else { 0 })
            $Source.Cells[$SourceRow, 4].Value = $Area
            $Source.Cells[$SourceRow, 5].Value = $E2E
            $Source.Cells[$SourceRow, 6].Value = $Status
            $SourceRow++
        }
    }

    # Per-suite lists of the dates / date+area pairs / E2E groups that have activity. The sheet rows
    # pick from the list of the suite selected in B3, so the visible rows follow the dropdown.
    $PointGroups = @([PSCustomObject]@{ Points = @(foreach ($Suite in $RootSuites) { @($ReportsBySuite[[string]$Suite.id]) | Where-Object { $null -ne $_ } }) })
    foreach ($Suite in $RootSuites) {
        $PointGroups += [PSCustomObject]@{ Points = @(@($ReportsBySuite[[string]$Suite.id]) | Where-Object { $null -ne $_ }) }
    }
    $GroupCount = $PointGroups.Count
    $ListNames = @('ProgressDateLists', 'ProgressPairDates', 'ProgressPairAreas', 'ProgressE2ELists')
    $ListHeights = @{}
    foreach ($ListName in $ListNames) { $ListHeights[$ListName] = 1 }
    for ($GroupIndex = 0; $GroupIndex -lt $GroupCount; $GroupIndex++) {
        $Activity = Get-ProgressActivity -Rows $PointGroups[$GroupIndex].Points
        $Lists = @{
            ProgressDateLists = @($Activity.Dates | ForEach-Object { $_.ToOADate() })
            ProgressPairDates = @($Activity.Pairs | ForEach-Object { $_.Date.ToOADate() })
            ProgressPairAreas = @($Activity.Pairs | ForEach-Object { $_.Area })
            ProgressE2ELists = @($Activity.E2ENames)
        }
        for ($ListIndex = 0; $ListIndex -lt $ListNames.Count; $ListIndex++) {
            $ListName = $ListNames[$ListIndex]
            $Column = 21 + $ListIndex * $GroupCount + $GroupIndex
            $Items = @($Lists[$ListName])
            if ($ListIndex -ne 2) { $Source.Cells[1, $Column].Value = $Items.Count }
            for ($ItemIndex = 0; $ItemIndex -lt $Items.Count; $ItemIndex++) {
                $Source.Cells[($ItemIndex + 2), $Column].Value = $Items[$ItemIndex]
            }
            $ListHeights[$ListName] = [Math]::Max($ListHeights[$ListName], $Items.Count)
        }
    }
    for ($ListIndex = 0; $ListIndex -lt $ListNames.Count; $ListIndex++) {
        $FirstColumn = 21 + $ListIndex * $GroupCount
        $null = $Workbook.Names.Add(
            $ListNames[$ListIndex],
            $Source.Cells[2, $FirstColumn, ($ListHeights[$ListNames[$ListIndex]] + 2), ($FirstColumn + $GroupCount - 1)]
        )
    }
    $CountNames = @{ 0 = 'ProgressDateCounts'; 1 = 'ProgressPairCounts'; 3 = 'ProgressE2ECounts' }
    foreach ($ListIndex in $CountNames.Keys) {
        $FirstColumn = 21 + $ListIndex * $GroupCount
        $null = $Workbook.Names.Add($CountNames[$ListIndex], $Source.Cells[1, $FirstColumn, 1, ($FirstColumn + $GroupCount - 1)])
    }
    $LastSourceRow = [Math]::Max(2, $SourceRow - 1)
    $SourceColumns = [ordered]@{
        ProgressSuites = 'A'
        ProgressTargets = 'B'
        ProgressExecutions = 'C'
        ProgressAreas = 'D'
        ProgressE2E = 'E'
        ProgressStatuses = 'F'
    }
    foreach ($Name in $SourceColumns.Keys) {
        $Column = $SourceColumns[$Name]
        $null = $Workbook.Names.Add($Name, $Source.Cells["${Column}2:${Column}$LastSourceRow"])
    }
    $null = $Workbook.Names.Add("ProgressSuiteOptions", $Source.Cells["H1:H$($OptionRow - 1)"])
    $null = $Workbook.Names.Add("ProgressReportDate", $Source.Cells["J1"])
    $Source.Hidden = 'Hidden'

    foreach ($SheetName in @($OverallSheetName, $AreaSheetName, $E2ESheetName)) {
        $Sheet = $Workbook.Worksheets[$SheetName]
        $IsArea = $SheetName -eq $AreaSheetName
        $IsE2E = $SheetName -eq $E2ESheetName
        if ($IsE2E) {
            $Sheet.InsertRow(5, 3)
            $HeaderRow = 8
            $LastColumn = 8
        }
        else {
            $Sheet.InsertRow(3, 2)
            $HeaderRow = $(if ($IsArea) { 7 } else { 8 })
            $LastColumn = $(if ($IsArea) { 12 } else { 11 })
        }

        if ($IsArea) { $Sheet.Cells["A2:L2"].Clear() }
        $Sheet.ConditionalFormatting.RemoveAll()
        $Sheet.Cells["A1"].Value = "$SheetName"
        $Sheet.Cells["A3"].Value = "Test Suite:"
        $Sheet.Cells["B3"].Value = "All"
        $Sheet.Row(3).Height = 20
        $Sheet.Cells["A3:B3"].Style.Font.Bold = $true
        $Sheet.Cells["A3:B3"].Style.Font.Size = 11
        $Sheet.Cells["A3:B3"].Style.HorizontalAlignment = 'Center'
        $Sheet.Cells["A3:B3"].Style.VerticalAlignment = 'Center'
        $Sheet.Cells["A3:B3"].Style.WrapText = $false
        $Sheet.Cells["A3"].Style.Fill.PatternType = 'Solid'
        $Sheet.Cells["A3"].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(68, 114, 196))
        $Sheet.Cells["A3"].Style.Font.Color.SetColor([System.Drawing.Color]::White)
        $Sheet.Cells["B3"].Style.Fill.PatternType = 'Solid'
        $Sheet.Cells["B3"].Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(226, 239, 218))
        $Sheet.Cells["B3"].Style.Font.Color.SetColor([System.Drawing.Color]::Black)
        $Validation = $Sheet.DataValidations.AddListValidation("B3")
        $Validation.Formula.ExcelFormula = "ProgressSuiteOptions"
        $Validation.AllowBlank = $false
        $Validation.ShowErrorMessage = $true
        $Validation.ErrorStyle = 'stop'
        $Validation.ErrorTitle = "Invalid test suite"
        $Validation.Error = "Select a test suite from the dropdown."

        $KpiColumns = $(if ($IsE2E) { @('A', 'B', 'C', 'D', 'E', 'F', 'G', 'H') } else { @('A', 'B', 'D', 'E', 'G', 'H', 'J', 'K') })
        $KpiLabels = @('Total Planned', 'Total Executed', 'Progress %', 'To Be Executed')
        for ($KpiIndex = 0; $KpiIndex -lt 4; $KpiIndex++) {
            $LabelColumn = $KpiColumns[$KpiIndex * 2]
            $ValueColumn = $KpiColumns[$KpiIndex * 2 + 1]
            $Sheet.Cells["${LabelColumn}5"].Value = $KpiLabels[$KpiIndex]
            $KpiRange = $Sheet.Cells["${LabelColumn}5:${ValueColumn}5"]
            $KpiRange.Style.Fill.PatternType = 'Solid'
            $KpiRange.Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(198, 224, 180))
            $KpiRange.Style.Font.Bold = $true
            $KpiRange.Style.Font.Size = 10
            $KpiRange.Style.Font.Color.SetColor([System.Drawing.Color]::Black)
            $KpiRange.Style.HorizontalAlignment = 'Center'
            $KpiRange.Style.VerticalAlignment = 'Center'
            $KpiRange.Style.WrapText = $false
            foreach ($Edge in @('Top', 'Bottom', 'Left', 'Right')) {
                $KpiRange.Style.Border.$Edge.Style = 'Thin'
                $KpiRange.Style.Border.$Edge.Color.SetColor([System.Drawing.Color]::Black)
            }
        }
        $Sheet.Row(5).Height = 20
        $PlannedCell = "$($KpiColumns[1])5"
        $ExecutedCell = "$($KpiColumns[3])5"
        $PercentCell = "$($KpiColumns[5])5"
        $PendingCell = "$($KpiColumns[7])5"
        $Sheet.Cells[$PlannedCell].Formula = Get-SuiteProgressCountFormula 'ProgressTargets,">0"'
        $Sheet.Cells[$ExecutedCell].Formula = Get-SuiteProgressCountFormula 'ProgressExecutions,">0"'
        $Sheet.Cells[$PercentCell].Formula = "IFERROR($ExecutedCell/$PlannedCell,0)"
        $Sheet.Cells[$PercentCell].Style.Numberformat.Format = '0.0%'
        $Sheet.Cells[$PendingCell].Formula = Get-SuiteProgressCountFormula 'ProgressTargets,">0",ProgressExecutions,0'

        $FirstDataRow = $HeaderRow + 1
        $LastDataRow = $Sheet.Dimension.End.Row
        if ($IsE2E -and $LastDataRow -ge $FirstDataRow) {
            $Sheet.DeleteRow($LastDataRow)
            $LastDataRow--
        }
        # One extra row hosts the Total row, which the formulas place right after the last row of the selected suite.
        if ($LastDataRow -ge $FirstDataRow) {
            $null = $Sheet.Cells[$LastDataRow, 1, $LastDataRow, $LastColumn].Copy($Sheet.Cells[($LastDataRow + 1), 1])
            $LastDataRow++
        }

        $Statuses = @('passed', 'failed', 'blocked', 'not applicable')
        $TotalExecutions = 'ProgressExecutions,">0",ProgressExecutions,"<="&ProgressReportDate'
        $CountName = $(if ($IsArea) { 'ProgressPairCounts' } elseif ($IsE2E) { 'ProgressE2ECounts' } else { 'ProgressDateCounts' })
        $ListName = $(if ($IsArea) { 'ProgressPairDates' } elseif ($IsE2E) { 'ProgressE2ELists' } else { 'ProgressDateLists' })

        for ($DataRow = $FirstDataRow; $DataRow -le $LastDataRow; $DataRow++) {
            $BlankRow = "`$A$DataRow=`"`""
            $TotalRowTest = "`$A$DataRow=`"Total`""
            $Sheet.Cells["A$DataRow"].Formula = Get-SuiteProgressListFormula $ListName ($DataRow - $HeaderRow) $CountName
            if ($IsArea) {
                $Sheet.Cells["B$DataRow"].Formula = Get-SuiteProgressListFormula 'ProgressPairAreas' ($DataRow - $HeaderRow)
            }

            if ($IsE2E) {
                $GroupCriteria = "ProgressE2E,`$A$DataRow"
                $TotalPoints = Get-SuiteProgressCountFormula 'ProgressE2E,"<>"'
                $Sheet.Cells["B$DataRow"].Formula = "IF($TotalRowTest,$TotalPoints,IF($BlankRow,`"`"," + (Get-SuiteProgressCountFormula $GroupCriteria) + "))"
                $StatusColumns = [ordered]@{ D = 'passed'; E = 'failed'; F = 'blocked'; G = 'not applicable' }
                foreach ($Column in $StatusColumns.Keys) {
                    $StatusTotal = Get-SuiteProgressCountFormula "ProgressStatuses,`"$($StatusColumns[$Column])`""
                    $Sheet.Cells["$Column$DataRow"].Formula = "IF($TotalRowTest,$StatusTotal,IF($BlankRow,`"`"," + (Get-SuiteProgressCountFormula "$GroupCriteria,ProgressStatuses,`"$($StatusColumns[$Column])`"") + "))"
                }
                $Sheet.Cells["C$DataRow"].Formula = "IF($BlankRow,`"`",SUM(D${DataRow}:G$DataRow))"
                $Sheet.Cells["H$DataRow"].Formula = "IF($BlankRow,`"`",B$DataRow-C$DataRow)"
                continue
            }

            $GroupCriteria = ''
            if ($IsArea) { $GroupCriteria = "ProgressAreas,`$B$DataRow," }
            $Columns = $(if ($IsArea) { @('C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L') } else { @('B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K') })
            $DateCell = "`$A$DataRow"
            $HideRow = "OR($BlankRow,$DateCell>ProgressReportDate)"
            $PlannedDaily = Get-SuiteProgressCountFormula "${GroupCriteria}ProgressTargets,$DateCell"
            $PlannedToDate = Get-SuiteProgressCountFormula "${GroupCriteria}ProgressTargets,`">0`",ProgressTargets,`"<=`"&$DateCell"
            $PlannedTotal = Get-SuiteProgressCountFormula 'ProgressTargets,">0"'
            $PlannedToDateTotal = Get-SuiteProgressCountFormula 'ProgressTargets,">0",ProgressTargets,"<="&ProgressReportDate'
            $ExecutedTotal = Get-SuiteProgressCountFormula $TotalExecutions
            $Sheet.Cells["$($Columns[0])$DataRow"].Formula = "IF($TotalRowTest,$PlannedTotal,IF($BlankRow,`"`",$PlannedDaily))"
            $Sheet.Cells["$($Columns[2])$DataRow"].Formula = "IF($TotalRowTest,$PlannedToDateTotal,IF($BlankRow,`"`",$PlannedToDate))"
            $DailyExecuted = Get-SuiteProgressCountFormula "${GroupCriteria}ProgressExecutions,$DateCell"
            $CumulativeCriteria = "${GroupCriteria}ProgressExecutions,`">0`",ProgressExecutions,`"<=`"&$DateCell"
            $CumulativeExecuted = Get-SuiteProgressCountFormula $CumulativeCriteria
            $Sheet.Cells["$($Columns[1])$DataRow"].Formula = "IF($TotalRowTest,$ExecutedTotal,IF($HideRow,`"`",$DailyExecuted))"
            $Sheet.Cells["$($Columns[3])$DataRow"].Formula = "IF($TotalRowTest,$ExecutedTotal,IF($HideRow,`"`",$CumulativeExecuted))"
            for ($StatusIndex = 0; $StatusIndex -lt 4; $StatusIndex++) {
                $StatusTotal = Get-SuiteProgressCountFormula "$TotalExecutions,ProgressStatuses,`"$($Statuses[$StatusIndex])`""
                $StatusCount = Get-SuiteProgressCountFormula "$CumulativeCriteria,ProgressStatuses,`"$($Statuses[$StatusIndex])`""
                $Sheet.Cells["$($Columns[$StatusIndex + 4])$DataRow"].Formula = "IF($TotalRowTest,$StatusTotal,IF($HideRow,`"`",$StatusCount))"
            }
            $ExecutedToDateCell = "$($Columns[3])$DataRow"
            $PlannedToDateCell = "$($Columns[2])$DataRow"
            $Sheet.Cells["$($Columns[8])$DataRow"].Formula = "IF($TotalRowTest,$ExecutedToDateCell-$PlannedToDateCell,IF($HideRow,`"`",$ExecutedToDateCell-$PlannedToDateCell))"
            $Sheet.Cells["$($Columns[9])$DataRow"].Formula = "IF($TotalRowTest,IFERROR($ExecutedToDateCell/$PlannedToDateCell,0),IF($HideRow,`"`",IFERROR($ExecutedToDateCell/$PlannedToDateCell,0)))"
        }

        if ($IsE2E) {
            $StatusSum = (@('passed', 'failed', 'blocked', 'not applicable') | ForEach-Object { '(' + (Get-SuiteProgressCountFormula "ProgressStatuses,`"$_`"") + ')' }) -join '+'
            $Sheet.Cells[$PlannedCell].Formula = Get-SuiteProgressCountFormula 'ProgressE2E,"<>"'
            $Sheet.Cells[$ExecutedCell].Formula = $StatusSum
            $Sheet.Cells[$PendingCell].Formula = "$PlannedCell-$ExecutedCell"
        }
        if ($LastDataRow -ge $FirstDataRow) {
            # The row the formulas label "Total" is styled as the total row; it moves with the selected suite.
            $TotalRule = $Sheet.ConditionalFormatting.AddExpression($Sheet.Cells[$FirstDataRow, 1, $LastDataRow, $LastColumn])
            $TotalRule.Formula = "`$A$FirstDataRow=`"Total`""
            $TotalRule.Style.Fill.BackgroundColor.Color = [System.Drawing.Color]::FromArgb(31, 78, 121)
            $TotalRule.Style.Font.Color.Color = [System.Drawing.Color]::White
            $TotalRule.Style.Font.Bold = $true
            foreach ($Edge in @('Top', 'Bottom', 'Left', 'Right')) {
                $TotalRule.Style.Border.$Edge.Style = 'Thin'
                $TotalRule.Style.Border.$Edge.Color.Color = [System.Drawing.Color]::Black
            }
        }
        $Sheet.View.FreezePanes($FirstDataRow, $(if ($IsArea -or $IsE2E) { 2 } else { 1 }))
        if ($LastDataRow -ge $FirstDataRow) {
            # Rows beyond what the selected suite needs render as empty: no fill, no borders.
            $BlankRule = $Sheet.ConditionalFormatting.AddExpression($Sheet.Cells[$FirstDataRow, 1, $LastDataRow, $LastColumn])
            $BlankRule.Formula = "`$A$FirstDataRow=`"`""
            $BlankRule.Style.Fill.BackgroundColor.Color = [System.Drawing.Color]::White
            foreach ($Edge in @('Top', 'Bottom', 'Left', 'Right')) {
                $BlankRule.Style.Border.$Edge.Style = 'Thin'
                $BlankRule.Style.Border.$Edge.Color.Color = [System.Drawing.Color]::White
            }
        }
        if ($LastDataRow -ge $FirstDataRow) {
            $Sheet.Cells[$HeaderRow, 1, $LastDataRow, $LastColumn].AutoFilter = $true
            if (-not $IsE2E) {
                $VarianceColumn = $(if ($IsArea) { 'K' } else { 'J' })
                $PercentColumn = $(if ($IsArea) { 'L' } else { 'K' })
                $Sheet.Cells[$HeaderRow, ($LastColumn - 1), $HeaderRow, $LastColumn].Style.Fill.BackgroundColor.SetColor(
                    [System.Drawing.Color]::FromArgb(68, 114, 196)
                )
                $MetricRange = $Sheet.Cells["${VarianceColumn}${FirstDataRow}:${PercentColumn}$LastDataRow"]
                $MetricRange.Style.Fill.PatternType = 'Solid'
                $MetricRange.Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::White)
                $MetricRange.Style.HorizontalAlignment = 'Center'
                $MetricRange.Style.VerticalAlignment = 'Center'
                $VarianceAddress = "${VarianceColumn}${FirstDataRow}:${VarianceColumn}$LastDataRow"
                $VarianceCell = "`$$VarianceColumn$FirstDataRow"
                Add-ConditionalFormatting `
                    -Worksheet $Sheet `
                    -Address $VarianceAddress `
                    -RuleType Expression `
                    -ConditionValue "AND(ISNUMBER($VarianceCell),$VarianceCell<0)" `
                    -BackgroundColor ([System.Drawing.Color]::FromArgb(244, 204, 204))
                Add-ConditionalFormatting `
                    -Worksheet $Sheet `
                    -Address $VarianceAddress `
                    -RuleType Expression `
                    -ConditionValue "AND(ISNUMBER($VarianceCell),$VarianceCell>=0)" `
                    -BackgroundColor ([System.Drawing.Color]::FromArgb(217, 234, 211))
                $PercentRange = $Sheet.Cells["${PercentColumn}${FirstDataRow}:${PercentColumn}$LastDataRow"]
                $PercentRange.Style.Numberformat.Format = '0.0%'
                $ProgressBar = $Sheet.ConditionalFormatting.AddDatabar(
                    $PercentRange,
                    [System.Drawing.Color]::FromArgb(99, 190, 123)
                )
                $ProgressBar.LowValue.Type = 'Num'
                $ProgressBar.LowValue.Value = 0
                $ProgressBar.HighValue.Type = 'Num'
                $ProgressBar.HighValue.Value = 1
                $ProgressBar.ShowValue = $true
            }
        }
    }
    $OverallSheet = $Workbook.Worksheets[$OverallSheetName]
    # The dashboard goes below the last table row; its figures come from the hidden source sheet because the Total row moves with the suite filter.
    $SummaryStartRow = $OverallSheet.Dimension.End.Row + 2
    $SummaryEndRow = $SummaryStartRow + 20
    $SummaryTitleRow = $SummaryStartRow + 1
    $SummaryCountRow = $SummaryStartRow + 3
    $SummaryCountLabelRow = $SummaryStartRow + 4
    $SummaryRunRow = $SummaryStartRow + 7
    $SummaryRunLabelRow = $SummaryStartRow + 8
    $SummaryPassRow = $SummaryStartRow + 13
    $SummaryPassLabelRow = $SummaryStartRow + 14
    $OverallReference = "'" + $OverallSheetName.Replace("'", "''") + "'!"
    $ChartStatuses = @('Passed', 'Failed', 'Blocked', 'Not applicable')
    $ChartStatusKeys = @('passed', 'failed', 'blocked', 'not applicable')
    $ChartColors = @('209B24', 'C71920', '0070C0', 'EF7100')
    $OverallSuiteCell = $OverallReference + '$B$3'
    $Source.Cells["L1"].Value = 'Chart status'
    $Source.Cells["M1"].Value = 'Chart count'
    for ($StatusIndex = 0; $StatusIndex -lt $ChartStatuses.Count; $StatusIndex++) {
        $ChartRow = $StatusIndex + 2
        $CountFormula = (Get-SuiteProgressCountFormula "ProgressExecutions,`">0`",ProgressExecutions,`"<=`"&ProgressReportDate,ProgressStatuses,`"$($ChartStatusKeys[$StatusIndex])`"").Replace('$B$3', $OverallSuiteCell)
        $Source.Cells[$ChartRow, 13].Formula = $CountFormula
        $Source.Cells[$ChartRow, 12].Formula = "TEXT(M$ChartRow,`"0`")&`"  $($ChartStatuses[$StatusIndex])`""
    }
    $Source.Cells['M7'].Formula = (Get-SuiteProgressCountFormula 'ProgressExecutions,">0",ProgressExecutions,"<="&ProgressReportDate').Replace('$B$3', $OverallSuiteCell)
    $ExecutedReference = $Source.Cells['M7'].FullAddress
    $PassedReference = $Source.Cells['M2'].FullAddress
    $StatusChart = $OverallSheet.Drawings.AddChart(
        'OverallExecutionStatus',
        [OfficeOpenXml.Drawing.Chart.eChartType]::Doughnut
    )
    $StatusChart.ShowHiddenData = $true
    $StatusChart.Legend.Position = 'Right'
    $StatusChart.Legend.Font.Size = 9
    $StatusChart.Fill.Color = [System.Drawing.Color]::White
    $null = $StatusChart.Series.Add($Source.Cells['M2:M5'].FullAddress, $Source.Cells['L2:L5'].FullAddress)

    $ChartXml = $StatusChart.ChartXml
    $ChartNamespace = 'http://schemas.openxmlformats.org/drawingml/2006/chart'
    $DrawingNamespace = 'http://schemas.openxmlformats.org/drawingml/2006/main'
    $Namespaces = New-Object System.Xml.XmlNamespaceManager($ChartXml.NameTable)
    $Namespaces.AddNamespace('c', $ChartNamespace)
    $ChartXml.SelectSingleNode('//c:doughnutChart/c:holeSize', $Namespaces).SetAttribute('val', '62')
    $SeriesNode = $ChartXml.SelectSingleNode('//c:doughnutChart/c:ser', $Namespaces)
    $CategoryNode = $SeriesNode.SelectSingleNode('c:cat', $Namespaces)
    for ($StatusIndex = 0; $StatusIndex -lt $ChartColors.Count; $StatusIndex++) {
        $PointNode = $ChartXml.CreateElement('c', 'dPt', $ChartNamespace)
        $IndexNode = $ChartXml.CreateElement('c', 'idx', $ChartNamespace)
        $IndexNode.SetAttribute('val', [string]$StatusIndex)
        $null = $PointNode.AppendChild($IndexNode)
        $PropertiesNode = $ChartXml.CreateElement('c', 'spPr', $ChartNamespace)
        $FillNode = $ChartXml.CreateElement('a', 'solidFill', $DrawingNamespace)
        $ColorNode = $ChartXml.CreateElement('a', 'srgbClr', $DrawingNamespace)
        $ColorNode.SetAttribute('val', $ChartColors[$StatusIndex])
        $null = $FillNode.AppendChild($ColorNode)
        $null = $PropertiesNode.AppendChild($FillNode)
        $null = $PointNode.AppendChild($PropertiesNode)
        $null = $SeriesNode.InsertBefore($PointNode, $CategoryNode)
    }

    $SummaryRange = $OverallSheet.Cells["C${SummaryStartRow}:I$SummaryEndRow"]
    $SummaryRange.Style.Fill.PatternType = 'Solid'
    $SummaryRange.Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::White)
    $SummaryRange.Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(32, 40, 48))
    $SummaryRange.Style.Font.Size = 10
    $SummaryRange.Style.HorizontalAlignment = 'Left'
    $SummaryRange.Style.VerticalAlignment = 'Center'
    $SummaryRange.Style.Numberformat.Format = 'General'
    $SummaryRange.Style.Indent = 1
    $SummaryRange.Style.Border.BorderAround('Thin', [System.Drawing.Color]::Black)
    for ($SummaryRow = $SummaryStartRow; $SummaryRow -le $SummaryEndRow; $SummaryRow++) {
        $OverallSheet.Row($SummaryRow).Height = 18
    }
    $StatusChart.SetPosition(($SummaryStartRow + 11), 2, 6, 2)
    $StatusChart.SetSize(320, 180)
    foreach ($Address in @(
        "C${SummaryTitleRow}:I$SummaryTitleRow",
        "C${SummaryCountRow}:E$SummaryCountRow",
        "C${SummaryCountLabelRow}:E$SummaryCountLabelRow",
        "G${SummaryCountRow}:I$SummaryCountRow",
        "G${SummaryCountLabelRow}:I$SummaryCountLabelRow",
        "C${SummaryRunRow}:E$SummaryRunRow",
        "C${SummaryRunLabelRow}:E$SummaryRunLabelRow",
        "C${SummaryPassRow}:E$SummaryPassRow",
        "C${SummaryPassLabelRow}:E$SummaryPassLabelRow"
    )) {
        $OverallSheet.Cells[$Address].Merge = $true
    }
    $OverallSheet.Cells["C$SummaryTitleRow"].Value = 'Summary'
    $OverallSheet.Cells["C$SummaryTitleRow"].Style.Font.Bold = $true
    $OverallSheet.Cells["C$SummaryTitleRow"].Style.Font.Size = 12
    $OverallSheet.Cells["C$SummaryCountRow"].Value = 1
    $OverallSheet.Cells["C$SummaryCountLabelRow"].Value = 'Test plans'
    $OverallSheet.Cells["G$SummaryCountRow"].Formula = Get-SuiteProgressCountFormula 'ProgressSuites,"<>"'
    $OverallSheet.Cells["G$SummaryCountLabelRow"].Value = 'Test points'
    $OverallSheet.Cells["C$SummaryRunRow"].Formula = "TEXT($ExecutedReference,`"0`")&`" (`"&TEXT($ExecutedReference,`"0`")&`" / `"&TEXT(G$SummaryCountRow,`"0`")&`")`""
    $OverallSheet.Cells["C$SummaryRunLabelRow"].Value = 'Test points run'
    $OverallSheet.Cells["C$SummaryPassRow"].Formula = "TEXT(IFERROR($PassedReference/$ExecutedReference,0),`"0%`")&`" (`"&TEXT($PassedReference,`"0`")&`" / `"&TEXT($ExecutedReference,`"0`")&`")`""
    $OverallSheet.Cells["C$SummaryPassLabelRow"].Value = 'Pass rate'
    $OverallSheet.Cells["I$SummaryRunRow"].Value = 'Run'
    foreach ($Address in @("C$SummaryCountRow", "G$SummaryCountRow", "C$SummaryRunRow", "C$SummaryPassRow")) {
        $OverallSheet.Cells[$Address].Style.Font.Size = 11
    }
    foreach ($Address in @("C$SummaryCountLabelRow", "G$SummaryCountLabelRow", "C$SummaryRunLabelRow", "C$SummaryPassLabelRow")) {
        $OverallSheet.Cells[$Address].Style.Font.Color.SetColor([System.Drawing.Color]::FromArgb(85, 95, 105))
    }

    $Source.Cells['P1'].Value = 'Run status'
    $Source.Cells['Q1'].Value = 'Run fraction'
    $Source.Cells['P2'].Value = 'Run'
    $Source.Cells['P3'].Value = 'Pending'
    $Source.Cells['Q2'].Formula = "IFERROR($ExecutedReference/${OverallReference}G$SummaryCountRow,0)"
    $Source.Cells['Q3'].Formula = '1-Q2'
    $Source.Cells['S2'].Formula = 'TEXT(Q2,"0%")'
    $RunChart = $OverallSheet.Drawings.AddChart('OverallRunProgress', [OfficeOpenXml.Drawing.Chart.eChartType]::Doughnut)
    $RunChart.SetPosition(($SummaryStartRow + 5), 2, 6, 2)
    $RunChart.SetSize(180, 100)
    $RunChart.ShowHiddenData = $true
    $RunChart.Fill.Color = [System.Drawing.Color]::White
    $RunChart.Legend.Remove()
    $null = $RunChart.Series.Add($Source.Cells['Q2:Q3'].FullAddress, $Source.Cells['P2:P3'].FullAddress)
    $RunChart.Title.Text = '0%'
    $RunChart.Title.Font.Size = 11
    $RunChart.Title.Font.Bold = $false
    $RunXml = $RunChart.ChartXml
    $RunNamespaces = New-Object System.Xml.XmlNamespaceManager($RunXml.NameTable)
    $RunNamespaces.AddNamespace('c', $ChartNamespace)
    $RunXml.SelectSingleNode('//c:doughnutChart/c:holeSize', $RunNamespaces).SetAttribute('val', '82')
    $RunSeriesNode = $RunXml.SelectSingleNode('//c:doughnutChart/c:ser', $RunNamespaces)
    $RunCategoryNode = $RunSeriesNode.SelectSingleNode('c:cat', $RunNamespaces)
    $RunColors = @('008A00', 'F2F2F2')
    for ($RunIndex = 0; $RunIndex -lt $RunColors.Count; $RunIndex++) {
        $PointNode = $RunXml.CreateElement('c', 'dPt', $ChartNamespace)
        $IndexNode = $RunXml.CreateElement('c', 'idx', $ChartNamespace)
        $IndexNode.SetAttribute('val', [string]$RunIndex)
        $null = $PointNode.AppendChild($IndexNode)
        $PropertiesNode = $RunXml.CreateElement('c', 'spPr', $ChartNamespace)
        $FillNode = $RunXml.CreateElement('a', 'solidFill', $DrawingNamespace)
        $ColorNode = $RunXml.CreateElement('a', 'srgbClr', $DrawingNamespace)
        $ColorNode.SetAttribute('val', $RunColors[$RunIndex])
        $null = $FillNode.AppendChild($ColorNode)
        $null = $PropertiesNode.AppendChild($FillNode)
        $null = $PointNode.AppendChild($PropertiesNode)
        $null = $RunSeriesNode.InsertBefore($PointNode, $RunCategoryNode)
    }
    $TitleNode = $RunXml.SelectSingleNode('//c:title', $RunNamespaces)
    $TitleText = $TitleNode.SelectSingleNode('c:tx', $RunNamespaces)
    $TitleText.RemoveAll()
    $TitleReference = $RunXml.CreateElement('c', 'strRef', $ChartNamespace)
    $TitleFormula = $RunXml.CreateElement('c', 'f', $ChartNamespace)
    $TitleFormula.InnerText = $Source.Cells['S2'].FullAddress
    $null = $TitleReference.AppendChild($TitleFormula)
    $null = $TitleText.AppendChild($TitleReference)
    $TitleLayout = $TitleNode.SelectSingleNode('c:layout', $RunNamespaces)
    $ManualLayout = $RunXml.CreateElement('c', 'manualLayout', $ChartNamespace)
    foreach ($LayoutProperty in @(@('xMode', 'edge'), @('yMode', 'edge'), @('x', '0.42'), @('y', '0.40'))) {
        $LayoutNode = $RunXml.CreateElement('c', $LayoutProperty[0], $ChartNamespace)
        $LayoutNode.SetAttribute('val', $LayoutProperty[1])
        $null = $ManualLayout.AppendChild($LayoutNode)
    }
    $null = $TitleLayout.AppendChild($ManualLayout)
    $TitleNode.SelectSingleNode('c:overlay', $RunNamespaces).SetAttribute('val', '1')
    foreach ($SummaryChart in @($StatusChart, $RunChart)) {
        $SummaryChartXml = $SummaryChart.ChartXml
        $SummaryNamespaces = New-Object System.Xml.XmlNamespaceManager($SummaryChartXml.NameTable)
        $SummaryNamespaces.AddNamespace('c', $ChartNamespace)
        $SummaryNamespaces.AddNamespace('a', $DrawingNamespace)
        $ChartProperties = $SummaryChartXml.SelectSingleNode('/c:chartSpace/c:spPr', $SummaryNamespaces)
        $OutlineNode = $ChartProperties.SelectSingleNode('a:ln', $SummaryNamespaces)
        if ($null -eq $OutlineNode) {
            $OutlineNode = $SummaryChartXml.CreateElement('a', 'ln', $DrawingNamespace)
            $null = $ChartProperties.AppendChild($OutlineNode)
        }
        $OutlineNode.RemoveAll()
        $null = $OutlineNode.AppendChild($SummaryChartXml.CreateElement('a', 'noFill', $DrawingNamespace))
    }
    $Workbook.CalcMode = 'Automatic'
    $Workbook.FullCalcOnLoad = $true
}

$EncodedProject =
    [System.Uri]::EscapeDataString($Project)

$BaseUrl =
    "https://dev.azure.com/$Organization/$EncodedProject"


# ============================================================
# 22. GET TEST PLAN
# ============================================================

# Opens a dropdown of the test plans found in Azure DevOps and requires the user to pick one before
# the report can be generated; same WPF selection-window technique as auto-release-note.ps1's pipeline
# picker (Select-AdoPipelineAndRuns), just a single mandatory ComboBox instead of a pipeline+runs grid.
function Select-AdoTestPlan {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][array]$Plans
    )

    if ($Plans.Count -eq 0) { return $null }

    Add-Type -AssemblyName PresentationFramework
    [xml]$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Select a test plan" Width="460" SizeToContent="Height"
        ResizeMode="NoResize" WindowStartupLocation="CenterScreen" Topmost="True"
        Background="#F4F5F8" FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <Style TargetType="ComboBox">
      <Setter Property="Height" Value="34" />
      <Setter Property="Padding" Value="10,6" />
      <Setter Property="Background" Value="White" />
      <Setter Property="BorderBrush" Value="#D7D9E0" />
    </Style>
    <Style TargetType="Button">
      <Setter Property="Height" Value="36" />
      <Setter Property="Padding" Value="18,0" />
      <Setter Property="FontWeight" Value="SemiBold" />
      <Setter Property="Cursor" Value="Hand" />
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bg" Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1"
                    CornerRadius="6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" />
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bg" Property="Opacity" Value="0.9" />
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="PrimaryButton" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#6366F1" />
      <Setter Property="BorderBrush" Value="#6366F1" />
      <Setter Property="Foreground" Value="White" />
    </Style>
    <Style x:Key="SecondaryButton" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="White" />
      <Setter Property="BorderBrush" Value="#D7D9E0" />
      <Setter Property="Foreground" Value="#2B2D3A" />
    </Style>
  </Window.Resources>
  <Border Background="White" Margin="14" CornerRadius="8" BorderBrush="#E4E6EC" BorderThickness="1">
    <DockPanel Margin="24">
      <StackPanel DockPanel.Dock="Top">
        <TextBlock Text="Select a test plan" FontSize="16" FontWeight="SemiBold" Foreground="#1F2130" Margin="0,0,0,4" />
        <TextBlock Text="Pick the Azure DevOps test plan to generate this report for." Foreground="#6B6E7E" Margin="0,0,0,18" TextWrapping="Wrap" />
        <TextBlock Text="Test plan" FontWeight="SemiBold" Foreground="#1F2130" Margin="0,0,0,6" />
        <ComboBox Name="Plans" DisplayMemberPath="Label" MaxDropDownHeight="400" />
      </StackPanel>
      <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,24,0,0">
        <Button Name="CancelButton" Content="Cancel" Width="96" Margin="0,0,10,0" IsCancel="True" Style="{StaticResource SecondaryButton}" />
        <Button Name="SelectButton" Content="Generate" Width="110" Style="{StaticResource PrimaryButton}" />
      </StackPanel>
    </DockPanel>
  </Border>
</Window>
'@
    $Reader = New-Object System.Xml.XmlNodeReader $Xaml
    $Window = [Windows.Markup.XamlReader]::Load($Reader)
    $Combo = $Window.FindName('Plans')
    $Button = $Window.FindName('SelectButton')

    $Combo.ItemsSource = @(
        $Plans |
        Sort-Object { [string](Get-ObjectValue $_ 'name') } |
        ForEach-Object {
            [PSCustomObject]@{
                Label = "$(Get-ObjectValue $_ 'name') (ID $(Get-ObjectValue $_ 'id'))"
                Plan  = $_
            }
        }
    )

    $Button.Add_Click({
        if (!$Combo.SelectedItem) {
            [Windows.MessageBox]::Show($Window, 'Select a test plan before generating the report.', 'Test plan required', 'OK', 'Warning') | Out-Null
            return
        }
        $Window.DialogResult = $true
    }.GetNewClosure())
    # Spawned from a background Node process, this window can otherwise open behind other windows
    # without focus, looking "hung" even though it is just waiting for input the user cannot see.
    $Window.Add_Loaded({ $Window.Activate() }.GetNewClosure())

    if ($Window.ShowDialog() -ne $true) { return $null }
    return $Combo.SelectedItem.Plan
}

Write-Host "`nRetrieving test plans..." -ForegroundColor Cyan

$PlansUrl =
    "$BaseUrl/_apis/testplan/plans?api-version=$ApiVersion"

$PlansResponse =
    Invoke-AdoGet -Uri $PlansUrl

$Plans =
    Get-Collection -ResponseData $PlansResponse.Data

if ($Plans.Count -eq 0) {
    throw "No test plans were found in Azure DevOps project '$Project'."
}

Write-Host "Select a test plan from the dropdown window..." -ForegroundColor Cyan

$ChosenPlan = Select-AdoTestPlan -Plans $Plans

if (!$ChosenPlan) {
    throw "Test plan selection is required; no test plan was chosen."
}

$SelectedPlan = @($ChosenPlan)
$PlanId = [int](Get-ObjectValue $SelectedPlan[0] "id")
$SelectedPlanName = [string](Get-ObjectValue $SelectedPlan[0] "name")


# ============================================================
# 23. DISCOVER TARGET DATE FIELD
# ============================================================

Write-Host "`nDiscovering Target Date field..." -ForegroundColor Cyan

$FieldsUrl =
    "$BaseUrl/_apis/wit/fields?api-version=$ApiVersion"

$FieldsResponse =
    Invoke-AdoGet -Uri $FieldsUrl

$AllFields =
    Get-Collection -ResponseData $FieldsResponse.Data

$TargetDateFields = @(
    $AllFields |
    Where-Object {
        (Get-ObjectValue $_ "name") -ceq [string]$TestReportSettings.TargetDateFieldName
    }
)

if ($TargetDateFields.Count -ne 1) {
    throw "Expected exactly one Azure DevOps field named '$($TestReportSettings.TargetDateFieldName)'."
}

$TargetDateReferenceName =
    [string](Get-ObjectValue $TargetDateFields[0] "referenceName")


# ============================================================
# 24. GET TEST SUITES
# ============================================================

Write-Host "`nRetrieving test suites..." -ForegroundColor Cyan

$Suites = @()
$ContinuationToken = $null

do {

    $SuitesUrl =
        "$BaseUrl/_apis/testplan/Plans/$PlanId/suites?asTreeView=false&api-version=$ApiVersion"

    if ($ContinuationToken) {

        $EncodedToken =
            [System.Uri]::EscapeDataString($ContinuationToken)

        $SuitesUrl +=
            "&continuationToken=$EncodedToken"
    }

    $SuitesResponse =
        Invoke-AdoGet -Uri $SuitesUrl

    $Suites +=
        Get-Collection -ResponseData $SuitesResponse.Data

    $ContinuationToken =
        $SuitesResponse.ContinuationToken

} while ($ContinuationToken)


# ============================================================
# 25. BUILD SUITE LOOKUP
# ============================================================

$SuiteLookup = @{}

foreach ($Suite in $Suites) {

    $SuiteId =
        Get-ObjectValue $Suite "id"

    if ($SuiteId) {
        $SuiteLookup[[string]$SuiteId] = $Suite
    }
}


# ============================================================
# 26. PROCESS ROOT TEST SUITES
# ============================================================

$ReportsBySuite = @{}

$UsedSuiteLabels = @{ All = $true }
$UsedSheetNames = @{}
foreach ($SheetName in @($Cycle1OverallProgressSheet, $Cycle1AreaProgressSheet, $Cycle1E2EProgressSheet, [string]$TestReportSettings.Sheets.ProgressSource)) {
    $UsedSheetNames[$SheetName] = $true
}
$RootSuites = @(
    foreach ($Suite in @(Get-PlanCycleSuites -Plan $SelectedPlan[0] -Suites $Suites)) {
        $SuiteId = [string](Get-ObjectValue $Suite 'id')
        $SuiteName = [string](Get-ObjectValue $Suite 'name')
        $Label = $SuiteName
        if (![string]::IsNullOrEmpty([string]$TestReportSettings.CycleSuitePrefix)) {
            $Label = $Label -replace ('^' + [regex]::Escape([string]$TestReportSettings.CycleSuitePrefix)), ''
        }
        if ([string]::IsNullOrWhiteSpace($Label)) { $Label = "$($TestReportSettings.UnnamedSuiteLabel) $SuiteId" }
        while ($UsedSuiteLabels.ContainsKey($Label)) { $Label += " ($SuiteId)" }
        $UsedSuiteLabels[$Label] = $true

        $SheetBase = ($SuiteName -replace '[\\/?*:\[\]\x00-\x1F]', '_').Trim().Trim("'")
        if ([string]::IsNullOrWhiteSpace($SheetBase)) { $SheetBase = "$($TestReportSettings.UnnamedSuiteLabel) $SuiteId" }
        $SheetName = $SheetBase.Substring(0, [Math]::Min(31, $SheetBase.Length))
        $SheetSuffix = 1
        while ($UsedSheetNames.ContainsKey($SheetName)) {
            $Suffix = "_$SuiteId" + "_$SheetSuffix"
            $SheetName = $SheetBase.Substring(0, [Math]::Min(31 - $Suffix.Length, $SheetBase.Length)) + $Suffix
            $SheetSuffix++
        }
        $UsedSheetNames[$SheetName] = $true

        [PSCustomObject]@{
            id = $SuiteId
            name = $SuiteName
            Label = $Label
            WorksheetName = $SheetName
        }
    }
)

foreach ($RootSuite in $RootSuites) {

    $RootSuiteName = [string](Get-ObjectValue $RootSuite "name")
    Write-Host "`nProcessing $RootSuiteName..." -ForegroundColor Cyan

    $RootSuiteId =
        [int](Get-ObjectValue $RootSuite "id")

    $ParentTestSuiteName =
        [string](Get-ObjectValue $RootSuite "name")

    $AllTestPoints = @()
    $ContinuationToken = $null

    do {

        $PointsUrl =
            "$BaseUrl/_apis/testplan/Plans/$PlanId/Suites/$RootSuiteId/TestPoint?includePointDetails=true&isRecursive=true&returnIdentityRef=true&api-version=$ApiVersion"

        if ($ContinuationToken) {

            $EncodedToken =
                [System.Uri]::EscapeDataString($ContinuationToken)

            $PointsUrl +=
                "&continuationToken=$EncodedToken"
        }

        $PointsResponse =
            Invoke-AdoGet -Uri $PointsUrl

        $AllTestPoints +=
            Get-Collection -ResponseData $PointsResponse.Data

        $ContinuationToken =
            $PointsResponse.ContinuationToken

    } while ($ContinuationToken)


    # GET TEST CASE IDS

    $TestCaseIds = @(
        $AllTestPoints |
        ForEach-Object {

            $TestCaseReference =
                Get-ObjectValue $_ "testCaseReference"

            if ($TestCaseReference) {

                $Id =
                    Get-ObjectValue $TestCaseReference "id"

                if ($Id) {
                    [int]$Id
                }
            }
        } |
        Sort-Object -Unique
    )


    # GET WORK ITEMS

    $WorkItemLookup = @{}

    $WorkItemFields = @(
        "System.Id",
        "System.Title",
        "System.AreaPath",
        $TargetDateReferenceName
    )

    if ($TestCaseIds.Count -gt 0) {

        $BatchSize = 200

        for (
            $Index = 0;
            $Index -lt $TestCaseIds.Count;
            $Index += $BatchSize
        ) {

            $EndIndex =
                [Math]::Min(
                    $Index + $BatchSize - 1,
                    $TestCaseIds.Count - 1
                )

            $BatchIds =
                @($TestCaseIds[$Index..$EndIndex])

            $EncodedIds =
                [System.Uri]::EscapeDataString(
                    $BatchIds -join ","
                )

            $EncodedFields =
                [System.Uri]::EscapeDataString(
                    $WorkItemFields -join ","
                )

            $WorkItemsUrl =
                "$BaseUrl/_apis/wit/workitems?ids=$EncodedIds&fields=$EncodedFields&api-version=$ApiVersion"

            $WorkItemsResponse =
                Invoke-AdoGet -Uri $WorkItemsUrl

            $WorkItems =
                Get-Collection -ResponseData $WorkItemsResponse.Data

            foreach ($WorkItem in $WorkItems) {

                $WorkItemId =
                    Get-ObjectValue $WorkItem "id"

                if ($WorkItemId) {
                    $WorkItemLookup[
                        [string]$WorkItemId
                    ] = $WorkItem
                }
            }
        }
    }


    # BUILD REPORT DATA

    # List[object] avoids PowerShell's O(n^2) array-append cost when there are many test points.
    $ReportRowList = [System.Collections.Generic.List[object]]::new()

    foreach ($Point in $AllTestPoints) {

        $TestCaseID = ""
        $TestCaseTitle = ""
        $Tester = ""
        $TargetDate = ""
        $AreaPath = ""
        $ExecutionStatus = ""
        $LastResultExecutionDate = ""
        $ExecutedBy = ""
        $TestSuiteLevel1 = ""
        $TestSuiteLevel2 = ""
        $TestSuiteLevel3 = ""

        $TestCaseReference =
            Get-ObjectValue $Point "testCaseReference"

        if ($TestCaseReference) {

            $TestCaseIdValue =
                Get-ObjectValue $TestCaseReference "id"

            if ($TestCaseIdValue) {

                $TestCaseID =
                    [string]$TestCaseIdValue

                if (
                    $WorkItemLookup.ContainsKey($TestCaseID)
                ) {

                    $WorkItem =
                        $WorkItemLookup[$TestCaseID]

                    $TestCaseTitle =
                        [string](
                            Get-FieldValue `
                                -WorkItem $WorkItem `
                                -FieldName "System.Title"
                        )

                    $AreaPath =
                        [string](
                            Get-FieldValue `
                                -WorkItem $WorkItem `
                                -FieldName "System.AreaPath"
                        )

                    $RawTargetDate =
                        Get-FieldValue `
                            -WorkItem $WorkItem `
                            -FieldName $TargetDateReferenceName

                    if (Test-ValidAdoDate $RawTargetDate) {

                        $TargetDate =
                            ConvertTo-ReportTimeZoneDate $RawTargetDate
                    }
                }
            }
        }


        # TESTER

        $TesterIdentity =
            Get-ObjectValue $Point "tester"

        $Tester =
            Get-IdentityName $TesterIdentity


        # SUITE HIERARCHY

        $TestSuite =
            Get-ObjectValue $Point "testSuite"

        if ($TestSuite) {

            $CurrentSuiteIdValue =
                Get-ObjectValue $TestSuite "id"

            if ($CurrentSuiteIdValue) {

                $Hierarchy =
                    Get-SuiteHierarchy `
                        -CurrentSuiteId ([int]$CurrentSuiteIdValue) `
                        -RootSuiteId $RootSuiteId `
                        -SuiteLookup $SuiteLookup

                if ($null -ne $Hierarchy) {

                    $TestSuiteLevel1 =
                        $Hierarchy.Level1

                    $TestSuiteLevel2 =
                        $Hierarchy.Level2

                    $TestSuiteLevel3 =
                        $Hierarchy.Level3
                }
            }
        }


        # EXECUTION RESULT

        $Results =
            Get-ObjectValue $Point "results"

        if ($Results) {

            $ExecutionStatus =
                [string](
                    Get-ObjectValue $Results "outcome"
                )

            $LastResultDetails =
                Get-ObjectValue `
                    -Object $Results `
                    -PropertyName "lastResultDetails"

            if ($LastResultDetails) {

                $RawExecutionDate =
                    Get-ObjectValue `
                        -Object $LastResultDetails `
                        -PropertyName "dateCompleted"

                if (
                    (Test-ValidAdoDate $RawExecutionDate) -and
                    (Test-CompletedExecutionStatus $ExecutionStatus)
                ) {

                    $ConvertedExecutionDate =
                        ConvertTo-ReportTimeZoneDate $RawExecutionDate

                    if (Test-ValidAdoDate $ConvertedExecutionDate) {
                        $LastResultExecutionDate =
                            $ConvertedExecutionDate
                    }
                }

                $ExecutedByIdentity =
                    Get-ObjectValue `
                        -Object $LastResultDetails `
                        -PropertyName "runBy"

                $ExecutedBy =
                    Get-IdentityName $ExecutedByIdentity
            }
        }


        # KEEP BLANK WHEN NO EXECUTION DATE

        if (
            -not (
                Test-ValidAdoDate `
                    -Value $LastResultExecutionDate
            )
        ) {
            $LastResultExecutionDate = ""
        }


        $ReportRowList.Add([PSCustomObject][ordered]@{

            TestPlanName            = [string]$SelectedPlanName
            ParentTestSuite         = [string]$ParentTestSuiteName
            TestSuiteLevel1         = [string]$TestSuiteLevel1
            TestSuiteLevel2         = [string]$TestSuiteLevel2
            TestSuiteLevel3         = [string]$TestSuiteLevel3
            TestCaseID              = [string]$TestCaseID
            TestCaseTitle           = [string]$TestCaseTitle
            Tester                  = [string]$Tester
            TargetDate              = [string]$TargetDate
            AreaPath                = [string]$AreaPath
            ExecutionStatus         = [string]$ExecutionStatus
            LastResultExecutionDate = [string]$LastResultExecutionDate
            ExecutedBy              = [string]$ExecutedBy
        })
    }

    $ReportRows = $ReportRowList.ToArray()
    $ReportsBySuite[[string]$RootSuiteId] = $ReportRows

    Write-Host `
        "$RootSuiteName rows: $($ReportRows.Count)" `
        -ForegroundColor Green
}


# ============================================================
# 27. GET CYCLE DATA
# ============================================================

$Cycle1Rows =
    @($ReportsBySuite[[string]$RootSuites[0].id])


# ============================================================
# 28. GENERATE PROGRESS DATA
# ============================================================

Write-Host "`nGenerating suite-selectable progress views..." -ForegroundColor Cyan

$AllProgressRows = @(
    foreach ($Suite in $RootSuites) {
        foreach ($Point in @($ReportsBySuite[[string]$Suite.id])) {
            if ($null -ne $Point) { $Point }
        }
    }
)

$ProgressLayout = Get-ProgressLayoutData -Rows $AllProgressRows
$Cycle1OverallProgressRows = $ProgressLayout.Overall
$Cycle1AreaProgressRows = $ProgressLayout.Area

$Cycle1E2EProgressRows =
    Get-Cycle1E2EProgressData `
        -Cycle1Rows $AllProgressRows


# ============================================================
# 29. CALCULATE TOTALS
# ============================================================

# Single pass: the previous version scanned $Cycle1Rows three times, recomputing
# ConvertTo-ReportDate/Get-ValidExecutionDate for the same rows more than once.
$Cycle1TotalPlanned = 0
$Cycle1TotalExecuted = 0
$Cycle1TotalToBeExecuted = 0

foreach ($Row in $Cycle1Rows) {

    $HasTargetDate =
        $null -ne (ConvertTo-ReportDate $Row.TargetDate)

    $HasExecutionDate =
        $null -ne (Get-ValidExecutionDate $Row)

    if ($HasTargetDate) { $Cycle1TotalPlanned++ }
    if ($HasExecutionDate) { $Cycle1TotalExecuted++ }
    if ($HasTargetDate -and -not $HasExecutionDate) { $Cycle1TotalToBeExecuted++ }
}


$Cycle1ProgressPercentage = 0

if ($Cycle1TotalPlanned -gt 0) {

    $Cycle1ProgressPercentage =
        $Cycle1TotalExecuted /
        $Cycle1TotalPlanned
}


# ============================================================
# 30. REMOVE TEMP FILE
# ============================================================

if (Test-Path $TempFile) {

    Remove-Item `
        -Path $TempFile `
        -Force
}


# ============================================================
# 31. CREATE EXCEL WORKBOOK
# ============================================================

Write-Host "`nCreating Excel workbook..." -ForegroundColor Cyan


foreach ($Suite in $RootSuites) {
    @($ReportsBySuite[[string]$Suite.id]) |
        Export-Excel `
            -Path $TempFile `
            -WorksheetName $Suite.WorksheetName `
            -Append `
            -AutoSize
}


# OVERALL PROGRESS SHEET

$Cycle1OverallProgressRows |
    Export-Excel `
        -Path $TempFile `
        -WorksheetName $Cycle1OverallProgressSheet `
        -Append `
        -AutoSize


# AREA-WISE PROGRESS SHEET

$Cycle1AreaProgressRows |
    Export-Excel `
        -Path $TempFile `
        -WorksheetName $Cycle1AreaProgressSheet `
        -Append `
        -AutoSize


# CYCLE 1 E2E LEVEL 2 PROGRESS SHEET

$Cycle1E2EProgressRows |
    Export-Excel `
        -Path $TempFile `
        -WorksheetName $Cycle1E2EProgressSheet `
        -Append `
        -AutoSize


# ============================================================
# 32. OPEN EXCEL FOR FORMATTING
# ============================================================

$ExcelPackage =
    Open-ExcelPackage `
        -Path $TempFile


try {

    # ========================================================
    # COLOR DEFINITIONS
    # ========================================================

    $TitleColor =
        [System.Drawing.Color]::FromArgb(31, 78, 121)

    $HeaderColor =
        [System.Drawing.Color]::FromArgb(68, 114, 196)

    $KpiColor =
        [System.Drawing.Color]::FromArgb(198, 224, 180)

    $NegativeColor =
        [System.Drawing.Color]::FromArgb(244, 204, 204)

    $PositiveColor =
        [System.Drawing.Color]::FromArgb(217, 234, 211)

    $AlternateRowColor =
        [System.Drawing.Color]::FromArgb(247, 251, 255)

    $WhiteColor =
        [System.Drawing.Color]::FromArgb(255, 255, 255)

    # IMPORTANT FIX:
    # DataBarColor must be a System.Drawing.Color object

    $DataBarColor =
        [System.Drawing.Color]::FromArgb(99, 190, 123)

    foreach ($Suite in $RootSuites) {
        $DetailWorksheet = $ExcelPackage.Workbook.Worksheets[$Suite.WorksheetName]
        if (-not $DetailWorksheet -or -not $DetailWorksheet.Dimension) { continue }
        $DetailLastRow = $DetailWorksheet.Dimension.End.Row
        $DetailLastColumn = $DetailWorksheet.Dimension.End.Column
        $DetailRange = $DetailWorksheet.Cells[1, 1, $DetailLastRow, $DetailLastColumn]
        $DetailRange.Style.Fill.PatternType = 'Solid'
        $DetailRange.Style.Fill.BackgroundColor.SetColor($WhiteColor)
        $DetailRange.Style.Font.Color.SetColor([System.Drawing.Color]::Black)
        $DetailRange.Style.VerticalAlignment = 'Center'
        for ($DetailRow = 2; $DetailRow -le $DetailLastRow; $DetailRow += 2) {
            $DetailWorksheet.Cells[$DetailRow, 1, $DetailRow, $DetailLastColumn].Style.Fill.BackgroundColor.SetColor(
                $AlternateRowColor
            )
        }
        $DetailHeader = $DetailWorksheet.Cells[1, 1, 1, $DetailLastColumn]
        $DetailHeader.Style.Fill.BackgroundColor.SetColor($HeaderColor)
        $DetailHeader.Style.Font.Color.SetColor($WhiteColor)
        $DetailHeader.Style.Font.Bold = $true
        $DetailHeader.Style.HorizontalAlignment = 'Center'
        $DetailHeader.Style.WrapText = $true
        $DetailHeader.Style.Border.Bottom.Style = 'Thin'
        $DetailWorksheet.Row(1).Height = 24
        $DetailRange.AutoFilter = $true
        $DetailWorksheet.View.FreezePanes(2, 1)
    }


    # ========================================================
    # CYCLE 1 OVERALL PROGRESS VIEW
    # ========================================================

    $OverallWorksheet =
        $ExcelPackage.Workbook.Worksheets[
            $Cycle1OverallProgressSheet
        ]

    if ($OverallWorksheet) {

        # ----------------------------------------------------
        # INSERT SPACE FOR TITLE AND KPI
        # ----------------------------------------------------

        $OverallWorksheet.InsertRow(1, 5)


        # ----------------------------------------------------
        # TITLE
        # ----------------------------------------------------

        $OverallWorksheet.Cells["A1:K1"].Merge = $true

        $OverallWorksheet.Cells["A1"].Value =
            [string]$TestReportSettings.Titles.Overall

        $OverallWorksheet.Cells["A1:K1"].Style.Fill.PatternType =
            "Solid"

        $OverallWorksheet.Cells["A1:K1"].Style.Fill.BackgroundColor.SetColor(
            $TitleColor
        )

        $OverallWorksheet.Cells["A1"].Style.Font.Color.SetColor(
            $WhiteColor
        )

        $OverallWorksheet.Cells["A1"].Style.Font.Bold = $true

        $OverallWorksheet.Cells["A1"].Style.Font.Size = 16

        $OverallWorksheet.Cells["A1"].Style.HorizontalAlignment =
            "Center"

        $OverallWorksheet.Cells["A1"].Style.VerticalAlignment =
            "Center"

        $OverallWorksheet.Row(1).Height = 28


        # ----------------------------------------------------
        # KPI SECTION
        # ----------------------------------------------------

        $OverallWorksheet.Cells["A3"].Value =
            "Total Planned"

        $OverallWorksheet.Cells["B3"].Value =
            $Cycle1TotalPlanned


        $OverallWorksheet.Cells["D3"].Value =
            "Total Executed"

        $OverallWorksheet.Cells["E3"].Value =
            $Cycle1TotalExecuted


        $OverallWorksheet.Cells["G3"].Value =
            "Progress %"

        $OverallWorksheet.Cells["H3"].Value =
            $Cycle1ProgressPercentage


        $OverallWorksheet.Cells["J3"].Value =
            "To Be Executed"

        $OverallWorksheet.Cells["K3"].Value =
            $Cycle1TotalToBeExecuted


        $KpiRanges = @(
            "A3:B3",
            "D3:E3",
            "G3:H3",
            "J3:K3"
        )


        foreach ($Range in $KpiRanges) {

            $OverallWorksheet.Cells[
                $Range
            ].Style.Fill.PatternType = "Solid"

            $OverallWorksheet.Cells[
                $Range
            ].Style.Fill.BackgroundColor.SetColor(
                $KpiColor
            )

            $OverallWorksheet.Cells[
                $Range
            ].Style.Font.Bold = $true

            $OverallWorksheet.Cells[
                $Range
            ].Style.HorizontalAlignment =
                "Center"

            $OverallWorksheet.Cells[
                $Range
            ].Style.Border.Top.Style =
                "Thin"

            $OverallWorksheet.Cells[
                $Range
            ].Style.Border.Bottom.Style =
                "Thin"

            $OverallWorksheet.Cells[
                $Range
            ].Style.Border.Left.Style =
                "Thin"

            $OverallWorksheet.Cells[
                $Range
            ].Style.Border.Right.Style =
                "Thin"
        }


        $OverallWorksheet.Cells[
            "H3"
        ].Style.Numberformat.Format =
            "0.0%"

        $OverallWorksheet.Cells[
            "K3"
        ].Style.Numberformat.Format =
            "0"


        # ----------------------------------------------------
        # TABLE HEADER
        # ----------------------------------------------------

        $OverallHeaderRange =
            $OverallWorksheet.Cells["A6:K6"]

        $OverallWorksheet.Cells["A6"].Value = "Date"
        $OverallWorksheet.Cells["B6"].Value = "Planned"
        $OverallWorksheet.Cells["C6"].Value = "Executed"
        $OverallWorksheet.Cells["D6"].Value = "Planned To Date"
        $OverallWorksheet.Cells["E6"].Value = "Executed To Date"
        $OverallWorksheet.Cells["F6"].Value = "Passed To Date"
        $OverallWorksheet.Cells["G6"].Value = "Failed To Date"
        $OverallWorksheet.Cells["H6"].Value = "Blocked To Date"
        $OverallWorksheet.Cells["I6"].Value = "Not Applicable To Date"
        $OverallWorksheet.Cells["J6"].Value = "Variance"
        $OverallWorksheet.Cells["K6"].Value = "% Executed vs Plan"

        $OverallHeaderRange.Style.Fill.PatternType =
            "Solid"

        $OverallHeaderRange.Style.Fill.BackgroundColor.SetColor(
            $HeaderColor
        )

        $OverallHeaderRange.Style.Font.Color.SetColor(
            $WhiteColor
        )

        $OverallHeaderRange.Style.Font.Bold = $true

        $OverallHeaderRange.Style.HorizontalAlignment =
            "Center"

        $OverallHeaderRange.Style.VerticalAlignment =
            "Center"

        $OverallHeaderRange.Style.WrapText = $true

        $OverallWorksheet.Row(6).Height = 36


        # ----------------------------------------------------
        # DATA FORMATTING
        # ----------------------------------------------------

        if ($Cycle1OverallProgressRows.Count -gt 0) {

            $LastRow =
                6 + $Cycle1OverallProgressRows.Count


            $DataRange =
                $OverallWorksheet.Cells[
                    "A7:K$LastRow"
                ]


            $DataRange.Style.Border.Top.Style =
                "Thin"

            $DataRange.Style.Border.Bottom.Style =
                "Thin"

            $DataRange.Style.Border.Left.Style =
                "Thin"

            $DataRange.Style.Border.Right.Style =
                "Thin"


            # Alternate row formatting

            for (
                $RowNumber = 7;
                $RowNumber -le $LastRow;
                $RowNumber++
            ) {

                if (($RowNumber % 2) -ne 0) {

                    $OverallWorksheet.Cells[
                        "A$RowNumber:K$RowNumber"
                    ].Style.Fill.PatternType =
                        "Solid"

                    $OverallWorksheet.Cells[
                        "A$RowNumber:K$RowNumber"
                    ].Style.Fill.BackgroundColor.SetColor(
                        $AlternateRowColor
                    )
                }
            }


            $OverallWorksheet.Cells[
                "B7:K$LastRow"
            ].Style.HorizontalAlignment =
                "Center"


            $OverallWorksheet.Cells[
                "A7:A$LastRow"
            ].Style.Numberformat.Format =
                "dd-MMM-yyyy"


            $OverallWorksheet.Cells[
                "K7:K$LastRow"
            ].Style.Numberformat.Format =
                "0.0%"


            # ------------------------------------------------
            # VARIANCE CONDITIONAL FORMATTING
            # ------------------------------------------------

            $VarianceRange =
                $OverallWorksheet.Cells[
                    "J7:J$LastRow"
                ]

            Add-ConditionalFormatting `
                -Worksheet $OverallWorksheet `
                -Address $VarianceRange.Address `
                -RuleType LessThan `
                -ConditionValue 0 `
                -BackgroundColor $NegativeColor


            Add-ConditionalFormatting `
                -Worksheet $OverallWorksheet `
                -Address $VarianceRange.Address `
                -RuleType GreaterThanOrEqual `
                -ConditionValue 0 `
                -BackgroundColor $PositiveColor


            # ------------------------------------------------
            # PROGRESS DATA BAR
            # FIXED FOR OLDER IMPORTEXCEL VERSION
            # ------------------------------------------------

            Add-ConditionalFormatting `
                -Worksheet $OverallWorksheet `
                -Address "K7:K$LastRow" `
                -DataBarColor $DataBarColor
        }


        # ----------------------------------------------------
        # FREEZE PANES
        # ----------------------------------------------------

        $OverallWorksheet.View.FreezePanes(7, 1)


        # ----------------------------------------------------
        # AUTO FILTER
        # ----------------------------------------------------

        if ($Cycle1OverallProgressRows.Count -gt 0) {

            $OverallWorksheet.Cells[
                "A6:K$LastRow"
            ].AutoFilter = $true
        }


        # ----------------------------------------------------
        # COLUMN WIDTHS
        # ----------------------------------------------------

        $OverallWorksheet.Column(1).Width = 16

        for (
            $ColumnNumber = 2;
            $ColumnNumber -le 11;
            $ColumnNumber++
        ) {
            $OverallWorksheet.Column(
                $ColumnNumber
            ).Width = 16
        }

        $OverallWorksheet.Column(9).Width = 24
    }


    # ========================================================
    # CYCLE 1 AREA-WISE PROGRESS VIEW
    # ========================================================

    $AreaWorksheet =
        $ExcelPackage.Workbook.Worksheets[
            $Cycle1AreaProgressSheet
        ]


    if ($AreaWorksheet) {

        # ----------------------------------------------------
        # INSERT SPACE FOR TITLE AND KPI
        # ----------------------------------------------------

        $AreaWorksheet.InsertRow(1, 4)


        # ----------------------------------------------------
        # TITLE
        # ----------------------------------------------------

        $AreaWorksheet.Cells["A1:L1"].Merge =
            $true

        $AreaWorksheet.Cells["A1"].Value =
            [string]$TestReportSettings.Titles.Area

        $AreaWorksheet.Cells[
            "A1:L1"
        ].Style.Fill.PatternType =
            "Solid"

        $AreaWorksheet.Cells[
            "A1:L1"
        ].Style.Fill.BackgroundColor.SetColor(
            $TitleColor
        )

        $AreaWorksheet.Cells[
            "A1"
        ].Style.Font.Color.SetColor(
            $WhiteColor
        )

        $AreaWorksheet.Cells[
            "A1"
        ].Style.Font.Bold =
            $true

        $AreaWorksheet.Cells[
            "A1"
        ].Style.Font.Size =
            16

        $AreaWorksheet.Cells[
            "A1"
        ].Style.HorizontalAlignment =
            "Center"

        $AreaWorksheet.Cells[
            "A1"
        ].Style.VerticalAlignment =
            "Center"

        $AreaWorksheet.Row(1).Height =
            28


        # ----------------------------------------------------
        # KPI SECTION
        # ----------------------------------------------------

        $AreaWorksheet.Cells["A2"].Value =
            "Total Planned"

        $AreaWorksheet.Cells["B2"].Value =
            $Cycle1TotalPlanned


        $AreaWorksheet.Cells["D2"].Value =
            "Total Executed"

        $AreaWorksheet.Cells["E2"].Value =
            $Cycle1TotalExecuted


        $AreaWorksheet.Cells["G2"].Value =
            "Progress %"

        $AreaWorksheet.Cells["H2"].Value =
            $Cycle1ProgressPercentage


        $AreaWorksheet.Cells["J2"].Value =
            "To Be Executed"

        $AreaWorksheet.Cells["K2"].Value =
            $Cycle1TotalToBeExecuted


        $AreaKpiRanges = @(
            "A2:B2",
            "D2:E2",
            "G2:H2",
            "J2:K2"
        )


        foreach ($Range in $AreaKpiRanges) {

            $AreaWorksheet.Cells[
                $Range
            ].Style.Fill.PatternType =
                "Solid"

            $AreaWorksheet.Cells[
                $Range
            ].Style.Fill.BackgroundColor.SetColor(
                $KpiColor
            )

            $AreaWorksheet.Cells[
                $Range
            ].Style.Font.Bold =
                $true

            $AreaWorksheet.Cells[
                $Range
            ].Style.HorizontalAlignment =
                "Center"

            $AreaWorksheet.Cells[
                $Range
            ].Style.Border.Top.Style =
                "Thin"

            $AreaWorksheet.Cells[
                $Range
            ].Style.Border.Bottom.Style =
                "Thin"

            $AreaWorksheet.Cells[
                $Range
            ].Style.Border.Left.Style =
                "Thin"

            $AreaWorksheet.Cells[
                $Range
            ].Style.Border.Right.Style =
                "Thin"
        }


        $AreaWorksheet.Cells[
            "H2"
        ].Style.Numberformat.Format =
            "0.0%"

        $AreaWorksheet.Cells[
            "K2"
        ].Style.Numberformat.Format =
            "0"


        # ----------------------------------------------------
        # TABLE HEADER
        # ----------------------------------------------------

        $AreaHeaderRange =
            $AreaWorksheet.Cells["A5:L5"]

        $AreaWorksheet.Cells["A5"].Value = "Date"
        $AreaWorksheet.Cells["B5"].Value = "Area"
        $AreaWorksheet.Cells["C5"].Value = "Planned"
        $AreaWorksheet.Cells["D5"].Value = "Executed"
        $AreaWorksheet.Cells["E5"].Value = "Planned To Date"
        $AreaWorksheet.Cells["F5"].Value = "Executed To Date"
        $AreaWorksheet.Cells["G5"].Value = "Passed To Date"
        $AreaWorksheet.Cells["H5"].Value = "Failed To Date"
        $AreaWorksheet.Cells["I5"].Value = "Blocked To Date"
        $AreaWorksheet.Cells["J5"].Value = "Not Applicable To Date"
        $AreaWorksheet.Cells["K5"].Value = "Variance"
        $AreaWorksheet.Cells["L5"].Value = "% Executed vs Plan"

        $AreaHeaderRange.Style.Fill.PatternType =
            "Solid"

        $AreaHeaderRange.Style.Fill.BackgroundColor.SetColor(
            $HeaderColor
        )

        $AreaHeaderRange.Style.Font.Color.SetColor(
            $WhiteColor
        )

        $AreaHeaderRange.Style.Font.Bold =
            $true

        $AreaHeaderRange.Style.HorizontalAlignment =
            "Center"

        $AreaHeaderRange.Style.VerticalAlignment =
            "Center"

        $AreaHeaderRange.Style.WrapText = $true

        $AreaWorksheet.Row(5).Height =
            36


        # ----------------------------------------------------
        # DATA FORMATTING
        # ----------------------------------------------------

        if ($Cycle1AreaProgressRows.Count -gt 0) {

            $LastAreaRow =
                5 + $Cycle1AreaProgressRows.Count


            $AreaDataRange =
                $AreaWorksheet.Cells[
                    "A6:L$LastAreaRow"
                ]


            $AreaDataRange.Style.Border.Top.Style =
                "Thin"

            $AreaDataRange.Style.Border.Bottom.Style =
                "Thin"

            $AreaDataRange.Style.Border.Left.Style =
                "Thin"

            $AreaDataRange.Style.Border.Right.Style =
                "Thin"


            # Alternate rows

            for (
                $RowNumber = 6;
                $RowNumber -le $LastAreaRow;
                $RowNumber++
            ) {

                if (($RowNumber % 2) -eq 0) {

                    $AreaWorksheet.Cells[
                        "A$RowNumber:L$RowNumber"
                    ].Style.Fill.PatternType =
                        "Solid"

                    $AreaWorksheet.Cells[
                        "A$RowNumber:L$RowNumber"
                    ].Style.Fill.BackgroundColor.SetColor(
                        $AlternateRowColor
                    )
                }
            }


            $AreaWorksheet.Cells[
                "C6:L$LastAreaRow"
            ].Style.HorizontalAlignment =
                "Center"


            $AreaWorksheet.Cells[
                "A6:A$LastAreaRow"
            ].Style.Numberformat.Format =
                "dd-MMM-yyyy"


            $AreaWorksheet.Cells[
                "L6:L$LastAreaRow"
            ].Style.Numberformat.Format =
                "0.0%"


            # ------------------------------------------------
            # VARIANCE CONDITIONAL FORMATTING
            # ------------------------------------------------

            $AreaVarianceRange =
                $AreaWorksheet.Cells[
                    "K6:K$LastAreaRow"
                ]

            Add-ConditionalFormatting `
                -Worksheet $AreaWorksheet `
                -Address $AreaVarianceRange.Address `
                -RuleType LessThan `
                -ConditionValue 0 `
                -BackgroundColor $NegativeColor


            Add-ConditionalFormatting `
                -Worksheet $AreaWorksheet `
                -Address $AreaVarianceRange.Address `
                -RuleType GreaterThanOrEqual `
                -ConditionValue 0 `
                -BackgroundColor $PositiveColor


            # ------------------------------------------------
            # PROGRESS DATA BAR
            # FIXED: USE SYSTEM.DRAWING.COLOR
            # ------------------------------------------------

            Add-ConditionalFormatting `
                -Worksheet $AreaWorksheet `
                -Address "L6:L$LastAreaRow" `
                -DataBarColor $DataBarColor
        }


        # ----------------------------------------------------
        # FREEZE PANES
        # ----------------------------------------------------

        $AreaWorksheet.View.FreezePanes(6, 1)


        # ----------------------------------------------------
        # AUTO FILTER
        # ----------------------------------------------------

        if ($Cycle1AreaProgressRows.Count -gt 0) {

            $AreaWorksheet.Cells[
                "A5:L$LastAreaRow"
            ].AutoFilter = $true
        }


        # ----------------------------------------------------
        # COLUMN WIDTHS
        # ----------------------------------------------------

        $AreaWorksheet.Column(1).Width = 16
        $AreaWorksheet.Column(2).Width = 35

        for (
            $ColumnNumber = 3;
            $ColumnNumber -le 12;
            $ColumnNumber++
        ) {
            $AreaWorksheet.Column(
                $ColumnNumber
            ).Width = 16
        }

        $AreaWorksheet.Column(10).Width = 24
    }


    # ========================================================
    # CYCLE 1 E2E LEVEL 2 PROGRESS VIEW
    # ========================================================

    $E2EWorksheet =
        $ExcelPackage.Workbook.Worksheets[
            $Cycle1E2EProgressSheet
        ]

    if ($E2EWorksheet) {

        $E2EWorksheet.InsertRow(1, 4)

        $E2EWorksheet.Cells["A1:H1"].Merge = $true
        $E2EWorksheet.Cells["A1"].Value =
            "Execution Status by E2E Process (L1)"

        $E2EWorksheet.Cells["A1:H1"].Style.Fill.PatternType = "Solid"
        $E2EWorksheet.Cells["A1:H1"].Style.Fill.BackgroundColor.SetColor(
            $TitleColor
        )
        $E2EWorksheet.Cells["A1"].Style.Font.Color.SetColor($WhiteColor)
        $E2EWorksheet.Cells["A1"].Style.Font.Bold = $true
        $E2EWorksheet.Cells["A1"].Style.Font.Size = 16
        $E2EWorksheet.Cells["A1"].Style.HorizontalAlignment = "Center"
        $E2EWorksheet.Cells["A1"].Style.VerticalAlignment = "Center"
        $E2EWorksheet.Row(1).Height = 28

        $E2EWorksheet.Cells["A3"].Value = "Cycle (select)"
        $E2EWorksheet.Cells["B3"].Value = [string]$TestReportSettings.DefaultCycleLabel
        $E2EWorksheet.Cells["A3"].Style.Fill.PatternType = "Solid"
        $E2EWorksheet.Cells["A3"].Style.Fill.BackgroundColor.SetColor(
            $HeaderColor
        )
        $E2EWorksheet.Cells["A3"].Style.Font.Color.SetColor($WhiteColor)
        $E2EWorksheet.Cells["A3"].Style.Font.Bold = $true
        $E2EWorksheet.Cells["A3"].Style.HorizontalAlignment = "Center"
        $E2EWorksheet.Cells["B3"].Style.Fill.PatternType = "Solid"
        $E2EWorksheet.Cells["B3"].Style.Fill.BackgroundColor.SetColor(
            $KpiColor
        )
        $E2EWorksheet.Cells["B3"].Style.Font.Bold = $true
        $E2EWorksheet.Cells["B3"].Style.HorizontalAlignment = "Center"

        $E2EHeaderRange = $E2EWorksheet.Cells["A5:H5"]
        $E2EWorksheet.Cells["A5"].Value = "E2E Process (L1)"
        $E2EWorksheet.Cells["B5"].Value = "Total"
        $E2EWorksheet.Cells["C5"].Value = "Executed (Pass + Fail + Blocked + Not Applicable)"
        $E2EWorksheet.Cells["D5"].Value = "Passed"
        $E2EWorksheet.Cells["E5"].Value = "Failed"
        $E2EWorksheet.Cells["F5"].Value = "Blocked"
        $E2EWorksheet.Cells["G5"].Value = "Not Applicable"
        $E2EWorksheet.Cells["H5"].Value = "Pending (Not Run, Paused, In Progress)"

        $E2EHeaderRange.Style.Fill.PatternType = "Solid"
        $E2EHeaderRange.Style.Fill.BackgroundColor.SetColor($HeaderColor)
        $E2EHeaderRange.Style.Font.Color.SetColor($WhiteColor)
        $E2EHeaderRange.Style.Font.Bold = $true
        $E2EHeaderRange.Style.HorizontalAlignment = "Center"
        $E2EHeaderRange.Style.VerticalAlignment = "Center"
        $E2EHeaderRange.Style.WrapText = $true
        $E2EWorksheet.Row(5).Height = 48

        $E2EWorksheet.Column(1).Width = 35
        $E2EWorksheet.Column(2).Width = 12
        $E2EWorksheet.Column(3).Width = 42
        $E2EWorksheet.Column(4).Width = 12
        $E2EWorksheet.Column(5).Width = 12
        $E2EWorksheet.Column(6).Width = 12
        $E2EWorksheet.Column(7).Width = 18
        $E2EWorksheet.Column(8).Width = 34

        if ($Cycle1E2EProgressRows.Count -gt 0) {

            $LastE2ERow = 5 + $Cycle1E2EProgressRows.Count
            $TotalE2ERow = $LastE2ERow + 1
            $E2EDataRange = $E2EWorksheet.Cells["A6:H$LastE2ERow"]

            $E2EDataRange.Style.Border.Top.Style = "Thin"
            $E2EDataRange.Style.Border.Bottom.Style = "Thin"
            $E2EDataRange.Style.Border.Left.Style = "Thin"
            $E2EDataRange.Style.Border.Right.Style = "Thin"

            for (
                $RowNumber = 6;
                $RowNumber -le $LastE2ERow;
                $RowNumber++
            ) {
                if (($RowNumber % 2) -eq 0) {
                    $E2EWorksheet.Cells["A$RowNumber:H$RowNumber"].Style.Fill.PatternType = "Solid"
                    $E2EWorksheet.Cells["A$RowNumber:H$RowNumber"].Style.Fill.BackgroundColor.SetColor(
                        $AlternateRowColor
                    )
                }
            }

            $E2EWorksheet.Cells["B6:H$LastE2ERow"].Style.HorizontalAlignment = "Center"

            $E2EWorksheet.Cells["B6:C$LastE2ERow"].Style.Fill.PatternType = "Solid"
            $E2EWorksheet.Cells["B6:C$LastE2ERow"].Style.Fill.BackgroundColor.SetColor($KpiColor)
            $E2EWorksheet.Cells["D6:D$LastE2ERow"].Style.Fill.PatternType = "Solid"
            $E2EWorksheet.Cells["D6:D$LastE2ERow"].Style.Fill.BackgroundColor.SetColor($PositiveColor)
            $E2EWorksheet.Cells["E6:E$LastE2ERow"].Style.Fill.PatternType = "Solid"
            $E2EWorksheet.Cells["E6:E$LastE2ERow"].Style.Fill.BackgroundColor.SetColor($NegativeColor)
            $E2EWorksheet.Cells["G6:G$LastE2ERow"].Style.Fill.PatternType = "Solid"
            $E2EWorksheet.Cells["G6:G$LastE2ERow"].Style.Fill.BackgroundColor.SetColor($KpiColor)

            $E2EWorksheet.Cells["A$TotalE2ERow"].Value = "Total"
            $E2ETotalColumns = [ordered]@{
                B = "Total"
                C = "Executed"
                D = "Passed"
                E = "Failed"
                F = "Blocked"
                G = "NotApplicable"
                H = "Pending"
            }

            foreach ($Column in $E2ETotalColumns.Keys) {
                $PropertyName = $E2ETotalColumns[$Column]
                $E2EWorksheet.Cells["$Column$TotalE2ERow"].Value = (
                    $Cycle1E2EProgressRows |
                    Measure-Object -Property $PropertyName -Sum
                ).Sum
            }

            foreach ($Column in @("A", "B", "C", "D", "E", "F", "G", "H")) {
                $TotalCell = $E2EWorksheet.Cells["$Column$TotalE2ERow"]
                $TotalCell.Style.Fill.PatternType = "Solid"
                $TotalCell.Style.Fill.BackgroundColor.SetColor($TitleColor)
                $TotalCell.Style.Font.Color.SetColor($WhiteColor)
                $TotalCell.Style.Font.Bold = $true
                $TotalCell.Style.VerticalAlignment = "Center"
                $TotalCell.Style.Border.Top.Style = "Thin"
                $TotalCell.Style.Border.Bottom.Style = "Thin"
                $TotalCell.Style.Border.Left.Style = "Thin"
                $TotalCell.Style.Border.Right.Style = "Thin"

                if ($Column -eq "A") {
                    $TotalCell.Style.HorizontalAlignment = "Left"
                }
                else {
                    $TotalCell.Style.HorizontalAlignment = "Center"
                    $TotalCell.Style.Numberformat.Format = "0"
                }
            }

            $E2EWorksheet.Row($TotalE2ERow).Height = 22

            $E2EWorksheet.Cells["A5:H$LastE2ERow"].AutoFilter = $true
        }

        $E2EWorksheet.View.FreezePanes(6, 2)
    }


    # ========================================================
    # SAVE EXCEL PACKAGE
    # ========================================================

    Set-SuiteProgressFormulas `
        -ExcelPackage $ExcelPackage `
        -ReportsBySuite $ReportsBySuite `
        -RootSuites $RootSuites `
        -ReportDate $ReportToday `
        -OverallSheetName $Cycle1OverallProgressSheet `
        -AreaSheetName $Cycle1AreaProgressSheet `
        -E2ESheetName $Cycle1E2EProgressSheet

    Close-ExcelPackage $ExcelPackage
}
catch {

    if ($ExcelPackage) {
        Close-ExcelPackage $ExcelPackage
    }

    throw
}


# ============================================================
# 33. VALIDATE OUTPUT
# ============================================================

if (!(Test-Path $TempFile)) {
    throw "Excel report was not created."
}


$ExpectedSheetNames = @($RootSuites | ForEach-Object { $_.WorksheetName }) + @(
    $Cycle1OverallProgressSheet,
    $Cycle1AreaProgressSheet,
    $Cycle1E2EProgressSheet
)


$SheetInfo =
    Get-ExcelSheetInfo `
        -Path $TempFile


$ActualSheetNames = @(
    $SheetInfo |
    ForEach-Object {
        $_.Name
    }
)


foreach ($ExpectedSheetName in $ExpectedSheetNames) {

    if ($ActualSheetNames -notcontains $ExpectedSheetName) {
        throw "Missing worksheet: $ExpectedSheetName"
    }
}


# ============================================================
# 34. MOVE TO FINAL FILE
# ============================================================

if (Test-Path $OutputFile) {

    Remove-Item `
        -Path $OutputFile `
        -Force
}


Move-Item `
    -Path $TempFile `
    -Destination $OutputFile `
    -Force


# ============================================================
# 35. FINAL OUTPUT
# ============================================================

Write-Host ""
Write-Host "==================================================" -ForegroundColor Green
Write-Host "TEST REPORT GENERATED SUCCESSFULLY" -ForegroundColor Green
Write-Host "==================================================" -ForegroundColor Green

Write-Host ""
Write-Host "Test Plan: $SelectedPlanName"
Write-Host ""

foreach ($Suite in $RootSuites) {
    Write-Host "$($Suite.name) Rows: $(@($ReportsBySuite[[string]$Suite.id]).Count)"
}
Write-Host ""

Write-Host "$($RootSuites[0].name) Total Planned: $Cycle1TotalPlanned"
Write-Host "$($RootSuites[0].name) Total Executed: $Cycle1TotalExecuted"

Write-Host (
    "$($RootSuites[0].name) Progress: " +
    [math]::Round(
        $Cycle1ProgressPercentage * 100,
        1
    ) +
    "%"
)

Write-Host ""
Write-Host "Output File:"
Write-Host $OutputFile
Write-Host ""

Write-Host "==================================================" -ForegroundColor Green