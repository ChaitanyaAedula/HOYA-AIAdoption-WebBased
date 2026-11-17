param(
	[string]$SiteUrl,
	[string]$ListName,
	# Tenant that owns the SharePoint site (hoya.com); the Az login used for ADO may be in another tenant.
	[string]$SharePointTenantId,
	[string]$ChangesetField,
	[string]$CreatedOnField,
	[string]$MergeDateField,
	[string]$DeploymentField,
	# SharePoint columns that feed the Known issues and Prerequisites sections of the Word note.
	[string]$KnownIssuesField,
	[string]$PrerequisitesField,
	# Optional columns searched (in order) for an ADO ID. None of the list's current columns hold one
	# (Title is only a date), so by default the ADO ID comes from the changeset's linked work items.
	[string[]]$AdoIdFields,
	# The first capture group (or the whole match) is used as the ADO ID.
	[string]$AdoIdPattern,
	[string]$TimeZoneId,
	[Nullable[datetime]]$ReportDate,
	[ValidateSet('Excel', 'Csv')][string]$ReportFormat,
	[string]$DevBranchName,
	[ValidateRange(1, 10000)][int]$MaxSourceSearch,
	[ValidateSet('Graph', 'SharePointRest')][string]$SharePointApi,
	[switch]$SkipWordNote,
	[string]$DeploymentNoteTitle,
	[string]$DeploymentVersion = '',
	# Planned deployment date shown in the note; defaults to the report date (today).
	[Nullable[datetime]]$PlannedDeploymentDate,
	[string]$PreparedBy = '',
	# Explicit environment override; when blank, values are read from Deployment Planned In.
	[string]$Environment = '',
	[string]$DeploymentPlannedInField,
	[hashtable]$EnvironmentUrls = @{},
	[array]$KnownIssues = @(),
	[array]$DataMigration = @()
)

$ErrorActionPreference = 'Stop'

# Defaults live in deployment-settings.psd1; a command-line parameter overrides the file.
$SettingsPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\config\deployment-settings.psd1'))
if (!(Test-Path -LiteralPath $SettingsPath -PathType Leaf)) { throw "Settings file not found: $SettingsPath" }
$Settings = Import-PowerShellDataFile -LiteralPath $SettingsPath
foreach ($SettingMap in @(
	@('SiteUrl', 'SharePoint', 'SiteUrl'), @('ListName', 'SharePoint', 'ListName'), @('SharePointTenantId', 'SharePoint', 'TenantId'), @('SharePointApi', 'SharePoint', 'Api'),
	@('AdoIdFields', 'Deployment', 'AdoIdFields'), @('AdoIdPattern', 'Deployment', 'AdoIdPattern'),
	@('ChangesetField', 'Columns', 'Changeset'), @('KnownIssuesField', 'Columns', 'KnownIssues'), @('PrerequisitesField', 'Columns', 'Prerequisites'),
	@('DevBranchName', 'Common', 'DevBranchName'), @('MaxSourceSearch', 'Common', 'MaxSourceSearch'), @('ReportFormat', 'Common', 'ReportFormat'),
	@('TimeZoneId', 'Deployment', 'TimeZoneId'), @('DeploymentNoteTitle', 'Deployment', 'NoteTitle'),
	@('CreatedOnField', 'Deployment.Columns', 'CreatedOn'), @('MergeDateField', 'Deployment.Columns', 'MergeDate'),
	@('DeploymentField', 'Deployment.Columns', 'DeploymentStatus'), @('DeploymentPlannedInField', 'Deployment.Columns', 'DeploymentPlannedIn')
)) {
	$Name, $Section, $Key = $SettingMap
	$Source = $Settings
	foreach ($Part in $Section.Split('.')) { $Source = $(if ($Source -is [hashtable]) { $Source[$Part] } else { $null }) }
	if ($PSBoundParameters.ContainsKey($Name)) { continue }
	if ($Source -isnot [hashtable] -or !$Source.ContainsKey($Key)) { throw "Setting '$Section.$Key' is missing from $SettingsPath and -$Name was not supplied." }
	Set-Variable -Name $Name -Value $Source[$Key]
}

# Columns read directly (not exposed as parameters).
$DeploymentColumns = $Settings.Deployment.Columns
foreach ($Key in 'MainBranchChangeset', 'Workstream', 'FDDNumber', 'MergeStatus') {
	if ($DeploymentColumns -isnot [hashtable] -or !$DeploymentColumns.ContainsKey($Key)) { throw "Setting 'Deployment.Columns.$Key' is missing from $SettingsPath." }
}
$MainBranchChangesetField = [string]$DeploymentColumns.MainBranchChangeset
$WorkstreamField = [string]$DeploymentColumns.Workstream
$FddNumberField = [string]$DeploymentColumns.FDDNumber
$MergeStatusField = [string]$DeploymentColumns.MergeStatus

function Write-DeploymentProgress {
	param(
		[ValidateRange(0, 100)][int]$Percent,
		[Parameter(Mandatory)][string]$Status
	)

	Write-Host "[Progress: $Percent%] $Status" -ForegroundColor Cyan
}

Write-DeploymentProgress -Percent 0 -Status 'Starting deployment notes; loading helper functions.'

$ConfiguredEnvironmentUrls = @{}
$EnvironmentUrlAliases = @{}
if ($Settings.Environments -isnot [hashtable] -or $Settings.Environments.Count -eq 0) { throw "Setting 'Environments' is missing or empty in $SettingsPath." }
foreach ($EnvironmentName in $Settings.Environments.Keys) {
	$ConfiguredEnvironmentUrls[[string]$EnvironmentName] = [string]$Settings.Environments[$EnvironmentName].Url
	foreach ($Alias in @($Settings.Environments[$EnvironmentName].Aliases)) { $EnvironmentUrlAliases[[string]$Alias] = [string]$EnvironmentName }
}
foreach ($EnvironmentUrlName in $EnvironmentUrls.Keys) {
	$ConfiguredEnvironmentUrls[[string]$EnvironmentUrlName] = [string]$EnvironmentUrls[$EnvironmentUrlName]
}
$EnvironmentUrls = $ConfiguredEnvironmentUrls

