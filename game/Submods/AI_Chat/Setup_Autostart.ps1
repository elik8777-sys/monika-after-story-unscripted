param(
    [string]$GameDir = "",
    [switch]$Enable,
    [switch]$Disable,
    [switch]$Remove
)
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$compPs1 = Join-Path $scriptDir 'Monika_Companion.ps1'
if (-not $GameDir) {
    $GameDir = Split-Path -Parent (Split-Path -Parent $scriptDir)
}
$GameDir = $GameDir.Trim().Trim('"').TrimEnd('\', '/')
$startupDir = [Environment]::GetFolderPath('Startup')
$vbsPath = Join-Path $startupDir 'Monika_Companion_AltV.vbs'

if ($Disable -or $Remove) {
    if (Test-Path $vbsPath) {
        Remove-Item $vbsPath -Force
        Write-Host '[OK] Background autostart disabled (removed from Windows Startup).'
    } else {
        Write-Host '[INFO] Background autostart is already disabled.'
    }
    exit 0
}

if (-not (Test-Path $compPs1)) {
    Write-Host '[ERROR] Could not find:' $compPs1
    exit 1
}

$safePs = $compPs1.Replace('"', '""')
$safeGd = $GameDir.Replace('"', '""')
$lines = @(
    'Set sh = CreateObject("WScript.Shell")',
    'psExe = sh.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")',
    ('cmd = """" & psExe & """ -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File """ & "' + $safePs + '" & """ -GameDir """ & "' + $safeGd + '" & """ -StartHidden"'),
    'sh.Run cmd, 0, False'
)
$content = ($lines -join "`r`n") + "`r`n"
[System.IO.File]::WriteAllText($vbsPath, $content, (New-Object System.Text.UnicodeEncoding($false, $true)))
Write-Host '[OK] Background autostart enabled:' $vbsPath
Write-Host 'After booting Windows, just press Alt+V anytime to summon Monika!'
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path $psExe)) { $psExe = 'powershell.exe' }
Start-Process -FilePath $psExe -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-STA','-File',$compPs1,'-GameDir',$GameDir,'-StartHidden') -WindowStyle Hidden
Write-Host '[OK] Background listener started right now — press Alt+V to test it!'
