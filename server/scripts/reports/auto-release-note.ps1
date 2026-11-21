param(
	[ValidateRange(1, 1)][int]$RunCount = 1,
	[ValidateRange(1, 500)][int]$RunLookupCount,
	[string]$TimeZoneId,
	[ValidateSet('Excel', 'Csv')][string]$ReportFormat,
	[string]$DevBranchName,
	[ValidateRange(1, 10000)][int]$MaxSourceSearch,
	[string[]]$PipelineNames,
	[switch]$SelectPipelines = $true,
	[string]$ReleaseNoteTitle,
	[string]$PreparedBy = '',
	[hashtable]$EnvironmentUrls = @{},
	[array]$KnownIssues = @(),
	[array]$DataMigration = @(),
	# SharePoint list that holds Known issues / Prerequisites per changeset, keyed by the selected
	# runs' changesets; same list/columns auto-deployment-note.ps1 reads from.
	[string]$SharePointSiteUrl,
	[string]$SharePointListName,
	# Tenant that owns the SharePoint site (hoya.com); the Az login used for ADO may be in another tenant.
	[string]$SharePointTenantId,
	[string]$SharePointChangesetField,
	[string]$SharePointKnownIssuesField,
	[string]$SharePointPrerequisitesField,
	[ValidateSet('Graph', 'SharePointRest')][string]$SharePointApi,
	[switch]$SkipSharePointLookup
)

$ErrorActionPreference = 'Stop'
$PSDefaultParameterValues = $PSDefaultParameterValues.Clone()
$PSDefaultParameterValues['Invoke-WebRequest:TimeoutSec'] = 60
$ReleaseNoteStage = 'initialization'
trap {
	[Console]::Error.WriteLine("Release notes failed during ${ReleaseNoteStage}: $($_.Exception.Message)")
	if ($_.InvocationInfo.ScriptLineNumber) {
		[Console]::Error.WriteLine("Location: $($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber)")
	}
	[Console]::Error.WriteLine('Resolve the reported error and retry. Any files already exported remain in the Reports folder.')
	exit 1
}

# Defaults live in deployment-settings.psd1; a command-line parameter overrides the file.
$SettingsPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\config\deployment-settings.psd1'))
if (!(Test-Path -LiteralPath $SettingsPath -PathType Leaf)) { throw "Settings file not found: $SettingsPath" }
$Settings = Import-PowerShellDataFile -LiteralPath $SettingsPath
foreach ($SettingMap in @(
	@('SharePointSiteUrl', 'SharePoint', 'SiteUrl'), @('SharePointListName', 'SharePoint', 'ListName'), @('SharePointTenantId', 'SharePoint', 'TenantId'), @('SharePointApi', 'SharePoint', 'Api'),
	@('SharePointChangesetField', 'Columns', 'Changeset'), @('SharePointKnownIssuesField', 'Columns', 'KnownIssues'), @('SharePointPrerequisitesField', 'Columns', 'Prerequisites'),
	@('DevBranchName', 'Common', 'DevBranchName'), @('MaxSourceSearch', 'Common', 'MaxSourceSearch'), @('ReportFormat', 'Common', 'ReportFormat'),
	@('TimeZoneId', 'Release', 'TimeZoneId'), @('ReleaseNoteTitle', 'Release', 'NoteTitle'), @('RunLookupCount', 'Release', 'RunLookupCount')
)) {
	$SettingName, $SettingSection, $SettingKey = $SettingMap
	if ($PSBoundParameters.ContainsKey($SettingName)) { continue }
	$SettingSource = $Settings[$SettingSection]
	if ($SettingSource -isnot [hashtable] -or !$SettingSource.ContainsKey($SettingKey)) { throw "Setting '$SettingSection.$SettingKey' is missing from $SettingsPath and -$SettingName was not supplied." }
	Set-Variable -Name $SettingName -Value $SettingSource[$SettingKey]
}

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

function Get-AdoPipelineBuilds {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[ValidateRange(1, 500)][int]$RunCount = 1,
		[long]$PipelineId = 0,
		[switch]$IncludeUnsuccessful
	)

	$Builds = New-Object 'System.Collections.Generic.List[object]'
	$SeenTokens = @{}
	$SeenRuns = @{}
	$ContinuationToken = ''
	do {
		$Remaining = $RunCount - $Builds.Count
		$Order = $(if ($IncludeUnsuccessful) { 'queueTimeDescending' } else { 'startTimeDescending' })
		$Uri = "$BaseUrl/_apis/build/builds?queryOrder=$Order&`$top=$Remaining&api-version=7.1"
		if (!$IncludeUnsuccessful) { $Uri += '&statusFilter=completed&resultFilter=succeeded' }
		if ($PipelineId -gt 0) { $Uri += "&definitions=$PipelineId" }
		if ($ContinuationToken) {
			$Uri += '&continuationToken=' + [uri]::EscapeDataString($ContinuationToken)
		}
		$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
		$Data = $Response.Content | ConvertFrom-Json -ErrorAction Stop
		foreach ($Build in @($Data.value)) {
			if ($null -ne $Build -and ($Build.startTime -or ($IncludeUnsuccessful -and $Build.queueTime)) -and $Build.definition.id -and $Build.id -and
				($PipelineId -le 0 -or [long]$Build.definition.id -eq $PipelineId) -and
				($IncludeUnsuccessful -or ($Build.status -eq 'completed' -and $Build.result -eq 'succeeded'))) {
				$RunId = [string]$Build.id
				if (!$SeenRuns.ContainsKey($RunId)) {
					$Builds.Add($Build)
					$SeenRuns[$RunId] = $true
				}
			}
		}
		$TokenValues = @($Response.Headers['x-ms-continuationtoken'])
		$ContinuationToken = ''
		if ($TokenValues.Count -gt 0 -and $null -ne $TokenValues[0]) {
			$ContinuationToken = ([string]$TokenValues[0]).Trim()
		}
		if ($ContinuationToken -and $Builds.Count -lt $RunCount) {
			if ($SeenTokens.ContainsKey($ContinuationToken)) {
				throw 'Azure DevOps returned a repeated pagination token.'
			}
			$SeenTokens[$ContinuationToken] = $true
		}
	} while ($ContinuationToken -and $Builds.Count -lt $RunCount)

	return $Builds.ToArray()
}

function ConvertTo-PipelineTimestamp {
	param([Parameter(Mandatory)]$Value)

	if ($Value -is [DateTimeOffset]) { return $Value }
	if ($Value -is [datetime]) { return [DateTimeOffset]::new($Value) }
	return [DateTimeOffset]::Parse([string]$Value)
}

function Get-LatestPipelineRuns {
	param(
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$Builds,
		[ValidateRange(1, 500)][int]$RunCount = 1,
		[Parameter(Mandatory)][System.TimeZoneInfo]$TimeZone,
		[switch]$IncludeUnsuccessful
	)

	$Entries = New-Object 'System.Collections.Generic.List[object]'
	$SeenRuns = @{}
	foreach ($Build in $Builds) {
		$RunTime = $Build.startTime
		if (!$RunTime -and $IncludeUnsuccessful) { $RunTime = $Build.queueTime }
		if (!$RunTime -or !$Build.definition.id -or !$Build.id -or
			(!$IncludeUnsuccessful -and ($Build.status -ne 'completed' -or $Build.result -ne 'succeeded'))) { continue }
		$RunId = [string]$Build.id
		if ($SeenRuns.ContainsKey($RunId)) { continue }
		$SeenRuns[$RunId] = $true
		$Started = (ConvertTo-PipelineTimestamp $RunTime).UtcDateTime
		$Entries.Add([PSCustomObject]@{ Build = $Build; Started = $Started })
	}

	foreach ($Entry in @($Entries | Sort-Object -Property Started, { [long]$_.Build.id } -Descending | Select-Object -First $RunCount)) {
		$Build = $Entry.Build
		[PSCustomObject][ordered]@{
			PipelineName = [string]$Build.definition.name
			PipelineId = [long]$Build.definition.id
			RunId = [long]$Build.id
			BuildNumber = [string]$Build.buildNumber
			LastRun = [System.TimeZoneInfo]::ConvertTimeFromUtc($Entry.Started, $TimeZone).ToString('yyyy-MM-dd HH:mm:ss')
			TimeZone = $TimeZone.Id
			Status = [string]$Build.status
			Result = [string]$Build.result
			Branch = [string]$Build.sourceBranch
			Commit = [string]$Build.sourceVersion
			RequestedBy = [string]$Build.requestedBy.displayName
			RepositoryId = [string]$Build.repository.id
			RepositoryType = [string]$Build.repository.type
		}
	}
}

function Get-AdoPipelineDefinitions {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers
	)

	$Definitions = @{}
	$Tokens = @{}
	$Token = ''
	do {
		$Uri = "$BaseUrl/_apis/build/definitions?`$top=1000&api-version=7.1"
		if ($Token) { $Uri += '&continuationToken=' + [uri]::EscapeDataString($Token) }
		$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
		$Data = $Response.Content | ConvertFrom-Json -ErrorAction Stop
		foreach ($Definition in @($Data.value)) {
			if ($Definition.id) { $Definitions[[long]$Definition.id] = $Definition }
		}
		$TokenValues = @($Response.Headers['x-ms-continuationtoken'])
		$Token = ''
		if ($TokenValues.Count -gt 0 -and $null -ne $TokenValues[0]) { $Token = ([string]$TokenValues[0]).Trim() }
		if ($Token) {
			if ($Tokens.ContainsKey($Token)) { throw 'Azure DevOps returned a repeated pipeline-definition pagination token.' }
			$Tokens[$Token] = $true
		}
	} while ($Token)
	return @($Definitions.Values | Sort-Object name, id)
}

function Select-AdoPipelineDefinition {
	param(
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$Definitions,
		[string[]]$Names
	)

	if ($Definitions.Count -eq 0) { return $null }
	if ($Names.Count -gt 0) {
		if ($Names.Count -gt 1) { throw 'Only one pipeline may be selected; pass a single -PipelineNames value.' }
		$Matches = @($Definitions | Where-Object name -EQ $Names[0])
		if ($Matches.Count -ne 1) { throw "Pipeline '$($Names[0])' is missing or ambiguous in the current Azure DevOps project; use the selection window to select by ID." }
		return $Matches[0]
	}
	if (Get-Command Out-GridView -ErrorAction SilentlyContinue) {
		$Selection = @($Definitions | Select-Object @{ Name = 'PipelineName'; Expression = { $_.name } }, @{ Name = 'PipelineId'; Expression = { $_.id } }, path |
			Out-GridView -Title 'Select a pipeline from Azure DevOps, then click OK' -OutputMode Single)
		if ($Selection.Count -eq 0) { return $null }
		return @($Definitions | Where-Object { $_.id -eq $Selection[0].PipelineId })[0]
	}
	for ($Index = 0; $Index -lt $Definitions.Count; $Index++) { Write-Host "$($Index + 1). $($Definitions[$Index].name) (ID $($Definitions[$Index].id))" }
	$Answer = Read-Host 'Enter the pipeline number, or Enter to cancel'
	if ([string]::IsNullOrWhiteSpace($Answer)) { return $null }
	$Number = 0
	if (![int]::TryParse($Answer.Trim(), [ref]$Number) -or $Number -lt 1 -or $Number -gt $Definitions.Count) { throw 'Invalid pipeline selection.' }
	return $Definitions[$Number - 1]
}

