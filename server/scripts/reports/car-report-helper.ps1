param(
	[string]$BranchPath,
	[string]$OutputPath = ''
)

$ErrorActionPreference = 'Stop'
$PSDefaultParameterValues = $PSDefaultParameterValues.Clone()
$PSDefaultParameterValues['Invoke-WebRequest:TimeoutSec'] = 60
$PSDefaultParameterValues['Invoke-RestMethod:TimeoutSec'] = 60
$CarReportStage = 'Azure DevOps authentication (ado-config.ps1)'
trap {
	[Console]::Error.WriteLine("CAR Report Helper failed during ${CarReportStage}: $($_.Exception.Message)")
	if ($_.InvocationInfo.ScriptLineNumber) {
		[Console]::Error.WriteLine("Location: $($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber)")
	}
	if ($OutputPath) {
		[Console]::Error.WriteLine("Output target: $OutputPath. Any workbook left by this failed run may be incomplete.")
	}
	[Console]::Error.WriteLine('Resolve the reported error and retry the report.')
	exit 1
}
$CarReportStage = 'loading car-report-settings.psd1'
$SettingsPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\config\car-report-settings.psd1'))
if (!(Test-Path -LiteralPath $SettingsPath -PathType Leaf)) { throw "Settings file not found: $SettingsPath" }
$CarSettings = Import-PowerShellDataFile -LiteralPath $SettingsPath
foreach ($Section in @(
	@($CarSettings, 'root', @('BranchPath', 'Pbi', 'FdsId')),
	@($CarSettings.Pbi, 'Pbi', @('WorkItemType', 'ExcludedStates', 'FilterField', 'FilterValue', 'WaveField', 'MatchField', 'Fields')),
	@($CarSettings.FdsId, 'FdsId', @('DataMigration', 'Aliases', 'Special', 'IgnoredPrefixes', 'GenericPattern', 'Fallback'))
)) {
	$SectionTable, $SectionName, $SectionKeys = $Section
	foreach ($SectionKey in $SectionKeys) {
		if ($SectionTable -isnot [hashtable] -or !$SectionTable.ContainsKey($SectionKey)) { throw "Setting '$SectionName.$SectionKey' is missing from $SettingsPath." }
	}
}
if (!$PSBoundParameters.ContainsKey('BranchPath')) { $BranchPath = [string]$CarSettings.BranchPath }
$PbiSettings = $CarSettings.Pbi
$FdsSettings = $CarSettings.FdsId

Write-Host 'Loading Azure DevOps authentication...' -ForegroundColor Cyan
. "$PSScriptRoot\..\config\ado-config.ps1"

$CarReportStage = 'validating Azure DevOps configuration and branch path'
if ([string]::IsNullOrWhiteSpace($Organization) -or [string]::IsNullOrWhiteSpace($Project) -or !$Headers -or [string]::IsNullOrWhiteSpace($BranchPath)) {
	throw 'ado-config.ps1 must provide Organization, Project and authenticated Headers, and BranchPath must be set in car-report-settings.psd1 or passed as -BranchPath.'
}
$CarReportStage = 'loading ImportExcel'
if (!(Get-Module -ListAvailable -Name ImportExcel)) {
	throw 'Install ImportExcel (Install-Module ImportExcel -Scope CurrentUser) to create the workbook.'
}
Import-Module ImportExcel -ErrorAction Stop

$ProgressActivity = 'CAR-Report-Helper'
$LastProgressPercent = -1
function Write-ReportProgress {
	param([Parameter(Mandatory)][string]$Status, [Parameter(Mandatory)][int]$PercentComplete)

	$script:CarReportStage = $Status
	$Percent = [int]([Math]::Floor([Math]::Max(0, [Math]::Min(100, $PercentComplete)) / 5) * 5)
	if ($Percent -le $script:LastProgressPercent) { return }
	$script:LastProgressPercent = $Percent
	Write-Host "Overall progress: $Percent%" -ForegroundColor Cyan
	Write-Progress -Activity $ProgressActivity -Status "$Percent% complete" -PercentComplete $Percent
}

