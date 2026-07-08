# graph.ps1 — auth app-only à Microsoft Graph depuis secrets/lab.env.
# Sourcé par les autres scripts :  . ./cloud/lib/graph.ps1
$ErrorActionPreference = 'Stop'
foreach ($k in 'TENANT_ID', 'GRAPH_CLIENT_ID', 'GRAPH_CLIENT_SECRET') {
    if (-not (Test-Path "Env:$k") -or [string]::IsNullOrWhiteSpace((Get-Item "Env:$k").Value)) {
        throw "Variable d'env manquante : $k (fais 'source secrets/lab.env')"
    }
}
if (-not (Get-Module -ListAvailable Microsoft.Graph.Authentication)) {
    Write-Host "Installation du module Microsoft.Graph (CurrentUser)..."
    Install-Module Microsoft.Graph -Scope CurrentUser -Force -AllowClobber
}
Import-Module Microsoft.Graph.Authentication
$sec  = ConvertTo-SecureString $env:GRAPH_CLIENT_SECRET -AsPlainText -Force
$cred = [System.Management.Automation.PSCredential]::new($env:GRAPH_CLIENT_ID, $sec)
Connect-MgGraph -TenantId $env:TENANT_ID -ClientSecretCredential $cred -NoWelcome
Write-Host "Connected to Graph tenant $env:TENANT_ID"
