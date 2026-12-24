#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Essai réel : exécute le script sur un vrai Windows et vérifie le résultat.

.DESCRIPTION
    MODIFIE LE POSTE. À lancer uniquement sur une machine jetable (GitHub Actions, VM).
    Premier passage : simulation, qui ne doit rien changer.
    Deuxième passage : application des choix les plus stricts.
    Troisième passage : tout doit être déjà conforme.

.PARAMETER Repair
    Ajoute la remise à neuf complète de Defender au deuxième passage (long).
#>
[CmdletBinding()]
param([switch]$Repair)

if (-not $env:CI -and (Read-Host 'Ce test modifie ce poste. Taper OUI pour continuer') -cne 'OUI') { exit 2 }

$cible   = Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'Set-DefenderHardening.ps1'
$hote    = (Get-Process -Id $PID).Path
$journal = Join-Path $env:ProgramData 'DefenderHardening'
$echecs  = 0

function Invoke-Passage {
    param([string]$Titre, [string[]]$Options)
    Write-Host "`n=== $Titre : $Options" -ForegroundColor Cyan
    & $hote -NoProfile -ExecutionPolicy Bypass -File $cible @Options | Out-Host
    Write-Host "Code retour : $LASTEXITCODE"
    return $LASTEXITCODE
}

function Test-Attendu {
    param([string]$Libelle, [bool]$Reussi)
    if ($Reussi) { Write-Host "  OK     $Libelle" -ForegroundColor Green }
    else         { Write-Host "  ECHEC  $Libelle" -ForegroundColor Red; $script:echecs++ }
}

function Get-DernierRapport {
    Get-ChildItem -Path $journal -Filter 'rapport-*.csv' | Sort-Object -Property LastWriteTime |
        Select-Object -Last 1 | ForEach-Object { Import-Csv -Path $_.FullName -UseCulture -Encoding UTF8 }
}

function Get-Empreinte { Get-MpPreference | Select-Object -Property * -ExcludeProperty Cim*, PSComputerName | ConvertTo-Json -Depth 3 }

$avant = Get-Empreinte
$depart = Get-MpComputerStatus
$code  = Invoke-Passage 'Simulation' '-WhatIf', '-Unattended'
Test-Attendu 'la simulation se termine normalement' ($code -eq 0)
Test-Attendu 'la simulation ne modifie pas Defender' ($avant -eq (Get-Empreinte))

$options = @('-Unattended')
if ($Repair) { $options += '-DefenderRepair', 'Repair' }
$code    = Invoke-Passage 'Application' $options
$erreurs = @(Get-DernierRapport | Where-Object { $_.Resultat -like 'Erreur*' -or $_.Resultat -like 'Ignor*' })
$erreurs | ForEach-Object { Write-Host "::warning::$($_.Reglage) : $($_.Resultat)" }
Test-Attendu 'aucun réglage en erreur ni ignoré' ($erreurs.Count -eq 0)
Test-Attendu 'le redémarrage nécessaire est signalé (3010)' ($code -eq 3010)

$mp   = Get-MpPreference
$etat = Get-MpComputerStatus
Test-Attendu 'Defender toujours actif' ($etat.AntivirusEnabled)
Test-Attendu "signatures présentes ($($etat.AntivirusSignatureVersion))" ("$($etat.AntivirusSignatureVersion)" -notin '', '0.0.0.0')
Test-Attendu 'protection en temps réel conservée' ($etat.RealTimeProtectionEnabled -or -not $depart.RealTimeProtectionEnabled)
Test-Attendu 'analyse cloud au niveau 4' ($mp.CloudBlockLevel -eq 4)
Test-Attendu 'accès contrôlé aux dossiers bloquant' ($mp.EnableControlledFolderAccess -eq 1)
Test-Attendu 'applications indésirables bloquées' ($mp.PUAProtection -eq 1)
Test-Attendu 'ASLR obligatoire actif' ("$((Get-ProcessMitigation -System).Aslr.ForceRelocateImages)" -eq 'ON')
if ($Repair) {
    Test-Attendu 'exclusions supprimées' (-not $mp.ExclusionPath)
    Test-Attendu 'signatures récentes' ($etat.AntivirusSignatureAge -le 2)
}

Invoke-Passage 'Second passage' '-Unattended' | Out-Null
$restes = @(Get-DernierRapport | Where-Object { $_.Resultat -ne 'Déjà conforme' })
$restes | ForEach-Object { Write-Host "::warning::$($_.Reglage) : $($_.Resultat)" }
Test-Attendu 'le second passage ne change plus rien' (@($restes | Where-Object { $_.Resultat -eq 'Appliqué' }).Count -eq 0)

Write-Host "`n$echecs échec(s)"
if ($echecs -gt 0) { exit 1 }
exit 0