# Reuse the ADO helpers from auto-release-note.ps1 without running that script.
$ReleaseNoteScript = Join-Path $PSScriptRoot 'auto-release-note.ps1'
if (!(Test-Path -LiteralPath $ReleaseNoteScript -PathType Leaf)) { throw "Required helper script not found: $ReleaseNoteScript" }
$ParseErrors = $null
$ReleaseNoteAst = [System.Management.Automation.Language.Parser]::ParseFile($ReleaseNoteScript, [ref]$null, [ref]$ParseErrors)
if ($ParseErrors -and $ParseErrors.Count -gt 0) { throw "Unable to parse ${ReleaseNoteScript}: $($ParseErrors[0].Message)" }
$HelperNames = @(
	'ConvertTo-PipelineTimestamp', 'Get-AdoTfvcCollection', 'Get-AdoSourceChanges', 'Get-AdoTfvcBranchPaths',
	'Get-TfvcBranchName', 'Get-AdoDevSourceChanges', 'Get-AdoCodeCheckIn', 'Get-AdoChangeWorkItemIds',
	'Get-AdoLinkedWorkItem', 'Resolve-AdoReleaseWorkItem', 'Get-TfvcChangesetId', 'Get-AdoChangesetDataEntities',
	'Add-ReleaseNoteParagraph', 'Add-ReleaseNoteTable', 'Get-ReleaseNoteSummaryRows',
	'Get-ReleaseNotePreparedBy', 'Get-ReleaseNoteEnvironmentRows', 'Get-ReleaseNoteIteration', 'Export-WordReleaseNotes'
)
# Wording applied only to this script's copy of the Word generator; auto-release-note.ps1 is not modified.
# The replacements come from deployment-settings.psd1 (Deployment.Wording).
if ($Settings.Deployment -isnot [hashtable] -or !$Settings.Deployment.Wording) { throw "Setting 'Deployment.Wording' is missing from $SettingsPath." }
$DeploymentWording = [ordered]@{}
foreach ($Replacement in @($Settings.Deployment.Wording)) { $DeploymentWording[[string]$Replacement.From] = [string]$Replacement.To }
$HelperFunctions = @($ReleaseNoteAst.FindAll({ param($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $Node.Name -in $HelperNames }, $true))
foreach ($HelperName in $HelperNames) {
	$Definition = $HelperFunctions | Where-Object Name -EQ $HelperName | Select-Object -First 1
	if (!$Definition) { throw "Helper function '$HelperName' was not found in $ReleaseNoteScript." }
	$HelperText = $Definition.Extent.Text
	if ($HelperName -eq 'Export-WordReleaseNotes') {
		foreach ($Original in $DeploymentWording.Keys) {
			if (!$HelperText.Contains($Original)) { throw "Expected text '$Original' was not found in $HelperName; auto-release-note.ps1 changed." }
			$HelperText = $HelperText.Replace($Original, $DeploymentWording[$Original])
		}
	}
	. ([scriptblock]::Create($HelperText))
}

function ConvertTo-PlainToken {
	param([Parameter(Mandatory)]$AccessToken)

	$Value = $AccessToken.Token
	if ($Value -is [System.Security.SecureString]) {
		$Pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Value)
		try { $Value = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($Pointer) }
		finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($Pointer) }
	}
	if ([string]::IsNullOrWhiteSpace([string]$Value)) { throw 'Unable to acquire an access token.' }
	return [string]$Value
}

function ConvertTo-ListTimestamp {
	param($Value)

	if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) { return $null }
	if ($Value -is [DateTimeOffset]) { return $Value }
	if ($Value -is [datetime]) {
		if ($Value.Kind -eq [System.DateTimeKind]::Unspecified) { $Value = [datetime]::SpecifyKind($Value, [System.DateTimeKind]::Utc) }
		return [DateTimeOffset]::new($Value)
	}
	return [DateTimeOffset]::Parse([string]$Value, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal)
}

function Get-ListDay {
	param($Value, [Parameter(Mandatory)][System.TimeZoneInfo]$TimeZone)

	$Timestamp = ConvertTo-ListTimestamp $Value
	if ($null -eq $Timestamp) { return $null }
	# SharePoint date-only columns are stored as midnight UTC; keep their calendar date.
	if ($Timestamp.UtcDateTime.TimeOfDay -eq [timespan]::Zero) { return $Timestamp.UtcDateTime.Date }
	return [System.TimeZoneInfo]::ConvertTime($Timestamp, $TimeZone).Date
}

function ConvertTo-ListFieldKey {
	param([string]$Name)

	return (($Name -replace '(?i)_x0020_', ' ') -replace '[^a-zA-Z0-9]', '').ToLowerInvariant()
}

function Get-ListValue {
	param($Fields, [string]$Name)

	if ($null -eq $Fields -or [string]::IsNullOrWhiteSpace($Name)) { return $null }
	$NormalizedName = ConvertTo-ListFieldKey $Name
	if ($Fields -is [System.Collections.IDictionary]) {
		if ($Fields.Contains($Name)) { return $Fields[$Name] }
		$PropertyName = $Fields.Keys | Where-Object { (ConvertTo-ListFieldKey ([string]$_)) -eq $NormalizedName } | Select-Object -First 1
		if ($null -ne $PropertyName) { return $Fields[$PropertyName] }
	}
	else {
		$Property = $Fields.PSObject.Properties[$Name]
		if ($Property) { return $Property.Value }
		$Property = $Fields.PSObject.Properties | Where-Object { (ConvertTo-ListFieldKey $_.Name) -eq $NormalizedName } | Select-Object -First 1
		if ($Property) { return $Property.Value }
	}
	return $null
}

function Join-ListValue {
	param($Value)

	if ($null -eq $Value) { return '' }
	return (@($Value) | ForEach-Object { [string]$_ }) -join ', '
}