function Get-TfvcCollection {
	param([Parameter(Mandatory)][string]$UriBase)

	$Items = New-Object 'System.Collections.Generic.List[object]'
	$Skip = 0
	$ContinuationToken = ''
	$SeenTokens = @{}
	do {
		$Uri = "$UriBase&`$top=1000"
		if ($ContinuationToken) { $Uri += '&continuationToken=' + [uri]::EscapeDataString($ContinuationToken) }
		else { $Uri += "&`$skip=$Skip" }
		$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
		if ([string]::IsNullOrWhiteSpace([string]$Response.Content)) { throw "TFVC returned an empty response for '$UriBase'." }
		$Data = $Response.Content | ConvertFrom-Json -ErrorAction Stop
		$Page = @($Data.value | Where-Object { $null -ne $_ })
		foreach ($Item in $Page) { $Items.Add($Item) }
		$Skip += $Page.Count
		$TokenValues = @($Response.Headers['x-ms-continuationtoken'])
		$ContinuationToken = ''
		if ($TokenValues.Count -gt 0 -and $null -ne $TokenValues[0]) { $ContinuationToken = ([string]$TokenValues[0]).Trim() }
		if ($ContinuationToken) {
			if ($SeenTokens.ContainsKey($ContinuationToken)) { throw 'TFVC returned a repeated continuation token.' }
			$SeenTokens[$ContinuationToken] = $true
		}
	} while ($ContinuationToken -or $Page.Count -eq 1000)
	return $Items.ToArray()
}

function Get-ModelDescriptorValue {
	param(
		[Parameter(Mandatory)][System.Xml.XmlElement]$Root,
		[Parameter(Mandatory)][string]$Name
	)

	$Node = $Root.ChildNodes | Where-Object {
		$_.NodeType -eq [System.Xml.XmlNodeType]::Element -and $_.LocalName -eq $Name
	} | Select-Object -First 1
	if ($Node) { return [string]$Node.InnerText }
	return ''
}