function New-PipelineRunSelectionWindow {
	param(
		[Parameter(Mandatory)][string]$PipelineName,
		[Parameter(Mandatory)][array]$Runs
	)
	Add-Type -AssemblyName PresentationFramework
	[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="Select successful runs" Width="780" Height="480"
        WindowStartupLocation="CenterScreen" Topmost="True">
  <DockPanel Margin="16">
    <TextBlock DockPanel.Dock="Top" Name="Caption" Margin="0,0,0,8" TextWrapping="Wrap" FontWeight="Bold" />
    <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
      <Button Name="SelectButton" Content="Generate" Width="110" Margin="0,0,8,0" />
      <Button Name="CancelButton" Content="Cancel" Width="100" IsCancel="True" />
    </StackPanel>
    <DataGrid Name="Runs" AutoGenerateColumns="False" CanUserAddRows="False" CanUserDeleteRows="False"
              HeadersVisibility="Column" SelectionMode="Extended">
      <DataGrid.Columns>
        <DataGridCheckBoxColumn Header="Select" Binding="{Binding Selected, Mode=TwoWay}" Width="55" />
        <DataGridTextColumn Header="Build" Binding="{Binding BuildNumber}" Width="110" IsReadOnly="True" />
        <DataGridTextColumn Header="Run Date" Binding="{Binding LastRun}" Width="150" IsReadOnly="True" />
        <DataGridTextColumn Header="Branch" Binding="{Binding Branch}" Width="*" IsReadOnly="True" />
        <DataGridTextColumn Header="Requested By" Binding="{Binding RequestedBy}" Width="160" IsReadOnly="True" />
      </DataGrid.Columns>
    </DataGrid>
  </DockPanel>
</Window>
'@
	$reader = New-Object System.Xml.XmlNodeReader $xaml
	$window = [Windows.Markup.XamlReader]::Load($reader)
	$caption = $window.FindName('Caption')
	$grid = $window.FindName('Runs')
	$button = $window.FindName('SelectButton')
	$caption.Text = "Select one or more successful runs for '$PipelineName', then click Generate."
	$rows = @($Runs | ForEach-Object {
		[PSCustomObject]@{
			Selected = $false
			BuildNumber = $_.BuildNumber
			LastRun = $_.LastRun
			Branch = $_.Branch
			RequestedBy = $_.RequestedBy
			Run = $_
		}
	})
	$grid.ItemsSource = $rows
	$button.Add_Click({
		$grid.CommitEdit([System.Windows.Controls.DataGridEditingUnit]::Row, $true) | Out-Null
		$window.DialogResult = $true
	}.GetNewClosure())
	# Spawned from a background Node process, this window can otherwise open behind other windows
	# without focus, looking "hung" even though it is just waiting for input the user cannot see.
	$window.Add_Loaded({ $window.Activate() }.GetNewClosure())
	return [PSCustomObject]@{ Window = $window; Rows = $rows }
}

function Select-AdoPipelineAndRuns {
	param(
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$Definitions,
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)][System.TimeZoneInfo]$TimeZone,
		[ValidateRange(1, 500)][int]$RunLookupCount = 10
	)

	if ($Definitions.Count -eq 0) { return $null }
	Add-Type -AssemblyName PresentationFramework
	[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        Title="Select a pipeline and its runs" Width="820" Height="560"
        WindowStartupLocation="CenterScreen" Topmost="True">
  <DockPanel Margin="16">
    <StackPanel DockPanel.Dock="Top" Margin="0,0,0,12">
      <TextBlock Text="Pipeline (required):" Margin="0,0,0,4" />
      <ComboBox Name="Pipelines" DisplayMemberPath="Label" MaxDropDownHeight="400" />
    </StackPanel>
    <TextBlock DockPanel.Dock="Top" Name="RunsCaption" Margin="0,0,0,6" TextWrapping="Wrap" FontWeight="Bold" />
    <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,12,0,0">
      <Button Name="SelectButton" Content="Generate" Width="110" Margin="0,0,8,0" />
      <Button Name="CancelButton" Content="Cancel" Width="100" IsCancel="True" />
    </StackPanel>
    <DataGrid Name="Runs" AutoGenerateColumns="False" CanUserAddRows="False" CanUserDeleteRows="False"
              HeadersVisibility="Column" SelectionMode="Extended">
      <DataGrid.Columns>
        <DataGridCheckBoxColumn Header="Select" Binding="{Binding Selected, Mode=TwoWay}" Width="55" />
        <DataGridTextColumn Header="Build" Binding="{Binding BuildNumber}" Width="110" IsReadOnly="True" />
        <DataGridTextColumn Header="Run Date" Binding="{Binding LastRun}" Width="150" IsReadOnly="True" />
        <DataGridTextColumn Header="Branch" Binding="{Binding Branch}" Width="*" IsReadOnly="True" />
        <DataGridTextColumn Header="Requested By" Binding="{Binding RequestedBy}" Width="160" IsReadOnly="True" />
      </DataGrid.Columns>
    </DataGrid>
  </DockPanel>
</Window>
'@
	$reader = New-Object System.Xml.XmlNodeReader $xaml
	$window = [Windows.Markup.XamlReader]::Load($reader)
	$combo = $window.FindName('Pipelines')
	$runsCaption = $window.FindName('RunsCaption')
	$grid = $window.FindName('Runs')
	$button = $window.FindName('SelectButton')

	$runsCaption.Text = "Successful runs (required) — select a pipeline above to list its last $RunLookupCount successful runs."
	$combo.ItemsSource = @($Definitions | ForEach-Object { [PSCustomObject]@{ Label = "$($_.name) (ID $($_.id))"; Definition = $_ } })
	$grid.ItemsSource = @()

	# WPF event handlers (even closures) can run in a scope that cannot see this script's functions,
	# depending on how the script was launched. Handlers therefore only record intent in $State and
	# end the dispatcher frame; the run lookup below executes here, in the function's own scope.
	$State = @{ Frame = (New-Object System.Windows.Threading.DispatcherFrame); Pending = $false; Accepted = $false; Done = $false }

	# The run list is intentionally empty until a pipeline is chosen; runs always belong to exactly
	# one pipeline, so showing a mixed or stale list before that choice would be misleading.
	$combo.Add_SelectionChanged({
		$grid.ItemsSource = @()
		if ($combo.SelectedItem) {
			$runsCaption.Text = "Loading successful runs for '$($combo.SelectedItem.Definition.name)'..."
			$State.Pending = $true
		}
		else {
			$runsCaption.Text = "Successful runs (required) — select a pipeline above to list its last $RunLookupCount successful runs."
		}
		$State.Frame.Continue = $false
	}.GetNewClosure())

	$button.Add_Click({
		if (!$combo.SelectedItem) {
			[Windows.MessageBox]::Show($window, 'Select a pipeline before generating the report.', 'Pipeline required', 'OK', 'Warning') | Out-Null
			return
		}
		$grid.CommitEdit([System.Windows.Controls.DataGridEditingUnit]::Row, $true) | Out-Null
		$CheckedRows = @(@($grid.ItemsSource) | Where-Object Selected)
		if ($CheckedRows.Count -eq 0) {
			[Windows.MessageBox]::Show($window, 'Select at least one successful run before generating the report.', 'Run selection required', 'OK', 'Warning') | Out-Null
			return
		}
		$State.Accepted = $true
		$window.Close()
	}.GetNewClosure())
	$window.Add_Closed({
		$State.Done = $true
		$State.Frame.Continue = $false
	}.GetNewClosure())
	$window.FindName('CancelButton').Add_Click({ $window.Close() }.GetNewClosure())
	$window.Add_PreviewKeyDown({ if ($_.Key -eq 'Escape') { $window.Close() } }.GetNewClosure())
	# Spawned from a background Node process, this window can otherwise open behind other windows
	# without focus, looking "hung" even though it is just waiting for input the user cannot see.
	$window.Add_Loaded({ $window.Activate() }.GetNewClosure())

	$window.Show()
	while (!$State.Done) {
		$State.Frame = New-Object System.Windows.Threading.DispatcherFrame
		[System.Windows.Threading.Dispatcher]::PushFrame($State.Frame)
		if (!$State.Pending -or $State.Done) { continue }
		$State.Pending = $false
		$Pipeline = $combo.SelectedItem.Definition
		# Let the "Loading..." caption paint before the blocking REST calls.
		$window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
		try {
			# Self-heal for hosts (e.g. an editor's integrated console) where the script's own functions are not visible here.
			foreach ($HelperName in 'ConvertTo-PipelineTimestamp', 'Get-AdoPipelineBuilds', 'Get-LatestPipelineRuns') {
				if (Get-Command $HelperName -CommandType Function -ErrorAction SilentlyContinue) { continue }
				$HelperAst = [System.Management.Automation.Language.Parser]::ParseFile($PSCommandPath, [ref]$null, [ref]$null)
				$HelperDefinition = $HelperAst.Find({ param($Node) $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $Node.Name -eq $HelperName }, $true)
				if (!$HelperDefinition) { throw "Function '$HelperName' is not defined in $PSCommandPath." }
				. ([scriptblock]::Create($HelperDefinition.Extent.Text))
			}
			$Builds = @(Get-AdoPipelineBuilds -BaseUrl $BaseUrl -Headers $Headers -PipelineId $Pipeline.id -RunCount $RunLookupCount)
			$Runs = @(Get-LatestPipelineRuns -Builds $Builds -RunCount $RunLookupCount -TimeZone $TimeZone)
		}
		catch {
			$runsCaption.Text = "Failed to load runs for '$($Pipeline.name)': $($_.Exception.Message) [script: $PSCommandPath; PowerShell $($PSVersionTable.PSVersion) $($Host.Name)]"
			continue
		}
		$Rows = @($Runs | ForEach-Object {
			[PSCustomObject]@{ Selected = $false; BuildNumber = $_.BuildNumber; LastRun = $_.LastRun; Branch = $_.Branch; RequestedBy = $_.RequestedBy; Run = $_ }
		})
		$grid.ItemsSource = $Rows
		if ($Rows.Count -eq 0) { $runsCaption.Text = "No successful runs were found for '$($Pipeline.name)'." }
		else { $runsCaption.Text = "Successful runs (required) — select one or more for '$($Pipeline.name)' (last $($Rows.Count) shown)." }
	}
	if (!$State.Accepted) { return $null }
	$SelectedPipeline = $combo.SelectedItem.Definition
	$SelectedRuns = @(@($grid.ItemsSource) | Where-Object Selected | ForEach-Object { $_.Run })
	return [PSCustomObject]@{ Pipeline = $SelectedPipeline; Runs = $SelectedRuns }
}

function Select-AdoPipelineRuns {
	param(
		[Parameter(Mandatory)]$Pipeline,
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)][System.TimeZoneInfo]$TimeZone,
		[ValidateRange(1, 500)][int]$RunLookupCount = 10
	)

	$Builds = @(Get-AdoPipelineBuilds -BaseUrl $BaseUrl -Headers $Headers -PipelineId $Pipeline.id -RunCount $RunLookupCount)
	$Runs = @(Get-LatestPipelineRuns -Builds $Builds -RunCount $RunLookupCount -TimeZone $TimeZone)
	if ($Runs.Count -eq 0) { return @() }
	if ([Threading.Thread]::CurrentThread.ApartmentState -eq 'STA') {
		try {
			$picker = New-PipelineRunSelectionWindow -PipelineName $Pipeline.name -Runs $Runs
			if ($picker.Window.ShowDialog() -ne $true) { return @() }
			return @($picker.Rows | Where-Object Selected | ForEach-Object { $_.Run })
		}
		catch {
			Write-Warning "Checkbox run picker unavailable ($($_.Exception.Message)); falling back to Out-GridView."
		}
	}
	if (Get-Command Out-GridView -ErrorAction SilentlyContinue) {
		$Selection = @($Runs | Select-Object @{ Name = 'BuildNumber'; Expression = { $_.BuildNumber } },
			@{ Name = 'RunDate'; Expression = { $_.LastRun } }, @{ Name = 'Branch'; Expression = { $_.Branch } },
			@{ Name = 'RequestedBy'; Expression = { $_.RequestedBy } }, @{ Name = 'RunId'; Expression = { $_.RunId } } |
			Out-GridView -Title "Select one or more successful runs for '$($Pipeline.name)', then click OK" -OutputMode Multiple)
		return @($Runs | Where-Object { $_.RunId -in $Selection.RunId })
	}
	for ($Index = 0; $Index -lt $Runs.Count; $Index++) {
		Write-Host "$($Index + 1). Build $($Runs[$Index].BuildNumber) — $($Runs[$Index].LastRun) ($($Runs[$Index].Branch))"
	}
	$Answer = Read-Host 'Enter run numbers separated by commas, All, or Enter to cancel'
	if ([string]::IsNullOrWhiteSpace($Answer)) { return @() }
	if ($Answer.Trim() -eq 'All') { return $Runs }
	$Indices = @($Answer -split ',' | ForEach-Object {
		$Number = 0
		if (![int]::TryParse($_.Trim(), [ref]$Number) -or $Number -lt 1 -or $Number -gt $Runs.Count) { throw 'Invalid run selection.' }
		$Number - 1
	} | Sort-Object -Unique)
	return @($Indices | ForEach-Object { $Runs[$_] })
}

function Get-AdoDeploymentCollection {
	param(
		[Parameter(Mandatory)][string]$UriBase,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Cache,
		[string]$TopParameter = '$top'
	)

	if ($Cache.Contains($UriBase)) { return $Cache[$UriBase] }
	$Items = New-Object 'System.Collections.Generic.List[object]'
	$Token = ''
	$Seen = @{}
	do {
		$Uri = "$UriBase&${TopParameter}=100"
		if ($Token) { $Uri += '&continuationToken=' + [uri]::EscapeDataString($Token) }
		$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
		if ($null -eq $Response -or [string]::IsNullOrWhiteSpace([string]$Response.Content)) { throw 'Empty deployment API response.' }
		$Data = $Response.Content | ConvertFrom-Json -ErrorAction Stop
		foreach ($Item in @($Data.value)) { if ($null -ne $Item) { $Items.Add($Item) } }
		$Tokens = @($Response.Headers['x-ms-continuationtoken'])
		$Token = ''
		if ($Tokens.Count -gt 0 -and $null -ne $Tokens[0]) { $Token = ([string]$Tokens[0]).Trim() }
		if ($Token) {
			if ($Seen.ContainsKey($Token)) { throw 'Repeated deployment pagination token.' }
			$Seen[$Token] = $true
		}
	} while ($Token)
	$Cache[$UriBase] = $Items.ToArray()
	return $Items.ToArray()
}

function Get-DeploymentEnvironmentLabel {
	param([AllowEmptyString()][string]$Name)

	if ([string]::IsNullOrWhiteSpace($Name)) { return '' }
	$Name = $Name.Trim()
	if ($Name -match '^upload\s+package\b') { return '' }
	return ($Name -replace '^(?:code\s+)?(?:deployment|deploy)\s+(?:to\s+)?', '').Trim()
}

