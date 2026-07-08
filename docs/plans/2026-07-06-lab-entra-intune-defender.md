# Lab Entra ID / Intune / Defender — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. This is **infrastructure automation** — "tests" are concrete verification commands (WinRM reachable, DC promoted, sync healthy), not unit tests.

**Goal:** Stand up a realistic hybrid Entra ID / Intune / Defender lab — an on-prem AD (4 KVM VMs) synced to a real M365 Developer E5 tenant, with Intune, Autopilot and Defender end-to-end.

**Architecture:** On-prem half is 100% local (libvirt + Ansible over WinRM): unattended Windows installs → AD DS → Entra Connect. Cloud half (Entra/Intune/Autopilot/Defender) is driven by idempotent PowerShell 7 + Microsoft.Graph scripts, because Ansible has no first-class modules for it. A runbook covers the irreducibly-interactive steps (tenant creation, Entra Connect first sync config, Autopilot hash import, Defender portal).

**Tech Stack:** libvirt/KVM (virt-install), Ansible core 2.16 (`ansible.windows`, `community.windows`, `microsoft.ad`, `community.libvirt`), Windows Server 2022 + Windows 11 25H2 (eval ISO), PowerShell 7 + Microsoft.Graph + WindowsAutopilotIntune.

## Global Constraints