function Get-TfvcProjectMembership {
	param(
		[Parameter(Mandatory)][string]$OrganizationUrl,
		[Parameter(Mandatory)][array]$ProjectFiles
	)

	$Membership = @{}
	$ProjectFileIndex = 0
	$ProjectFileCount = $ProjectFiles.Count
	foreach ($ProjectFile in $ProjectFiles) {
		$ProjectFileIndex++
		$Percent = 5 + [int](10 * $ProjectFileIndex / [Math]::Max(1, $ProjectFileCount))
		Write-ReportProgress -Status "Reading project membership $ProjectFileIndex of $ProjectFileCount" -PercentComplete $Percent
		$EncodedPath = [uri]::EscapeDataString([string]$ProjectFile.path)
		$ProjectResponse = Invoke-RestMethod -Uri "$OrganizationUrl/_apis/tfvc/items?path=$EncodedPath&includeContent=true&api-version=7.1" -Headers $Headers -Method Get -ErrorAction Stop
		if ([string]::IsNullOrWhiteSpace([string]$ProjectResponse.content)) { continue }
		[xml]$ProjectXml = $ProjectResponse.content
		$ProjectName = [IO.Path]::GetFileNameWithoutExtension([string]$ProjectFile.path)
		foreach ($Entry in $ProjectXml.SelectNodes("//*[local-name()='Content' or local-name()='Compile']")) {
			$IncludePath = [string]$Entry.GetAttribute('Include')
			if ([string]::IsNullOrWhiteSpace($IncludePath)) { continue }
			$Parts = @($IncludePath.Replace('\', '/') -split '/')
			if ($Parts.Count -lt 2) { continue }
			$ObjectType = $Parts[0]
			$ObjectName = [IO.Path]::GetFileNameWithoutExtension($Parts[-1])
			$ObjectKey = "$ObjectType|$ObjectName"
			if (!$Membership.ContainsKey($ObjectKey)) { $Membership[$ObjectKey] = New-Object 'System.Collections.Generic.List[string]' }
			if (!$Membership[$ObjectKey].Contains($ProjectName)) { $Membership[$ObjectKey].Add($ProjectName) }
		}
	}
	return $Membership
}

function Get-FdsId {
	param([AllowEmptyString()][string]$Text)

	foreach ($Alias in @($FdsSettings.Aliases)) {
		$TokenPattern = (@($Alias.Tokens) | ForEach-Object { [regex]::Escape([string]$_) }) -join '|'
		$AliasMatch = [regex]::Match($Text, "(?i)(?<![A-Z0-9])(?:$TokenPattern)(?:[_-]?(\d{2}))?(?![A-Z0-9])")
		if ($AliasMatch.Success) {
			if ($AliasMatch.Groups[1].Success) { return "$($Alias.Name)_$($AliasMatch.Groups[1].Value)" }
			return [string]$Alias.Name
		}
	}
	foreach ($Special in @($FdsSettings.Special)) {
		if ([regex]::IsMatch($Text, "(?i)(?<![A-Z0-9])$($Special.Pattern)(?![A-Z0-9])")) { return [string]$Special.Result }
	}
	$IgnoredPrefixes = @($FdsSettings.IgnoredPrefixes)
	$Matches = [regex]::Matches($Text, [string]$FdsSettings.GenericPattern)
	for ($Index = $Matches.Count - 1; $Index -ge 0; $Index--) {
		$Prefix = [string]$Matches[$Index].Groups['prefix'].Value
		if ($Prefix -in $IgnoredPrefixes) { continue }
		return "$($Prefix.ToUpperInvariant())_$($Matches[$Index].Groups['number'].Value)"
	}
	return ''
}

function Resolve-AdoFieldReference {
	param([Parameter(Mandatory)][array]$Fields, [Parameter(Mandatory)][string]$Name)

	if ($Name -match '^System\.[A-Za-z0-9._]+$') { return $Name }
	$Found = @($Fields | Where-Object { [string]$_.referenceName -match ('(?i)(^|\.)' + [regex]::Escape($Name) + '$') })
	if ($Found.Count -ne 1 -or [string]::IsNullOrWhiteSpace([string]$Found[0].referenceName)) {
		throw "Could not uniquely resolve the ADO field '$Name'."
	}
	$Reference = [string]$Found[0].referenceName
	if ($Reference -notmatch '^[A-Za-z0-9._]+$') { throw "Unexpected ADO field reference name '$Reference' for the PBI fields." }
	return $Reference
}

function Get-AdoFilteredPbis {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][string]$Project
	)

	Write-ReportProgress -Status 'Resolving PBI fields and filters' -PercentComplete 20
	$FieldResponse = Invoke-RestMethod -Uri "$BaseUrl/_apis/wit/fields?api-version=7.1" -Headers $Headers -Method Get -ErrorAction Stop
	$FilterField = ''
	if (![string]::IsNullOrWhiteSpace([string]$PbiSettings.FilterField)) { $FilterField = Resolve-AdoFieldReference -Fields @($FieldResponse.value) -Name ([string]$PbiSettings.FilterField) }
	$WaveField = ''
	if (![string]::IsNullOrWhiteSpace([string]$PbiSettings.WaveField)) { $WaveField = Resolve-AdoFieldReference -Fields @($FieldResponse.value) -Name ([string]$PbiSettings.WaveField) }
	$MatchField = Resolve-AdoFieldReference -Fields @($FieldResponse.value) -Name ([string]$PbiSettings.MatchField)
	$FilterValue = [string]$PbiSettings.FilterValue
	$ExcludedStates = @($PbiSettings.ExcludedStates | ForEach-Object { [string]$_ })

	$EscapedProject = $Project.Replace("'", "''")
	$Wiql = "SELECT [System.Id] FROM WorkItems WHERE [System.TeamProject] = '$EscapedProject' AND [System.WorkItemType] = '$(([string]$PbiSettings.WorkItemType).Replace("'", "''"))'"
	foreach ($ExcludedState in $ExcludedStates) { $Wiql += " AND [System.State] <> '$($ExcludedState.Replace("'", "''"))'" }
	if ($FilterField) { $Wiql += " AND [$FilterField] = '$($FilterValue.Replace("'", "''"))'" }
	$WiqlBody = @{ query = $Wiql } | ConvertTo-Json -Compress
	$WiqlResult = Invoke-RestMethod -Uri "$BaseUrl/_apis/wit/wiql?api-version=7.1" -Headers $Headers -Method Post -ContentType 'application/json' -Body $WiqlBody -ErrorAction Stop
	$Ids = @($WiqlResult.workItems | ForEach-Object { [long]$_.id } | Sort-Object -Unique)
	Write-ReportProgress -Status "Found $($Ids.Count) PBI candidates" -PercentComplete 25
	$FilteredPbis = New-Object 'System.Collections.Generic.List[object]'
	if ($Ids.Count -eq 0) {
		Write-ReportProgress -Status 'No matching PBIs; continuing with objects' -PercentComplete 40
		return $FilteredPbis.ToArray()
	}

	$FieldList = @(@('System.Id', 'System.State', 'System.Title', 'System.AssignedTo', 'System.AreaPath') + @($PbiSettings.Fields) + @($FilterField, $WaveField, $MatchField) | Where-Object { $_ } | Select-Object -Unique)
	$EncodedFields = [uri]::EscapeDataString(($FieldList -join ','))
	$BatchCount = [int][Math]::Ceiling($Ids.Count / 200.0)
	$BatchNumber = 0
	for ($Start = 0; $Start -lt $Ids.Count; $Start += 200) {
		$BatchNumber++
		$Percent = 25 + [int](15 * $BatchNumber / $BatchCount)
		Write-ReportProgress -Status "Reading PBI batch $BatchNumber of $BatchCount" -PercentComplete $Percent
		$End = [Math]::Min($Start + 199, $Ids.Count - 1)
		$BatchIds = @($Ids[$Start..$End]) -join ','
		$ItemsUri = "$BaseUrl/_apis/wit/workitems?ids=$BatchIds&fields=$EncodedFields&api-version=7.1"
		$WorkItems = @(Invoke-RestMethod -Uri $ItemsUri -Headers $Headers -Method Get -ErrorAction Stop | Select-Object -ExpandProperty value)
		foreach ($WorkItem in $WorkItems) {
			$Fields = $WorkItem.fields
			if ($ExcludedStates -contains [string]$Fields.'System.State') { continue }
			$Title = [string]$Fields.'System.Title'
			if ($FilterField) {
				$FilterValueProperty = $Fields.PSObject.Properties[$FilterField]
				if ($null -eq $FilterValueProperty -or [string]$FilterValueProperty.Value -cne $FilterValue) { continue }
			}
			$AssignedToValue = $Fields.'System.AssignedTo'
			$AssignedTo = [string]$AssignedToValue
			if ($null -ne $AssignedToValue -and $AssignedToValue.PSObject.Properties['displayName']) {
				$AssignedTo = [string]$AssignedToValue.displayName
			}
			$WaveValue = $null
			if ($WaveField) { $WaveValue = $Fields.PSObject.Properties[$WaveField] }
			$MatchValue = $Fields.PSObject.Properties[$MatchField]
			$Pbi = [PSCustomObject][ordered]@{
				Id = [string]$WorkItem.id
				Title = $Title
				AssignedTo = $AssignedTo
				FutWave = $(if ($WaveValue) { [string]$WaveValue.Value } else { '' })
				AreaPath = [string]$Fields.'System.AreaPath'
				MatchText = $(if ($MatchValue) { [string]$MatchValue.Value } else { '' })
			}
			$FilteredPbis.Add($Pbi)
		}
	}
	Write-ReportProgress -Status "Matched $($FilteredPbis.Count) PBIs" -PercentComplete 40
	return $FilteredPbis.ToArray()
}

function Get-SafeWorksheetName {
	param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][System.Collections.IDictionary]$UsedNames)

	$BaseName = ($Name -replace '[\[\]:*?/\\]', '_').Trim("'")
	if ([string]::IsNullOrWhiteSpace($BaseName)) { $BaseName = 'Model' }
	$Candidate = $BaseName.Substring(0, [Math]::Min(31, $BaseName.Length))
	$Suffix = 1
	while ($UsedNames.Contains($Candidate)) {
		$SuffixText = "_$Suffix"
		$Candidate = $BaseName.Substring(0, [Math]::Min(31 - $SuffixText.Length, $BaseName.Length)) + $SuffixText
		$Suffix++
	}
	$UsedNames[$Candidate] = $true
	return $Candidate
}