function Test-ListChecked {
	param($Value)

	if ($Value -is [bool]) { return $Value }
	if ($null -eq $Value) { return $false }
	return ([string]$Value).Trim() -in @('true', 'yes', 'y', '1', 'on', 'checked')
}

function Invoke-RestMethodWithRetry {
	param([Parameter(Mandatory)][string]$Uri, [Parameter(Mandatory)][hashtable]$Headers)

	for ($Attempt = 1; ; $Attempt++) {
		try { return Invoke-RestMethod -Uri $Uri -Headers $Headers -Method Get -ErrorAction Stop }
		catch {
			if ($Attempt -ge 3 -or $_.Exception.Message -notmatch 'transport connection|SSL|connection|timed out|temporarily') { throw }
			Write-Warning "Transient SharePoint/Graph error (attempt $Attempt): $($_.Exception.Message) Retrying..."
			Start-Sleep -Seconds (2 * $Attempt)
		}
	}
}

function Get-GraphPages {
	param([Parameter(Mandatory)][string]$Uri, [Parameter(Mandatory)][hashtable]$GraphHeaders)

	$Items = New-Object 'System.Collections.Generic.List[object]'
	$Seen = @{}
	while ($Uri) {
		if ($Seen.ContainsKey($Uri)) { throw 'Microsoft Graph returned a repeated paging link.' }
		$Seen[$Uri] = $true
		$Response = Invoke-RestMethodWithRetry -Uri $Uri -Headers $GraphHeaders
		foreach ($Value in @($Response.value)) { if ($null -ne $Value) { $Items.Add($Value) } }
		$Uri = [string]$Response.'@odata.nextLink'
	}
	return $Items.ToArray()
}

function Get-SharePointListItemsGraph {
	param([Parameter(Mandatory)][string]$SiteUrl, [Parameter(Mandatory)][string]$ListName)

	$GraphHeaders = @{
		Authorization = 'Bearer ' + (ConvertTo-PlainToken (Get-AzAccessToken -ResourceUrl 'https://graph.microsoft.com' -TenantId $SharePointTenantId -ErrorAction Stop))
		Accept = 'application/json'
	}
	$Site = [uri]$SiteUrl
	$SitePath = $Site.AbsolutePath.TrimEnd('/')
	$SiteInfo = Invoke-RestMethodWithRetry -Uri "https://graph.microsoft.com/v1.0/sites/$($Site.Host):$SitePath" -Headers $GraphHeaders
	$Lists = @(Get-GraphPages -Uri "https://graph.microsoft.com/v1.0/sites/$($SiteInfo.id)/lists?`$select=id,name,displayName&`$top=200" -GraphHeaders $GraphHeaders)
	$List = $Lists | Where-Object { $_.displayName -eq $ListName -or $_.name -eq $ListName -or $_.id -eq $ListName } | Select-Object -First 1
	if (!$List) { throw "List '$ListName' was not found on $SiteUrl. Available: $(($Lists | ForEach-Object displayName) -join ', ')" }
	$Raw = @(Get-GraphPages -Uri "https://graph.microsoft.com/v1.0/sites/$($SiteInfo.id)/lists/$($List.id)/items?`$expand=fields&`$top=500" -GraphHeaders $GraphHeaders)
	foreach ($Item in $Raw) {
		[PSCustomObject]@{ Id = [string]$Item.id; Created = $Item.createdDateTime; Fields = $Item.fields }
	}
}

function Get-SharePointListItemsRest {
	param([Parameter(Mandatory)][string]$SiteUrl, [Parameter(Mandatory)][string]$ListName)

	$Site = [uri]$SiteUrl
	$RestHeaders = @{
		Authorization = 'Bearer ' + (ConvertTo-PlainToken (Get-AzAccessToken -ResourceUrl "https://$($Site.Host)" -TenantId $SharePointTenantId -ErrorAction Stop))
		Accept = 'application/json;odata=nometadata'
	}
	$EscapedName = $ListName.Replace("'", "''")
	$Uri = $SiteUrl.TrimEnd('/') + "/_api/web/lists/getbytitle('" + [uri]::EscapeDataString($EscapedName) + "')/items?`$top=500"
	$Seen = @{}
	while ($Uri) {
		if ($Seen.ContainsKey($Uri)) { throw 'SharePoint returned a repeated paging link.' }
		$Seen[$Uri] = $true
		$Response = Invoke-RestMethodWithRetry -Uri $Uri -Headers $RestHeaders
		foreach ($Item in @($Response.value)) {
			if ($null -eq $Item) { continue }
			[PSCustomObject]@{ Id = [string]$Item.Id; Created = $Item.Created; Fields = $Item }
		}
		$Uri = [string]$Response.'odata.nextLink'
	}
}

function Get-AdoIdFromText {
	param([AllowEmptyString()][string]$Text, [Parameter(Mandatory)][string]$Pattern)

	if ([string]::IsNullOrWhiteSpace($Text)) { return 0L }
	$Match = [regex]::Match($Text, $Pattern)
	if (!$Match.Success) { return 0L }
	$Digits = $(if ($Match.Groups.Count -gt 1 -and $Match.Groups[1].Success) { $Match.Groups[1].Value } else { $Match.Value })
	$Id = 0L
	if ([long]::TryParse($Digits, [ref]$Id) -and $Id -gt 0) { return $Id }
	return 0L
}

function Get-ChangesetNumbers {
	param($Value)

	if ($null -eq $Value) { return @() }
	$Numbers = foreach ($Part in ([string]$Value -split '[,;\s]+')) {
		if ($Part -match '^[Cc]?(\d+)(\.0+)?$') { [int]$Matches[1] }
	}
	return @($Numbers | Where-Object { $_ -gt 0 })
}

function Format-ReportTime {
	param($Value, [System.TimeZoneInfo]$TimeZone)

	$Timestamp = ConvertTo-ListTimestamp $Value
	if ($null -eq $Timestamp) { return '' }
	return [System.TimeZoneInfo]::ConvertTime($Timestamp, $TimeZone).ToString('yyyy-MM-dd HH:mm:ss zzz')
}

