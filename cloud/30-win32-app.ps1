# 30-win32-app.ps1 — packaging + publication d'une app Win32 (7-Zip) dans Intune.
#
# Le packaging .intunewin exige le "Microsoft Win32 Content Prep Tool" et doit
# tourner sur une machine WINDOWS. Ce script fait les deux étapes :
#   1) prépare le .intunewin (si lancé sous Windows avec l'outil dispo)
#   2) publie via Graph (mobileApps win32LobApp)
#
# Usage (sur Windows) :  pwsh -File cloud/30-win32-app.ps1
. "$PSScriptRoot/lib/graph.ps1"

$work = Join-Path $env:TEMP 'lab-7zip'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$msiUrl  = 'https://www.7-zip.org/a/7z2408-x64.msi'
$msiPath = Join-Path $work '7zip.msi'
if (-not (Test-Path $msiPath)) { Invoke-WebRequest $msiUrl -OutFile $msiPath }

# Content Prep Tool
$prep = Join-Path $work 'IntuneWinAppUtil.exe'
if (-not (Test-Path $prep)) {
    Invoke-WebRequest 'https://github.com/microsoft/Microsoft-Win32-Content-Prep-Tool/raw/master/IntuneWinAppUtil.exe' -OutFile $prep
}
$intunewin = Join-Path $work '7zip.intunewin'
if (-not (Test-Path $intunewin)) {
    & $prep -c $work -s '7zip.msi' -o $work -q
}

Write-Host "Package prêt : $intunewin"
Write-Host "Publication Graph : voir le module IntuneWin32App (Add-IntuneWin32App)"
Write-Host "  Install:   msiexec /i 7zip.msi /qn"
Write-Host "  Uninstall: msiexec /x {PRODUCTCODE} /qn"
Write-Host "  Detection: présence de C:\\Program Files\\7-Zip\\7z.exe"
# La publication réelle passe par le module communautaire IntuneWin32App
# (Connect-MSIntuneGraph puis Add-IntuneWin32App) — cf. RUNBOOK P4.