$OrganizationUrl = 'https://dev.azure.com/' + [uri]::EscapeDataString($Organization)
$ProjectBaseUrl = "$OrganizationUrl/$([uri]::EscapeDataString($Project))"
$EncodedBranchPath = [uri]::EscapeDataString($BranchPath.TrimEnd('/'))
Write-ReportProgress -Status 'Loading Dev branch items' -PercentComplete 0
$BranchItems = @(Get-TfvcCollection -UriBase "$OrganizationUrl/_apis/tfvc/items?scopePath=$EncodedBranchPath&recursionLevel=Full&api-version=7.1")
Write-ReportProgress -Status "Loaded $($BranchItems.Count) Dev branch items" -PercentComplete 5
$DescriptorItems = @($BranchItems | Where-Object {
	!$_.isFolder -and [string]$_.path -match '(?i)/Descriptor/[^/]+\.xml$'
})
$ProjectFiles = @($BranchItems | Where-Object {
	!$_.isFolder -and [string]$_.path -match '(?i)/Projects/.+\.rnrproj$'
})
$ProjectMembership = Get-TfvcProjectMembership -OrganizationUrl $OrganizationUrl -ProjectFiles $ProjectFiles
Write-ReportProgress -Status "Read $($ProjectFiles.Count) project files" -PercentComplete 15
if ($DescriptorItems.Count -eq 0) { throw "No model descriptors found under '$BranchPath'." }

