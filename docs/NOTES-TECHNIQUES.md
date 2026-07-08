# Notes techniques — pièges rencontrés et résolutions

Retour d'expérience du montage réel de ce lab. Chaque point suit le même format : **ce qui a coincé → pourquoi → comment on l'a débloqué**. Ce sont les vrais murs, pas la théorie.

---

## 1. Le Microsoft 365 Developer Program est mort (pour la plupart des gens)

**Symptôme.** L'inscription au sandbox E5 gratuit ne propose plus « Set up E5 subscription ».

**Pourquoi.** Depuis 2024, Microsoft réserve le Dev Program aux comptes avec un abonnement **Visual Studio** actif (Enterprise/Pro). Une adresse perso est refusée.

**Résolution.** Passer par un **compte Azure gratuit** (`azure.microsoft.com/free`), qui accepte un compte Microsoft perso et dont le **répertoire par défaut est un vrai tenant**. On y ajoute ensuite un **essai Microsoft 365 E5** (30 j, 25 licences) depuis `admin.microsoft.com`. Astuce coût : une **carte virtuelle à provision limitée** — la conversion payante à J+30 échoue faute de fonds, l'abonnement se désactive seul.

---

## 2. Entra Connect refuse de démarrer : « Version incorrecte de TLS »

**Symptôme.** L'assistant Entra Connect s'arrête d'entrée : *TLS 1.2 n'est pas configuré sur ce serveur*.

**Pourquoi.** Entra Connect (client .NET) exige TLS 1.2 explicitement activé, côté framework **et** SChannel. Un WS2022 fraîchement installé ne l'a pas forcément forcé.

**Résolution.** Poser les clés de registre puis redémarrer :
- `.NETFramework\v4.0.30319` (32 et 64 bits) : `SchUseStrongCrypto=1`, `SystemDefaultTlsVersions=1`
- `SCHANNEL\Protocols\TLS 1.2\{Server,Client}` : `Enabled=1`, `DisabledByDefault=0`

---

## 3. Ne pas utiliser son compte perso pour la connexion Entra Connect

**Symptôme.** Tentation d'utiliser le compte Azure d'origine (perso) comme Global Admin dans l'assistant.

**Pourquoi.** Microsoft recommande un **compte cloud dédié** pour Entra Connect (il crée un compte de service, et un compte perso/externe complique le suivi). En prime, un compte `@<tenant>.onmicrosoft.com` avec un mot de passe simple est bien plus facile à saisir.

**Résolution.** Créer un GA cloud dédié `admin@<tenant>.onmicrosoft.com` et l'utiliser pour toutes les connexions d'admin (assistant, portails).

---

## 4. App-only Graph : elle NE PEUT PAS attribuer de rôle d'annuaire

**Symptôme.** Attribuer « Global Administrator » à un compte via l'app → `403 Authorization_RequestDenied`.

**Pourquoi.** Attribuer un rôle exige `RoleManagement.ReadWrite.Directory` — hors des 8 permissions du lab. Et on ne peut pas s'ajouter la permission soi-même (il faudrait `Application.ReadWrite`).

**Résolution.** Faire le grant **à la main dans le portail**, ou acquérir un **jeton délégué** d'un Global Admin par **device-code flow** (client public Graph CLI `14d82eec…`) et poster l'`appRoleAssignedTo`. Le device-code est idéal quand on pilote à distance : une seule saisie de code, pas de mot de passe à taper.

---

## 5. « 0 licence » est un faux négatif

**Symptôme.** `GET /subscribedSkus` renvoie une liste vide → on croit qu'aucune licence n'est active.

**Pourquoi.** Lire `subscribedSkus` exige `Organization.Read.All`, absent de l'app. L'appel **échoue silencieusement** (403 masqué en liste vide selon le client).

**Résolution.** Ne pas se fier à ce endpoint pour juger l'état. **Sonder directement le service** : `GET /deviceManagement` → un `intuneAccountId` = Intune provisionné, point. On teste la capacité, pas la facturation.

---

## 6. L'accès conditionnel en app-only exige `Policy.Read.All` EN PLUS

**Symptôme.** Créer une policy CA échoue : `403 required scopes are missing in the token` — **même en écriture**, alors que le jeton contient bien `Policy.ReadWrite.ConditionalAccess`.

**Pourquoi.** Piège documenté à moitié : gérer les policys d'accès conditionnel en application permission demande **les deux** scopes — `Policy.ReadWrite.ConditionalAccess` **et** `Policy.Read.All`. Sans le second, lecture ET création sont refusées.

**Résolution.** Ajouter `Policy.Read.All` à l'app registration + consentement admin, puis rejouer. Le jeton app-only frais contient le rôle immédiatement (réplication ~instantanée) et la policy passe.

---

## 7. Autopilot : erreur backend opaque — ce n'est PAS ce qu'on croit

**Symptôme.** `POST /beta/.../windowsAutopilotDeploymentProfiles` → `400 BadRequest` avec un message **vide de sens** (« An error has occurred », proxy DeviceEnrollmentFE), quel que soit le payload.

**Pourquoi (démarche d'élimination).** On a écarté méthodiquement : le **payload** (ajout de `roleScopeTagIds`, idem), la **version d'API** (v1.0 n'a pas le segment → beta, GET=200), la **permission**, et surtout le **contexte d'auth** — **un jeton délégué Global Admin échoue exactement comme l'app-only**. Le vrai signal : `windowsAutopilotSettings` → `UnknownError`, MDM authority `None`. Conclusion : le **service d'enrôlement Windows du tenant E5 neuf n'est pas encore provisionné**.

**Résolution.** Aucune — côté code. C'est un **délai serveur Microsoft** (souvent < 24-48 h sur un tenant neuf). On rejoue le même script plus tard, il passe. *Leçon : une erreur backend opaque insensible au payload ET au contexte d'auth = provisioning, pas config.*

---

## 8. « Est-ce que ça marche pour un user ? » — le prouver, pas l'affirmer

**Symptôme.** Des objets créés dans un portail ne prouvent pas qu'un utilisateur peut réellement se connecter.

**Pourquoi.** Le seul vrai test de l'identité hybride, c'est une **connexion**.

**Résolution.** Tester un flux mot de passe (ROPC) pour un user de démo : un compte créé dans l'AD local obtient un **jeton Entra ID avec son mot de passe on-prem** → le **Password Hash Sync** fonctionne, le SSO cloud est réel de bout en bout. (Note : une erreur « MFA requis » aurait aussi validé le mot de passe — le 1er facteur passe.)

---

## Bonus — pilotage à distance (RDP → console KVM)

Contexte particulier : administration à travers plusieurs rebonds, clavier peu fiable (les **tirets** et symboles ne passent pas). Trois réflexes qui ont sauvé du temps :

- **Autologon** sur la VM (registre `Winlogon`) pour ne plus taper le mot de passe Windows. ⚠ Piège : `$env:VAR` **ne traverse pas** vers une session WinRM — écrire la valeur littérale et vérifier `DefaultPassword.Length`.
- **Presse-papiers de la session interactive** (session 1 ≠ session 0 de WinRM) : le remplir via une **tâche planifiée `/it`** (`Set-Clipboard` en `-sta`), puis coller. Idem pour **lancer un assistant GUI** dans la session de l'utilisateur.
- **Auth Microsoft/GitHub par device-code** plutôt que saisie de mot de passe : un code court à valider, zéro identifiant à taper. Un **PAT fine-grained GitHub** ne peut d'ailleurs **pas créer de dépôt** (permission « Administration » absente) — le device-code OAuth du client GitHub CLI, lui, a les droits complets.