function Get-AdoRunDeploymentSummary {
	param(
		[Parameter(Mandatory)]$Run,
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Cache
	)

	$Succeeded = @{}
	$Failed = @{}
	$TriggerNames = @{}
	$Errors = New-Object 'System.Collections.Generic.List[string]'
	$ProjectUri = [uri]($BaseUrl.TrimEnd('/') + '/')
	$ProjectName = $ProjectUri.Segments[-1].Trim('/')
	$ProjectLookup = ([uri]::new($ProjectUri, "../_apis/projects/$ProjectName`?api-version=7.1")).AbsoluteUri
	try {
		if (!$Cache.Contains($ProjectLookup)) {
			$Response = Invoke-WebRequest -Uri $ProjectLookup -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
			$Cache[$ProjectLookup] = $Response.Content | ConvertFrom-Json -ErrorAction Stop
		}
		$ProjectId = [string]$Cache[$ProjectLookup].id
		if (!$ProjectId) { throw 'Project ID missing from deployment lookup.' }
	}
	catch { return [PSCustomObject]@{ SucceededTo = ''; FailedTo = ''; PreparedBy = ''; Remarks = "Deployment lookup failed: $($_.Exception.Message)" } }
	try {
		$ReleaseUri = [System.UriBuilder]::new($BaseUrl)
		if ($ReleaseUri.Host -eq 'dev.azure.com') { $ReleaseUri.Host = 'vsrm.dev.azure.com' }
		elseif ($ReleaseUri.Host.EndsWith('.visualstudio.com')) { $ReleaseUri.Host = $ReleaseUri.Host.Replace('.visualstudio.com', '.vsrm.visualstudio.com') }
		else { throw 'Unsupported Classic Release host.' }
		$ReleaseBaseUrl = $ReleaseUri.Uri.AbsoluteUri.TrimEnd('/')
		$SourceId = [uri]::EscapeDataString("${ProjectId}:$($Run.PipelineId)")
		$Uri = "$ReleaseBaseUrl/_apis/release/releases?artifactTypeId=Build&sourceId=$SourceId&artifactVersionId=$($Run.RunId)&`$expand=artifacts&api-version=7.1"
		foreach ($Release in @(Get-AdoDeploymentCollection -UriBase $Uri -Headers $Headers -Cache $Cache)) {
			$Matches = @($Release.artifacts | Where-Object {
				$_.type -eq 'Build' -and [string]$_.definitionReference.version.id -eq [string]$Run.RunId -and
				[string]$_.definitionReference.definition.id -eq [string]$Run.PipelineId -and
				[string]$_.definitionReference.project.id -eq $ProjectId
			})
			if ($Matches.Count -eq 0) { continue }
			$DefinitionId = $Release.releaseDefinition.id
			if (!$DefinitionId) { throw "Release $($Release.id) has no definition ID." }
			$DeploymentsUri = "$ReleaseBaseUrl/_apis/release/deployments?definitionId=$DefinitionId&latestAttemptsOnly=false&api-version=7.1"
			foreach ($Deployment in @(Get-AdoDeploymentCollection -UriBase $DeploymentsUri -Headers $Headers -Cache $Cache)) {
				if ([string]$Deployment.release.id -ne [string]$Release.id) { continue }
				$Environment = Get-DeploymentEnvironmentLabel -Name ([string]$Deployment.releaseEnvironment.name)
				if ([string]::IsNullOrWhiteSpace($Environment)) { continue }
				if ($Deployment.deploymentStatus -eq 'succeeded') {
					$Succeeded[$Environment] = $true
					$TriggerName = [string]$Release.createdBy.displayName
					if (![string]::IsNullOrWhiteSpace($TriggerName)) { $TriggerNames[$TriggerName.Trim()] = $true }
				}
				elseif ($Deployment.deploymentStatus -eq 'failed') { $Failed[$Environment] = $true }
			}
		}
	}
	catch { $Errors.Add("Classic Release deployment lookup failed: $($_.Exception.Message)") }
	try {
		$EnvironmentsUri = "$BaseUrl/_apis/distributedtask/environments?api-version=7.1"
		foreach ($Environment in @(Get-AdoDeploymentCollection -UriBase $EnvironmentsUri -Headers $Headers -Cache $Cache)) {
			$HistoryUri = "$BaseUrl/_apis/distributedtask/environments/$($Environment.id)/environmentdeploymentrecords?api-version=7.1"
			foreach ($Record in @(Get-AdoDeploymentCollection -UriBase $HistoryUri -Headers $Headers -Cache $Cache -TopParameter top)) {
				if (!$Record.finishTime -or $Record.result -notin @('succeeded', 'failed')) { continue }
				if ($Record.scopeId -and [string]$Record.scopeId -ne $ProjectId) { continue }
				$MatchesRun = [string]$Record.owner.id -eq [string]$Run.RunId -and [string]$Record.definition.id -eq [string]$Run.PipelineId
				if (!$MatchesRun -and $Record.owner.id -and $Record.definition.id) {
					$OwnerUri = "$BaseUrl/_apis/pipelines/$($Record.definition.id)/runs/$($Record.owner.id)?api-version=7.1"
					if (!$Cache.Contains($OwnerUri)) {
						$Response = Invoke-WebRequest -Uri $OwnerUri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
						$Cache[$OwnerUri] = $Response.Content | ConvertFrom-Json -ErrorAction Stop
					}
					foreach ($Property in @($Cache[$OwnerUri].resources.pipelines.PSObject.Properties)) {
						$Resource = $Property.Value
						if ([string]$Resource.pipeline.id -ne [string]$Run.PipelineId) { continue }
						if ([string]$Resource.version -eq [string]$Run.RunId) { $MatchesRun = $true; break }
						if ([string]$Resource.version -eq [string]$Run.BuildNumber -and $Run.BuildNumber) {
							$Version = [uri]::EscapeDataString([string]$Resource.version)
							$VersionUri = "$BaseUrl/_apis/build/builds?definitions=$($Run.PipelineId)&buildNumber=$Version&api-version=7.1"
							$Versions = @(Get-AdoDeploymentCollection -UriBase $VersionUri -Headers $Headers -Cache $Cache | Where-Object {
								[string]$_.buildNumber -eq [string]$Resource.version -and [string]$_.definition.id -eq [string]$Run.PipelineId
							})
							if ($Versions.Count -eq 1 -and [string]$Versions[0].id -eq [string]$Run.RunId) { $MatchesRun = $true; break }
						}
					}
				}
				if (!$MatchesRun) { continue }
				$Name = Get-DeploymentEnvironmentLabel -Name ([string]$Environment.name)
				if ([string]::IsNullOrWhiteSpace($Name)) { continue }
				if ($Record.result -eq 'succeeded') {
					$Succeeded[$Name] = $true
					try {
						$TriggerName = ''
						if ([string]$Record.owner.id -eq [string]$Run.RunId -and [string]$Record.definition.id -eq [string]$Run.PipelineId) {
							$TriggerName = [string]$Run.RequestedBy
						}
						else {
							$TriggerUri = "$BaseUrl/_apis/build/builds/$($Record.owner.id)?api-version=7.1"
							if (!$Cache.Contains($TriggerUri)) {
								$Response = Invoke-WebRequest -Uri $TriggerUri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
								$Cache[$TriggerUri] = $Response.Content | ConvertFrom-Json -ErrorAction Stop
							}
							$TriggerName = [string]$Cache[$TriggerUri].requestedBy.displayName
						}
						if (![string]::IsNullOrWhiteSpace($TriggerName)) { $TriggerNames[$TriggerName.Trim()] = $true }
					}
					catch { $Errors.Add("YAML trigger identity lookup failed: $($_.Exception.Message)") }
				}
				else { $Failed[$Name] = $true }
			}
		}
	}
	catch { $Errors.Add("YAML environment deployment lookup failed: $($_.Exception.Message)") }
	return [PSCustomObject]@{
		SucceededTo = (@($Succeeded.Keys | Sort-Object) -join ', ')
		FailedTo = (@($Failed.Keys | Sort-Object) -join ', ')
		PreparedBy = (@($TriggerNames.Keys | Sort-Object) -join ', ')
		Remarks = ($Errors.ToArray() -join ' ')
	}
}

function Get-SelectedRunsOverview {
	param(
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$Runs,
		[Parameter(Mandatory)][System.TimeZoneInfo]$TimeZone
	)

	$Overview = New-Object 'System.Collections.Generic.List[object]'
	$SuccessfulRuns = New-Object 'System.Collections.Generic.List[object]'
	foreach ($Run in @($Runs | Sort-Object -Property LastRun, RunId -Descending)) {
		$SuccessfulRuns.Add($Run)
		$Overview.Add([PSCustomObject][ordered]@{
			PipelineName = [string]$Run.PipelineName
			PipelineId = [long]$Run.PipelineId
			RunId = $Run.RunId
			LastSuccessfulBuildNumber = [string]$Run.BuildNumber
			LastSuccessfulRunDateTime = [string]$Run.LastRun
			LastSuccessfulRunStatus = [string]$Run.Status
			LastSuccessfulRunResult = [string]$Run.Result
			CodeDeploymentSucceededTo = ''
			CodeDeploymentFailedTo = ''
			TimeZone = $TimeZone.Id
			ChangeCount = 0
			Remarks = ''
		})
	}
	return [PSCustomObject]@{ Headers = $Overview.ToArray(); SuccessfulRuns = $SuccessfulRuns.ToArray() }
}

function Get-AdoBuildChanges {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)][long]$RunId
	)

	$Changes = New-Object 'System.Collections.Generic.List[object]'
	$SeenChanges = @{}
	$SeenTokens = @{}
	$ContinuationToken = ''
	do {
		$Uri = "$BaseUrl/_apis/build/builds/$RunId/changes?`$top=1000&api-version=7.1"
		if ($ContinuationToken) {
			$Uri += '&continuationToken=' + [uri]::EscapeDataString($ContinuationToken)
		}
		$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
		$Data = $Response.Content | ConvertFrom-Json -ErrorAction Stop
		foreach ($Change in @($Data.value)) {
			if ($null -eq $Change) { continue }
			$Key = "$($Change.type)|$($Change.location)|$($Change.id)"
			if (!$SeenChanges.ContainsKey($Key)) {
				$Changes.Add($Change)
				$SeenChanges[$Key] = $true
			}
		}
		$TokenValues = @($Response.Headers['x-ms-continuationtoken'])
		$ContinuationToken = ''
		if ($TokenValues.Count -gt 0 -and $null -ne $TokenValues[0]) {
			$ContinuationToken = ([string]$TokenValues[0]).Trim()
		}
		if ($ContinuationToken) {
			if ($SeenTokens.ContainsKey($ContinuationToken)) {
				throw "Azure DevOps returned a repeated changes pagination token for run $RunId."
			}
			$SeenTokens[$ContinuationToken] = $true
		}
	} while ($ContinuationToken)
	return $Changes.ToArray()
}

function Get-TfvcChangesetId {
	# Shared by the TFVC-aware changeset lookups below: strips an optional leading 'C' (as used in
	# e.g. "C12345" changeset references) and parses the remainder as a positive changeset number.
	# Returns 0 if the reference is not a valid positive changeset ID.
	param([Parameter(Mandatory)]$Change)

	$Reference = ([string]$Change.id).Trim()
	if ($Reference.StartsWith('C', [StringComparison]::OrdinalIgnoreCase)) { $Reference = $Reference.Substring(1) }
	$ChangesetId = 0
	if (![int]::TryParse($Reference, [ref]$ChangesetId) -or $ChangesetId -le 0) { return 0 }
	return $ChangesetId
}

function Get-AdoChangeWorkItemIds {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)]$Change,
		[string]$RepositoryId,
		[string]$RepositoryType
	)

	$ChangeId = [uri]::EscapeDataString([string]$Change.id)
	$Type = [string]$Change.type
	if ($Type -in @('TfsVersionControl', 'Tfvc') -or $RepositoryType -eq 'TfsVersionControl') {
		$TfvcId = Get-TfvcChangesetId -Change $Change
		if ($TfvcId -le 0) {
			throw "Invalid TFVC changeset reference '$($Change.id)': expected a positive number or C-prefixed number."
		}
		$ProjectUri = [uri]($BaseUrl.TrimEnd('/') + '/')
		$OrganizationUrl = ([uri]::new($ProjectUri, '../')).AbsoluteUri.TrimEnd('/')
		$UriBase = "$OrganizationUrl/_apis/tfvc/changesets/$TfvcId/workItems?api-version=7.1"
	}
	elseif ($Type -in @('TfsGit', 'Git') -or $RepositoryType -eq 'TfsGit') {
		$Location = $null
		if ([uri]::TryCreate([string]$Change.location, [UriKind]::Absolute, [ref]$Location)) {
			$Segments = @($Location.Segments | ForEach-Object { $_.Trim('/') })
			$RepositoryIndex = [array]::IndexOf($Segments, 'repositories')
			if ($RepositoryIndex -ge 0 -and $RepositoryIndex + 1 -lt $Segments.Count) {
				$RepositoryId = [uri]::UnescapeDataString($Segments[$RepositoryIndex + 1])
			}
		}
		if ([string]::IsNullOrWhiteSpace($RepositoryId)) {
			throw "Cannot determine the Azure Repos repository for changeset $($Change.id)."
		}
		$EncodedRepository = [uri]::EscapeDataString($RepositoryId)
		$UriBase = "$BaseUrl/_apis/git/repositories/$EncodedRepository/commits/$ChangeId/workitems?api-version=7.1"
	}
	else {
		Write-Warning "Work-item lookup is not supported for repository/change type '$RepositoryType/$Type'; changeset $($Change.id) will have blank ADO fields."
		return
	}

	$Ids = New-Object 'System.Collections.Generic.List[long]'
	$SeenIds = @{}
	$SeenTokens = @{}
	$ContinuationToken = ''
	do {
		$Uri = $UriBase
		if ($ContinuationToken) { $Uri += '&continuationToken=' + [uri]::EscapeDataString($ContinuationToken) }
		try {
			$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
			if ($null -eq $Response -or [string]::IsNullOrWhiteSpace([string]$Response.Content)) {
				throw 'Azure DevOps returned an empty response.'
			}
			$Data = $Response.Content | ConvertFrom-Json -ErrorAction Stop
		}
		catch {
			throw "Failed to retrieve work-item links for changeset '$($Change.id)': $($_.Exception.Message)"
		}
		foreach ($Reference in @($Data.value)) {
			if (!$Reference.id) { continue }
			$Id = [long]$Reference.id
			if (!$SeenIds.ContainsKey($Id)) {
				$Ids.Add($Id)
				$SeenIds[$Id] = $true
			}
		}
		$TokenValues = @($Response.Headers['x-ms-continuationtoken'])
		$ContinuationToken = ''
		if ($TokenValues.Count -gt 0 -and $null -ne $TokenValues[0]) {
			$ContinuationToken = ([string]$TokenValues[0]).Trim()
		}
		if ($ContinuationToken) {
			if ($SeenTokens.ContainsKey($ContinuationToken)) { throw 'Azure DevOps returned a repeated work-item link pagination token.' }
			$SeenTokens[$ContinuationToken] = $true
		}
	} while ($ContinuationToken)
	return $Ids.ToArray()
}

function Get-AdoLinkedWorkItem {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)][long]$Id
	)

	$Uri = "$BaseUrl/_apis/wit/workitems/${Id}?`$expand=relations&api-version=7.1"
	$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
	if ($null -eq $Response -or [string]::IsNullOrWhiteSpace([string]$Response.Content)) { throw "Empty work-item response for ID $Id." }
	$Item = $Response.Content | ConvertFrom-Json -ErrorAction Stop
	$Creator = $Item.fields.'System.CreatedBy'
	$CreatorName = ''
	if ($Creator -is [string]) { $CreatorName = $Creator }
	elseif ($null -ne $Creator) {
		$CreatorName = [string]$Creator.displayName
		if ([string]::IsNullOrWhiteSpace($CreatorName)) { $CreatorName = [string]$Creator.uniqueName }
	}
	return [PSCustomObject]@{
		Id = [long]$Item.id
		Title = [string]$Item.fields.'System.Title'
		AreaPath = [string]$Item.fields.'System.AreaPath'
		IterationPath = [string]$Item.fields.'System.IterationPath'
		WorkItemType = [string]$Item.fields.'System.WorkItemType'
		CreatedBy = $CreatorName
		CreatedDate = $Item.fields.'System.CreatedDate'
		RootCause = [string]$Item.fields.'Microsoft.VSTS.CMMI.RootCause'
		RootCauseDetailsAnalysis = [string]$Item.fields.'Custom.RootCauseDetails_ADF'
		Priority = $Item.fields.'Microsoft.VSTS.Common.Priority'
		ParentIds = @(
			foreach ($Relation in @($Item.relations)) {
				if ($Relation.rel -ne 'System.LinkTypes.Hierarchy-Reverse') { continue }
				$ParentUri = $null
				$ParentId = 0L
				if ([uri]::TryCreate([string]$Relation.url, [UriKind]::Absolute, [ref]$ParentUri) -and
					[long]::TryParse($ParentUri.Segments[-1].Trim('/'), [ref]$ParentId) -and $ParentId -gt 0) {
					$ParentId
				}
			}
		)
	}
}

