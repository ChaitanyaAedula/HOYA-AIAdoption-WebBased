#Requires -Version 5.1
<#
.SYNOPSIS
    Installs the AI First Delivery Copilot Bridge VS Code extension.

.DESCRIPTION
    Copies the extension to VS Code's extensions folder.
    Run this once per machine. No npm install needed — zero dependencies.

.EXAMPLE
    .\install-bridge.ps1
    .\install-bridge.ps1 -Port 3132   # use a different port if 3131 is taken
#>
param(
    [int]$Port = 3131
)

$ErrorActionPreference = "Stop"

$scriptDir  = $PSScriptRoot
$targetDir  = "$env:USERPROFILE\.vscode\extensions\ai-first-delivery-copilot-bridge-0.1.0"

Write-Host "Installing AI First Delivery Copilot Bridge..." -ForegroundColor Cyan

# If a custom port was requested, patch extension.js in a temp copy
$sourceDir = $scriptDir
if ($Port -ne 3131) {
    $tempDir = Join-Path $env:TEMP "ai-first-bridge-install"
    if (Test-Path $tempDir) { Remove-Item -Recurse -Force $tempDir }
    Copy-Item -Recurse $scriptDir $tempDir
    $extJs = Join-Path $tempDir "extension.js"
    (Get-Content $extJs -Raw) -replace "const PORT = 3131", "const PORT = $Port" |
        Set-Content $extJs -Encoding utf8
    $sourceDir = $tempDir
    Write-Host "  Using port $Port (patched extension.js)" -ForegroundColor Yellow
}

# Copy to VS Code extensions folder
if (Test-Path $targetDir) {
    Write-Host "  Removing old version at $targetDir"
    Remove-Item -Recurse -Force $targetDir
}
Copy-Item -Recurse -Force $sourceDir $targetDir
Write-Host "  Copied to $targetDir" -ForegroundColor Green

Write-Host ""
Write-Host "Done. Next steps:" -ForegroundColor Cyan
Write-Host "  1. Restart VS Code (or run 'Reload Window' from the Command Palette)"
Write-Host '  2. Check the VS Code status bar for "$(copilot) AI Bridge [OK]"'
Write-Host "  3. Verify: curl http://127.0.0.1:$Port/health"
if ($Port -ne 3131) {
    Write-Host ""
    Write-Host "  Set this in AIFirstDeliveryApp/.env:" -ForegroundColor Yellow
    Write-Host "    COPILOT_BRIDGE_URL=http://127.0.0.1:$Port"
}