- Host storage conventions: VM disks in `/mnt/6D33430F1C940A7B/VM`, ISOs from `/mnt/6D33430F1C940A7B/ISO`; **never** the home dir.
- `qemu-img` = `/usr/bin/qemu-img` (the `$PATH` one is the Android SDK's — wrong).
- `virt-install --machine pc` (i440fx); disks `bus=virtio`; mount `virtio-win.iso` at install.
- Network: libvirt `NAT` (bridge `virbr0`, gw `192.168.100.1`, DHCP `.128–.254`). Windows VMs use **static IPs** outside DHCP and outside reservations (`.8/.10/.20/.50/.60`).
- IP plan: `LAB-DC1` .40, `LAB-AADC` .41, `LAB-W11-01` .42, `LAB-W11-02` .43. DNS of domain machines → .40; DC forwards to .1.
- AD forest: `entra-lab.local` (variable `ad_domain`). UPN suffix alt = `<tenant>.onmicrosoft.com`.
- ISOs (exact filenames):
  - WS2022 eval FR: `SERVER_EVAL_x64FRE_fr-fr.iso`
  - Win11 25H2 eval FR: `26200.6584.250915-1905.25h2_ge_release_svc_refresh_CLIENTENTERPRISEEVAL_OEMRET_x64FRE_fr-fr.iso`
  - Drivers: `virtio-win.iso`
- Secrets live only in `secrets/lab.env` (gitignored). Lab passwords in clear are acceptable (throwaway lab); never commit them.
- Project root: `/mnt/6D33430F1C940A7B/Documents/claude/lab-entra-hybride/` (own git repo).

---

## File Structure

```
lab-entra-hybride/
├── README.md                     # overview + quickstart
├── CLAUDE.md                     # project conventions/invariants/gotchas
├── ansible.cfg                   # WinRM defaults, inventory path
├── inventory/hosts.yml           # 4 Windows hosts (WinRM), plus localhost for virt
├── group_vars/
│   ├── all.yml                   # ad_domain, tenant, IP plan, paths
│   └── windows.yml               # WinRM connection vars (vault-ref to secrets)
├── secrets/
│   └── lab.env.example           # template; real lab.env is gitignored
├── autounattend/
│   ├── ws2022.xml.j2             # unattended WS2022 (admin, WinRM, static IP)
│   ├── win11.xml.j2              # unattended Win11 (admin, WinRM, static IP)
│   └── build-unattend-iso.sh     # render j2 → autounattend.xml → ISO
├── scripts/
│   ├── make-vm.sh                # virt-install wrapper (one VM)
│   ├── build-all-vms.sh          # builds the 4 VMs
│   └── teardown.sh               # destroy/undefine + remove disks
├── playbooks/
│   ├── 10-vms.yml                # define/boot VMs, wait for WinRM
│   ├── 20-dc.yml                 # promote DC, DNS, OUs, users, GPO, UPN suffix
│   ├── 22-adcs.yml               # ADCS Enterprise Root CA + templates + auto-enroll GPO + LDAPS
│   ├── 25-domain-join.yml        # join AADC + W11-01
│   └── 30-aadconnect.yml         # install Entra Connect binary (config = runbook)
├── cloud/
│   ├── lib/graph.ps1             # Connect-MgGraph app-auth helper
│   ├── 10-intune-compliance.ps1
│   ├── 20-intune-config.ps1
│   ├── 30-win32-app.ps1
│   ├── 40-autopilot.ps1
│   ├── 50-conditional-access.ps1
│   └── 60-defender-onboard.ps1
└── docs/
    ├── RUNBOOK.md                # tenant, Entra Connect config, Autopilot, Defender
    ├── CHECKS.md                 # per-phase validation
    ├── specs/                    # the design spec
    └── plans/                    # this file
```

---

## Task 0: Project scaffolding

**Files:**
- Create: `README.md`, `CLAUDE.md`, `ansible.cfg`, `inventory/hosts.yml`, `group_vars/all.yml`, `group_vars/windows.yml`, `secrets/lab.env.example`, `docs/CHECKS.md`, `docs/RUNBOOK.md`

**Interfaces:**
- Produces: `group_vars/all.yml` vars consumed by every playbook (`ad_domain`, `ad_netbios`, `vm_ip.*`, `iso_dir`, `vm_dir`, `virtio_iso`, `dsrm_password`, `local_admin_password`); `secrets/lab.env` keys consumed by `cloud/lib/graph.ps1` (`TENANT_ID`, `GRAPH_CLIENT_ID`, `GRAPH_CLIENT_SECRET`, `ONMICROSOFT_DOMAIN`).

- [ ] **Step 1: Write `ansible.cfg`**

```ini
[defaults]
inventory = inventory/hosts.yml
host_key_checking = False
stdout_callback = yaml
retry_files_enabled = False
interpreter_python = auto_silent

[inventory]
enable_plugins = yaml
```

- [ ] **Step 2: Write `group_vars/all.yml`**

```yaml
---
# Domaine AD on-prem
ad_domain: "entra-lab.local"
ad_netbios: "ENTRALAB"
forest_level: "WinThreshold"     # WS2016+

# Tenant cloud (rempli après P0 ; miroir de secrets/lab.env)
onmicrosoft_domain: "CHANGEME.onmicrosoft.com"

# Plan d'adressage (NAT 192.168.100.0/24, statiques)
vm_gateway: "192.168.100.1"
vm_netmask: "255.255.255.0"
vm_prefix: 24
vm_ip:
  dc1:    "192.168.100.40"
  aadc:   "192.168.100.41"
  w11_01: "192.168.100.42"
  w11_02: "192.168.100.43"
vm_mac:
  dc1:    "52:54:00:e5:40:01"
  aadc:   "52:54:00:e5:41:01"
  w11_01: "52:54:00:e5:42:01"
  w11_02: "52:54:00:e5:43:01"

# Chemins hôte
iso_dir: "/mnt/6D33430F1C940A7B/ISO"
vm_dir:  "/mnt/6D33430F1C940A7B/VM"
virtio_iso: "virtio-win.iso"
iso_ws2022: "SERVER_EVAL_x64FRE_fr-fr.iso"
iso_win11:  "26200.6584.250915-1905.25h2_ge_release_svc_refresh_CLIENTENTERPRISEEVAL_OEMRET_x64FRE_fr-fr.iso"

# Options
enable_adcs: true                # PKI (ADCS Root CA) sur DC1 — intégré (playbooks/22-adcs.yml)
enable_scep_ndes: false          # stretch SCEP/NDES + Intune Cert Connector (runbook only)
```

- [ ] **Step 3: Write `group_vars/windows.yml`** (WinRM connection; passwords sourced from env at runtime, not committed)

```yaml
---
ansible_connection: winrm
ansible_port: 5985
ansible_winrm_transport: ntlm
ansible_winrm_server_cert_validation: ignore
ansible_user: "Administrateur"
# Mot de passe injecté au runtime : ANSIBLE var via --extra-vars ou env.
ansible_password: "{{ lookup('env','LAB_ADMIN_PASSWORD') }}"
```

- [ ] **Step 4: Write `inventory/hosts.yml`**

```yaml
all:
  children:
    domain_controllers:
      hosts:
        LAB-DC1:
          ansible_host: 192.168.100.40
    aadconnect:
      hosts:
        LAB-AADC:
          ansible_host: 192.168.100.41
    clients:
      hosts:
        LAB-W11-01:
          ansible_host: 192.168.100.42
        LAB-W11-02:
          ansible_host: 192.168.100.43
    windows:
      children:
        domain_controllers:
        aadconnect:
        clients:
```

- [ ] **Step 5: Write `secrets/lab.env.example`**

```bash
# Copie vers secrets/lab.env (gitignoré) et remplis après P0.
export LAB_ADMIN_PASSWORD='ChangeMe-Lab!2026'      # admin local Windows (autounattend)
export LAB_DSRM_PASSWORD='ChangeMe-DSRM!2026'      # DSRM du DC
# Cloud (app registration Graph créée en P0)
export TENANT_ID=''
export GRAPH_CLIENT_ID=''
export GRAPH_CLIENT_SECRET=''
export ONMICROSOFT_DOMAIN=''                        # ex: entralab1234.onmicrosoft.com
```

- [ ] **Step 6: Write `README.md`** (quickstart: source secrets, build VMs, run playbooks, then RUNBOOK for cloud). Include the phase table from the spec.

- [ ] **Step 7: Write `CLAUDE.md`** (conventions: paths, qemu-img gotcha, static IP rationale, on-prem/cloud split, "secrets never committed", teardown).

- [ ] **Step 8: Write `docs/CHECKS.md`** with the P0–P7 verification table from the spec (one runnable check per phase).

- [ ] **Step 9: Write `docs/RUNBOOK.md`** stub with the manual sections (filled in later tasks): P0 tenant, P3 Entra Connect config, P4 Autopilot hash, P6 Defender portal.

- [ ] **Step 10: Verify + commit**

Run: `cd lab-entra-hybride && ls README.md CLAUDE.md ansible.cfg inventory/hosts.yml group_vars/all.yml`
Expected: all listed, no error.
```bash
git add -A && git commit -m "scaffold(lab): project layout, ansible config, inventory, group_vars, docs stubs"
```

---

## Task 1: Unattended install media (autounattend)

**Files:**
- Create: `autounattend/ws2022.xml.j2`, `autounattend/win11.xml.j2`, `autounattend/build-unattend-iso.sh`

**Interfaces:**
- Consumes: `group_vars/all.yml` (IPs, passwords via env).
- Produces: per-VM ISO `<vm_dir>/<name>-unattend.iso` containing `autounattend.xml`, consumed by `scripts/make-vm.sh`. The unattend enables WinRM (5985/NTLM), sets Administrator password = `LAB_ADMIN_PASSWORD`, sets hostname + static IP + DNS.

- [ ] **Step 1: Write `autounattend/ws2022.xml.j2`**

Key requirements the XML must satisfy (render via Jinja with vars `hostname`, `ip`, `prefix`, `gateway`, `dns`, `admin_password`, `image_name`):
- `<DiskConfiguration>` wipe disk 0, single partition, UEFI or BIOS matching `--machine pc` (BIOS/MBR).
- `<ImageInstall>` select `Windows Server 2022 SERVERDATACENTER` (or the eval's `Windows Server 2022 Standard Evaluation (Desktop Experience)` — image name passed in).
- `<UserAccounts>` set built-in Administrator password.
- `oobeSystem` `AutoLogon` once + `FirstLogonCommands` that:
  - set hostname, static IPv4 (`netsh interface ip set address`), DNS,
  - enable WinRM: `winrm quickconfig -q; winrm set winrm/config/service/Auth @{Basic="false"}; winrm set winrm/config/service @{AllowUnencrypted="true"}; Enable-PSRemoting -Force`,
  - open firewall 5985, set network profile Private.
- `<HideEULAPage>`, `<SkipMachineOOBE>`, locale `fr-FR`, keyboard `040c:0000040c`.

(Full XML written verbatim in the file; ~150 lines. The FirstLogonCommands block is the load-bearing part — it is what makes Ansible able to connect.)

- [ ] **Step 2: Write `autounattend/win11.xml.j2`**

Same structure, adapted for Win11 25H2:
- Image `Windows 11 Enterprise Evaluation`.
- **Bypass hardware checks** (RunSynchronous `reg add HKLM\SYSTEM\Setup\LabConfig BypassTPMCheck/BypassSecureBootCheck/BypassRAMCheck = 1`) so it installs under KVM `--machine pc`.
- Create local admin, skip MSA/OOBE (`BypassNRO`), same WinRM enablement.
- `LAB-W11-02` uses the same template (cloud-only): identical unattend, only hostname/IP differ.

- [ ] **Step 3: Write `autounattend/build-unattend-iso.sh`**

```bash
#!/usr/bin/env bash
# Usage: build-unattend-iso.sh <template.j2> <out.iso> KEY=VAL ...
set -euo pipefail
TPL="$1"; OUT="$2"; shift 2
work="$(mktemp -d)"
# rend le template avec les KEY=VAL passés (via python, pas de dep ansible)
python3 - "$TPL" "$work/autounattend.xml" "$@" <<'PY'
import sys, re
tpl, out, *kvs = sys.argv[1:]
ctx = dict(kv.split('=',1) for kv in kvs)
s = open(tpl, encoding='utf-8').read()
for k,v in ctx.items():
    s = s.replace('{{ '+k+' }}', v).replace('{{'+k+'}}', v)
open(out,'w',encoding='utf-8').write(s)
PY
genisoimage -quiet -o "$OUT" -J -r -V UNATTEND "$work"
rm -rf "$work"
echo "wrote $OUT"
```

- [ ] **Step 4: Verify template renders**

Run:
```bash
cd lab-entra-hybride && bash autounattend/build-unattend-iso.sh autounattend/ws2022.xml.j2 /tmp/t.iso \
  hostname=LAB-DC1 ip=192.168.100.40 prefix=24 gateway=192.168.100.1 dns=127.0.0.1 \
  admin_password=Test123 image_name='Windows Server 2022 Standard Evaluation (Desktop Experience)'
isoinfo -i /tmp/t.iso -l | grep -i autounattend
```
Expected: ISO built, `AUTOUNATTEND.XML` listed. Then `rm /tmp/t.iso`.

- [ ] **Step 5: Commit**
```bash
git add autounattend/ && git commit -m "feat(lab): unattended install media for WS2022 + Win11 (WinRM-enabled)"
```

---

## Task 2: VM build wrapper (virt-install)

**Files:**
- Create: `scripts/make-vm.sh`, `scripts/build-all-vms.sh`, `scripts/teardown.sh`

**Interfaces:**
- Consumes: autounattend ISOs from Task 1; `group_vars/all.yml` values (passed as args/env).
- Produces: 4 defined+running libvirt domains `LAB-DC1/AADC/W11-01/W11-02` with fixed MACs; disks `<vm_dir>/<name>.qcow2`.

- [ ] **Step 1: Write `scripts/make-vm.sh`**

```bash
#!/usr/bin/env bash
# make-vm.sh <name> <os_iso> <ram_mb> <disk_gb> <mac> <unattend_iso>
set -euo pipefail
NAME="$1"; OSISO="$2"; RAM="$3"; DISK="$4"; MAC="$5"; UNATT="$6"
VM=/mnt/6D33430F1C940A7B/VM; ISO=/mnt/6D33430F1C940A7B/ISO
/usr/bin/qemu-img create -f qcow2 "$VM/$NAME.qcow2" "${DISK}G"
virt-install --name "$NAME" --memory "$RAM" --vcpus 2 \
  --cpu host-passthrough --machine pc \
  --disk path="$VM/$NAME.qcow2",bus=virtio,format=qcow2 \
  --disk path="$ISO/$OSISO",device=cdrom,boot.order=1 \
  --disk path="$UNATT",device=cdrom \
  --disk path="$ISO/virtio-win.iso",device=cdrom \
  --network network=NAT,model=virtio,mac="$MAC" \
  --os-variant win2k22 --graphics vnc,listen=127.0.0.1 \
  --noautoconsole --boot uefi=off,hd,cdrom
echo "started $NAME (VNC on 127.0.0.1)"
```
Notes: Win11 uses `--os-variant win11`; caller passes it. `boot.order=1` on the OS ISO so the unattended installer runs; after install the disk is bootable.

- [ ] **Step 2: Write `scripts/build-all-vms.sh`** — renders the 4 unattend ISOs (calls `build-unattend-iso.sh`) then calls `make-vm.sh` for each with the right image name / os-variant / RAM (DC 4096, AADC 6144, clients 4096). Sources `secrets/lab.env` for `LAB_ADMIN_PASSWORD`.

- [ ] **Step 3: Write `scripts/teardown.sh`**

```bash
#!/usr/bin/env bash
set -euo pipefail
for n in LAB-DC1 LAB-AADC LAB-W11-01 LAB-W11-02; do
  virsh destroy "$n" 2>/dev/null || true
  virsh undefine "$n" --remove-all-storage --nvram 2>/dev/null || true
done
rm -f /mnt/6D33430F1C940A7B/VM/LAB-*-unattend.iso
echo "torn down"
```

- [ ] **Step 4: Build the VMs**

Run: `source secrets/lab.env && bash scripts/build-all-vms.sh`
Expected: 4 domains created; `virsh list --all | grep LAB-` shows them running. Windows unattended install proceeds (15–40 min each, parallel).

- [ ] **Step 5: Verify WinRM comes up**

Run (after installs settle):
```bash
for ip in 40 41 42 43; do nc -z -w2 192.168.100.$ip 5985 && echo ".$ip WinRM OK" || echo ".$ip not yet"; done
```
Expected: eventually all 4 report `WinRM OK`.

- [ ] **Step 6: Commit**
```bash
git add scripts/ && git commit -m "feat(lab): virt-install wrappers + teardown; build 4 VMs on NAT"
```

---

## Task 3: Ansible reachability (10-vms.yml)

**Files:**
- Create: `playbooks/10-vms.yml`

**Interfaces:**
- Consumes: inventory + `group_vars/windows.yml` (WinRM). `LAB_ADMIN_PASSWORD` in env.
- Produces: proof all 4 hosts answer `win_ping`; sets each hostname/IP if the unattend didn't (idempotent safety net).

- [ ] **Step 1: Write `playbooks/10-vms.yml`**

```yaml
---
- name: Verify WinRM reachability and base identity
  hosts: windows
  gather_facts: false
  tasks:
    - name: Ping over WinRM
      ansible.windows.win_ping:
    - name: Assert hostname
      ansible.windows.win_shell: hostname
      register: hn
      changed_when: false
    - name: Show
      ansible.builtin.debug:
        msg: "{{ inventory_hostname }} -> {{ hn.stdout | trim }}"
```

- [ ] **Step 2: Install required collections**

Run: `ansible-galaxy collection install ansible.windows community.windows microsoft.ad`
Expected: installed (or already present).

- [ ] **Step 3: Run**

Run: `source secrets/lab.env && LAB_ADMIN_PASSWORD="$LAB_ADMIN_PASSWORD" ansible-playbook playbooks/10-vms.yml`
Expected: 4 hosts `ok`, each debug line shows matching hostname.

- [ ] **Step 4: Commit**
```bash
git add playbooks/10-vms.yml && git commit -m "feat(lab): WinRM reachability playbook"
```

---

## Task 4: Domain controller (20-dc.yml)

**Files:**
- Create: `playbooks/20-dc.yml`

**Interfaces:**
- Consumes: `ad_domain`, `ad_netbios`, `forest_level`, `dsrm_password` (env), `onmicrosoft_domain`.
- Produces: promoted forest on `LAB-DC1`; OUs `OU=Corp` with `Users/Groups/Servers/Workstations/T0`; sample users+groups; UPN suffix added; GPO for MDM auto-enroll linked; DC is DNS with forwarder to `.1`. Later tasks rely on `LAB-DC1` resolving `<onmicrosoft>` externally and hosting the domain `entra-lab.local`.

- [ ] **Step 1: Write `playbooks/20-dc.yml`** using `microsoft.ad.domain` (promote + reboot), then `microsoft.ad.ou`, `microsoft.ad.user`, `microsoft.ad.group`; `ansible.windows.win_dns_client`/`win_shell` for DNS forwarder; `win_shell` `Set-ADForest -UPNSuffixes @{add=...}`; `win_shell` to create + link the MDM auto-enroll GPO registry (`HKLM\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\MDM AutoEnrollMDM=1` via GPO). Complete tasks written verbatim in the file.

Load-bearing snippets:
```yaml
    - name: Promote first DC
      microsoft.ad.domain:
        dns_domain_name: "{{ ad_domain }}"
        domain_netbios_name: "{{ ad_netbios }}"
        safe_mode_password: "{{ lookup('env','LAB_DSRM_PASSWORD') }}"
        forest_mode: "{{ forest_level }}"
        domain_mode: "{{ forest_level }}"
      register: dc
    - name: Reboot after promotion
      ansible.windows.win_reboot:
      when: dc.reboot_required
```
```yaml
    - name: Add UPN suffix matching the tenant
      ansible.windows.win_shell: >
        Set-ADForest -Identity {{ ad_domain }}
        -UPNSuffixes @{add="{{ onmicrosoft_domain }}"}
      changed_when: false
```

- [ ] **Step 2: Run**

Run: `source secrets/lab.env && ansible-playbook playbooks/20-dc.yml`
Expected: promotion + reboot; subsequent tasks `ok`/`changed`.

- [ ] **Step 3: Verify**

Run: `ansible LAB-DC1 -m ansible.windows.win_shell -a 'Get-ADDomain | ft Name,DNSRoot; (Get-ADForest).UPNSuffixes'`
Expected: `entra-lab.local` and the onmicrosoft suffix listed.

- [ ] **Step 4: Commit**
```bash
git add playbooks/20-dc.yml && git commit -m "feat(lab): promote DC, OUs, users, UPN suffix, MDM auto-enroll GPO"
```

---

## Task 4bis: PKI — ADCS (22-adcs.yml)

**Files:**
- Create: `playbooks/22-adcs.yml`

**Interfaces:**
- Consumes: a promoted DC (Task 4), `enable_adcs` (true), `ad_netbios`.
- Produces: an Enterprise Root CA `<NETBIOS>-LAB-CA` on LAB-DC1, published templates
  (`Workstation Authentication`, `DomainControllerAuthentication`), a `PKI-AutoEnroll` GPO
  (machine, `AEPolicy=7`) linked at the domain root, and a DC cert enabling LDAPS.

- [x] **Step 1: Write `playbooks/22-adcs.yml`** — `end_play` guard on `enable_adcs`;
  `win_feature AD-Certificate`; `win_reg_stat` guard then `Install-AdcsCertificationAuthority
  -CAType EnterpriseRootCA`; `win_service CertSvc`; `Add-CATemplate` for the two templates;
  `PKI-AutoEnroll` GPO + link; `gpupdate` + `certutil -pulse` to force DC LDAPS enrollment.

- [ ] **Step 2: Run** `source secrets/lab.env && ansible-playbook playbooks/22-adcs.yml`
  Expected: CA installed, templates published, GPO linked.

- [ ] **Step 3: Verify**
  Run: `ansible LAB-DC1 -m ansible.windows.win_shell -a 'certutil -CAInfo name; certutil -CATemplates | findstr Workstation; Get-ChildItem Cert:\LocalMachine\My | ? {$_.EnhancedKeyUsageList -match "Kerberos|Server Auth"}'`
  Expected: CA name shown; `WorkstationAuthentication` listed; a DC server-auth cert present (LDAPS ready).

- [ ] **Step 4: Commit**
```bash
git add playbooks/22-adcs.yml group_vars/all.yml && git commit -m "feat(lab): ADCS Enterprise Root CA + auto-enroll + LDAPS on DC1"
```

---

## Task 5: Domain join (25-domain-join.yml)

**Files:**
- Create: `playbooks/25-domain-join.yml`

**Interfaces:**
- Consumes: DC from Task 4. Produces: `LAB-AADC` and `LAB-W11-01` joined to `entra-lab.local`, DNS pointed at .40. `LAB-W11-02` deliberately **not** joined.

- [ ] **Step 1: Write playbook** — set DNS to .40 (`ansible.windows.win_dns_client`), then `microsoft.ad.membership` join with reboot, targeting `aadconnect` + `LAB-W11-01` only.

```yaml
- hosts: aadconnect,LAB-W11-01
  tasks:
    - ansible.windows.win_dns_client:
        adapter_names: '*'
        dns_servers: [192.168.100.40]
    - microsoft.ad.membership:
        dns_domain_name: "{{ ad_domain }}"
        domain_admin_user: "{{ ad_netbios }}\\Administrateur"
        domain_admin_password: "{{ lookup('env','LAB_ADMIN_PASSWORD') }}"
        state: domain
      register: j
    - ansible.windows.win_reboot:
        when: j.reboot_required
```

- [ ] **Step 2: Run + verify**

Run: `source secrets/lab.env && ansible-playbook playbooks/25-domain-join.yml`
Then: `ansible aadconnect,LAB-W11-01 -m ansible.windows.win_shell -a '(Get-CimInstance Win32_ComputerSystem).Domain'`
Expected: both return `entra-lab.local`.

- [ ] **Step 3: Commit**
```bash
git add playbooks/25-domain-join.yml && git commit -m "feat(lab): join AADC + W11-01 to domain; W11-02 stays cloud-only"
```

---

## Task 6: Entra Connect install (30-aadconnect.yml)

**Files:**
- Create: `playbooks/30-aadconnect.yml`

**Interfaces:**
- Consumes: joined `LAB-AADC`. Produces: Entra Connect Sync **binary installed** on `LAB-AADC`, ready for the interactive first-sync config in the RUNBOOK. (Config itself is not automated — see spec §6.5.)

- [ ] **Step 1: Write playbook** — `ansible.windows.win_get_url` the Entra Connect MSI (`https://www.microsoft.com/en-us/download/details.aspx?id=47594` → the AADConnect.msi direct link), then `ansible.windows.win_package` silent install `/qn`. Install .NET/PowerShell prereqs if missing. Do **not** run initial sync config.

- [ ] **Step 2: Run + verify**

Run: `source secrets/lab.env && ansible-playbook playbooks/30-aadconnect.yml`
Then: `ansible LAB-AADC -m ansible.windows.win_shell -a 'Get-Package *Entra*,*Azure AD Connect* -ErrorAction SilentlyContinue | ft Name,Version'`
Expected: Entra Connect package present.

- [ ] **Step 3: Commit**
```bash
git add playbooks/30-aadconnect.yml && git commit -m "feat(lab): install Entra Connect Sync binary on AADC (config in runbook)"
```

---

## Task 7: Cloud automation scripts (PowerShell Graph)

**Files:**
- Create: `cloud/lib/graph.ps1`, `cloud/10-intune-compliance.ps1`, `cloud/20-intune-config.ps1`, `cloud/30-win32-app.ps1`, `cloud/40-autopilot.ps1`, `cloud/50-conditional-access.ps1`, `cloud/60-defender-onboard.ps1`

**Interfaces:**
- Consumes: `secrets/lab.env` (`TENANT_ID`, `GRAPH_CLIENT_ID`, `GRAPH_CLIENT_SECRET`). Each script is idempotent (create-if-absent by displayName).
- Produces: Intune compliance policy, config profile, Win32 app, Autopilot profile, a Conditional Access policy (report-only first), Defender onboarding config profile. These are **run by the operator** after P0 (need his tenant).

- [ ] **Step 1: Write `cloud/lib/graph.ps1`**

```powershell
# Auth app-only to Microsoft Graph from lab.env
param()
$ErrorActionPreference = 'Stop'
foreach ($k in 'TENANT_ID','GRAPH_CLIENT_ID','GRAPH_CLIENT_SECRET') {
  if (-not (Test-Path Env:$k)) { throw "Missing env $k (source secrets/lab.env)" }
}
if (-not (Get-Module -ListAvailable Microsoft.Graph.Authentication)) {
  Install-Module Microsoft.Graph -Scope CurrentUser -Force
}
$sec = ConvertTo-SecureString $env:GRAPH_CLIENT_SECRET -AsPlainText -Force
$cred = [pscredential]::new($env:GRAPH_CLIENT_ID, $sec)
Connect-MgGraph -TenantId $env:TENANT_ID -ClientSecretCredential $cred -NoWelcome
Write-Host "Connected to Graph tenant $env:TENANT_ID"
```

- [ ] **Step 2: Write `cloud/10-intune-compliance.ps1`** — idempotent `New-MgDeviceManagementDeviceCompliancePolicy` (Win10/11 policy: `bitLockerEnabled=$true`, `defenderEnabled=$true`, `osMinimumVersion`), assigned to All Devices. Guard: skip if a policy with the same `displayName` exists.

- [ ] **Step 3: Write `cloud/20-intune-config.ps1`** — a device configuration profile (baseline settings catalog) via `New-MgDeviceManagementDeviceConfiguration`.

- [ ] **Step 4: Write `cloud/30-win32-app.ps1`** — documents + scripts the `.intunewin` packaging of 7-Zip (download `IntuneWinAppUtil.exe`, wrap the MSI) and uploads via Graph `mobileApps`. The packaging step that needs the Win32 Content Prep Tool is called out (runs on a Windows box).

- [ ] **Step 5: Write `cloud/40-autopilot.ps1`** — creates a user-driven Autopilot deployment profile (`windowsAutopilotDeploymentProfile`) and a dynamic group; hash import for `LAB-W11-02` is a runbook step (`Get-WindowsAutopilotInfo`).

- [ ] **Step 6: Write `cloud/50-conditional-access.ps1`** — creates a CA policy **in report-only state** (require compliant device + MFA for All cloud apps, excluding the break-glass account). Never enable on All Users without exclusion — enforced in the script.

- [ ] **Step 7: Write `cloud/60-defender-onboard.ps1`** — creates the MDE onboarding device configuration profile (Endpoint detection and response) assigned to All Devices; documents linking Intune↔Defender connector.

- [ ] **Step 8: Syntax-check all scripts**

Run: `for f in cloud/*.ps1 cloud/lib/*.ps1; do pwsh -NoProfile -Command "\$null=[ScriptBlock]::Create((Get-Content -Raw '$f')); '$f OK'"; done`
Expected: each prints `OK` (parse only; no tenant needed). If `pwsh` absent, note it for the runbook.

- [ ] **Step 9: Commit**
```bash
git add cloud/ && git commit -m "feat(lab): idempotent Graph PowerShell for Intune/Autopilot/CA/Defender"
```

---

## Task 8: Runbook + checks (the human-in-the-loop half)

**Files:**
- Modify: `docs/RUNBOOK.md`, `docs/CHECKS.md`

**Interfaces:**
- Consumes: everything above. Produces: the ordered manual procedure the operator follows for P0, P3-config, P4-hash, P6-portal, each cross-linked to the script/playbook that automates the rest.

- [ ] **Step 1: Fill `docs/RUNBOOK.md` — P0 tenant bootstrap**
  - Create a free Azure account → its default directory is the tenant `<name>.onmicrosoft.com`; add a Microsoft 365 E5 trial (Intune + Entra ID P2 + Defender for Endpoint + Defender for Identity).
  - Verify no custom domain needed (use onmicrosoft).
  - Create an **app registration** (Graph) with app permissions: `DeviceManagementConfiguration.ReadWrite.All`, `DeviceManagementManagedDevices.ReadWrite.All`, `DeviceManagementServiceConfig.ReadWrite.All`, `Policy.ReadWrite.ConditionalAccess`, `Application.Read.All`, `Group.ReadWrite.All`; grant admin consent; create a client secret.
  - Fill `secrets/lab.env` (`TENANT_ID`, `GRAPH_CLIENT_ID`, `GRAPH_CLIENT_SECRET`, `ONMICROSOFT_DOMAIN`) and mirror `onmicrosoft_domain` into `group_vars/all.yml`.

- [ ] **Step 2: Fill `docs/RUNBOOK.md` — P3 Entra Connect config**
  - On `LAB-AADC`, launch Azure AD/Entra Connect wizard → Express-ish custom: **Password Hash Synchronization** + **Enable Seamless SSO** + **Hybrid Azure AD join** (device options); sync scope = `OU=Corp`; sign in with a tenant Global Admin.
  - Verify: `Start-ADSyncSyncCycle -PolicyType Delta`; users appear in Entra.

- [ ] **Step 3: Fill `docs/RUNBOOK.md` — P4 Autopilot + Intune finalize**
  - On `LAB-W11-02`: `Install-Script Get-WindowsAutopilotInfo; Get-WindowsAutopilotInfo -Online` to register the hash; assign the Autopilot profile; reset device to trigger OOBE Autopilot.
  - Confirm `LAB-W11-01` shows *enrolled* + *compliant* in Intune.

- [ ] **Step 4: Fill `docs/RUNBOOK.md` — P6 Defender**
  - Confirm MDE onboarding profile applied; check device in Defender portal; deploy MDI sensor MSI on `LAB-DC1` with the tenant access key.

- [ ] **Step 5: Fill `docs/CHECKS.md`** — the P0–P7 table with exact verification commands (Graph queries + Ansible one-liners).

- [ ] **Step 6: Commit**
```bash
git add docs/ && git commit -m "docs(lab): runbook (tenant, Entra Connect, Autopilot, Defender) + per-phase checks"
```

---

## Self-Review (done during writing)

- **Spec coverage:** P0→Task 8/Step1; P1→Tasks 1-3; P2→Task 4; P3→Task 6 + Task 8/Step2; P4→Task 7 (40/30) + Task 8/Step3; P5→Task 7 (50); P6→Task 7 (60) + Task 8/Step4; P7→Task 8/Step5 (CHECKS). All covered.
- **On-prem/cloud honesty:** Entra Connect config and tenant creation are explicitly runbook, matching spec §6.5.
- **Type/name consistency:** env var names (`LAB_ADMIN_PASSWORD`, `LAB_DSRM_PASSWORD`, `TENANT_ID`, `GRAPH_CLIENT_ID`, `GRAPH_CLIENT_SECRET`, `ONMICROSOFT_DOMAIN`) identical across `secrets/lab.env.example`, playbooks, and `cloud/lib/graph.ps1`. Host names `LAB-DC1/AADC/W11-01/W11-02` consistent across inventory, scripts, playbooks.

## Execution note (autonomous mode)

Autonomously executable now: Tasks 0–7 (scaffolding, VM builds, AD, Entra Connect install, cloud scripts written + parse-checked). **Blocked on the operator:** Task 8 P0 tenant creation and all cloud *execution* (needs his Microsoft identity + tenant). The build stops cleanly at "binary installed, scripts ready" and hands off via RUNBOOK.