function Resolve-AdoReleaseWorkItem {
	param(
		[Parameter(Mandatory)][long]$LinkedId,
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)][System.Collections.IDictionary]$WorkItemCache
	)

	$CurrentId = $LinkedId
	$Seen = @{}
	for ($Depth = 0; $Depth -lt 50; $Depth++) {
		if ($Seen.ContainsKey($CurrentId)) {
			return [PSCustomObject]@{ WorkItem = $null; Justification = "ADO ID omitted: parent cycle found for linked Task $LinkedId." }
		}
		$Seen[$CurrentId] = $true
		try {
			if (!$WorkItemCache.Contains($CurrentId)) {
				$WorkItemCache[$CurrentId] = Get-AdoLinkedWorkItem -BaseUrl $BaseUrl -Headers $Headers -Id $CurrentId
			}
			$Item = $WorkItemCache[$CurrentId]
		}
		catch {
			$Failure = $_
			$StatusCode = 0
			if ($Failure.Exception.Response) { $StatusCode = [int]$Failure.Exception.Response.StatusCode }
			$Detail = [string]$Failure.Exception.Message
			if ($Failure.ErrorDetails.Message) {
				try {
					$ErrorBody = $Failure.ErrorDetails.Message | ConvertFrom-Json -ErrorAction Stop
					if ($ErrorBody.message) { $Detail = [string]$ErrorBody.message }
				}
				catch { }
			}
			$Detail = $Detail -replace '[\r\n]+', ' '
			if ($Detail.Length -gt 300) { $Detail = $Detail.Substring(0, 300) }
			if ($StatusCode) { $Detail = "HTTP ${StatusCode}: $Detail" }
			return [PSCustomObject]@{ WorkItem = $null; Justification = "ADO ID omitted: unable to read work item $CurrentId linked through ${LinkedId}: $Detail" }
		}
		$Type = ([string]$Item.WorkItemType).Trim()
		if ($Type -in @('Product Backlog Item', 'PBI', 'Bug')) {
			$Reason = ''
			if ($CurrentId -ne $LinkedId) { $Reason = "Linked Task $LinkedId resolved to parent $Type $CurrentId." }
			return [PSCustomObject]@{ WorkItem = $Item; Justification = $Reason }
		}
		if ($Type -ne 'Task') {
			if ([string]::IsNullOrWhiteSpace($Type)) { $Type = 'unknown type' }
			$IsCodeReview = $CurrentId -eq $LinkedId -and $Type -in @('Code Review Request', 'Code Review Response', 'Code Review')
			return [PSCustomObject]@{ WorkItem = $null; IsCodeReview = $IsCodeReview; Justification = "ADO ID omitted: work item $CurrentId linked through $LinkedId is '$Type'; only PBI or Bug is supported." }
		}
		$Parents = @($Item.ParentIds | Sort-Object -Unique)
		if ($Parents.Count -ne 1) {
			$Reason = $(if ($Parents.Count -eq 0) { 'no parent' } else { 'multiple parents' })
			return [PSCustomObject]@{ WorkItem = $null; Justification = "ADO ID omitted: Task $CurrentId linked through $LinkedId has $Reason." }
		}
		$CurrentId = [long]$Parents[0]
	}
	return [PSCustomObject]@{ WorkItem = $null; Justification = "ADO ID omitted: parent chain for linked Task $LinkedId exceeds 50 levels." }
}

function Get-AdoTfvcCollection {
	param(
		[Parameter(Mandatory)][string]$UriBase,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[System.Collections.IDictionary]$ResponseCache
	)

	if ($null -ne $ResponseCache -and $ResponseCache.Contains($UriBase)) { return $ResponseCache[$UriBase] }
	$Values = New-Object 'System.Collections.Generic.List[object]'
	$Skip = 0
	$ContinuationToken = ''
	$SeenTokens = @{}
	do {
		$Uri = "$UriBase&`$top=1000"
		if ($ContinuationToken) { $Uri += '&continuationToken=' + [uri]::EscapeDataString($ContinuationToken) }
		else { $Uri += "&`$skip=$Skip" }
		$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
		if ($null -eq $Response -or [string]::IsNullOrWhiteSpace([string]$Response.Content)) { throw 'TFVC returned an empty response.' }
		$Data = $Response.Content | ConvertFrom-Json -ErrorAction Stop
		$Page = @($Data.value | Where-Object { $null -ne $_ })
		foreach ($Value in $Page) { $Values.Add($Value) }
		$Skip += $Page.Count
		$Tokens = @($Response.Headers['x-ms-continuationtoken'])
		$ContinuationToken = ''
		if ($Tokens.Count -gt 0 -and $null -ne $Tokens[0]) { $ContinuationToken = ([string]$Tokens[0]).Trim() }
		if ($ContinuationToken) {
			if ($SeenTokens.ContainsKey($ContinuationToken)) { throw 'TFVC returned a repeated merge pagination token.' }
			$SeenTokens[$ContinuationToken] = $true
		}
	} while ($ContinuationToken -or $Page.Count -eq 1000)
	if ($null -ne $ResponseCache) { $ResponseCache[$UriBase] = $Values.ToArray() }
	return $Values.ToArray()
}

function Get-AdoSourceChanges {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)]$Change,
		[string]$RepositoryType,
		[System.Collections.IDictionary]$CollectionCache
	)

	if ($Change.type -notin @('TfsVersionControl', 'Tfvc') -and $RepositoryType -ne 'TfsVersionControl') {
		return [PSCustomObject]@{ Change = $Change; SourceId = ''; SourceItemPath = ''; LinkWorkItems = $true }
	}
	$TargetId = Get-TfvcChangesetId -Change $Change
	if ($TargetId -le 0) { throw "Invalid TFVC changeset reference '$($Change.id)'." }
	$ProjectUri = [uri]($BaseUrl.TrimEnd('/') + '/')
	$OrganizationUrl = ([uri]::new($ProjectUri, '../')).AbsoluteUri.TrimEnd('/')
	$Items = @(Get-AdoTfvcCollection -UriBase "$OrganizationUrl/_apis/tfvc/changesets/$TargetId/changes?api-version=7.1" -Headers $Headers -ResponseCache $CollectionCache)
	$Sources = @{}
	$SeenRanges = @{}
	$HasMerge = $false
	foreach ($Item in $Items) {
		if ([string]$Item.changeType -match '\bmerge\b') { $HasMerge = $true }
		foreach ($Merge in @($Item.mergeSources)) {
			if ($null -eq $Merge -or $Merge.isRename) { continue }
			$HasMerge = $true
			$FromId = [Math]::Max(1, [int]$Merge.versionFrom)
			$ToId = [int]$Merge.versionTo
			$Path = [string]$Merge.serverItem
			if ([string]::IsNullOrWhiteSpace($Path) -or $ToId -lt $FromId) { continue }
			$RangeKey = "$Path|$FromId|$ToId"
			if ($SeenRanges.ContainsKey($RangeKey)) { continue }
			$SeenRanges[$RangeKey] = $true
			$EncodedPath = [uri]::EscapeDataString($Path)
			$Uri = "$OrganizationUrl/_apis/tfvc/changesets?searchCriteria.itemPath=$EncodedPath&searchCriteria.fromId=$FromId&searchCriteria.toId=$ToId&maxCommentLength=10000&api-version=7.1"
			foreach ($Source in @(Get-AdoTfvcCollection -UriBase $Uri -Headers $Headers -ResponseCache $CollectionCache)) {
				$SourceId = [int]$Source.changesetId
				if ($SourceId -lt $FromId -or $SourceId -gt $ToId -or $SourceId -eq $TargetId) { continue }
				$Key = [string]$SourceId
				if (!$Sources.ContainsKey($Key)) {
					$SourceChange = [PSCustomObject]@{
						id = "C$SourceId"
						type = 'TfsVersionControl'
						location = "$OrganizationUrl/_apis/tfvc/changesets/$SourceId"
						message = [string]$Source.comment
						author = $Source.author
						timestamp = $Source.createdDate
					}
					$Sources[$Key] = [PSCustomObject]@{ Change = $SourceChange; SourceId = "C$SourceId"; SourceItemPath = $Path; LinkWorkItems = $true }
				}
			}
		}
	}
	if ($Sources.Count -gt 0) { return @($Sources.Values | Sort-Object { [int]$_.Change.id.Substring(1) }) }
	if ($HasMerge) {
		Write-Warning "Source changesets could not be resolved for target $($Change.id); source and ADO fields will remain blank."
	}
	return [PSCustomObject]@{ Change = $Change; SourceId = ''; SourceItemPath = ''; LinkWorkItems = !$HasMerge }
}

function Get-AdoTfvcBranchPaths {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers
	)

	$ProjectUri = [uri]($BaseUrl.TrimEnd('/') + '/')
	$OrganizationUrl = ([uri]::new($ProjectUri, '../')).AbsoluteUri.TrimEnd('/')
	$Uri = "$OrganizationUrl/_apis/tfvc/branches?includeChildren=true&includeDeleted=true&api-version=7.1"
	$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
	if ($null -eq $Response -or [string]::IsNullOrWhiteSpace([string]$Response.Content)) { throw 'TFVC returned an empty branch response.' }
	$Data = $Response.Content | ConvertFrom-Json -ErrorAction Stop
	$Nodes = New-Object 'System.Collections.Generic.List[object]'
	$Paths = New-Object 'System.Collections.Generic.List[string]'
	foreach ($Branch in @($Data.value)) { if ($null -ne $Branch) { $Nodes.Add($Branch) } }
	for ($Index = 0; $Index -lt $Nodes.Count; $Index++) {
		$Branch = $Nodes[$Index]
		if (![string]::IsNullOrWhiteSpace([string]$Branch.path)) { $Paths.Add(([string]$Branch.path).TrimEnd('/')) }
		foreach ($Child in @($Branch.children)) { if ($null -ne $Child) { $Nodes.Add($Child) } }
	}
	return @($Paths | Sort-Object -Unique)
}

function Get-TfvcBranchName {
	param(
		[AllowEmptyString()][string]$ItemPath,
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$BranchPaths
	)

	foreach ($Path in @($BranchPaths | Sort-Object { $_.Length } -Descending)) {
		if ($ItemPath.Equals($Path, [StringComparison]::OrdinalIgnoreCase) -or
			$ItemPath.StartsWith($Path + '/', [StringComparison]::OrdinalIgnoreCase)) {
			return [string]$Path
		}
	}
	return ''
}

function Get-ReleaseNoteIteration {
	param([AllowEmptyString()][string]$IterationPath)

	if ([string]::IsNullOrWhiteSpace($IterationPath)) { return '' }
	# Same short environment/phase labels defect-analyser.ps1 derives from Iteration Path (FUT/SIT),
	# plus DM since it also appears as an iteration/environment name in this project.
	if ($IterationPath -match '(?i)\bFUT\b') { return 'FUT' }
	if ($IterationPath -match '(?i)\bSIT\b') { return 'SIT' }
	if ($IterationPath -match '(?i)\bDM\b') { return 'DM' }
	$Segments = @(($IterationPath -split '[\\/]') | Where-Object { $_ })
	if ($Segments.Count -eq 0) { return '' }
	return $Segments[-1]
}

function Get-AdoChangesetDataEntities {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)]$Change,
		[string]$RepositoryType,
		[System.Collections.IDictionary]$CollectionCache
	)

	if ($Change.type -notin @('TfsVersionControl', 'Tfvc') -and $RepositoryType -ne 'TfsVersionControl') { return @() }
	$ChangesetId = Get-TfvcChangesetId -Change $Change
	if ($ChangesetId -le 0) { return @() }
	$ProjectUri = [uri]($BaseUrl.TrimEnd('/') + '/')
	$OrganizationUrl = ([uri]::new($ProjectUri, '../')).AbsoluteUri.TrimEnd('/')
	$Items = @(Get-AdoTfvcCollection -UriBase "$OrganizationUrl/_apis/tfvc/changesets/$ChangesetId/changes?api-version=7.1" -Headers $Headers -ResponseCache $CollectionCache)
	$Entities = New-Object 'System.Collections.Generic.List[string]'
	$Seen = @{}
	foreach ($Item in $Items) {
		$Path = [string]$Item.item.path
		if ([string]::IsNullOrWhiteSpace($Path)) { continue }
		# Data entity AOT objects live under a "...\Data Entities\<EntityName>.xml" (or AxDataEntityView)
		# folder in the D365 F&O model structure; the file name (without extension) is the entity name.
		if ($Path -notmatch '(?i)[\\/](Data\s*Entit(?:y|ies)|AxDataEntityView)[\\/]') { continue }
		$FileName = $Path.Split('\/')[-1]
		$EntityName = [System.IO.Path]::GetFileNameWithoutExtension($FileName)
		if ([string]::IsNullOrWhiteSpace($EntityName)) { continue }
		if (!$Seen.ContainsKey($EntityName)) { $Entities.Add($EntityName); $Seen[$EntityName] = $true }
	}
	return $Entities.ToArray()
}

