# CHECKS — validation par phase

Chaque phase n'est « faite » que si son check passe. Source `secrets/lab.env` d'abord.

| Phase | Ce qu'on valide | Commande de vérif | Attendu |
|---|---|---|---|
| **P0** | Tenant + app reg Graph OK | `pwsh -File cloud/lib/graph.ps1` | `Connected to Graph tenant …` |
| **P1** | 4 VMs joignables WinRM | `for i in 40 41 42 43; do nc -z -w2 192.168.100.$i 5985 && echo .$i OK; done` | 4× `OK` |
| **P1** | Ansible parle aux VMs | `ansible windows -m ansible.windows.win_ping` | 4 hôtes `pong` |
| **P2** | Forêt promue + suffixe UPN | `ansible LAB-DC1 -m ansible.windows.win_shell -a '(Get-ADDomain).DNSRoot; (Get-ADForest).UPNSuffixes'` | `entra-lab.local` + onmicrosoft |
| **P2** | OUs/users créés | `ansible LAB-DC1 -m ansible.windows.win_shell -a 'Get-ADUser -Filter * -SearchBase "OU=Users,OU=Corp,DC=entra-lab,DC=local" | measure'` | count > 0 |
| **P2** | AADC + W11-01 joints | `ansible aadconnect,LAB-W11-01 -m ansible.windows.win_shell -a '(gcim Win32_ComputerSystem).Domain'` | `entra-lab.local` |
| **P3** | Entra Connect installé | `ansible LAB-AADC -m ansible.windows.win_shell -a 'Get-Package *Connect* | ft Name,Version'` | paquet présent |
| **P3** | Users synchronisés | Portail Entra → Utilisateurs ; ou `Get-MgUser` filtré | users on-prem visibles |
| **P3** | W11-01 hybrid joined | sur W11-01 : `dsregcmd /status` | `AzureAdJoined: YES` + `DomainJoined: YES` |
| **P4** | W11-01 enrolled+compliant | Intune portal / `Get-MgDeviceManagementManagedDevice` | *enrolled* + *compliant* |
| **P4** | App Win32 déployée | Intune → Apps → 7-Zip | *Installed* sur W11-01 |
| **P4** | Autopilot W11-02 | reset W11-02 → OOBE | écran Autopilot du tenant |
| **P5** | Conditional Access | test connexion appareil non conforme | bloqué (après passage report-only→on) |
| **P5** | PIM | élévation d'un rôle admin | activation JIT OK |
| **P6** | MDE onboarding | Defender portal → Devices | W11-01 *onboarded* |
| **P6** | MDI capteur | Defender portal → Identities | capteur DC1 *healthy* |
| **P7** | Global | toutes les lignes ci-dessus vertes | — |