function Get-BranchLabel {
	param([AllowEmptyString()][string]$ItemPath, [Parameter(Mandatory)][AllowEmptyCollection()][array]$BranchPaths)

	if ([string]::IsNullOrWhiteSpace($ItemPath)) { return '' }
	$Branch = Get-TfvcBranchName -ItemPath $ItemPath -BranchPaths $BranchPaths
	if ([string]::IsNullOrWhiteSpace($Branch)) { return '' }
	return $Branch.TrimEnd('/').Split('/')[-1]
}

function Get-ChangesetReportRows {
	param(
		[Parameter(Mandatory)]$Record,
		[Parameter(Mandatory)][int]$ChangesetId,
		[Parameter(Mandatory)][long]$NameAdoId,
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)][System.TimeZoneInfo]$TimeZone,
		[Parameter(Mandatory)][hashtable]$Caches
	)

	$OrganizationUrl = ([uri]::new([uri]($BaseUrl.TrimEnd('/') + '/'), '../')).AbsoluteUri.TrimEnd('/')
	$Change = [PSCustomObject]@{
		id = "C$ChangesetId"
		type = 'TfsVersionControl'
		location = "$OrganizationUrl/_apis/tfvc/changesets/$ChangesetId"
		message = ''
		author = $null
		timestamp = $null
	}
	$Entries = @()
	$NameResolution = $null
	if ($NameAdoId -gt 0) {
		if (!$Caches.Resolution.ContainsKey($NameAdoId)) {
			$Caches.Resolution[$NameAdoId] = Resolve-AdoReleaseWorkItem -LinkedId $NameAdoId -BaseUrl $BaseUrl -Headers $Headers -WorkItemCache $Caches.WorkItems
		}
		$NameResolution = $Caches.Resolution[$NameAdoId]
		if ($null -eq $NameResolution.WorkItem) {
			Write-Warning "ADO ID $NameAdoId from SharePoint item $($Record.Id) could not be used ($($NameResolution.Justification)); falling back to the changeset's linked work items."
			$NameResolution = $null
		}
	}

	$TargetBranch = ''
	$ChangeItems = @(Get-AdoTfvcCollection -UriBase "$OrganizationUrl/_apis/tfvc/changesets/$ChangesetId/changes?api-version=7.1" -Headers $Headers -ResponseCache $Caches.Collections)
	if ($ChangeItems.Count -gt 0) { $TargetBranch = [string]$ChangeItems[0].item.path }
	if (!$Caches.BranchesLoaded) {
		$Caches.BranchPaths = @(Get-AdoTfvcBranchPaths -BaseUrl $BaseUrl -Headers $Headers)
		$Caches.BranchesLoaded = $true
	}
	$OwnBranchName = Get-BranchLabel -ItemPath $TargetBranch -BranchPaths $Caches.BranchPaths
	# The Main changeset recorded in SharePoint is the target of the Dev changeset's merge.
	$MainChangesetId = [string]$Record.MainBranchChangeset
	$MainBranchName = ''
	if (![string]::IsNullOrWhiteSpace($MainChangesetId)) {
		$MainItems = @(Get-AdoTfvcCollection -UriBase "$OrganizationUrl/_apis/tfvc/changesets/$MainChangesetId/changes?api-version=7.1" -Headers $Headers -ResponseCache $Caches.Collections)
		if ($MainItems.Count -gt 0) { $MainBranchName = Get-BranchLabel -ItemPath ([string]$MainItems[0].item.path) -BranchPaths $Caches.BranchPaths }
		if ([string]::IsNullOrWhiteSpace($MainBranchName)) { $MainBranchName = 'Main' }
	}

	if ($null -eq $NameResolution) {
		$Direct = @(Get-AdoSourceChanges -BaseUrl $BaseUrl -Headers $Headers -Change $Change -RepositoryType 'TfsVersionControl' -CollectionCache $Caches.Collections)
		if ($Direct.Count -eq 1 -and !$Direct[0].SourceId -and $Direct[0].LinkWorkItems) {
			$Entries = $Direct
		}
		else {
			$Entries = @(Get-AdoDevSourceChanges -BaseUrl $BaseUrl -Headers $Headers -Change $Change -RepositoryType 'TfsVersionControl' -TargetBranch $TargetBranch -BranchPaths $Caches.BranchPaths -HistoryCache $Caches.History -CollectionCache $Caches.Collections -DevBranchName $DevBranchName -MaxSourceSearch $MaxSourceSearch)
		}
	}
	else {
		$Entries = @([PSCustomObject]@{ Change = $Change; SourceId = ''; SourceItemPath = ''; LinkWorkItems = $false })
	}

	$CheckInKey = [string]$ChangesetId
	if (!$Caches.CheckIns.ContainsKey($CheckInKey)) {
		$Caches.CheckIns[$CheckInKey] = Get-AdoCodeCheckIn -BaseUrl $BaseUrl -Headers $Headers -Change $Change -RepositoryType 'TfsVersionControl' -TimeZone $TimeZone
	}
	$CheckIn = $Caches.CheckIns[$CheckInKey]

	# Data Migration section source: every changeset is checked for touched Data Entity objects —
	# if any entity is involved, Export-WordReleaseNotes surfaces it in the Data Migration section
	# regardless of the linked work item's type/iteration/check-in status. Cached per changeset.
	if (!$Caches.DataEntities.ContainsKey($CheckInKey)) {
		$Caches.DataEntities[$CheckInKey] = @(Get-AdoChangesetDataEntities -BaseUrl $BaseUrl -Headers $Headers -Change $Change -RepositoryType 'TfsVersionControl' -CollectionCache $Caches.Collections)
	}
	$DataMigrationEntities = ($Caches.DataEntities[$CheckInKey] -join ', ')

	$Rows = New-Object 'System.Collections.Generic.List[object]'
	foreach ($Entry in $Entries) {
		# Same meaning as the release note: Source = Dev branch/changeset, Target = Main branch/changeset.
		# A merge changeset found in ADO history supplies its own Dev source; otherwise the listed changeset is the source.
		$SourceBranchName = $OwnBranchName
		$SourceChangesetId = [string]$ChangesetId
		$TargetBranchName = $MainBranchName
		$TargetChangesetId = $MainChangesetId
		if (![string]::IsNullOrWhiteSpace([string]$Entry.SourceId)) {
			$SourceChangesetId = ([string]$Entry.SourceId) -replace '^[Cc]', ''
			$SourceBranchName = Get-BranchLabel -ItemPath ([string]$Entry.SourceItemPath) -BranchPaths $Caches.BranchPaths
			if ([string]::IsNullOrWhiteSpace($TargetChangesetId)) { $TargetChangesetId = [string]$ChangesetId; $TargetBranchName = $OwnBranchName }
		}
		$AdoIdSource = ''
		if ($null -ne $NameResolution) {
			$AdoIdSource = 'SharePoint'
			$Resolutions = @($NameResolution)
		}
		else {
			$AdoIdSource = 'Changeset link'
			$LinkedIds = @()
			if ($Entry.LinkWorkItems) {
				$LinkKey = [string]$Entry.Change.id
				if (!$Caches.Links.ContainsKey($LinkKey)) {
					$Caches.Links[$LinkKey] = @(Get-AdoChangeWorkItemIds -BaseUrl $BaseUrl -Headers $Headers -Change $Entry.Change -RepositoryType 'TfsVersionControl')
				}
				$LinkedIds = $Caches.Links[$LinkKey]
			}
			$Resolutions = @(
				foreach ($Id in $LinkedIds) {
					if (!$Caches.Resolution.ContainsKey($Id)) {
						$Caches.Resolution[$Id] = Resolve-AdoReleaseWorkItem -LinkedId $Id -BaseUrl $BaseUrl -Headers $Headers -WorkItemCache $Caches.WorkItems
					}
					$Caches.Resolution[$Id]
				}
			)
			$ReviewLinks = @($Resolutions | Where-Object { $_.PSObject.Properties['IsCodeReview'] -and $_.IsCodeReview })
			$Resolutions = @($Resolutions | Where-Object { -not ($_.PSObject.Properties['IsCodeReview'] -and $_.IsCodeReview) })
			# Several linked Tasks can resolve to the same parent PBI/Bug; keep one row per work item.
			$Resolutions = @($Resolutions | Group-Object { if ($_.WorkItem) { [string]$_.WorkItem.Id } else { [guid]::NewGuid().ToString() } } | ForEach-Object { $_.Group[0] })
			if ($Resolutions.Count -eq 0) {
				$Reason = $(if ($ReviewLinks.Count -gt 0) {
					'ADO ID omitted: all linked work items are Code Review items; one changeset row retained.'
				} elseif ($Entry.LinkWorkItems) {
					'ADO ID omitted: no linked work items were returned for this changeset and no ADO ID was found in the SharePoint item.'
				} elseif ($Entry.Justification) {
					$Entry.Justification
				} else {
					'ADO ID omitted: source changeset could not be resolved; work-item lookup was not performed.'
				})
				$Resolutions = @([PSCustomObject]@{ WorkItem = $null; Justification = $Reason })
				$AdoIdSource = ''
			}
		}
		foreach ($Resolution in $Resolutions) {
			$WorkItem = $Resolution.WorkItem
			$BugCreated = ''
			if ($WorkItem.WorkItemType -eq 'Bug' -and $WorkItem.CreatedDate) { $BugCreated = Format-ReportTime $WorkItem.CreatedDate $TimeZone }
			$Rows.Add([PSCustomObject][ordered]@{
				SharePointItemId = $Record.Id
				ChangesetId = [string]$ChangesetId
				CreatedOn = $Record.CreatedOnText
				MergeDate = $Record.MergeDateText
				Workstream = $Record.Workstream
				FDDNumber = $Record.FDDNumber
				MergeStatus = $Record.MergeStatus
				TargetBranchName = $TargetBranchName
				TargetBranchChangesetId = $TargetChangesetId
				SourceBranchName = $SourceBranchName
				SourceBranchChangesetId = $SourceChangesetId
				ADOId = $(if ($null -ne $WorkItem) { $WorkItem.Id } else { '' })
				ADOIdSource = $AdoIdSource
				WorkItemType = [string]$WorkItem.WorkItemType
				ADOTitle = [string]$WorkItem.Title
				Priority = $(if ($WorkItem.WorkItemType -eq 'Bug') { $WorkItem.Priority } else { $null })
				RootCause = [string]$WorkItem.RootCause
				RootCauseDetailsAnalysis = [string]$WorkItem.RootCauseDetailsAnalysis
				ADOAreaPath = [string]$WorkItem.AreaPath
				DataMigrationEntities = $DataMigrationEntities
				BugCreatedBy = $(if ($WorkItem.WorkItemType -eq 'Bug') { [string]$WorkItem.CreatedBy } else { '' })
				BugCreatedDateTime = $BugCreated
				CodeCheckInBy = [string]$CheckIn.By
				CodeCheckInDateTime = [string]$CheckIn.DateTime
				CodeCheckInComment = [string]$CheckIn.Comment
				'Justification (for empty ADOId)' = $(if ($null -eq $WorkItem -or [string]::IsNullOrWhiteSpace([string]$WorkItem.Id)) { [string]$Resolution.Justification } else { '' })
			})
		}
	}
	return $Rows.ToArray()
}