function Get-AdoDevSourceChanges {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)]$Change,
		[string]$RepositoryType,
		[string]$TargetBranch,
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$BranchPaths,
		[Parameter(Mandatory)][System.Collections.IDictionary]$HistoryCache,
		[System.Collections.IDictionary]$CollectionCache,
		[string]$DevBranchName,
		[ValidateRange(1, 10000)][int]$MaxSourceSearch = 500
	)

	$DevPaths = @($BranchPaths | Where-Object {
		($_ -eq $DevBranchName -or $_.TrimEnd('/').Split('/')[-1] -eq $DevBranchName) -and
		$_.TrimEnd('/').Split('/')[-1] -ne 'Main'
	})
	$TargetPath = Get-TfvcBranchName -ItemPath ([string]$TargetBranch) -BranchPaths $BranchPaths
	$Queue = New-Object 'System.Collections.Generic.List[object]'
	$Queue.Add([PSCustomObject]@{ Change = $Change; SourceId = ''; SourceItemPath = '' })
	$Visited = @{}
	$Accepted = @{}
	$QueueIndex = 0
	while ($DevPaths.Count -gt 0 -and $QueueIndex -lt $Queue.Count -and $QueueIndex -lt $MaxSourceSearch) {
		$Entry = $Queue[$QueueIndex]
		$QueueIndex++
		if ($QueueIndex -eq 1 -or $QueueIndex % 25 -eq 0) {
			Write-Host "Source history for change $($Change.id): inspecting reference $QueueIndex (limit $MaxSourceSearch)..." -ForegroundColor Cyan
		}
		$Branch = Get-TfvcBranchName -ItemPath ([string]$Entry.SourceItemPath) -BranchPaths $BranchPaths
		if ($Entry.SourceId -and $Branch -in $DevPaths -and $Branch -ne $TargetPath -and $Entry.Change.id -ne $Change.id) {
			$Key = "$Branch|$($Entry.Change.id)"
			if (!$Accepted.ContainsKey($Key)) { $Accepted[$Key] = $Entry }
			continue
		}
		$Key = [string]$Entry.Change.id
		if ($Visited.ContainsKey($Key)) { continue }
		$Visited[$Key] = $true
		$HistoryKey = "$RepositoryType|$($Entry.Change.id)|$($Entry.Change.location)"
		if (!$HistoryCache.Contains($HistoryKey)) {
			$HistoryCache[$HistoryKey] = @(Get-AdoSourceChanges -BaseUrl $BaseUrl -Headers $Headers -Change $Entry.Change -RepositoryType $RepositoryType -CollectionCache $CollectionCache)
		}
		foreach ($Next in $HistoryCache[$HistoryKey]) {
			if ($Next.SourceId) { $Queue.Add($Next) }
		}
	}
	if ($Accepted.Count -gt 0) {
		if ($QueueIndex -ge $MaxSourceSearch -and $QueueIndex -lt $Queue.Count) {
			Write-Warning "Dev source search for target $($Change.id) reached $MaxSourceSearch references; only verified Dev changesets are included. Increase MaxSourceSearch to inspect the remaining history."
		}
		return @($Accepted.Values | Sort-Object { [int]$_.SourceId.Substring(1) }, SourceItemPath)
	}
	$Reason = 'no related Dev-branch changeset was found in the recorded merge history'
	if ($DevPaths.Count -eq 0) { $Reason = "no registered Dev branch matches '$DevBranchName'" }
	elseif ($QueueIndex -ge $MaxSourceSearch -and $QueueIndex -lt $Queue.Count) {
		$Reason = "the source search reached its limit of $MaxSourceSearch references without identifying a Dev changeset"
	}
	return [PSCustomObject]@{
		Change = $Change
		SourceId = ''
		SourceItemPath = ''
		LinkWorkItems = $false
		Justification = "Source/ADO fields omitted: $Reason; target changeset retained."
	}
}

function Get-AdoCodeCheckIn {
	param(
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)]$Change,
		[string]$RepositoryId,
		[string]$RepositoryType,
		[Parameter(Mandatory)][System.TimeZoneInfo]$TimeZone
	)

	$CheckInBy = ''
	$Comment = [string]$Change.message
	$Timestamp = $Change.timestamp
	if ($Change.type -in @('TfsVersionControl', 'Tfvc') -or $RepositoryType -eq 'TfsVersionControl') {
		$ChangesetId = Get-TfvcChangesetId -Change $Change
		if ($ChangesetId -le 0) { throw "Invalid TFVC changeset reference '$($Change.id)'." }
		$ProjectUri = [uri]($BaseUrl.TrimEnd('/') + '/')
		$OrganizationUrl = ([uri]::new($ProjectUri, '../')).AbsoluteUri.TrimEnd('/')
		$Uri = "$OrganizationUrl/_apis/tfvc/changesets/$ChangesetId`?api-version=7.1"
		$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
		if ($null -eq $Response -or [string]::IsNullOrWhiteSpace([string]$Response.Content)) { throw "Empty check-in metadata response for changeset '$($Change.id)'." }
		$Metadata = $Response.Content | ConvertFrom-Json -ErrorAction Stop
		$CheckInBy = [string]$Metadata.checkedInBy.displayName
		if ([string]::IsNullOrWhiteSpace($CheckInBy)) { $CheckInBy = [string]$Metadata.checkedInBy.uniqueName }
		$Timestamp = $Metadata.createdDate
		$Comment = [string]$Metadata.comment
	}
	elseif ($Change.type -in @('TfsGit', 'Git') -or $RepositoryType -eq 'TfsGit') {
		$Location = $null
		if ([uri]::TryCreate([string]$Change.location, [UriKind]::Absolute, [ref]$Location)) {
			$Segments = @($Location.Segments | ForEach-Object { $_.Trim('/') })
			$RepositoryIndex = [array]::IndexOf($Segments, 'repositories')
			if ($RepositoryIndex -ge 0 -and $RepositoryIndex + 1 -lt $Segments.Count) {
				$RepositoryId = [uri]::UnescapeDataString($Segments[$RepositoryIndex + 1])
			}
		}
		if ([string]::IsNullOrWhiteSpace($RepositoryId)) { throw "Cannot determine repository for commit '$($Change.id)'." }
		$Uri = "$BaseUrl/_apis/git/repositories/$([uri]::EscapeDataString($RepositoryId))/commits/$([uri]::EscapeDataString([string]$Change.id))?api-version=7.1"
		$Response = Invoke-WebRequest -Uri $Uri -Headers $Headers -Method Get -UseBasicParsing -ErrorAction Stop
		if ($null -eq $Response -or [string]::IsNullOrWhiteSpace([string]$Response.Content)) { throw "Empty check-in metadata response for commit '$($Change.id)'." }
		$Metadata = $Response.Content | ConvertFrom-Json -ErrorAction Stop
		$CheckInBy = [string]$Metadata.committer.name
		if ([string]::IsNullOrWhiteSpace($CheckInBy)) { $CheckInBy = [string]$Metadata.committer.email }
		$Timestamp = $Metadata.committer.date
		$Comment = [string]$Metadata.comment
	}
	$DateTimeText = ''
	if ($Timestamp) { $DateTimeText = [System.TimeZoneInfo]::ConvertTime((ConvertTo-PipelineTimestamp $Timestamp), $TimeZone).ToString('yyyy-MM-dd HH:mm:ss zzz') }
	return [PSCustomObject]@{ By = $CheckInBy; DateTime = $DateTimeText; Comment = $Comment }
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

function Test-ListFieldExists {
	param($Fields, [string]$Name)

	if ($null -eq $Fields -or [string]::IsNullOrWhiteSpace($Name)) { return $false }
	$NormalizedName = ConvertTo-ListFieldKey $Name
	if ($Fields -is [System.Collections.IDictionary]) {
		if ($Fields.Contains($Name)) { return $true }
		return $null -ne ($Fields.Keys | Where-Object { (ConvertTo-ListFieldKey ([string]$_)) -eq $NormalizedName } | Select-Object -First 1)
	}
	if ($Fields.PSObject.Properties[$Name]) { return $true }
	return $null -ne ($Fields.PSObject.Properties | Where-Object { (ConvertTo-ListFieldKey $_.Name) -eq $NormalizedName } | Select-Object -First 1)
}

function Get-ListFieldNames {
	param($Fields)

	if ($null -eq $Fields) { return @() }
	if ($Fields -is [System.Collections.IDictionary]) { return @($Fields.Keys | Sort-Object) }
	return @($Fields.PSObject.Properties.Name | Where-Object { $_ -notmatch '^(@odata\.|odata\.)' } | Sort-Object)
}

function Join-ListValue {
	param($Value)

	if ($null -eq $Value) { return '' }
	return (@($Value) | ForEach-Object { [string]$_ }) -join ', '
}

function Invoke-ListRestMethodWithRetry {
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
		$Response = Invoke-ListRestMethodWithRetry -Uri $Uri -Headers $GraphHeaders
		foreach ($Value in @($Response.value)) { if ($null -ne $Value) { $Items.Add($Value) } }
		$Uri = [string]$Response.'@odata.nextLink'
	}
	return $Items.ToArray()
}

function Get-SharePointListItemsGraph {
	param(
		[Parameter(Mandatory)][string]$SiteUrl,
		[Parameter(Mandatory)][string]$ListName,
		[Parameter(Mandatory)][string]$TenantId
	)

	$GraphHeaders = @{
		Authorization = 'Bearer ' + (ConvertTo-PlainToken (Get-AzAccessToken -ResourceUrl 'https://graph.microsoft.com' -TenantId $TenantId -ErrorAction Stop))
		Accept = 'application/json'
	}
	$Site = [uri]$SiteUrl
	$SitePath = $Site.AbsolutePath.TrimEnd('/')
	$SiteInfo = Invoke-ListRestMethodWithRetry -Uri "https://graph.microsoft.com/v1.0/sites/$($Site.Host):$SitePath" -Headers $GraphHeaders
	$Lists = @(Get-GraphPages -Uri "https://graph.microsoft.com/v1.0/sites/$($SiteInfo.id)/lists?`$select=id,name,displayName&`$top=200" -GraphHeaders $GraphHeaders)
	$List = $Lists | Where-Object { $_.displayName -eq $ListName -or $_.name -eq $ListName -or $_.id -eq $ListName } | Select-Object -First 1
	if (!$List) { throw "List '$ListName' was not found on $SiteUrl. Available: $(($Lists | ForEach-Object displayName) -join ', ')" }
	$Raw = @(Get-GraphPages -Uri "https://graph.microsoft.com/v1.0/sites/$($SiteInfo.id)/lists/$($List.id)/items?`$expand=fields&`$top=500" -GraphHeaders $GraphHeaders)
	foreach ($Item in $Raw) {
		[PSCustomObject]@{ Id = [string]$Item.id; Fields = $Item.fields }
	}
}

function Get-SharePointListItemsRest {
	param(
		[Parameter(Mandatory)][string]$SiteUrl,
		[Parameter(Mandatory)][string]$ListName,
		[Parameter(Mandatory)][string]$TenantId
	)

	$Site = [uri]$SiteUrl
	$RestHeaders = @{
		Authorization = 'Bearer ' + (ConvertTo-PlainToken (Get-AzAccessToken -ResourceUrl "https://$($Site.Host)" -TenantId $TenantId -ErrorAction Stop))
		Accept = 'application/json;odata=nometadata'
	}
	$EscapedName = $ListName.Replace("'", "''")
	$Uri = $SiteUrl.TrimEnd('/') + "/_api/web/lists/getbytitle('" + [uri]::EscapeDataString($EscapedName) + "')/items?`$top=500"
	$Seen = @{}
	while ($Uri) {
		if ($Seen.ContainsKey($Uri)) { throw 'SharePoint returned a repeated paging link.' }
		$Seen[$Uri] = $true
		$Response = Invoke-ListRestMethodWithRetry -Uri $Uri -Headers $RestHeaders
		foreach ($Item in @($Response.value)) {
			if ($null -eq $Item) { continue }
			[PSCustomObject]@{ Id = [string]$Item.Id; Fields = $Item }
		}
		$Uri = [string]$Response.'odata.nextLink'
	}
}

function Get-ChangesetNumbers {
	param($Value)

	if ($null -eq $Value) { return @() }
	$Numbers = foreach ($Part in ([string]$Value -split '[,;\s]+')) {
		if ($Part -match '^[Cc]?(\d+)(\.0+)?$') { [int]$Matches[1] }
	}
	return @($Numbers | Where-Object { $_ -gt 0 })
}

function Get-ChangesetSharePointNotes {
	param(
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$ChangesetIds,
		[Parameter(Mandatory)][string]$SiteUrl,
		[Parameter(Mandatory)][string]$ListName,
		[Parameter(Mandatory)][string]$TenantId,
		[Parameter(Mandatory)][string]$ChangesetField,
		[Parameter(Mandatory)][string]$KnownIssuesFieldName,
		[Parameter(Mandatory)][string]$PrerequisitesFieldName,
		[ValidateSet('Graph', 'SharePointRest')][string]$Api = 'Graph'
	)

	$Result = [PSCustomObject]@{ KnownIssues = @(); Prerequisites = @() }
	# Use the same integer-only parser as the SharePoint-side values so both sides of the comparison
	# tolerate stray text, decimals, or "C"-prefixed changeset ids without throwing or mismatching.
	$WantedIds = @($ChangesetIds | ForEach-Object { Get-ChangesetNumbers $_ } | Select-Object -Unique)
	if ($WantedIds.Count -eq 0) { return $Result }
	$ListItems = @($(if ($Api -eq 'Graph') { Get-SharePointListItemsGraph -SiteUrl $SiteUrl -ListName $ListName -TenantId $TenantId } else { Get-SharePointListItemsRest -SiteUrl $SiteUrl -ListName $ListName -TenantId $TenantId }))
	Write-Host "SharePoint list '$ListName' returned $($ListItems.Count) item(s); matching against changeset(s): $($WantedIds -join ', ')." -ForegroundColor Cyan
	$KnownIssueRows = New-Object 'System.Collections.Generic.List[object]'
	$PrerequisiteRows = New-Object 'System.Collections.Generic.List[object]'
	$MatchedItemCount = 0
	$KnownFieldMissingOnMatch = $false
	$PrereqFieldMissingOnMatch = $false
	$SampleFieldNames = $null
	foreach ($Item in $ListItems) {
		$ItemChangesets = @(Get-ChangesetNumbers (Get-ListValue $Item.Fields $ChangesetField))
		$Matched = @($ItemChangesets | Where-Object { $_ -in $WantedIds } | Sort-Object -Unique)
		if ($Matched.Count -eq 0) { continue }
		$MatchedItemCount++
		$RelatedTo = 'Changeset ' + ($Matched -join ', ')
		$KnownExists = Test-ListFieldExists -Fields $Item.Fields -Name $KnownIssuesFieldName
		$PrereqExists = Test-ListFieldExists -Fields $Item.Fields -Name $PrerequisitesFieldName
		if (!$KnownExists) { $KnownFieldMissingOnMatch = $true }
		if (!$PrereqExists) { $PrereqFieldMissingOnMatch = $true }
		if ((!$KnownExists -or !$PrereqExists) -and $null -eq $SampleFieldNames) { $SampleFieldNames = Get-ListFieldNames -Fields $Item.Fields }
		$KnownText = (Join-ListValue (Get-ListValue $Item.Fields $KnownIssuesFieldName)).Trim()
		$PrereqText = (Join-ListValue (Get-ListValue $Item.Fields $PrerequisitesFieldName)).Trim()
		Write-Host "SharePoint item $($Item.Id) matched $RelatedTo — KnownIssues: $(if ($KnownText) { "'$KnownText'" } else { '(blank)' }); Prerequisites: $(if ($PrereqText) { "'$PrereqText'" } else { '(blank)' })" -ForegroundColor DarkGray
		if (![string]::IsNullOrWhiteSpace($KnownText)) { $KnownIssueRows.Add([PSCustomObject]@{ RelatedTo = $RelatedTo; Description = $KnownText }) }
		if (![string]::IsNullOrWhiteSpace($PrereqText)) { $PrerequisiteRows.Add([PSCustomObject]@{ RelatedTo = $RelatedTo; Description = $PrereqText }) }
	}
	if ($MatchedItemCount -eq 0) {
		Write-Warning "No SharePoint item in '$ListName' has a '$ChangesetField' value matching changeset(s) $($WantedIds -join ', ')."
	}
	elseif ($KnownFieldMissingOnMatch -or $PrereqFieldMissingOnMatch) {
		$Missing = @(
			if ($KnownFieldMissingOnMatch) { "'$KnownIssuesFieldName' (-SharePointKnownIssuesField)" }
			if ($PrereqFieldMissingOnMatch) { "'$PrerequisitesFieldName' (-SharePointPrerequisitesField)" }
		) -join ' and '
		Write-Warning "Matched SharePoint item(s) have no column named $Missing. Actual columns on a matched item: $($SampleFieldNames -join ', '). Pass the correct column name(s) via the matching parameter."
	}
	$Result.KnownIssues = $KnownIssueRows.ToArray()
	$Result.Prerequisites = $PrerequisiteRows.ToArray()
	return $Result
}

