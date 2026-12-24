# Politique de sécurité

## Version maintenue

Seule la dernière version de la branche `main` est maintenue.

## Signaler une vulnérabilité

Merci de **ne pas ouvrir de ticket public** pour une faille de sécurité.

Utilisez le signalement privé de GitHub : onglet **Security and quality** du dépôt, puis **Report a vulnerability**. Le signalement n'est visible que par le mainteneur. Indiquez si possible :

- la version de Windows et de PowerShell ;
- les options utilisées et le rapport `C:\ProgramData\DefenderHardening\rapport-*.csv`, **sans les noms ou chemins sensibles** ;
- l'impact constaté et, si vous en avez une, une piste de correction.

Il s'agit d'un projet personnel : chaque signalement est examiné dans les meilleurs délais, sans engagement de délai.

## Périmètre

Concerné : `Set-DefenderHardening.ps1` (ce qu'il exécute en administrateur, ce qu'il modifie, ce qu'il lance).

Non concerné : Windows, Microsoft Defender et les programmes de désinstallation des autres éditeurs. Signalez leurs failles à leurs éditeurs.

## Avant d'exécuter le script

- Il s'exécute en administrateur : le relire, puis le lancer d'abord avec `-WhatIf`, puis sur une machine virtuelle.
- Le télécharger depuis ce dépôt uniquement. Pour un parc, relire une version, la garder sur un serveur interne avec son empreinte (`Get-FileHash`), et ne déployer que celle-là.
- Sur un poste géré, les réglages de sécurité relèvent de l'équipe qui administre Intune ou les GPO.

## Précautions prises par le script

- **Aucun téléchargement** : ni programme, ni script. Seuls Windows et Defender récupèrent leurs propres mises à jour.
- **Protection contre les falsifications jamais contournée** : le script ne la désactive pas et ne force rien quand elle refuse une action.
- **Autres antivirus** : désinstallés uniquement avec le programme de l'éditeur, s'il est signé, après une confirmation par produit. Jamais avec `-Unattended` ni sur un poste géré.
- **Entrées de désinstallation lues dans `HKLM` seulement** : celles de `HKCU` sont modifiables sans droits, et seraient lancées en administrateur.
- **Exclusions** : sauvegardées avant suppression, conservées sur un poste géré.
- **Relecture après écriture** : un réglage ignoré par Windows est signalé, avec un code retour `1`.
- **Rapports** : ils restent sur le poste. Le fichier des exclusions peut contenir des chemins internes.

## Contrôles automatiques du dépôt

- **PSScriptAnalyzer** à chaque envoi, résultats suivis dans Code scanning ;
- **CodeQL** (sécurité et qualité) sur les workflows GitHub Actions ;
- **Banc de test et essais réels** sous Windows : voir [tests/](tests/README.md) ;
- **Dependabot** : mises à jour des actions GitHub utilisées, épinglées par empreinte de commit (une étiquette déplacée ne peut pas changer le code exécuté) ;
- **Secret scanning** avec protection à l'envoi (push protection) ;
- **Workflows** à permissions minimales : lecture seule, jeton non conservé après l'extraction.
