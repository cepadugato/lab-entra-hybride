# 20-intune-config.ps1 — profil de configuration baseline Windows (idempotent).
. "$PSScriptRoot/lib/graph.ps1"
Import-Module Microsoft.Graph.DeviceManagement

$name = 'Lab - Baseline Windows'
$existing = Get-MgDeviceManagementDeviceConfiguration -All |
    Where-Object { $_.DisplayName -eq $name }
if ($existing) { Write-Host "Déjà présent : $name"; return }

# Profil "device restrictions" léger : verrouillage écran + Defender temps réel.
$body = @{
    "@odata.type"                       = "#microsoft.graph.windows10GeneralConfiguration"
    displayName                         = $name
    description                         = "Durcissement léger de démonstration"
    defenderMonitorFileActivity         = "monitorAllFiles"
    defenderScanType                    = "quick"
    passwordRequired                    = $false
    lockScreenBlockToastNotifications   = $true
}
$c = New-MgDeviceManagementDeviceConfiguration -BodyParameter $body
Write-Host "Créé : $name ($($c.Id))"