function Export-ChangesetReport {
	param(
		[Parameter(Mandatory)][array]$Rows,
		[Parameter(Mandatory)][string]$PathBase,
		[Parameter(Mandatory)][string]$ExcelPath,
		[ValidateSet('Excel', 'Csv')][string]$Format = 'Excel'
	)

	if ($Format -eq 'Csv') {
		$Path = "${PathBase}_Changesets.csv"
		$Rows | Export-Csv -Path $Path -NoTypeInformation -Encoding UTF8
		return $Path
	}
	$Path = $ExcelPath
	$Rows | Export-Excel -Path $Path -WorksheetName 'Changesets' -TableName 'DeploymentChangesets' -TableStyle Medium2 -AutoSize -FreezeTopRow
	$Package = Open-ExcelPackage -Path $Path
	try {
		foreach ($Sheet in $Package.Workbook.Worksheets) {
			$Sheet.Cells.Style.Font.Name = 'Calibri'
			$HeaderRange = $Sheet.Cells[1, 1, 1, $Sheet.Dimension.End.Column]
			$HeaderRange.Style.Fill.PatternType = 'Solid'
			$HeaderRange.Style.Fill.BackgroundColor.SetColor([System.Drawing.Color]::FromArgb(68, 114, 196))
			$HeaderRange.Style.Font.Color.SetColor([System.Drawing.Color]::White)
			$HeaderRange.Style.Font.Bold = $true
			$Sheet.Row(1).Height = 24
		}
		$Package.Save()
	}
	finally { $Package.Dispose() }
	return $Path
}

