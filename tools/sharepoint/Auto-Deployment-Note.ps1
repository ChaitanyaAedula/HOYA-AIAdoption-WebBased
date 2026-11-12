#Requires -Version 7.4.6

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateScript({
        $siteUri = [uri]$_
        if (-not $siteUri.IsAbsoluteUri -or $siteUri.Scheme -ne 'https') {
            throw 'SiteUrl must be an absolute HTTPS SharePoint site URL.'
        }
        $true
    })]
    [string]$SiteUrl,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$ListName,

    [Parameter(Mandatory)]
    [guid]$ClientId,

    [ValidateNotNullOrEmpty()]
    [string[]]$Fields = @('ID', 'Title', 'Created', 'Modified'),

    [ValidateNotNullOrEmpty()]
    [string]$OutputPath = (Join-Path $PSScriptRoot 'SharePointList.csv')
)

$ErrorActionPreference = 'Stop'
$connection = $null

try {
    Import-Module PnP.PowerShell -MinimumVersion 3.0.0 -ErrorAction Stop
}
catch {
    throw "PnP.PowerShell 3.0.0 or later is required. Run: Install-Module PnP.PowerShell -Scope CurrentUser. Details: $($_.Exception.Message)"
}

$outputFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
$outputDirectory = Split-Path -Parent $outputFile
if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
    throw "Output directory does not exist: $outputDirectory"
}

try {
    $connection = Connect-PnPOnline -Url $SiteUrl -ClientId $ClientId.ToString() `
        -Interactive -ReturnConnection -ErrorAction Stop

    $list = Get-PnPList -Identity $ListName -Connection $connection -ErrorAction Stop
    Write-Host "Connected to list: $($list.Title)"

    $itemCount = 0
    Get-PnPListItem -List $list.Id -Fields $Fields -PageSize 500 `
        -Connection $connection -ErrorAction Stop |
        ForEach-Object {
            $item = $_
            $row = [ordered]@{}
            foreach ($field in $Fields) {
                $value = $item.FieldValues[$field]
                $row[$field] = if ($null -eq $value) {
                    ''
                }
                elseif ($value -is [datetime]) {
                    $value.ToString('o')
                }
                elseif ($value -is [string] -or $value -is [ValueType]) {
                    $value
                }
                else {
                    ConvertTo-Json -InputObject $value -Depth 10 -Compress
                }
            }
            $itemCount++
            [pscustomobject]$row
        } |
        Export-Csv -LiteralPath $outputFile -NoTypeInformation -Encoding utf8

    if ($itemCount -eq 0) {
        $emptyRow = [ordered]@{}
        foreach ($field in $Fields) {
            $emptyRow[$field] = ''
        }
        ([pscustomobject]$emptyRow | ConvertTo-Csv -NoTypeInformation)[0] |
            Set-Content -LiteralPath $outputFile -Encoding utf8
    }

    Write-Host "Exported $itemCount item(s) to $outputFile"
}
finally {
    if ($null -ne $connection) {
        try {
            Disconnect-PnPOnline -Connection $connection -ErrorAction Stop
        }
        catch {
            Write-Warning "Could not disconnect the SharePoint session: $($_.Exception.Message)"
        }
    }
}