function Get-PipelineChangesReport {
	param(
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$Runs,
		[Parameter(Mandatory)][string]$BaseUrl,
		[Parameter(Mandatory)][System.Collections.IDictionary]$Headers,
		[Parameter(Mandatory)][System.TimeZoneInfo]$TimeZone,
		[string]$DevBranchName,
		[ValidateRange(1, 10000)][int]$MaxSourceSearch = 500
	)

	$HeaderRows = New-Object 'System.Collections.Generic.List[object]'
	$Lines = New-Object 'System.Collections.Generic.List[object]'
	$ChangeLinksCache = @{}
	$WorkItemCache = @{}
	$ResolutionCache = @{}
	$SourceChangesCache = @{}
	$MergeHistoryCache = @{}
	$TfvcCollectionCache = @{}
	$CheckInCache = @{}
	$DataEntitiesCache = @{}
	$BranchPaths = @()
	$BranchesLoaded = $false
	foreach ($Run in $Runs) {
		$script:ReleaseNoteStage = "retrieving changes for pipeline $($Run.PipelineName), run $($Run.RunId)"
		Write-Host "Retrieving changes for $($Run.PipelineName), run $($Run.RunId)..." -ForegroundColor Cyan
		$Changes = @(Get-AdoBuildChanges -BaseUrl $BaseUrl -Headers $Headers -RunId $Run.RunId)
		Write-Host "Found $($Changes.Count) changes for run $($Run.RunId). Resolving source history and linked work items..." -ForegroundColor Cyan
		$HeaderRow = $Run | Select-Object *
		$HeaderRow | Add-Member -NotePropertyName ChangeCount -NotePropertyValue $Changes.Count
		$HeaderRows.Add($HeaderRow)
		foreach ($Change in $Changes) {
			$script:ReleaseNoteStage = "resolving change $($Change.id) for run $($Run.RunId)"
			Write-Host "Processing change $($Change.id) for run $($Run.RunId)..." -ForegroundColor Cyan
			$FirstLineForChange = $Lines.Count
			$TargetChange = $Change
			$TargetKey = "$($Run.RepositoryType)|$($Run.RepositoryId)|$($Change.type)|$($Change.location)|$($Change.id)"
			if (!$SourceChangesCache.ContainsKey($TargetKey)) {
				if ($Change.type -in @('TfsVersionControl', 'Tfvc') -or $Run.RepositoryType -eq 'TfsVersionControl') {
					if (!$BranchesLoaded) {
						$BranchPaths = @(Get-AdoTfvcBranchPaths -BaseUrl $BaseUrl -Headers $Headers)
						$BranchesLoaded = $true
					}
					$SourceChangesCache[$TargetKey] = @(Get-AdoDevSourceChanges -BaseUrl $BaseUrl -Headers $Headers -Change $Change -RepositoryType $Run.RepositoryType -TargetBranch $Run.Branch -BranchPaths $BranchPaths -HistoryCache $MergeHistoryCache -CollectionCache $TfvcCollectionCache -DevBranchName $DevBranchName -MaxSourceSearch $MaxSourceSearch)
				}
				else {
					$SourceChangesCache[$TargetKey] = @(Get-AdoSourceChanges -BaseUrl $BaseUrl -Headers $Headers -Change $Change -RepositoryType $Run.RepositoryType)
				}
			}
			if ($SourceChangesCache[$TargetKey].Count -eq 0) {
				$SourceChangesCache[$TargetKey] = @([PSCustomObject]@{
					Change = $TargetChange
					SourceId = ''
					SourceItemPath = ''
					LinkWorkItems = $false
				})
			}
			foreach ($SourceEntry in $SourceChangesCache[$TargetKey]) {
			$TargetBranchName = [string]$Run.Branch
			$SourceBranchName = ''
			if (![string]::IsNullOrWhiteSpace([string]$SourceEntry.SourceItemPath)) {
				if (!$BranchesLoaded) {
					$BranchPaths = @(Get-AdoTfvcBranchPaths -BaseUrl $BaseUrl -Headers $Headers)
					$BranchesLoaded = $true
				}
				$SourceBranchName = Get-TfvcBranchName -ItemPath $SourceEntry.SourceItemPath -BranchPaths $BranchPaths
				$ResolvedTarget = Get-TfvcBranchName -ItemPath $TargetBranchName -BranchPaths $BranchPaths
				if ($ResolvedTarget) { $TargetBranchName = $ResolvedTarget }
				if (!$SourceBranchName) {
					Write-Warning "Cannot identify a registered TFVC source branch for '$($SourceEntry.SourceItemPath)'; SourceBranchName will remain blank."
				}
			}
			if ($TargetBranchName.StartsWith('$/')) {
				$TargetBranchName = $TargetBranchName.TrimEnd('/').Split('/')[-1]
			}
			else {
				$TargetBranchName = $TargetBranchName -replace '^refs/(heads|tags)/', ''
			}
			$SourceBranchName = $SourceBranchName.TrimEnd('/').Split('/')[-1]
			$Change = $SourceEntry.Change
			$ChangeKey = "$($Run.RepositoryType)|$($Run.RepositoryId)|$($Change.type)|$($Change.location)|$($Change.id)"
			if (!$CheckInCache.ContainsKey($ChangeKey)) {
				$CheckInCache[$ChangeKey] = Get-AdoCodeCheckIn -BaseUrl $BaseUrl -Headers $Headers -Change $Change -RepositoryId $Run.RepositoryId -RepositoryType $Run.RepositoryType -TimeZone $TimeZone
			}
			$CheckIn = $CheckInCache[$ChangeKey]
			$LinkedIds = @()
			if ($SourceEntry.LinkWorkItems) {
				if (!$ChangeLinksCache.ContainsKey($ChangeKey)) {
					$ChangeLinksCache[$ChangeKey] = @(Get-AdoChangeWorkItemIds -BaseUrl $BaseUrl -Headers $Headers -Change $Change -RepositoryId $Run.RepositoryId -RepositoryType $Run.RepositoryType)
				}
				$LinkedIds = $ChangeLinksCache[$ChangeKey]
			}
			$LinkedItems = @(
				foreach ($Id in $LinkedIds) {
					if (!$ResolutionCache.ContainsKey($Id)) {
						$ResolutionCache[$Id] = Resolve-AdoReleaseWorkItem -LinkedId $Id -BaseUrl $BaseUrl -Headers $Headers -WorkItemCache $WorkItemCache
					}
					$ResolutionCache[$Id]
				}
			)
			$ReviewLinks = @($LinkedItems | Where-Object { $_.PSObject.Properties['IsCodeReview'] -and $_.IsCodeReview })
			$LinkedItems = @($LinkedItems | Where-Object { -not ($_.PSObject.Properties['IsCodeReview'] -and $_.IsCodeReview) })
			if ($LinkedItems.Count -eq 0) {
				$Reason = $(if ($ReviewLinks.Count -gt 0) {
					'ADO ID omitted: all linked work items are Code Review Request/Response or Code Review items; one changeset row retained.'
				} elseif ($SourceEntry.LinkWorkItems) {
					'ADO ID omitted: no linked work items were returned for this changeset.'
				} elseif ($SourceEntry.Justification) {
					$SourceEntry.Justification
				} else {
					'ADO ID omitted: source changeset could not be resolved; work-item lookup was not performed.'
				})
				$LinkedItems = @([PSCustomObject]@{ WorkItem = $null; Justification = $Reason })
			}
			foreach ($Resolution in $LinkedItems) {
				$WorkItem = $Resolution.WorkItem
				$BugCreatedDateTime = ''
				if ($WorkItem.WorkItemType -eq 'Bug' -and $WorkItem.CreatedDate) {
					$BugCreatedDateTime = [System.TimeZoneInfo]::ConvertTime((ConvertTo-PipelineTimestamp $WorkItem.CreatedDate), $TimeZone).ToString('yyyy-MM-dd HH:mm:ss zzz')
				}
				# Data Migration section source: every changeset is checked for touched Data Entity
				# objects — if any entity is involved, it's surfaced in section 5 regardless of the
				# linked work item's type, iteration, or check-in status. Cached per changeset since
				# multiple linked work items can share the same change.
				if (!$DataEntitiesCache.ContainsKey($ChangeKey)) {
					$DataEntitiesCache[$ChangeKey] = @(Get-AdoChangesetDataEntities -BaseUrl $BaseUrl -Headers $Headers -Change $Change -RepositoryType $Run.RepositoryType -CollectionCache $TfvcCollectionCache)
				}
				$DataMigrationEntities = ($DataEntitiesCache[$ChangeKey] -join ', ')
				$Lines.Add([PSCustomObject][ordered]@{
				RunId = $Run.RunId
				PipelineId = $Run.PipelineId
				PipelineName = $Run.PipelineName
				BuildNumber = $Run.BuildNumber
				TargetBranchName = $TargetBranchName
				TargetBranchChangesetId = [string]$TargetChange.id
				SourceBranchName = $SourceBranchName
				SourceBranchChangesetId = [string]$SourceEntry.SourceId
				ADOId = $(if ($null -ne $WorkItem) { $WorkItem.Id } else { '' })
				WorkItemType = [string]$WorkItem.WorkItemType
				ADOTitle = [string]$WorkItem.Title
				Priority = $(if ($WorkItem.WorkItemType -eq 'Bug') { $WorkItem.Priority } else { $null })
				RootCause = [string]$WorkItem.RootCause
				RootCauseDetailsAnalysis = [string]$WorkItem.RootCauseDetailsAnalysis
				ADOAreaPath = [string]$WorkItem.AreaPath
				ADOIterationPath = [string]$WorkItem.IterationPath
				DataMigrationEntities = $DataMigrationEntities
				BugCreatedBy = $(if ($WorkItem.WorkItemType -eq 'Bug') { [string]$WorkItem.CreatedBy } else { '' })
				BugCreatedDateTime = $BugCreatedDateTime
				CodeCheckInBy = [string]$CheckIn.By
				CodeCheckInDateTime = [string]$CheckIn.DateTime
				CodeCheckInComment = [string]$CheckIn.Comment
				Justification = $(if ($null -eq $WorkItem -or [string]::IsNullOrWhiteSpace([string]$WorkItem.Id)) { [string]$Resolution.Justification } else { '' })
				})
			}
			}
			if ($Lines.Count -eq $FirstLineForChange) {
				throw "No detail row was generated for pipeline run $($Run.RunId), changeset $($TargetChange.id)."
			}
		}
	}
	return [PSCustomObject]@{ Headers = $HeaderRows.ToArray(); Lines = $Lines.ToArray() }
}

