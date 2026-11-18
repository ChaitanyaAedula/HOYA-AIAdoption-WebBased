
$adoSettingsPath = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\config\ado-settings.psd1'))
$adoSettings = Import-PowerShellDataFile -LiteralPath $adoSettingsPath
$Organization = $adoSettings.Organization
$Project = $adoSettings.Project

Import-Module Az.Accounts -ErrorAction Stop

if (-not (Get-AzContext)) {
    Connect-AzAccount -ErrorAction Stop | Out-Null
}

$AdoAccessToken = Get-AzAccessToken `
    -ResourceUrl "https://app.vssps.visualstudio.com" `
    -ErrorAction Stop

$TokenValue = $AdoAccessToken.Token

if ($TokenValue -is [System.Security.SecureString]) {
    $TokenPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR(
        $TokenValue
    )

    try {
        $TokenValue = [Runtime.InteropServices.Marshal]::PtrToStringBSTR(
            $TokenPointer
        )
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($TokenPointer)
    }
}

if ([string]::IsNullOrWhiteSpace([string]$TokenValue)) {
    throw "Unable to acquire an Azure DevOps access token."
}

$Headers = @{
    Authorization = "Bearer $TokenValue"
    Accept        = "application/json"
}