Write-DeploymentProgress -Percent 5 -Status 'Checking report dependencies.'
if ($ReportFormat -eq 'Excel') {
	if (!(Get-Module -ListAvailable -Name ImportExcel)) {
		throw 'Install ImportExcel (Install-Module ImportExcel -Scope CurrentUser), or run with -ReportFormat Csv.'
	}
	Import-Module ImportExcel -ErrorAction Stop
}

Write-DeploymentProgress -Percent 10 -Status 'Authenticating to Azure DevOps; complete any sign-in prompt.'
. "$PSScriptRoot\..\config\ado-config.ps1"
if ([string]::IsNullOrWhiteSpace($Organization) -or [string]::IsNullOrWhiteSpace($Project) -or !$Headers) {
	throw 'ado-config.ps1 must provide Organization, Project, and authenticated Headers.'
}
$TimeZone = [System.TimeZoneInfo]::FindSystemTimeZoneById($TimeZoneId)
$BaseUrl = 'https://dev.azure.com/' + [uri]::EscapeDataString($Organization) + '/' + [uri]::EscapeDataString($Project)
$TargetDay = $(if ($null -ne $ReportDate) { ([datetime]$ReportDate).Date } else { [System.TimeZoneInfo]::ConvertTime([DateTimeOffset]::UtcNow, $TimeZone).Date })

Write-DeploymentProgress -Percent 20 -Status 'Reading SharePoint; complete any Microsoft sign-in prompt.'
Write-Host "Reading SharePoint list '$ListName' ($SharePointApi)..." -ForegroundColor Cyan
$ListItems = @($(if ($SharePointApi -eq 'Graph') { Get-SharePointListItemsGraph -SiteUrl $SiteUrl -ListName $ListName } else { Get-SharePointListItemsRest -SiteUrl $SiteUrl -ListName $ListName }))
Write-Host "List items read: $($ListItems.Count)" -ForegroundColor Cyan
if ($ListItems.Count -gt 0) {
	$AvailableFields = @($ListItems[0].Fields.PSObject.Properties.Name)
	foreach ($Required in @($ChangesetField, $MergeDateField)) {
		if ($Required -notin $AvailableFields) { Write-Warning "Column '$Required' was not found on the first list item. Available columns: $($AvailableFields -join ', ')" }
	}
}

Write-DeploymentProgress -Percent 35 -Status 'Selecting eligible deployment candidates.'
$Candidates = New-Object 'System.Collections.Generic.List[object]'
foreach ($Item in $ListItems) {
	$CreatedValue = Get-ListValue $Item.Fields $CreatedOnField
	if ($null -eq $CreatedValue -or [string]::IsNullOrWhiteSpace([string]$CreatedValue)) { $CreatedValue = $Item.Created }
	$MergeValue = Get-ListValue $Item.Fields $MergeDateField
	if ($null -eq $MergeValue -or [string]::IsNullOrWhiteSpace([string]$MergeValue)) { continue }
	$DeploymentPlannedIn = (Join-ListValue (Get-ListValue $Item.Fields $DeploymentPlannedInField)).Trim()
	if ([string]::IsNullOrWhiteSpace($DeploymentPlannedIn)) {
		Write-Warning "SharePoint item $($Item.Id) has no selection in '$DeploymentPlannedInField'; skipped."
		continue
	}
	if (Test-ListChecked (Get-ListValue $Item.Fields $DeploymentField)) { continue }
	$ChangesetIds = @(Get-ChangesetNumbers (Get-ListValue $Item.Fields $ChangesetField))
	if ($ChangesetIds.Count -eq 0) {
		Write-Warning "SharePoint item $($Item.Id) has no valid '$ChangesetField' value; skipped."
		continue
	}
	$MainIds = @(Get-ChangesetNumbers (Get-ListValue $Item.Fields $MainBranchChangesetField))
	if ($MainIds.Count -eq 0) {
		Write-Warning "SharePoint item $($Item.Id) has no valid Main Branch changeset; skipped."
		continue
	}
	if ($MainIds.Count -gt 1 -and $MainIds.Count -ne $ChangesetIds.Count) {
		Write-Warning "SharePoint item $($Item.Id) has $($ChangesetIds.Count) changeset(s) but $($MainIds.Count) Main Branch changesets; skipped because the pairings would be incomplete."
		continue
	}
	$NameAdoId = 0L
	foreach ($FieldName in $AdoIdFields) {
		$NameAdoId = Get-AdoIdFromText ([string](Get-ListValue $Item.Fields $FieldName)) $AdoIdPattern
		if ($NameAdoId -gt 0) { break }
	}
	# MainBranchchangeset values pair with ChangesetNumber in order; one Main value may be shared.
	$Pairs = @(
		for ($Index = 0; $Index -lt $ChangesetIds.Count; $Index++) {
			$MainId = ''
			if ($MainIds.Count -eq 1) { $MainId = [string]$MainIds[0] }
			elseif ($Index -lt $MainIds.Count) { $MainId = [string]$MainIds[$Index] }
			[PSCustomObject]@{ ChangesetId = $ChangesetIds[$Index]; MainChangeset = $MainId }
		}
	)
	$Candidates.Add([PSCustomObject]@{
		Id = $Item.Id
		Pairs = $Pairs
		NameAdoId = $NameAdoId
		CreatedOnText = Format-ReportTime $CreatedValue $TimeZone
		MergeDateText = (Get-ListDay $MergeValue $TimeZone).ToString('yyyy-MM-dd')
		Workstream = Join-ListValue (Get-ListValue $Item.Fields $WorkstreamField)
		FDDNumber = Join-ListValue (Get-ListValue $Item.Fields $FddNumberField)
		MergeStatus = Join-ListValue (Get-ListValue $Item.Fields $MergeStatusField)
		DeploymentPlannedIn = $DeploymentPlannedIn
		KnownIssuesText = (Join-ListValue (Get-ListValue $Item.Fields $KnownIssuesField)).Trim()
		PrerequisitesText = (Join-ListValue (Get-ListValue $Item.Fields $PrerequisitesField)).Trim()
		MainBranchChangeset = ''
	})
}