function Export-PipelineChangesReport {
	param(
		[Parameter(Mandatory)][array]$HeaderRows,
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$Lines,
		[Parameter(Mandatory)][string]$PathBase,
		[ValidateSet('Excel', 'Csv')][string]$Format = 'Excel'
	)

	$HeaderColumns = @(
		foreach ($Property in $HeaderRows[0].PSObject.Properties) {
			if ($Property.Name -eq 'TimeZone') {
				foreach ($Name in @('CodeDeploymentSucceededTo', 'CodeDeploymentFailedTo')) {
					if ($HeaderRows[0].PSObject.Properties[$Name]) { $Name }
				}
			}
			if ($Property.Name -notin @('CodeDeploymentSucceededTo', 'CodeDeploymentFailedTo')) { $Property.Name }
		}
	)
	$ExportHeaders = @($HeaderRows | Select-Object -Property $HeaderColumns)
	$LineColumns = @('RunId', 'PipelineId', 'PipelineName', 'BuildNumber', 'TargetBranchName', 'TargetBranchChangesetId', 'SourceBranchName', 'SourceBranchChangesetId', 'ADOId', 'WorkItemType', 'ADOTitle', 'Priority', 'RootCause', 'RootCauseDetailsAnalysis', 'ADOAreaPath', 'ADOIterationPath', 'DataMigrationEntities', 'BugCreatedBy', 'BugCreatedDateTime', 'CodeCheckInBy', 'CodeCheckInDateTime', 'CodeCheckInComment', 'Justification (for empty ADOId)')
	$ExportLines = @($Lines | Select-Object -Property *, @{ Name = 'Justification (for empty ADOId)'; Expression = { $_.Justification } } -ExcludeProperty Justification)
	if ($Format -eq 'Csv') {
		$ExportHeaders | Export-Csv -Path "${PathBase}_Headers.csv" -NoTypeInformation -Encoding UTF8
		if ($Lines.Count -gt 0) {
			$ExportLines | Export-Csv -Path "${PathBase}_Lines.csv" -NoTypeInformation -Encoding UTF8
		}
		else {
			$EmptyLine = [ordered]@{}
			foreach ($Column in $LineColumns) { $EmptyLine[$Column] = '' }
			[PSCustomObject]$EmptyLine | ConvertTo-Csv -NoTypeInformation | Select-Object -First 1 | Set-Content -Path "${PathBase}_Lines.csv" -Encoding UTF8
		}
		return @("${PathBase}_Headers.csv", "${PathBase}_Lines.csv")
	}

	$Path = "$PathBase.xlsx"
	$ExportHeaders | Export-Excel -Path $Path -WorksheetName 'Pipeline Runs' -TableName 'PipelineRunHeaders' -TableStyle Medium2 -AutoSize -FreezeTopRow
	if ($Lines.Count -gt 0) {
		$ExportLines | Export-Excel -Path $Path -WorksheetName 'Changesets' -TableName 'PipelineChanges' -TableStyle Medium2 -Append -AutoSize -FreezeTopRow
	}
	$Package = Open-ExcelPackage -Path $Path
	try {
		$ChangesSheet = $Package.Workbook.Worksheets['Changesets']
		if (!$ChangesSheet) {
			$ChangesSheet = $Package.Workbook.Worksheets.Add('Changesets')
			for ($ColumnIndex = 0; $ColumnIndex -lt $LineColumns.Count; $ColumnIndex++) {
				$ChangesSheet.Cells[1, ($ColumnIndex + 1)].Value = $LineColumns[$ColumnIndex]
			}
			$ChangesSheet.View.FreezePanes(2, 1)
			$ChangesSheet.Cells.AutoFitColumns()
		}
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

function Add-ReleaseNoteParagraph {
	param($Document, [string]$Text, [bool]$Bold = $false, [int]$Size = 10, [int]$Alignment = 0)

	$Range = $Document.Range($Document.Content.End - 1, $Document.Content.End - 1)
	$Range.Text = "$Text`r"
	$Range.Font.Name = 'Meiryo'
	$Range.Font.Size = $Size
	$Range.Font.Bold = [int]$Bold
	$Range.Font.Color = $(if ($Bold) { 0x794E1F } else { 0x302820 })
	$Range.ParagraphFormat.Alignment = $Alignment
	$Range.ParagraphFormat.SpaceAfter = 6
	$Range.ParagraphFormat.KeepWithNext = $(if ($Bold) { -1 } else { 0 })
}

function Add-ReleaseNoteTable {
	param($Document, [string[]]$Columns, [array]$Rows, [double[]]$Widths, [switch]$NoHeader, [switch]$BoldData)

	$DataCount = [Math]::Max(1, $Rows.Count)
	$HeaderCount = $(if ($NoHeader) { 0 } else { 1 })
	$Range = $Document.Range($Document.Content.End - 1, $Document.Content.End - 1)
	$Table = $Document.Tables.Add($Range, ($DataCount + $HeaderCount), $Columns.Count)
	$Table.AllowAutoFit = $false
	$Table.PreferredWidthType = 3
	$Table.PreferredWidth = 481.89
	$Table.Borders.Enable = 1
	$Table.Borders.OutsideLineStyle = 1
	$Table.Borders.InsideLineStyle = 1
	$Table.Borders.OutsideLineWidth = 4
	$Table.Borders.InsideLineWidth = 4
	$Table.Borders.OutsideColor = 0xBCB1A5
	$Table.Borders.InsideColor = 0xBCB1A5
	$Table.Range.Font.Name = 'Meiryo'
	$Table.Range.Font.Size = 10
	$Table.Range.Font.Bold = 0
	$Table.Range.Font.Color = 0x302820
	$Table.Range.Shading.BackgroundPatternColor = 0xFFFFFF
	$Table.Range.ParagraphFormat.SpaceAfter = 0
	$Table.Range.ParagraphFormat.KeepWithNext = 0
	$Table.Rows.AllowBreakAcrossPages = 0
	if ($Widths.Count -eq $Columns.Count) {
		for ($Column = 0; $Column -lt $Columns.Count; $Column++) { $Table.Columns.Item($Column + 1).Width = $Widths[$Column] }
	}
	if (!$NoHeader) {
		for ($Column = 0; $Column -lt $Columns.Count; $Column++) { $Table.Cell(1, $Column + 1).Range.Text = $Columns[$Column] }
		$Table.Rows.Item(1).Range.Font.Bold = 1
		$Table.Rows.Item(1).HeadingFormat = -1
		$Table.Rows.Item(1).Range.Shading.BackgroundPatternColor = 0xF7EFE2
		$Table.Rows.Item(1).Range.Font.Color = 0x794E1F
	}
	for ($RowIndex = 0; $RowIndex -lt $Rows.Count; $RowIndex++) {
		for ($Column = 0; $Column -lt $Columns.Count; $Column++) {
			$Table.Cell($RowIndex + $HeaderCount + 1, $Column + 1).Range.Text = [string]$Rows[$RowIndex][$Column]
		}
		if ($BoldData) { $Table.Rows.Item($RowIndex + $HeaderCount + 1).Range.Font.Bold = -1 }
		if ($NoHeader) {
			$LabelCell = $Table.Cell($RowIndex + 1, 1)
			$LabelCell.Shading.BackgroundPatternColor = $(if ($RowIndex -eq 0) { 0xF9F1E8 } else { 0xEEF4EB })
			$LabelCell.Range.Font.Color = 0x794E1F
		}
		elseif ($RowIndex % 2 -eq 1) {
			$Table.Rows.Item($RowIndex + $HeaderCount + 1).Range.Shading.BackgroundPatternColor = 0xFCFAF7
		}
	}
	$AfterTable = $Document.Range($Table.Range.End, $Table.Range.End)
	$AfterTable.InsertAfter("`r")
}

function Get-ReleaseNoteSummaryRows {
	param([Parameter(Mandatory)][AllowEmptyCollection()][array]$Lines)

	$Comments = [ordered]@{}
	foreach ($Line in $Lines) {
		$Comment = [string]$Line.CodeCheckInComment
		if ([string]::IsNullOrWhiteSpace($Comment)) { continue }
		$AreaSegments = @(([string]$Line.ADOAreaPath).Split('\') | ForEach-Object { $_.Trim() })
		$IsIntegration = $Comment -match '_IT_' -or [string]$Line.ADOTitle -match '_IT_' -or $AreaSegments -contains 'Common'
		if (!$Comments.Contains($Comment)) { $Comments[$Comment] = $IsIntegration }
		elseif ($IsIntegration) { $Comments[$Comment] = $true }
	}
	foreach ($Section in @('FO', 'Integration')) {
		$SectionComments = @($Comments.Keys | Where-Object { $Comments[$_] -eq ($Section -eq 'Integration') })
		$Entries = @(
			for ($Index = 0; $Index -lt $SectionComments.Count; $Index++) {
				$Number = $Index + 1
				$Label = ''
				while ($Number -gt 0) {
					$Number--
					$Label = [string][char](97 + $Number % 26) + $Label
					$Number = [int][Math]::Floor($Number / 26)
				}
				"$Label.  $($SectionComments[$Index])"
			}
		)
		,@($Section, ($Entries -join "`r"))
	}
}

function Get-ReleaseNotePreparedBy {
	param($Run, [string]$PreparedBy = '')

	if (![string]::IsNullOrWhiteSpace($PreparedBy)) { return $PreparedBy.Trim() }
	return [string]$Run.ReleaseTriggeredBy
}

function Get-ReleaseNoteEnvironmentRows {
	param([string]$Environments, [hashtable]$EnvironmentUrls = @{})

	foreach ($Environment in @($Environments -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)) {
		$Url = ''
		$UrlName = $Environment
		if (!$EnvironmentUrls.ContainsKey($UrlName)) {
			$NormalizedEnvironment = $Environment -replace '[^a-zA-Z0-9]', ''
			if ($EnvironmentUrlAliases.ContainsKey($NormalizedEnvironment)) { $UrlName = $EnvironmentUrlAliases[$NormalizedEnvironment] }
			else { $UrlName = @($EnvironmentUrls.Keys | Where-Object { ($_ -replace '[^a-zA-Z0-9]', '') -eq $NormalizedEnvironment } | Select-Object -First 1) }
		}
		if ($UrlName -and $EnvironmentUrls.ContainsKey([string]$UrlName)) { $Url = [string]$EnvironmentUrls[[string]$UrlName] }
		,@($Environment, $Url)
	}
}

function Export-WordReleaseNotes {
	param(
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$Runs,
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$HeaderRows,
		[Parameter(Mandatory)][AllowEmptyCollection()][array]$Lines,
		[Parameter(Mandatory)][string]$PathBase,
		[string]$FileTimestamp = (Get-Date -Format 'yyyyMMdd_HHmmss'),
		[string]$Title = 'HOYA Release Notes',
		[string]$PreparedBy = '',
		[hashtable]$EnvironmentUrls = @{},
		[array]$KnownIssues = @(),
		[array]$Prerequisites = @(),
		[array]$DataMigration = @()
	)

	$Eligible = @($Runs | Where-Object { $_.RunId -and $_.Status -eq 'completed' -and $_.Result -eq 'succeeded' } | Sort-Object RunId -Unique)
	if ($Eligible.Count -eq 0) { return }
	$HeadersByRun = @{}
	foreach ($HeaderRow in $HeaderRows) {
		$RunKey = [string]$HeaderRow.RunId
		if (!$HeadersByRun.ContainsKey($RunKey)) { $HeadersByRun[$RunKey] = $HeaderRow }
	}
	$LinesByRun = @{}
	foreach ($Line in $Lines) {
		$RunKey = [string]$Line.RunId
		if (!$LinesByRun.ContainsKey($RunKey)) { $LinesByRun[$RunKey] = New-Object 'System.Collections.Generic.List[object]' }
		$LinesByRun[$RunKey].Add($Line)
	}
	if ($null -eq [type]::GetTypeFromProgID('Word.Application')) { throw 'Microsoft Word is required to generate DOCX release notes.' }
	$Word = New-Object -ComObject Word.Application
	try {
		$Word.Visible = $false
		$Word.DisplayAlerts = 0
		$Word.AutomationSecurity = 3
		foreach ($Group in @($Eligible | Group-Object -Property PipelineName)) {
			$GroupRuns = @($Group.Group | Sort-Object -Property LastRun, RunId -Descending)
			$PrimaryRun = $GroupRuns[0]
			Write-Host "Creating Word release note for pipeline $($Group.Name) ($($GroupRuns.Count) run(s))..." -ForegroundColor Cyan
			$RunLines = New-Object 'System.Collections.Generic.List[object]'
			$GroupHeaders = New-Object 'System.Collections.Generic.List[object]'
			foreach ($GroupRun in $GroupRuns) {
				$RunKey = [string]$GroupRun.RunId
				if ($LinesByRun.ContainsKey($RunKey)) { foreach ($Line in $LinesByRun[$RunKey]) { $RunLines.Add($Line) } }
				if ($HeadersByRun.ContainsKey($RunKey)) { $GroupHeaders.Add($HeadersByRun[$RunKey]) }
			}
			$RunLines = $RunLines.ToArray()
			$CombinedEnvironments = (@($GroupHeaders | ForEach-Object { ([string]$_.CodeDeploymentSucceededTo) -split ',\s*' } | Where-Object { $_ } | Select-Object -Unique) -join ', ')
			$CombinedPreparedBy = (@($GroupRuns | ForEach-Object { Get-ReleaseNotePreparedBy -Run $_ -PreparedBy $PreparedBy } | Where-Object { $_ } | Select-Object -Unique) -join ', ')
			$Document = $null
			try {
				$Document = $Word.Documents.Add()
				$Document.PageSetup.PaperSize = 7
				$Document.PageSetup.TopMargin = 36
				$Document.PageSetup.BottomMargin = 36
				$Document.PageSetup.LeftMargin = 56.7
				$Document.PageSetup.RightMargin = 56.7
				$Document.Content.Font.Name = 'Meiryo'
				$Document.Content.Font.Size = 10
				Add-ReleaseNoteParagraph $Document $Title $true 12 1
				Add-ReleaseNoteParagraph $Document 'Release Summary' $true
				Add-ReleaseNoteParagraph $Document "Release Version: $(($GroupRuns | ForEach-Object { $_.BuildNumber }) -join ', ')"
				$SummaryRows = @(Get-ReleaseNoteSummaryRows -Lines $RunLines)
				Add-ReleaseNoteTable -Document $Document -Columns @('', '') -Rows $SummaryRows -Widths @(80, 401.89) -NoHeader -BoldData
				$ReleaseDate = ''
				if ($PrimaryRun.LastRun) { $ReleaseDate = ([datetime]::ParseExact([string]$PrimaryRun.LastRun, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)).ToString('dd/MM/yyyy') }
				Add-ReleaseNoteParagraph $Document "Release Date: $ReleaseDate"
				Add-ReleaseNoteParagraph $Document "Environment: $CombinedEnvironments"
				Add-ReleaseNoteParagraph $Document 'Environment URLs:'
				$EnvironmentRows = @(Get-ReleaseNoteEnvironmentRows -Environments $CombinedEnvironments -EnvironmentUrls $EnvironmentUrls)
				Add-ReleaseNoteTable -Document $Document -Columns @('Environment', 'URL') -Rows $EnvironmentRows -Widths @(150, 331.89)
				$EnvironmentTable = $Document.Tables.Item($Document.Tables.Count)
				for ($RowIndex = 0; $RowIndex -lt $EnvironmentRows.Count; $RowIndex++) {
					$Url = [string]$EnvironmentRows[$RowIndex][1]
					$ParsedUrl = $null
					if ([uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$ParsedUrl) -and $ParsedUrl.Scheme -in @('https', 'http')) {
						$LinkRange = $EnvironmentTable.Cell($RowIndex + 2, 2).Range.Duplicate
						$LinkRange.End -= 2
						$null = $Document.Hyperlinks.Add($LinkRange, $Url)
					}
				}
				Add-ReleaseNoteParagraph $Document "Prepared By: $CombinedPreparedBy"
				Add-ReleaseNoteParagraph $Document '1.  New Features' $true
				Add-ReleaseNoteParagraph $Document 'Feature ID and Name release details'
				$Features = @($RunLines | Where-Object { $_.ADOId -and $_.WorkItemType -in @('Product Backlog Item', 'PBI') } | Sort-Object ADOId -Unique)
				$FeatureRows = @(foreach ($Feature in $Features) { ,@([string]$Feature.ADOId, [string]$Feature.ADOTitle) })
				Add-ReleaseNoteTable -Document $Document -Columns @('Feature ID', 'Feature Name') -Rows $FeatureRows -Widths @(90, 391.89) -BoldData
				Add-ReleaseNoteParagraph $Document '2.  Defect Fixes' $true
				$Bugs = @($RunLines | Where-Object { $_.ADOId -and $_.WorkItemType -eq 'Bug' } | Sort-Object ADOId -Unique)
				$BugRows = @(foreach ($Bug in $Bugs) { ,@([string]$Bug.ADOId, [string]$Bug.ADOTitle, ([string]$Bug.ADOAreaPath).Split('\')[-1], (Get-ReleaseNoteIteration ([string]$Bug.ADOIterationPath))) })
				Add-ReleaseNoteTable -Document $Document -Columns @('Defect #', 'Defect Title', 'Work Area', 'Iteration') -Rows $BugRows -Widths @(70, 251.89, 90, 70) -BoldData
				Add-ReleaseNoteParagraph $Document '3.  Prerequisites' $true
				$PrerequisiteRows = @(foreach ($Prerequisite in $Prerequisites) { ,@([string]$Prerequisite.RelatedTo, [string]$Prerequisite.Description) })
				Add-ReleaseNoteTable $Document @('Prerequisites (Related to)', 'Description') $PrerequisiteRows @(190, 291.89)
				Add-ReleaseNoteParagraph $Document '4.  Known issues' $true
				$IssueRows = @(foreach ($Issue in $KnownIssues) { ,@([string]$Issue.RelatedTo, [string]$Issue.Description) })
				Add-ReleaseNoteTable $Document @('Known Issues (Related to)', 'Description') $IssueRows @(190, 291.89)
				Add-ReleaseNoteParagraph $Document '5.  Data Migration' $true
				# Auto-derived rows: any changeset that touches a Data Entity object contributes one row
				# per entity, regardless of the linked work item's type/iteration/check-in status —
				# alongside any manually supplied entries.
				$AutoMigrationRows = @(
					foreach ($Line in $RunLines) {
						if ([string]::IsNullOrWhiteSpace([string]$Line.DataMigrationEntities)) { continue }
						$Description = "#$($Line.ADOId) - $($Line.ADOTitle)"
						foreach ($Entity in (([string]$Line.DataMigrationEntities) -split ',\s*' | Where-Object { $_ })) {
							[PSCustomObject]@{ EntityName = $Entity; ChangeDescription = $Description }
						}
					}
				)
				$AllMigrations = @(@($DataMigration) + $AutoMigrationRows | Sort-Object EntityName, ChangeDescription -Unique)
				$MigrationRows = @(foreach ($Migration in $AllMigrations) { ,@([string]$Migration.EntityName, [string]$Migration.ChangeDescription) })
				Add-ReleaseNoteTable $Document @('Entity Name', 'Change description') $MigrationRows @(190, 291.89)
				if ($AutoMigrationRows.Count -eq 0) {
					$ChangesetCount = @($RunLines | Select-Object -Unique TargetBranchChangesetId).Count
					Write-Host "No Data Migration entities auto-detected for pipeline $($Group.Name): checked $ChangesetCount changeset(s), none touched a 'Data Entities'/'AxDataEntityView' file." -ForegroundColor DarkGray
				}
				$Name = ([string]$Group.Name -replace '[\\/:*?"<>|\s-]+', '_' -replace '_+', '_' -replace '^_+|_+$', '')
				$Name = $Name.Substring(0, [Math]::Min(80, $Name.Length))
				$Path = Join-Path (Split-Path $PathBase -Parent) ("${Name}_RelNotes_${FileTimestamp}.docx")
				$Document.SaveAs2($Path, 12)
				if (!(Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Word release note was not created: $Path" }
				$Path
			}
			finally {
				if ($Document) {
					try { $Document.Close(0) }
					catch { Write-Warning "Could not close the Word document: $($_.Exception.Message)" }
					finally { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($Document) }
				}
			}
		}
	}
	finally {
		try { $Word.Quit(0) }
		catch { Write-Warning "Could not quit Microsoft Word: $($_.Exception.Message)" }
		finally { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($Word) }
	}
}

$ReleaseNoteStage = 'loading ImportExcel'
if ($ReportFormat -eq 'Excel') {
	if (!(Get-Module -ListAvailable -Name ImportExcel)) {
		throw 'Install ImportExcel (Install-Module ImportExcel -Scope CurrentUser), or run with -ReportFormat Csv.'
	}
	Import-Module ImportExcel -ErrorAction Stop
}

$ReleaseNoteStage = 'Azure DevOps authentication (ado-config.ps1)'
Write-Host 'Loading Azure DevOps authentication...' -ForegroundColor Cyan
. "$PSScriptRoot\ado-config.ps1"

if ([string]::IsNullOrWhiteSpace($Organization) -or [string]::IsNullOrWhiteSpace($Project) -or !$Headers) {
	throw 'ado-config.ps1 must provide Organization, Project, and authenticated Headers.'
}

$ReleaseNoteStage = 'validating report settings'
$TimeZone = [System.TimeZoneInfo]::FindSystemTimeZoneById($TimeZoneId)
$BaseUrl = 'https://dev.azure.com/' + [uri]::EscapeDataString($Organization) + '/' + [uri]::EscapeDataString($Project)

$SelectionMode = $SelectPipelines -or $PipelineNames.Count -gt 0
$Overview = $null
$ReleaseNoteStage = 'retrieving and selecting a pipeline'
if ($SelectionMode) {
	Write-Host 'Retrieving the current pipeline list from Azure DevOps...' -ForegroundColor Cyan
	$Definitions = @(Get-AdoPipelineDefinitions -BaseUrl $BaseUrl -Headers $Headers)
	if ($PipelineNames.Count -gt 0) {
		$SelectedPipeline = Select-AdoPipelineDefinition -Definitions $Definitions -Names $PipelineNames
		if (!$SelectedPipeline) { Write-Host 'No pipeline selected; no report generated.' -ForegroundColor Yellow; return }
		$ReleaseNoteStage = 'retrieving and selecting successful runs for the selected pipeline'
		Write-Host "Retrieving the last $RunLookupCount successful runs for '$($SelectedPipeline.name)'..." -ForegroundColor Cyan
		$SelectedRuns = @(Select-AdoPipelineRuns -Pipeline $SelectedPipeline -BaseUrl $BaseUrl -Headers $Headers -TimeZone $TimeZone -RunLookupCount $RunLookupCount)
	}
	else {
		$ReleaseNoteStage = 'selecting a pipeline and its successful runs'
		$Selection = Select-AdoPipelineAndRuns -Definitions $Definitions -BaseUrl $BaseUrl -Headers $Headers -TimeZone $TimeZone -RunLookupCount $RunLookupCount
		if (!$Selection) { Write-Host 'No pipeline/runs selected; no report generated.' -ForegroundColor Yellow; return }
		$SelectedPipeline = $Selection.Pipeline
		$SelectedRuns = @($Selection.Runs)
	}
	if ($SelectedRuns.Count -eq 0) { Write-Host 'No runs selected; no report generated.' -ForegroundColor Yellow; return }
	$Overview = Get-SelectedRunsOverview -Runs $SelectedRuns -TimeZone $TimeZone
	$Report = $Overview.SuccessfulRuns
}
else {
	$ReleaseNoteStage = 'retrieving latest successful pipeline runs'
	Write-Host "Retrieving the latest $RunCount successful pipeline runs ($TimeZoneId)..." -ForegroundColor Cyan
	$Builds = @(Get-AdoPipelineBuilds -BaseUrl $BaseUrl -Headers $Headers -RunCount $RunCount)
	$Report = @(Get-LatestPipelineRuns -Builds $Builds -RunCount $RunCount -TimeZone $TimeZone)
	if ($Report.Count -eq 0) { Write-Host 'No completed successful pipeline runs were found.' -ForegroundColor Yellow; return }
}

$ReleaseNoteStage = 'preparing the Reports folder'
$ReportsFolder = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\output\reports'))
if (!(Test-Path $ReportsFolder)) {
	$null = New-Item -Path $ReportsFolder -ItemType Directory -Force
}
$ChangeReport = Get-PipelineChangesReport -Runs $Report -BaseUrl $BaseUrl -Headers $Headers -TimeZone $TimeZone -DevBranchName $DevBranchName -MaxSourceSearch $MaxSourceSearch
if ($Overview) {
	foreach ($Header in $Overview.Headers) {
		$RunHeader = $ChangeReport.Headers | Where-Object RunId -EQ $Header.RunId | Select-Object -First 1
		if ($RunHeader) { $Header.ChangeCount = $RunHeader.ChangeCount }
	}
	$ChangeReport.Headers = $Overview.Headers
}
$DeploymentCache = @{}
foreach ($Header in $ChangeReport.Headers) {
	$SucceededTo = ''
	$FailedTo = ''
	if ($Header.RunId) {
		$ReleaseNoteStage = "retrieving deployments for run $($Header.RunId)"
		Write-Host "Retrieving deployment status for run $($Header.RunId)..." -ForegroundColor Cyan
		$Run = $Report | Where-Object RunId -EQ $Header.RunId | Select-Object -First 1
		$DeploymentSummary = Get-AdoRunDeploymentSummary -Run $Run -BaseUrl $BaseUrl -Headers $Headers -Cache $DeploymentCache
		$Run | Add-Member -NotePropertyName ReleaseTriggeredBy -NotePropertyValue ([string]$DeploymentSummary.PreparedBy) -Force
		$SucceededTo = $DeploymentSummary.SucceededTo
		$FailedTo = $DeploymentSummary.FailedTo
		if ($DeploymentSummary.Remarks) {
			Write-Warning $DeploymentSummary.Remarks
			$Remarks = @($Header.Remarks, $DeploymentSummary.Remarks) | Where-Object { $_ }
			$Header | Add-Member -NotePropertyName Remarks -NotePropertyValue ($Remarks -join ' ') -Force
		}
	}
	if ($Header.PSObject.Properties['CodeDeploymentSucceededTo']) { $Header.CodeDeploymentSucceededTo = $SucceededTo }
	else { $Header | Add-Member -NotePropertyName CodeDeploymentSucceededTo -NotePropertyValue $SucceededTo }
	if ($Header.PSObject.Properties['CodeDeploymentFailedTo']) { $Header.CodeDeploymentFailedTo = $FailedTo }
	else { $Header | Add-Member -NotePropertyName CodeDeploymentFailedTo -NotePropertyValue $FailedTo }
}
$FileTimestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$PipelineFileNames = @($ChangeReport.Headers | ForEach-Object { [string]$_.PipelineName } | Where-Object { $_ } | Sort-Object -Unique)
$PipelineFileName = ($PipelineFileNames | ForEach-Object { $_ -replace '[\\/:*?"<>|\s-]+', '_' -replace '_+', '_' -replace '^_+|_+$', '' }) -join '_and_'
if ([string]::IsNullOrWhiteSpace($PipelineFileName)) { $PipelineFileName = 'NoPipeline' }
if ($PipelineFileName.Length -gt 120) { $PipelineFileName = $PipelineFileName.Substring(0, 120) }
$PathBase = Join-Path $ReportsFolder "${PipelineFileName}_${FileTimestamp}"
$ReleaseNoteStage = "exporting $ReportFormat report"
Write-Host "Exporting $ReportFormat report..." -ForegroundColor Cyan
$ReportPaths = @(Export-PipelineChangesReport -HeaderRows $ChangeReport.Headers -Lines $ChangeReport.Lines -PathBase $PathBase -Format $ReportFormat)
foreach ($ReportPath in $ReportPaths) { Write-Host "Report saved: $ReportPath" -ForegroundColor Green }
$AllKnownIssues = $KnownIssues
$Prerequisites = @()
if (!$SkipSharePointLookup) {
	$ReleaseNoteStage = 'retrieving Known issues / Prerequisites from SharePoint'
	Write-Host "Looking up Known issues and Prerequisites in SharePoint list '$SharePointListName' for the selected changesets..." -ForegroundColor Cyan
	try {
		$SelectedChangesetIds = @($ChangeReport.Lines | ForEach-Object { $_.TargetBranchChangesetId; $_.SourceBranchChangesetId } | Where-Object { $_ } | Select-Object -Unique)
		$SharePointNotes = Get-ChangesetSharePointNotes -ChangesetIds $SelectedChangesetIds -SiteUrl $SharePointSiteUrl -ListName $SharePointListName -TenantId $SharePointTenantId -ChangesetField $SharePointChangesetField -KnownIssuesFieldName $SharePointKnownIssuesField -PrerequisitesFieldName $SharePointPrerequisitesField -Api $SharePointApi
		$AllKnownIssues = @($KnownIssues) + @($SharePointNotes.KnownIssues)
		$Prerequisites = @($SharePointNotes.Prerequisites)
		Write-Host "SharePoint Known issues found: $($SharePointNotes.KnownIssues.Count); Prerequisites found: $($Prerequisites.Count)" -ForegroundColor Green
	}
	catch {
		Write-Warning "SharePoint Known issues / Prerequisites lookup failed; continuing without them: $($_.Exception.Message)"
	}
}
$ReleaseNoteStage = 'exporting Word release notes (Microsoft Word desktop required)'
Write-Host 'Exporting Word release notes...' -ForegroundColor Cyan
$WordPaths = @(Export-WordReleaseNotes -Runs $Report -HeaderRows $ChangeReport.Headers -Lines $ChangeReport.Lines -PathBase $PathBase -FileTimestamp $FileTimestamp -Title $ReleaseNoteTitle -PreparedBy $PreparedBy -EnvironmentUrls $EnvironmentUrls -KnownIssues $AllKnownIssues -Prerequisites $Prerequisites -DataMigration $DataMigration)
$ReleaseNoteStage = 'displaying report summary'
if ($SelectionMode) { $ChangeReport.Headers | Format-Table PipelineName, LastSuccessfulBuildNumber, LastSuccessfulRunStatus, LastSuccessfulRunResult, ChangeCount -AutoSize }
else { $ChangeReport.Headers | Format-Table PipelineName, BuildNumber, LastRun, Status, Result, ChangeCount -AutoSize }
Write-Host "Runs found: $($Report.Count)" -ForegroundColor Green
Write-Host "Associated changes: $(($ChangeReport.Headers | Measure-Object -Property ChangeCount -Sum).Sum)" -ForegroundColor Green
Write-Host "Detail lines: $($ChangeReport.Lines.Count)" -ForegroundColor Green
foreach ($ReportPath in $ReportPaths) { Write-Host "Report: $ReportPath" }
foreach ($WordPath in $WordPaths) { Write-Host "Word release note: $WordPath" }
