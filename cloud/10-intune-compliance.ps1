# 10-intune-compliance.ps1 — politique de conformité Windows (idempotente).
. "$PSScriptRoot/lib/graph.ps1"
Import-Module Microsoft.Graph.DeviceManagement

$name = 'Lab - Conformité Windows'
$existing = Get-MgDeviceManagementDeviceCompliancePolicy -All |
    Where-Object { $_.DisplayName -eq $name }
if ($existing) { Write-Host "Déjà présent : $name"; return }

$body = @{
    "@odata.type"          = "#microsoft.graph.windows10CompliancePolicy"
    displayName            = $name
    description            = "BitLocker + Defender + version OS mini"
    bitLockerEnabled       = $true       # vTPM 2.0 présent -> BitLocker réellement exigible
    secureBootEnabled      = $false      # firmware Secure-Boot-CAPABLE mais en mode Setup
                                         # (clés non enrôlées) -> Windows ne le voit pas ACTIF.
                                         # Passe à $true seulement après enrôlement de clés 2023.
    defenderEnabled        = $true
    rtpEnabled             = $true
    osMinimumVersion       = "10.0.22000"
    passwordRequired       = $false
    scheduledActionsForRule = @(@{
        ruleName = "PasswordRequired"
        scheduledActionConfigurations = @(@{
            actionType = "block"; gracePeriodHours = 24
        })
    })
}
$p = New-MgDeviceManagementDeviceCompliancePolicy -BodyParameter $body
Write-Host "Créé : $name ($($p.Id))"
