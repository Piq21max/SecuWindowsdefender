# SecuWindowsdefender

[![Tests](https://github.com/Piq21max/SecuWindowsdefender/actions/workflows/tests.yml/badge.svg)](https://github.com/Piq21max/SecuWindowsdefender/actions/workflows/tests.yml)
[![Remise à neuf](https://github.com/Piq21max/SecuWindowsdefender/actions/workflows/remise-a-neuf.yml/badge.svg)](https://github.com/Piq21max/SecuWindowsdefender/actions/workflows/remise-a-neuf.yml)
[![Code scanning](https://github.com/Piq21max/SecuWindowsdefender/actions/workflows/code-scanning.yml/badge.svg)](https://github.com/Piq21max/SecuWindowsdefender/actions/workflows/code-scanning.yml)

`Set-DefenderHardening.ps1`, script PowerShell pour Windows 10 et 11 : il retire les autres antivirus, remet Defender à neuf, puis durcit le poste
(Defender, SmartScreen, ASLR, intégrité de la mémoire), à partir de l'[article NeoTeo](https://www.neoteo.com/fr/comment-ameliorer-windows-defender-astuces-pour-optimiser-la-securite-sous-windows)
et de la documentation Microsoft.

> **État : essayé sur des machines jetables, pas encore sur un poste d'utilisateur.** À chaque modification,
> GitHub exécute le script sous Windows 11 (ARM) et Windows Server 2025. Restent à valider sur une machine
> virtuelle : la désinstallation d'un vrai antivirus et le redémarrage après les choix stricts
> ([détail](tests/README.md#ce-qui-nest-pas-couvert)). Commencer par `-WhatIf`.

## Utilisation

Dans une session PowerShell ouverte en administrateur, depuis le dossier du script :

```powershell
Set-ExecutionPolicy -Scope Process RemoteSigned   # pour cette session seulement
Unblock-File .\Set-DefenderHardening.ps1

.\Set-DefenderHardening.ps1 -WhatIf               # menu, puis simulation
.\Set-DefenderHardening.ps1                       # menu, puis application
.\Set-DefenderHardening.ps1 -Unattended           # sans question, choix les plus stricts
```

Dans le menu, Entrée retient le choix par défaut. Une option passée en paramètre n'est pas demandée.

| Paramètre | Défaut | Autres choix |
|---|---|---|
| `-OtherAntivirus` | `Remove` | `Skip` |
| `-DefenderRepair` | `Repair` ou `Skip` selon l'état du poste | |
| `-CloudLevel` | `HighPlus` (niveau 4) | `ZeroTolerance` (6), `High` (2), `Skip` |
| `-SampleSubmission` | `Safe` | `All`, `Skip` |
| `-UnwantedApps` | `Block` | `Audit`, `Skip` |
| `-FolderAccess` | `Block` | `Audit`, `Skip` |
| `-SmartScreen` | `Block` | `Warn`, `Skip` |
| `-MandatoryAslr` | `On` | `Skip` |
| `-MemoryIntegrity` | `On` | `Skip` |
| `-TamperProtection` | `Guide` | `Skip` |

`Skip` ne change rien. Les valeurs avant/après sont enregistrées dans `C:\ProgramData\DefenderHardening`.
Codes retour : `0` terminé, `1` réglage en erreur ou ignoré, `3010` redémarrage nécessaire.

## Remplacer un autre antivirus par Defender

Le travail se fait en deux passages, car un redémarrage est nécessaire entre les deux.

**Premier passage : désinstallation**

1. Le script liste les antivirus déclarés dans Windows et les logiciels des éditeurs connus.
2. Pour chaque produit, il demande une confirmation, puis lance le programme de désinstallation de l'éditeur.
   Répondre `N` pour ce qui n'est pas un antivirus (VPN, gestionnaire de mots de passe).
3. Il propose de redémarrer. Windows réactive Defender quand l'autre antivirus a disparu.

**Second passage : remise à neuf, puis durcissement**

Defender fait partie de Windows 10 et 11 : il ne peut pas être désinstallé, donc pas réinstallé. La remise à neuf :

1. répare les fichiers de Windows (DISM, puis SFC) ;
2. supprime les valeurs de registre qui désactivent Defender ;
3. ramène le moteur à la version livrée avec Windows ;
4. supprime puis retélécharge les signatures, seulement si le téléchargement fonctionne. Si la protection contre
   les falsifications est active, Windows interdit cette suppression : elles sont alors seulement mises à jour ;
5. sauvegarde puis supprime les exclusions (`exclusions-*.json`) ;
6. rétablit les analyses et les actions par défaut, et réinitialise l'application Sécurité Windows.

Lancer ensuite Windows Update pour récupérer la dernière version du moteur.

**Ce que le script ne fait pas**

- Il ne désinstalle rien avec `-Unattended`, ni sur un poste géré (domaine, Entra, Intune). L'antivirus d'un parc
  se retire avec l'outil de gestion, en accord avec l'équipe sécurité.
- Il ne contourne pas le mot de passe ou l'autoprotection d'un antivirus.
- Il ne lance pas un programme de désinstallation non signé.
- Il ne télécharge pas les outils de nettoyage : s'il reste des traces, il indique la page de l'éditeur.

Si Defender reste endommagé, la dernière solution est de réinstaller Windows par-dessus lui-même,
en gardant fichiers et applications.

## Toujours appliqué

Protection en temps réel, protection cloud (MAPS avancé), blocage à la première apparition, délai d'analyse cloud
étendu de 50 s, recherche de signatures toutes les heures et avant chaque analyse planifiée.

## Protection contre les falsifications

Microsoft ne permet pas de l'activer en PowerShell. Le script ouvre donc la page de Sécurité Windows,
attend que l'interrupteur soit activé, puis vérifie le résultat. Avec `-Unattended`, il la signale seulement.
Sur un parc, elle s'active par Intune ou par le portail Defender.

Si elle est **déjà active**, les réglages du menu passent quand même (vérifié sous Windows 11), mais Windows peut
en refuser d'autres selon sa version : le bilan affiche alors `Ignoré`. Sur un poste géré, voir avec l'équipe qui
administre Intune ou les GPO.

## Risques des choix stricts

| Choix | Risque | Parade |
|---|---|---|
| Intégrité de la mémoire | Pilote incompatible, écran bleu au démarrage dans de rares cas | Poste pilote, procédure de secours ci-dessous |
| ASLR obligatoire | Anciens logiciels, Git Bash, Cygwin | Exceptions ci-dessous |
| Accès contrôlé aux dossiers | Logiciels empêchés d'écrire dans Documents | Autoriser le logiciel |
| SmartScreen sans contournement | Outils internes non signés bloqués | `-SmartScreen Warn` |
| Suppression des exclusions | Ralentissements ou blocages de logiciels métier | Remettre les exclusions utiles depuis le fichier JSON |

Autoriser un logiciel dans l'accès contrôlé aux dossiers :

```powershell
Add-MpPreference -ControlledFolderAccessAllowedApplications 'C:\Chemin\application.exe'
```

Exclure Git Bash de l'ASLR obligatoire :

```powershell
Get-Item "$env:ProgramFiles\Git\usr\bin\*.exe" |
    ForEach-Object { Set-ProcessMitigation -Name $_.Name -Disable ForceRelocateImages }
```

Remettre une exclusion supprimée :

```powershell
Add-MpPreference -ExclusionPath 'C:\Chemin\utile'
```

## Revenir en arrière

Reprendre la colonne `Avant` du rapport CSV. Si elle est vide pour une valeur de registre, supprimer cette valeur.

```powershell
Set-MpPreference -CloudBlockLevel Default
Set-MpPreference -EnableControlledFolderAccess Disabled
Set-ProcessMitigation -System -Remove -Disable ForceRelocateImages      # puis redémarrer
Remove-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' -Name EnableSmartScreen, ShellSmartScreenLevel
```

**Le poste ne démarre plus après l'intégrité de la mémoire :** ouvrir l'invite de commandes de l'environnement
de récupération Windows, exécuter la commande indiquée par Microsoft, puis redémarrer.

```bat
reg add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" /v "Enabled" /t REG_DWORD /d 0 /f
```

## Décisions de conception

**Statut :** proposé, 23.12.2026

| Décision | Raison |
|---|---|
| Menu au lancement, paramètres pour l'automatisation | Choisir poste par poste sans perdre le déploiement silencieux |
| Défauts les plus stricts, sauf deux | Voir ci-dessous |
| Désinstallation avec le programme de l'éditeur, confirmée par produit | Méthode prévue par l'éditeur, aucune suppression forcée |
| Remise à neuf séparée du durcissement | Longue, utile surtout après un changement d'antivirus |
| Relecture après écriture | Windows peut ignorer un réglage sans renvoyer d'erreur |
| Intégrité de la mémoire sans verrou UEFI | Reste réversible |
| Navigation isolée d'Edge écartée | Retirée par Microsoft à partir de Windows 11 24H2 |

**Les deux exceptions**

- Analyse cloud : niveau 4 et non 6, qui bloque tout exécutable inconnu.
- Échantillons : `Safe` et non `All`, qui peut envoyer des documents à Microsoft.

**Limites**

- Edge ne tient compte de ses stratégies SmartScreen que sur un poste en domaine ou géré.
- Le réglage SmartScreen du Microsoft Store vaut pour le compte qui lance le script.
- Sur un parc géré, les GPO ou Intune peuvent primer sur ces réglages locaux.

## Sources

- [Set-MpPreference](https://learn.microsoft.com/powershell/module/defender/set-mppreference)
- [Niveau de protection cloud](https://learn.microsoft.com/defender-endpoint/cloud-protection-configure)
- [Defender et les autres antivirus](https://learn.microsoft.com/defender-endpoint/microsoft-defender-antivirus-compatibility)
- [Defender ne se désinstalle pas des postes Windows](https://learn.microsoft.com/defender-endpoint/switch-to-mde-phase-2)
- [Options de MpCmdRun](https://learn.microsoft.com/defender-endpoint/command-line-arguments-microsoft-defender-antivirus)
- [Accès contrôlé aux dossiers](https://learn.microsoft.com/defender-endpoint/controlled-folder-access-configure)
- [Protection contre les falsifications](https://learn.microsoft.com/defender-endpoint/tamper-protection-windows-configure)
- [Intégrité de la mémoire](https://learn.microsoft.com/windows/security/hardware-security/enable-virtualization-based-protection-of-code-integrity)
- [ASLR et protection contre les vulnérabilités](https://learn.microsoft.com/defender-endpoint/exploit-protection-reference)
- [SmartScreen Windows](https://learn.microsoft.com/windows/client-management/mdm/policy-csp-smartscreen)
- [SmartScreen Edge](https://learn.microsoft.com/deployedge/microsoft-edge-policies/smartscreenenabled)
- [Git et ASLR obligatoire](https://gitforwindows.org/why-git-for-windows-does-not-work-with-mandatory-address-space-layout-randomization)

## Sécurité et tests

- Signaler une faille, précautions prises par le script : [SECURITY.md](SECURITY.md)
- Banc de test, essais réels et limites : [tests/](tests/README.md)

## Licence

Distribué sous [licence MIT](LICENSE), sans aucune garantie.
