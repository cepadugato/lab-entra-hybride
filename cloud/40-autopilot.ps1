# 40-autopilot.ps1 — profil de déploiement Autopilot user-driven (idempotent).
#
# ⚠ Le SDK Microsoft.Graph v1.0 n'expose PAS de cmdlet pour les profils Autopilot
#   (New-MgDeviceManagementWindowsAutopilotDeploymentProfile n'existe pas en v1.0 ;
#   il faudrait le module Beta). On passe donc par Invoke-MgGraphRequest (REST v1.0
#   brut) : robuste aux versions du SDK, aucun module supplémentaire.
# Noms de propriétés = ceux du $metadata v1.0 (vérifiés), DIFFÉRENTS du beta :
#   locale (pas language) · hardwareHashExtractionEnabled (pas extractHardwareHash) ·
#   outOfBoxExperienceSetting.{privacySettingsHidden,eulaHidden,keyboardSelectionPageSkipped}.
# L'import du hash matériel de LAB-W11-02 (cloud/autopilot/W11-02.csv) se fait à part (RUNBOOK P4).
. "$PSScriptRoot/lib/graph.ps1"

$base = "https://graph.microsoft.com/v1.0/deviceManagement/windowsAutopilotDeploymentProfiles"
$name = 'Lab - Autopilot user-driven'

$existing = (Invoke-MgGraphRequest -Method GET -Uri $base).value |
    Where-Object { $_.displayName -eq $name }
if ($existing) { Write-Host "Déjà présent : $name"; return }

$body = @{
    "@odata.type"                 = "#microsoft.graph.azureADWindowsAutopilotDeploymentProfile"
    displayName                   = $name
    description                   = "OOBE user-driven, Entra join"
    locale                        = "fr-FR"
    deviceNameTemplate            = "LAB-%RAND:4%"
    deviceType                    = "windowsPc"
    hardwareHashExtractionEnabled = $true
    outOfBoxExperienceSetting     = @{
        deviceUsageType              = "singleUser"
        privacySettingsHidden        = $true
        eulaHidden                   = $true
        userType                     = "standard"
        keyboardSelectionPageSkipped = $true
    }
}
$p = Invoke-MgGraphRequest -Method POST -Uri $base -Body $body
Write-Host "Créé : $name ($($p.id)). Import du hash W11-02 -> RUNBOOK P4."