$DescriptorIndex = 0
$DescriptorCount = $DescriptorItems.Count
$Models = @(
	foreach ($DescriptorItem in $DescriptorItems) {
		$DescriptorIndex++
		$Percent = 15 + [int](5 * $DescriptorIndex / [Math]::Max(1, $DescriptorCount))
		Write-ReportProgress -Status "Reading model descriptor $DescriptorIndex of $DescriptorCount" -PercentComplete $Percent
		$EncodedPath = [uri]::EscapeDataString([string]$DescriptorItem.path)
		$DescriptorResponse = Invoke-RestMethod -Uri "$OrganizationUrl/_apis/tfvc/items?path=$EncodedPath&includeContent=true&api-version=7.1" -Headers $Headers -Method Get -ErrorAction Stop
		if ([string]::IsNullOrWhiteSpace([string]$DescriptorResponse.content)) { throw "Empty model descriptor: $($DescriptorItem.path)" }
		[xml]$DescriptorXml = $DescriptorResponse.content
		$Root = $DescriptorXml.DocumentElement
		if (!$Root -or $Root.LocalName -ne 'AxModelInfo') { throw "Invalid model descriptor: $($DescriptorItem.path)" }
		$VersionParts = @('VersionMajor', 'VersionMinor', 'VersionBuild', 'VersionRevision') | ForEach-Object {
			Get-ModelDescriptorValue -Root $Root -Name $_
		}
		[PSCustomObject][ordered]@{
			ModelName = Get-ModelDescriptorValue -Root $Root -Name 'Name'
			DescriptorPath = [string]$DescriptorItem.path
			Version = $VersionParts -join '.'
		}
	}
) | Sort-Object ModelName, DescriptorPath

if ($Models.Count -eq 0) { throw "No valid model descriptors found under '$BranchPath'." }
$FilteredPbis = @(Get-AdoFilteredPbis -BaseUrl $ProjectBaseUrl -Project $Project)
$CarReportStage = 'preparing the Excel output path'
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
	$OutputDirectory = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\output\reports'))
	$null = New-Item -Path $OutputDirectory -ItemType Directory -Force
	$OutputPath = Join-Path $OutputDirectory "D365FOObjectFirstCheckin_$(Get-Date -Format 'yyyyMMdd_HHmmss').xlsx"
}
if ([IO.Path]::GetExtension($OutputPath) -ine '.xlsx') { throw 'OutputPath must end in .xlsx.' }
$OutputDirectory = Split-Path -Parent $OutputPath
if ($OutputDirectory -and !(Test-Path -LiteralPath $OutputDirectory)) { $null = New-Item -Path $OutputDirectory -ItemType Directory -Force }

