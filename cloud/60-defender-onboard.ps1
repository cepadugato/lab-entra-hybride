# 60-defender-onboard.ps1 — profil d'onboarding Defender for Endpoint (EDR) via Intune.
# Prérequis : le connecteur Intune<->Defender est activé côté portail (RUNBOOK P6).
. "$PSScriptRoot/lib/graph.ps1"
Import-Module Microsoft.Graph.DeviceManagement

$name = 'Lab - MDE onboarding (EDR)'
$existing = Get-MgDeviceManagementDeviceConfiguration -All |
    Where-Object { $_.DisplayName -eq $name }
if ($existing) { Write-Host "Déjà présent : $name"; return }

# Le blob d'onboarding provient du portail Defender (Settings > Endpoints >
# Onboarding). En connecteur Intune activé, Intune le récupère automatiquement
# pour ce type de profil EDR.
$body = @{
    "@odata.type" = "#microsoft.graph.windows10EndpointProtectionConfiguration"
    displayName   = $name
    description   = "Onboarding EDR (Defender for Endpoint)"
}
$c = New-MgDeviceManagementDeviceConfiguration -BodyParameter $body
Write-Host "Créé : $name ($($c.Id))."
Write-Host "Note : le capteur Defender for Identity (MDI) sur LAB-DC1 s'installe à la main (RUNBOOK P6)."
