# 40-autopilot.ps1 — profil de déploiement Autopilot user-driven (idempotent).
#
# ⚠ Le segment `windowsAutopilotDeploymentProfiles` n'existe QUE dans Graph *beta* :
#   un GET/POST en v1.0 renvoie « Resource not found for the segment ... » (400).
#   On passe par Invoke-MgGraphRequest (REST beta brut) : robuste aux versions du
#   SDK, aucun module supplémentaire.
# Noms de propriétés (schéma beta moderne) :
#   locale · hardwareHashExtractionEnabled ·
#   outOfBoxExperienceSetting.{privacySettingsHidden,eulaHidden,keyboardSelectionPageSkipped}.
# L'import du hash matériel de LAB-W11-02 (cloud/autopilot/W11-02.csv) se fait à part (RUNBOOK P4).
#
# ⚠⚠ LIMITE CONNUE — ce POST échoue en AUTH APPLICATION (app-only / client_credentials) :
#   il renvoie un `400 BadRequest` opaque du proxy DeviceEnrollmentFE, MÊME avec un payload
#   identique à celui que le portail crée avec succès. L'écriture Autopilot exige un jeton
#   DÉLÉGUÉ (utilisateur Global Admin). Prérequis en plus : l'inscription automatique Windows
#   doit être activée (Intune → Inscription → MDM user scope = Tout), sinon le service
#   d'enrôlement n'est pas provisionné (`windowsAutopilotSettings` = UnknownError).
#   → En pratique, on crée le profil au PORTAIL (ou via un token device-code délégué).
#   Voir docs/NOTES-TECHNIQUES.md §7. Ce script reste comme référence du schéma/payload.
. "$PSScriptRoot/lib/graph.ps1"

$base = "https://graph.microsoft.com/beta/deviceManagement/windowsAutopilotDeploymentProfiles"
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