Write-Host "Potential deployment items selected from SharePoint: $($Candidates.Count)" -ForegroundColor Green
if ($Candidates.Count -eq 0) {
	Write-DeploymentProgress -Percent 100 -Status 'Finished: no matching changesets; no report generated.'
	return
}

$Caches = @{
	WorkItems = @{}; Resolution = @{}; Collections = @{}; History = @{}; CheckIns = @{}; Links = @{}; DataEntities = @{}
	BranchPaths = @(); BranchesLoaded = $false
}
$Rows = New-Object 'System.Collections.Generic.List[object]'
$Seen = @{}
$TotalChangesets = 0
foreach ($Candidate in $Candidates) { $TotalChangesets += $Candidate.Pairs.Count }
$ProcessedChangesets = 0
foreach ($Candidate in $Candidates) {
	foreach ($Pair in $Candidate.Pairs) {
		$ChangesetId = $Pair.ChangesetId
		$Percent = 40 + [int][math]::Floor(45 * $ProcessedChangesets / $TotalChangesets)
		$ProcessedChangesets++
		Write-DeploymentProgress -Percent $Percent -Status "Processing changeset $ChangesetId ($ProcessedChangesets of $TotalChangesets)."
		$Key = "$($Candidate.Id)|$ChangesetId|$($Pair.MainChangeset)"
		if ($Seen.ContainsKey($Key)) { continue }
		$Seen[$Key] = $true
		$PairRecord = $Candidate | Select-Object *
		$PairRecord.MainBranchChangeset = $Pair.MainChangeset
		Write-Host "Retrieving details for changeset $ChangesetId -> Main $($Pair.MainChangeset) (SharePoint item $($Candidate.Id))..." -ForegroundColor Cyan
		try {
			$ChangesetRows = $null
			for ($Attempt = 1; $Attempt -le 3; $Attempt++) {
				try {
					$ChangesetRows = @(Get-ChangesetReportRows -Record $PairRecord -ChangesetId $ChangesetId -NameAdoId $Candidate.NameAdoId -BaseUrl $BaseUrl -Headers $Headers -TimeZone $TimeZone -Caches $Caches)
					break
				}
				catch {
					if ($Attempt -eq 3 -or $_.Exception.Message -notmatch 'SSL|connection|timed out|temporarily|HTTP 5\d\d|50\d') { throw }
					Write-Warning "Transient error on changeset $ChangesetId (attempt $Attempt): $($_.Exception.Message) Retrying..."
					Start-Sleep -Seconds (2 * $Attempt)
				}
			}
			foreach ($Row in $ChangesetRows) { $Rows.Add($Row) }
		}
		catch {
			$Message = ([string]$_.Exception.Message) -replace '[\r\n]+', ' '
			Write-Warning "Changeset $ChangesetId could not be processed: $Message"
			$Rows.Add([PSCustomObject][ordered]@{
				SharePointItemId = $Candidate.Id; ChangesetId = [string]$ChangesetId
				CreatedOn = $Candidate.CreatedOnText; MergeDate = $Candidate.MergeDateText
				Workstream = $Candidate.Workstream; FDDNumber = $Candidate.FDDNumber; MergeStatus = $Candidate.MergeStatus
				TargetBranchName = ''; TargetBranchChangesetId = $PairRecord.MainBranchChangeset
				SourceBranchName = ''; SourceBranchChangesetId = [string]$ChangesetId
				ADOId = $(if ($Candidate.NameAdoId -gt 0) { $Candidate.NameAdoId } else { '' }); ADOIdSource = $(if ($Candidate.NameAdoId -gt 0) { 'SharePoint (unverified)' } else { '' })
				WorkItemType = ''; ADOTitle = ''; Priority = $null; RootCause = ''; RootCauseDetailsAnalysis = ''; ADOAreaPath = ''
				DataMigrationEntities = ''
				BugCreatedBy = ''; BugCreatedDateTime = ''; CodeCheckInBy = ''; CodeCheckInDateTime = ''; CodeCheckInComment = ''
				'Justification (for empty ADOId)' = "Changeset lookup failed: $Message"
			})
		}
		$Percent = 40 + [int][math]::Floor(45 * $ProcessedChangesets / $TotalChangesets)
		Write-DeploymentProgress -Percent $Percent -Status "Processed $ProcessedChangesets of $TotalChangesets changesets."
	}
}

Write-DeploymentProgress -Percent 85 -Status "Exporting $ReportFormat changeset report."
$ReportsFolder = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\output\reports'))
if (!(Test-Path $ReportsFolder)) { $null = New-Item -Path $ReportsFolder -ItemType Directory -Force }
$FileTimestamp = [System.TimeZoneInfo]::ConvertTime([DateTimeOffset]::UtcNow, $TimeZone).ToString('yyyyMMdd_HHmmss')
$PathBase = Join-Path $ReportsFolder "DeploymentChangesets_${FileTimestamp}"
$ExcelPath = Join-Path $ReportsFolder "DeploymentNotes_${FileTimestamp}.xlsx"
$ReportPath = Export-ChangesetReport -Rows $Rows.ToArray() -PathBase $PathBase -ExcelPath $ExcelPath -Format $ReportFormat

