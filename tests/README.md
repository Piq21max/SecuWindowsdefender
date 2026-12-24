# Tests

| Fichier | Rôle | Modifie le poste |
|---|---|---|
| `Set-DefenderHardening.Tests.ps1` | Banc de test simulé (Pester) | non |
| `real-windows.ps1` | Essai sur un vrai Windows | **oui**, machine jetable uniquement |

## Banc de test simulé

Le vrai script est exécuté en entier. Seules les commandes qui touchent Windows sont remplacées par un poste factice : réglages Defender, registre, logiciels installés, réponses au menu. Il vérifie notamment que :

- les choix par défaut sont les plus stricts, et qu'un second passage ne change plus rien ;
- `-WhatIf` ne modifie rien ;
- un autre antivirus n'est jamais désinstallé sans confirmation, sur un poste géré, ou avec un programme non signé ;
- les signatures ne sont supprimées que si elles peuvent être retéléchargées ;
- un réglage ignoré par Windows est signalé.

Dans PowerShell ouvert en administrateur, depuis la racine du dépôt :

```powershell
Install-Module Pester -RequiredVersion 6.3.0 -Scope CurrentUser -SkipPublisherCheck
Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser

Invoke-Pester ./tests
Invoke-ScriptAnalyzer . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
```

## Essai réel

`real-windows.ps1` simule, applique, puis relance le script, et contrôle le résultat dans Windows. Il **modifie le poste** et demande une confirmation hors de GitHub Actions. `-Repair` ajoute la remise à neuf complète de Defender.

## Sur GitHub

| Workflow | Quand | Machines |
|---|---|---|
| `tests.yml` | chaque envoi, chaque lundi | Windows 11 (ARM) et Windows Server 2025, PowerShell 5.1 et 7 |
| `remise-a-neuf.yml` | si le script change, chaque mois | Windows 11 (ARM) et Windows Server 2025 |
| `code-scanning.yml` | envois sur `main`, demandes de fusion, chaque lundi | PSScriptAnalyzer et CodeQL |

## Ce qui n'est pas couvert

À valider sur une machine virtuelle :

- la désinstallation d'un vrai antivirus, de bout en bout ;
- le redémarrage après l'activation de l'intégrité de la mémoire et de l'ASLR obligatoire ;
- l'ouverture de Sécurité Windows pour la protection contre les falsifications.
