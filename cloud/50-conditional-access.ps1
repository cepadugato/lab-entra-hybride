# 50-conditional-access.ps1 — CA "appareil conforme + MFA" en REPORT-ONLY (idempotent).
# Sécurité : crée/garantit un compte break-glass EXCLU avant toute policy.
. "$PSScriptRoot/lib/graph.ps1"
Import-Module Microsoft.Graph.Identity.SignIns
Import-Module Microsoft.Graph.Users

# 1) Break-glass
$bgUpn = "breakglass@$env:ONMICROSOFT_DOMAIN"
$bg = Get-MgUser -Filter "userPrincipalName eq '$bgUpn'" -ErrorAction SilentlyContinue
if (-not $bg) {
    $pwd = -join ((33..126) | Get-Random -Count 24 | ForEach-Object {[char]$_})
    $bg = New-MgUser -DisplayName "Break Glass" -UserPrincipalName $bgUpn `
        -AccountEnabled -MailNickname "breakglass" `
        -PasswordProfile @{ password = $pwd; forceChangePasswordNextSignIn = $false }
    Write-Warning "Break-glass créé. Mot de passe (À STOCKER HORS-LIGNE) : $pwd"
}

# 2) Policy CA report-only
$name = 'Lab - Require compliant device + MFA (report-only)'
$existing = Get-MgIdentityConditionalAccessPolicy -All |
    Where-Object { $_.DisplayName -eq $name }
if ($existing) { Write-Host "Déjà présent : $name"; return }

$body = @{
    displayName = $name
    state       = "enabledForReportingButNotEnforced"   # report-only
    conditions  = @{
        applications = @{ includeApplications = @("All") }
        users        = @{
            includeUsers = @("All")
            excludeUsers = @($bg.Id)
        }
        clientAppTypes = @("all")
    }
    grantControls = @{
        operator        = "OR"
        builtInControls = @("compliantDevice", "mfa")
    }
}
$p = New-MgIdentityConditionalAccessPolicy -BodyParameter $body
Write-Host "Créé (report-only) : $name ($($p.Id)). Vérifie les exclusions avant de passer 'On'."