$WordPaths = @()
if (!$SkipWordNote) {
	Write-DeploymentProgress -Percent 90 -Status 'Preparing Word deployment notes.'
	if ([string]::IsNullOrWhiteSpace($PreparedBy)) {
		$OrganizationUrl = 'https://dev.azure.com/' + [uri]::EscapeDataString($Organization)
		$IdentityUri = "$OrganizationUrl/_apis/connectionData?connectOptions=0&lastChangeId=-1&lastChangeId64=-1&api-version=7.1-preview.1"
		$Identity = Invoke-RestMethod -Uri $IdentityUri -Headers $Headers -Method Get -ErrorAction Stop
		$PreparedBy = [string]$Identity.authenticatedUser.customDisplayName
		if ([string]::IsNullOrWhiteSpace($PreparedBy)) {
			$PreparedBy = [string]$Identity.authenticatedUser.providerDisplayName
		}
		if ([string]::IsNullOrWhiteSpace($PreparedBy)) {
			throw "Azure DevOps did not return a display name for the authenticated user. Set -PreparedBy to provide a name explicitly."
		}
	}
	if ([string]::IsNullOrWhiteSpace($DeploymentVersion)) { $DeploymentVersion = $TargetDay.ToString('yyyy-MM-dd') }
	$PlannedDay = $(if ($null -ne $PlannedDeploymentDate) { ([datetime]$PlannedDeploymentDate).Date } else { $TargetDay })
	# Shape the data like a pipeline run so the Word generator from auto-release-note.ps1 can be reused.
	$NoteRun = [PSCustomObject]@{
		RunId = 1; PipelineName = 'Deployment_Changesets'; BuildNumber = $DeploymentVersion
		LastRun = $PlannedDay.ToString('yyyy-MM-dd') + ' 00:00:00'; Status = 'completed'; Result = 'succeeded'
		ReleaseTriggeredBy = $PreparedBy
	}
	$NoteEnvironment = $Environment
	if ([string]::IsNullOrWhiteSpace($NoteEnvironment)) {
		$NoteEnvironment = @(
			$Candidates | ForEach-Object { $_.DeploymentPlannedIn -split ',' } |
				ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique
		) -join ', '
		if ([string]::IsNullOrWhiteSpace($NoteEnvironment)) {
			$AvailableFieldNames = if ($ListItems[0].Fields -is [System.Collections.IDictionary]) {
				@($ListItems[0].Fields.Keys)
			} else {
				@($ListItems[0].Fields.PSObject.Properties.Name)
			}
			$RelatedFields = @($AvailableFieldNames | Where-Object { $_ -match '(?i)deploy|planned|environment' })
			Write-Warning "No environment values were found in SharePoint field '$DeploymentPlannedInField'; related fields returned by SharePoint: $($RelatedFields -join ', '). The deployment note will have no environment mapping."
		}
	}
	$NoteHeader = [PSCustomObject]@{ RunId = 1; CodeDeploymentSucceededTo = $NoteEnvironment }
	$NoteLines = @($Rows | Select-Object *, @{ Name = 'RunId'; Expression = { 1 } })
	# Known issues and prerequisites typed in SharePoint, related to the item's FDD name.
	$SharePointKnownIssues = New-Object 'System.Collections.Generic.List[object]'
	$SharePointPrerequisites = New-Object 'System.Collections.Generic.List[object]'
	$SeenNotes = @{}
	foreach ($Candidate in $Candidates) {
		$RelatedTo = $Candidate.FDDNumber
		if ([string]::IsNullOrWhiteSpace($RelatedTo)) { $RelatedTo = 'Changeset ' + (($Candidate.Pairs | ForEach-Object { $_.ChangesetId }) -join ', ') }
		foreach ($Note in @(@{ Kind = 'Known'; Text = $Candidate.KnownIssuesText; Target = $SharePointKnownIssues }, @{ Kind = 'Prereq'; Text = $Candidate.PrerequisitesText; Target = $SharePointPrerequisites })) {
			if ([string]::IsNullOrWhiteSpace($Note.Text)) { continue }
			$NoteKey = "$($Note.Kind)|$RelatedTo|$($Note.Text)"
			if ($SeenNotes.ContainsKey($NoteKey)) { continue }
			$SeenNotes[$NoteKey] = $true
			$Note.Target.Add([PSCustomObject]@{ RelatedTo = $RelatedTo; Description = $Note.Text })
		}
	}
	$AllKnownIssues = @($KnownIssues) + @($SharePointKnownIssues.ToArray())
	Write-DeploymentProgress -Percent 95 -Status 'Generating Word deployment notes.'
	$WordPaths = @(Export-WordReleaseNotes -Runs @($NoteRun) -HeaderRows @($NoteHeader) -Lines $NoteLines -PathBase $PathBase -FileTimestamp $FileTimestamp -Title $DeploymentNoteTitle -PreparedBy $PreparedBy -EnvironmentUrls $EnvironmentUrls -KnownIssues $AllKnownIssues -DataMigration $DataMigration -Prerequisites @($SharePointPrerequisites.ToArray()))
}

$Rows | Format-Table SharePointItemId, TargetBranchName, TargetBranchChangesetId, SourceBranchName, SourceBranchChangesetId, ADOId, WorkItemType, ADOTitle -AutoSize
Write-Host "SharePoint items: $($Candidates.Count)" -ForegroundColor Green
Write-Host "Detail rows: $($Rows.Count)" -ForegroundColor Green
Write-Host "Report: $ReportPath"
foreach ($WordPath in $WordPaths) { Write-Host "Word deployment note: $WordPath" }
Write-DeploymentProgress -Percent 100 -Status 'Deployment report processing complete; review any warnings above.'