$UsedSheetNames = @{}
$SheetIndex = 0
$TotalObjects = 0
$ModelIndex = 0
foreach ($Model in $Models) {
	$ModelIndex++
	$ModelProgressStart = 40 + [int](50 * ($ModelIndex - 1) / $Models.Count)
	$ModelProgressEnd = 40 + [int](50 * $ModelIndex / $Models.Count)
	$DescriptorFolder = $Model.DescriptorPath.Substring(0, $Model.DescriptorPath.LastIndexOf('/Descriptor/', [StringComparison]::OrdinalIgnoreCase))
	$ModelRoot = "$DescriptorFolder/$($Model.ModelName)"
	$ModelRootPrefix = $ModelRoot.TrimEnd('/') + '/'
	$ObjectsByKey = @{}
	$ObjectKeyByPath = @{}
	$BranchItemIndex = 0
	$BranchItemCount = [Math]::Max(1, $BranchItems.Count)
	foreach ($Item in $BranchItems) {
		$BranchItemIndex++
		if ($BranchItemIndex % 50 -eq 0 -or $BranchItemIndex -eq $BranchItemCount) {
			$Percent = $ModelProgressStart + [int](($ModelProgressEnd - $ModelProgressStart) * 0.1 * $BranchItemIndex / $BranchItemCount)
			Write-ReportProgress -Status "Scanning $($Model.ModelName) objects: item $BranchItemIndex of $BranchItemCount" -PercentComplete $Percent
		}
		$ItemPath = [string]$Item.path
		if ($Item.isFolder -or !$ItemPath.StartsWith($ModelRootPrefix, [StringComparison]::OrdinalIgnoreCase) -or !$ItemPath.EndsWith('.xml', [StringComparison]::OrdinalIgnoreCase)) { continue }
		$RelativeParts = @($ItemPath.Substring($ModelRootPrefix.Length) -split '/')
		if ($RelativeParts.Count -lt 2) { continue }
		$ObjectType = $RelativeParts[0]
		$ObjectName = if ($RelativeParts.Count -gt 2) { $RelativeParts[1] } else { [IO.Path]::GetFileNameWithoutExtension($RelativeParts[-1]) }
		$ObjectKey = "$ObjectType|$ObjectName"
		if (!$ObjectsByKey.ContainsKey($ObjectKey)) {
			$ObjectsByKey[$ObjectKey] = [PSCustomObject][ordered]@{
				'Object Type' = $ObjectType
				'Object Name' = $ObjectName
				'Checked-In By' = ''
				'Project Check-in' = ''
				'First Checked-In Date/Time' = ''
				'Changeset Number' = ''
				'Check-In Comment' = ''
				'FDSID' = ''
				'PBI ID' = ''
				'PBI Title' = ''
				'Assigned To' = ''
				'FUT Wave' = ''
				'Area Path' = ''
			}
		}
		$ObjectKeyByPath[$ItemPath] = $ObjectKey
	}
	if ($ObjectsByKey.Count -eq 0) { throw "No AOT XML objects found for model '$($Model.ModelName)'." }

	$EncodedModelRoot = [uri]::EscapeDataString($ModelRoot)
	$HistoryStart = $ModelProgressStart + [int](($ModelProgressEnd - $ModelProgressStart) * 0.1)
	Write-ReportProgress -Status "Loading first-check-in history for $($Model.ModelName)" -PercentComplete $HistoryStart
	$ChangeSets = @(Get-TfvcCollection -UriBase "$OrganizationUrl/_apis/tfvc/changesets?searchCriteria.itemPath=$EncodedModelRoot&api-version=7.1" | Sort-Object { [long]$_.changesetId })
	$ChangeSetIndex = 0
	$ChangeSetCount = [Math]::Max(1, $ChangeSets.Count)
	foreach ($ChangeSet in $ChangeSets) {
		$ChangeSetIndex++
		$Percent = $HistoryStart + [int](($ModelProgressEnd - $HistoryStart) * 0.9 * $ChangeSetIndex / $ChangeSetCount)
		Write-ReportProgress -Status "Reading changeset $($ChangeSet.changesetId) ($ChangeSetIndex of $ChangeSetCount) for $($Model.ModelName)" -PercentComplete $Percent
		$ChangeItems = @(Get-TfvcCollection -UriBase "$OrganizationUrl/_apis/tfvc/changesets/$($ChangeSet.changesetId)/changes?api-version=7.1")
		$FirstCheckedIn = [DateTimeOffset]::Parse([string]$ChangeSet.createdDate).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz')
		$CheckedInBy = [string]$ChangeSet.checkedInBy.displayName
		$CheckInComment = [string]$ChangeSet.comment
		$FirstCheckInProjects = @($ChangeItems | Where-Object { [string]$_.item.path -match '(?i)\.rnrproj$' } | ForEach-Object {
			[IO.Path]::GetFileNameWithoutExtension([string]$_.item.path)
		} | Sort-Object -Unique) -join '; '
		foreach ($ChangeItem in $ChangeItems) {
			$ChangedPath = [string]$ChangeItem.item.path
			if (!$ObjectKeyByPath.ContainsKey($ChangedPath)) { continue }
			$ObjectRow = $ObjectsByKey[$ObjectKeyByPath[$ChangedPath]]
			if ([string]::IsNullOrWhiteSpace([string]$ObjectRow.'First Checked-In Date/Time')) {
				$ObjectRow.'Checked-In By' = $CheckedInBy
				$ObjectRow.'Project Check-in' = $FirstCheckInProjects
				if ([string]::IsNullOrWhiteSpace([string]$ObjectRow.'Project Check-in') -and $ProjectMembership.ContainsKey($ObjectKeyByPath[$ChangedPath])) {
					$ObjectRow.'Project Check-in' = (@($ProjectMembership[$ObjectKeyByPath[$ChangedPath]] | Sort-Object -Unique) -join '; ')
				}
				$ObjectRow.'First Checked-In Date/Time' = $FirstCheckedIn
				$ObjectRow.'Changeset Number' = [long]$ChangeSet.changesetId
				$ObjectRow.'Check-In Comment' = $CheckInComment
				$DataMigrationPattern = [string]$FdsSettings.DataMigration.Pattern
				if (![string]::IsNullOrWhiteSpace($DataMigrationPattern) -and [regex]::IsMatch($CheckInComment, $DataMigrationPattern)) {
					$FdsId = [string]$FdsSettings.DataMigration.Name
				}
				else {
					$FdsId = Get-FdsId -Text $CheckInComment
					if ([string]::IsNullOrWhiteSpace($FdsId)) {
						$FdsId = Get-FdsId -Text ([string]$ObjectRow.'Project Check-in')
					}
					if ([string]::IsNullOrWhiteSpace($FdsId)) { $FdsId = [string]$FdsSettings.Fallback }
				}
				$ObjectRow.FDSID = $FdsId
				$FdsPbis = @()
				if ($FdsId) {
					$FdsPbis = @($FilteredPbis | Where-Object {
						$_.MatchText.IndexOf($FdsId, [StringComparison]::OrdinalIgnoreCase) -ge 0
					})
				}
				$ObjectRow.'PBI ID' = (@($FdsPbis | ForEach-Object { $_.Id } | Sort-Object -Unique) -join '; ')
				$ObjectRow.'PBI Title' = (@($FdsPbis | ForEach-Object { $_.Title } | Sort-Object -Unique) -join '; ')
				$ObjectRow.'Assigned To' = (@($FdsPbis | ForEach-Object { $_.AssignedTo } | Where-Object { $_ } | Sort-Object -Unique) -join '; ')
				$ObjectRow.'FUT Wave' = (@($FdsPbis | ForEach-Object { $_.FutWave } | Where-Object { $_ } | Sort-Object -Unique) -join '; ')
				$ObjectRow.'Area Path' = (@($FdsPbis | ForEach-Object { $_.AreaPath } | Where-Object { $_ } | Sort-Object -Unique) -join '; ')
			}
		}
	}

	$Rows = @($ObjectsByKey.Values | Sort-Object 'Object Type', 'Object Name')
	$SheetName = Get-SafeWorksheetName -Name $Model.ModelName -UsedNames $UsedSheetNames
	$TableName = "ModelObjects$SheetIndex"
	Write-ReportProgress -Status "Writing worksheet $SheetName ($($Rows.Count) objects)" -PercentComplete ($ModelProgressEnd - 1)
	if ($SheetIndex -eq 0) {
		$Rows | Export-Excel -Path $OutputPath -WorksheetName $SheetName -TableName $TableName -TableStyle Medium2 -AutoSize -FreezeTopRow
	}
	else {
		$Rows | Export-Excel -Path $OutputPath -WorksheetName $SheetName -TableName $TableName -TableStyle Medium2 -AutoSize -FreezeTopRow -Append
	}
	$TotalObjects += $Rows.Count
	$SheetIndex++
}

$CarReportStage = 'verifying the exported workbook'
if (!(Test-Path -LiteralPath $OutputPath -PathType Leaf)) {
	throw "Excel report was not created: $OutputPath"
}
Write-Host "Models: $($Models.Count)"
Write-Host "AOT objects: $TotalObjects"
Write-Host "Excel report saved: $OutputPath"
Write-ReportProgress -Status 'Report complete' -PercentComplete 100
Write-Progress -Activity $ProgressActivity -Completed
