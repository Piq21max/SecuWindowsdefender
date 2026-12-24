#Requires -Version 5.1
#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Renforce la sécurité d'un poste Windows 10 ou 11 (Defender, SmartScreen, ASLR, intégrité de la mémoire).

.DESCRIPTION
    Désinstalle si besoin les autres antivirus, remet Defender à neuf, puis durcit le poste.
    Au lancement, un menu propose les options une par une. Entrée retient le choix par défaut, le plus strict.
    Chaque réglage est lu, modifié si besoin, puis relu pour vérifier qu'il a été pris en compte.
    Une option passée en paramètre n'est pas demandée dans le menu.

.PARAMETER OtherAntivirus
    Autres antivirus détectés : Remove (défaut, confirmation produit par produit) ou Skip.
    Jamais désinstallés avec -Unattended ni sur un poste géré (domaine, Entra, Intune).

.PARAMETER DefenderRepair
    Remise à neuf de Defender : Repair ou Skip. Repair devient le défaut après la désinstallation
    d'un autre antivirus, ou si Defender ne fonctionne pas.

.PARAMETER CloudLevel
    Sévérité de l'analyse cloud : HighPlus (défaut, niveau 4), ZeroTolerance (6), High (2) ou Skip.

.PARAMETER SampleSubmission
    Envoi d'échantillons à Microsoft : Safe (défaut, sans données personnelles), All ou Skip.

.PARAMETER UnwantedApps
    Applications potentiellement indésirables : Block (défaut), Audit ou Skip.

.PARAMETER FolderAccess
    Accès contrôlé aux dossiers, contre les ransomwares : Block (défaut), Audit ou Skip.

.PARAMETER SmartScreen
    Block (défaut, avertissement impossible à contourner), Warn ou Skip.

.PARAMETER MandatoryAslr
    ASLR obligatoire : On (défaut) ou Skip. Redémarrage requis.

.PARAMETER MemoryIntegrity
    Intégrité de la mémoire : On (défaut) ou Skip. Redémarrage requis.

.PARAMETER TamperProtection
    Protection contre les falsifications : Guide (défaut, ouvre la page et vérifie le résultat) ou Skip.

.PARAMETER Unattended
    Aucune question : applique les choix par défaut et les paramètres fournis.

.EXAMPLE
    .\Set-DefenderHardening.ps1 -WhatIf
    Pose les questions et montre ce qui serait modifié, sans rien changer.

.EXAMPLE
    .\Set-DefenderHardening.ps1 -Unattended -FolderAccess Audit -MemoryIntegrity Skip

.NOTES
    Codes retour : 0 = terminé, 1 = au moins un réglage en erreur ou ignoré, 3010 = redémarrage nécessaire.
    Licence MIT, Copyright (c) 2026 Maxime Piquet.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [ValidateSet('Remove', 'Skip')]                            [string]$OtherAntivirus,
    [ValidateSet('Repair', 'Skip')]                            [string]$DefenderRepair,
    [ValidateSet('HighPlus', 'ZeroTolerance', 'High', 'Skip')] [string]$CloudLevel,
    [ValidateSet('Safe', 'All', 'Skip')]                       [string]$SampleSubmission,
    [ValidateSet('Block', 'Audit', 'Skip')]                    [string]$UnwantedApps,
    [ValidateSet('Block', 'Audit', 'Skip')]                    [string]$FolderAccess,
    [ValidateSet('Block', 'Warn', 'Skip')]                     [string]$SmartScreen,
    [ValidateSet('On', 'Skip')]                                [string]$MandatoryAslr,
    [ValidateSet('On', 'Skip')]                                [string]$MemoryIntegrity,
    [ValidateSet('Guide', 'Skip')]                             [string]$TamperProtection,
    [switch]$Unattended
)

$ErrorActionPreference = 'Stop'
$cmdlet = $PSCmdlet
$bound  = $PSBoundParameters
$logDir = Join-Path $env:ProgramData 'DefenderHardening'
$stamp  = Get-Date -Format 'yyyyMMdd-HHmmss'
$report = New-Object 'System.Collections.Generic.List[object]'

# --- Fonctions ------------------------------------------------------------------------
function Select-Option {
    param([string]$Key, [string]$Title, $Options, [int]$Default = 0)

    if ($bound.ContainsKey($Key)) { return $bound[$Key] }
    $keys = @($Options.Keys)
    if ($Unattended) { return $keys[$Default] }

    Write-Host ''
    Write-Host $Title -ForegroundColor Cyan
    for ($i = 0; $i -lt $keys.Count; $i++) {
        $mark = ''
        if ($i -eq $Default) { $mark = '  [défaut]' }
        Write-Host ('  {0}. {1}{2}' -f ($i + 1), $Options[$keys[$i]], $mark)
    }
    while ($true) {
        $answer = (Read-Host "Votre choix (Entrée = $($Default + 1))").Trim()
        if ($answer -eq '') { return $keys[$Default] }
        $number = 0
        if ([int]::TryParse($answer, [ref]$number) -and $number -ge 1 -and $number -le $keys.Count) {
            return $keys[$number - 1]
        }
        Write-Host '  Choix non reconnu.' -ForegroundColor Yellow
    }
}

function Add-Result {
    param([string]$Setting, $Before, $After, [string]$Result)
    $report.Add([pscustomobject]@{ Reglage = $Setting; Avant = $Before; Apres = $After; Resultat = $Result })
}

function Test-Setting {
    param($Current, [int]$Expected)
    ($null -ne $Current) -and ([int]$Current -eq $Expected)
}

function Set-RegistryValue {
    param([string]$Label, [string]$Path, [string]$Name, $Value, [string]$Type = 'DWord', [switch]$OnlyIfMissing)

    $old  = $null
    $item = Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
    if ($item) { $old = $item.$Name }

    if ($null -ne $old) {
        if ($old -eq $Value) { Add-Result $Label $old $old 'Déjà conforme'; return }
        if ($OnlyIfMissing)  { Add-Result $Label $old $old 'Valeur existante conservée'; return }
    }
    if (-not $cmdlet.ShouldProcess("$Path\$Name", "Définir à $Value")) {
        Add-Result $Label $old $old 'Non appliqué (simulation)'
        return
    }
    try {
        if (-not (Test-Path -Path $Path)) { New-Item -Path $Path -Force | Out-Null }
        New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
        $new = (Get-ItemProperty -Path $Path -Name $Name).$Name
        Add-Result $Label $old $new 'Appliqué'
    }
    catch {
        Add-Result $Label $old $old "Erreur : $($_.Exception.Message)"
    }
}

function Remove-RegistryValue {
    param([string]$Label, [string]$Path, [string]$Name)
    $item = Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
    if (-not $item) { return }
    $old = $item.$Name
    if (-not $cmdlet.ShouldProcess("$Path\$Name", 'Supprimer')) {
        Add-Result $Label $old $old 'Non appliqué (simulation)'
        return
    }
    try {
        Remove-ItemProperty -Path $Path -Name $Name
        Add-Result $Label $old $null 'Appliqué'
    }
    catch {
        Add-Result $Label $old $old "Erreur : $($_.Exception.Message)"
    }
}

function Save-Report {
    $report | Format-Table -AutoSize -Wrap | Out-Host
    if (-not $WhatIfPreference) {
        $csv = Join-Path $logDir "rapport-$stamp.csv"
        $report | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8 -UseCulture
        Write-Host "Valeurs avant/après enregistrées dans $csv"
    }
}

function Invoke-Tool {
    param([string]$File, [string[]]$Arguments)
    $process = Start-Process -FilePath $File -ArgumentList $Arguments -NoNewWindow -Wait -PassThru
    if ($process.ExitCode -ne 0 -and $process.ExitCode -ne 3010) {
        throw "$(Split-Path $File -Leaf) $Arguments a renvoyé le code $($process.ExitCode)"
    }
}

function Invoke-Step {
    param([string]$Label, [scriptblock]$Action)
    if (-not $cmdlet.ShouldProcess($Label, 'Exécuter')) {
        Add-Result $Label $null $null 'Non appliqué (simulation)'
        return
    }
    Write-Host ''
    Write-Host $Label -ForegroundColor Cyan
    try {
        & $Action | Out-Host
        Add-Result $Label $null $null 'Appliqué'
    }
    catch {
        Add-Result $Label $null $null "Erreur : $($_.Exception.Message)"
    }
}

function Get-DefenderStatus {
    try { Get-MpComputerStatus -ErrorAction Stop } catch { $null }
}

function Test-DefenderPrimary {
    param($Status)
    [bool]($Status -and $Status.AntivirusEnabled -and (-not $Status.AMRunningMode -or $Status.AMRunningMode -eq 'Normal'))
}

function Wait-Defender {
    for ($i = 0; $i -lt 12; $i++) {
        if (Test-DefenderPrimary (Get-DefenderStatus)) { return }
        Start-Sleep -Seconds 5
    }
    throw 'Defender ne répond pas encore : redémarrer, puis relancer le script.'
}

function Get-MpCmdRun {
    # Dossier du moteur réellement utilisé par le service, sinon celui livré avec Windows
    $service = Get-CimInstance -ClassName Win32_Service -Filter "Name='WinDefend'" -ErrorAction SilentlyContinue
    if ($service -and $service.PathName) {
        $path = Join-Path (Split-Path $service.PathName.Trim('"') -Parent) 'MpCmdRun.exe'
        if (Test-Path -LiteralPath $path) { return $path }
    }
    return (Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe')
}

function Test-ManagedDevice {
    if ((Get-CimInstance -ClassName Win32_ComputerSystem).PartOfDomain) { return $true }
    $text = (& dsregcmd.exe /status) -join "`n"
    return [bool]($text -match 'AzureAdJoined\s*:\s*YES|MdmUrl\s*:\s*https')
}

# Éditeurs reconnus et outil officiel de nettoyage, quand son adresse a pu être vérifiée
$vendors = [ordered]@{
    'Avast'          = 'https://www.avast.com/uninstall-utility'
    '\bAVG\b'        = 'https://support.avg.com/SupportArticleView?l=en&urlname=uninstall-avg-software-clear-remover'
    'Bitdefender'    = 'https://www.bitdefender.com/consumer/support/answer/2791/'
    '\bESET\b'       = 'https://support.eset.com/en/kb2289-uninstall-eset-manually-using-the-eset-uninstaller-tool'
    'F-Secure'       = 'https://download.sp.f-secure.com/uninstallationtool/readme.txt'
    'Kaspersky'      = 'https://support.kaspersky.com/common/uninstall'
    'McAfee'         = 'https://www.mcafee.com/support/?articleId=TS101331&page=shell&shell=article-view'
    'Norton'         = 'https://support.norton.com/sp/en/us/home/current/solutions/v20240301142500636'
    'Panda (Dome|Security|Antivirus|Endpoint)' = 'https://www.pandasecurity.com/usa/support/card?id=82011'
    'Trend Micro'    = 'https://helpcenter.trendmicro.com/en-us/article/tmka-18603'
    'Avira'          = ''
    'Comodo'         = ''
    '\bG\s?DATA\b'   = ''
    'Malwarebytes'   = ''
    'Sophos'         = ''
    'Symantec'       = ''
    'Webroot'        = ''
}

function Get-RemovalTool {
    param([string]$Name)
    foreach ($pattern in @($vendors.Keys)) {
        if ($Name -match $pattern -and $vendors[$pattern]) { return $vendors[$pattern] }
    }
    return "voir le site de l'éditeur"
}

function Get-OtherAntivirus {
    # Antivirus déclarés auprès de Windows, hors Defender
    Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName AntiVirusProduct -ErrorAction SilentlyContinue |
        Where-Object { $_.displayName -and $_.displayName -notmatch '^(Windows|Microsoft) Defender' } |
        ForEach-Object { $_.displayName } |
        Select-Object -Unique
}

function Get-UninstallEntry {
    # Uniquement HKLM : une entrée HKCU est modifiable sans droits et serait lancée en administrateur
    param([string[]]$Names)
    $patterns  = @($vendors.Keys)
    $patterns += @($Names | Where-Object { $_ } | ForEach-Object { [regex]::Escape($_) })
    $regex = $patterns -join '|'
    $paths = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
             'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    Get-ItemProperty -Path $paths -ErrorAction SilentlyContinue |
        Where-Object { $_.DisplayName -match $regex -and $_.UninstallString -and $_.SystemComponent -ne 1 } |
        Sort-Object -Property DisplayName -Unique
}

function Start-Uninstaller {
    # Lance le programme de désinstallation de l'éditeur, avec son interface
    param($Entry)
    $command = $Entry.UninstallString.Trim()
    if ($Entry.PSChildName -match '^\{[0-9A-Fa-f-]{36}\}$' -and $command -match 'msiexec') {
        $file      = Join-Path $env:SystemRoot 'System32\msiexec.exe'
        $arguments = "/x $($Entry.PSChildName) /norestart"
    }
    elseif ($command -match '^"([^"]+)"\s*(.*)$')  { $file = $Matches[1]; $arguments = $Matches[2] }
    elseif ($command -match '^(.+?\.exe)\s*(.*)$') { $file = $Matches[1]; $arguments = $Matches[2] }
    else { throw "commande de désinstallation non reconnue : $command" }

    if ((Get-AuthenticodeSignature -FilePath $file).Status -ne 'Valid') {
        throw "programme non signé, à vérifier puis à lancer à la main : $file"
    }
    $start = @{ FilePath = $file; Wait = $true }
    if ($arguments) { $start.ArgumentList = $arguments }
    Start-Process @start
}

# --- 1. État du poste -------------------------------------------------------------------
if (-not $WhatIfPreference) { New-Item -Path $logDir -ItemType Directory -Force | Out-Null }
$repairFlag = Join-Path $logDir 'remise-a-neuf.flag'
$managed    = Test-ManagedDevice
$primary    = Test-DefenderPrimary (Get-DefenderStatus)

# --- 2. Autres antivirus ----------------------------------------------------------------
$others  = @(Get-OtherAntivirus)
$entries = @(Get-UninstallEntry $others)
$names   = @($others) + @($entries | ForEach-Object { $_.DisplayName }) | Select-Object -Unique

if ($names) {
    Write-Host ''
    Write-Host "Autres logiciels de sécurité détectés : $($names -join ', ')" -ForegroundColor Yellow

    if ($managed) {
        foreach ($name in $names) { Add-Result $name $null $null "Conservé : poste géré, à retirer par l'équipe sécurité" }
    }
    elseif ($Unattended) {
        foreach ($name in $names) { Add-Result $name $null $null 'Conservé : confirmation nécessaire, relancer sans -Unattended' }
    }
    else {
        $action = Select-Option 'OtherAntivirus' 'Autres logiciels de sécurité' ([ordered]@{
            Remove = "Désinstaller avec le programme de l'éditeur, en confirmant chaque produit"
            Skip   = 'Conserver : Defender ne pourra pas être durci si un autre antivirus est actif'
        })
        $launched = 0
        if ($action -eq 'Remove') {
            foreach ($entry in $entries) {
                $label = "Désinstallation : $($entry.DisplayName)"
                if (-not $cmdlet.ShouldProcess($entry.DisplayName, 'Désinstaller')) {
                    Add-Result $label 'Installé' 'Installé' 'Non appliqué (simulation)'
                    continue
                }
                if ((Read-Host "Désinstaller $($entry.DisplayName) ? (o/N)").Trim() -notmatch '^[oOyY]') {
                    Add-Result $label 'Installé' 'Installé' 'Conservé'
                    continue
                }
                try {
                    Start-Uninstaller $entry
                    $launched++
                    Read-Host "Une fois l'assistant de l'éditeur terminé, appuyez sur Entrée" | Out-Null
                    if (Test-Path -LiteralPath $entry.PSPath) { Add-Result $label 'Installé' 'Installé' 'À vérifier après redémarrage' }
                    else                                      { Add-Result $label 'Installé' 'Absent'   'Appliqué' }
                }
                catch {
                    Add-Result $label 'Installé' 'Installé' "Erreur : $($_.Exception.Message)"
                }
            }
            foreach ($name in @(Get-OtherAntivirus)) {
                Write-Warning "$name est encore déclaré dans Windows. Si c'est toujours le cas après redémarrage, utiliser l'outil de l'éditeur : $(Get-RemovalTool $name)"
            }
        }
        if ($launched -gt 0) {
            Set-Content -Path $repairFlag -Value $stamp
            Save-Report
            Write-Warning 'Redémarrez le poste, puis relancez ce script : il proposera de remettre Defender à neuf.'
            if ((Read-Host 'Redémarrer maintenant ? (o/N)').Trim() -match '^[oOyY]') { Restart-Computer }
            exit 3010
        }
    }
    if ($others.Count -gt 0 -and -not $primary) {
        Save-Report
        Write-Warning "Un autre antivirus est actif : Defender n'est pas l'antivirus principal et ses réglages n'ont pas été modifiés."
        if ($WhatIfPreference) { exit 0 } else { exit 1 }
    }
}
$mpBefore = $null
try { $mpBefore = Get-MpPreference -ErrorAction Stop } catch { Write-Warning 'Les réglages de Defender sont illisibles : la remise à neuf est conseillée.' }

# --- 3. Choix (la première option est le défaut, sauf mention contraire) -----------------
# Si le poste est déjà au niveau maximal, ce niveau devient le défaut : Entrée n'assouplit rien.
$cloudDefault  = 0
$sampleDefault = 0
if (Test-Setting $mpBefore.CloudBlockLevel 6)      { $cloudDefault  = 1 }
if (Test-Setting $mpBefore.SubmitSamplesConsent 3) { $sampleDefault = 1 }

$repairDefault = 1
if (-not $primary -or (Test-Path -Path $repairFlag)) { $repairDefault = 0 }

$choice = [ordered]@{}
$choice.DefenderRepair = Select-Option 'DefenderRepair' 'Remise à neuf de Defender' ([ordered]@{
    Repair = 'Réparer Windows et Defender, retélécharger les signatures, supprimer les exclusions (long)'
    Skip   = 'Ne rien changer'
}) $repairDefault
$choice.CloudLevel = Select-Option 'CloudLevel' 'Analyse cloud des fichiers suspects' ([ordered]@{
    HighPlus      = 'Niveau 4, élevé+ : protection renforcée, quelques faux positifs possibles'
    ZeroTolerance = 'Niveau 6, tolérance zéro : bloque tout exécutable inconnu'
    High          = 'Niveau 2, élevé : moins de faux positifs'
    Skip          = 'Ne rien changer'
}) $cloudDefault
$choice.SampleSubmission = Select-Option 'SampleSubmission' "Envoi automatique d'échantillons à Microsoft" ([ordered]@{
    Safe = 'Échantillons sûrs : fichiers sans données personnelles'
    All  = 'Tous les échantillons : meilleure détection, mais des documents peuvent être envoyés'
    Skip = 'Ne rien changer'
}) $sampleDefault
$choice.UnwantedApps = Select-Option 'UnwantedApps' 'Applications potentiellement indésirables' ([ordered]@{
    Block = 'Bloquer'
    Audit = 'Journaliser sans bloquer'
    Skip  = 'Ne rien changer'
})
$choice.FolderAccess = Select-Option 'FolderAccess' 'Accès contrôlé aux dossiers (anti-ransomware)' ([ordered]@{
    Block = 'Bloquer : des logiciels qui écrivent dans Documents devront être autorisés'
    Audit = 'Journaliser sans bloquer'
    Skip  = 'Ne rien changer'
})
$choice.SmartScreen = Select-Option 'SmartScreen' 'SmartScreen (Windows, Edge, Microsoft Store)' ([ordered]@{
    Block = 'Bloquer, sans contournement possible'
    Warn  = "Avertir, l'utilisateur peut passer outre"
    Skip  = 'Ne rien changer'
})
$choice.MandatoryAslr = Select-Option 'MandatoryAslr' 'ASLR obligatoire (redémarrage requis)' ([ordered]@{
    On   = "Activer : peut bloquer d'anciens logiciels, Git Bash et Cygwin"
    Skip = 'Ne rien changer'
})
$choice.MemoryIntegrity = Select-Option 'MemoryIntegrity' 'Intégrité de la mémoire (redémarrage requis)' ([ordered]@{
    On   = 'Activer : un pilote incompatible peut empêcher le démarrage, tester sur un poste pilote'
    Skip = 'Ne rien changer'
})
$choice.TamperProtection = Select-Option 'TamperProtection' 'Protection contre les falsifications' ([ordered]@{
    Guide = 'Ouvrir la page de réglage en fin de script, puis vérifier'
    Skip  = 'Ne rien changer'
})

if (-not $Unattended -and -not $WhatIfPreference) {
    Write-Host ''
    Write-Host 'Récapitulatif' -ForegroundColor Cyan
    foreach ($key in @($choice.Keys)) { Write-Host ('  {0,-18} {1}' -f $key, $choice[$key]) }
    if ((Read-Host 'Appliquer ces choix ? (O/n)').Trim() -match '^[nN]') {
        Write-Host "Abandon : aucun de ces choix n'a été appliqué."
        exit 0
    }
}

# --- 4. Remise à neuf de Defender ---------------------------------------------------------
# Defender fait partie de Windows 10 et 11 : il se répare, il ne se désinstalle pas.
if ($choice.DefenderRepair -eq 'Repair') {
    Invoke-Step 'Fichiers Windows : DISM' { Invoke-Tool 'dism.exe' '/Online', '/Cleanup-Image', '/RestoreHealth' }
    Invoke-Step 'Fichiers Windows : SFC'  { Invoke-Tool 'sfc.exe' '/scannow' }

    if (-not $managed) {
        $policy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender'
        Remove-RegistryValue 'Blocage de Defender, DisableAntiSpyware' $policy 'DisableAntiSpyware'
        Remove-RegistryValue 'Blocage de Defender, DisableAntiVirus'   $policy 'DisableAntiVirus'
        Remove-RegistryValue 'Blocage du temps réel' "$policy\Real-Time Protection" 'DisableRealtimeMonitoring'
    }
    if (-not (Test-DefenderPrimary (Get-DefenderStatus))) {
        Invoke-Step 'Réactivation de Defender' { Invoke-Tool (Get-MpCmdRun) '-WdEnable'; Wait-Defender }
    }
    Invoke-Step 'Moteur Defender : retour à la version livrée avec Windows' {
        Invoke-Tool (Get-MpCmdRun) '-ResetPlatform'
        Wait-Defender
    }
    $status = Get-DefenderStatus
    if ($status -and $status.IsTamperProtected) {
        # Windows interdit alors de supprimer les signatures : elles n'ont pas pu être altérées
        Invoke-Step 'Signatures : mise à jour' { Invoke-Tool (Get-MpCmdRun) '-SignatureUpdate' }
    }
    else {
        Invoke-Step 'Signatures : suppression et nouveau téléchargement' {
            Invoke-Tool (Get-MpCmdRun) '-SignatureUpdate'    # en cas d'échec, on ne supprime rien
            Invoke-Tool (Get-MpCmdRun) '-RemoveDefinitions', '-All'
            Invoke-Tool (Get-MpCmdRun) '-SignatureUpdate'
        }
    }
    if (-not $managed) {
        Invoke-Step 'Exclusions Defender : sauvegarde puis suppression' {
            $current = Get-MpPreference -ErrorAction Stop
            $saved   = [ordered]@{}
            foreach ($property in 'ExclusionPath', 'ExclusionExtension', 'ExclusionProcess', 'ExclusionIpAddress') {
                $values = @($current.$property | Where-Object { $_ })
                if ($values.Count -gt 0) { $saved[$property] = $values }
            }
            if ($saved.Count -eq 0) { Write-Host '  Aucune exclusion.' }
            else {
                $saved | ConvertTo-Json | Set-Content -Path (Join-Path $logDir "exclusions-$stamp.json") -Encoding UTF8
                foreach ($property in @($saved.Keys)) {
                    $arguments = @{ $property = $saved[$property] }
                    Remove-MpPreference @arguments -ErrorAction Stop
                }
            }
        }
    }
    Invoke-Step 'Analyses et actions sur les menaces : valeurs par défaut' {
        Remove-MpPreference -DisableBehaviorMonitoring -DisableIOAVProtection -DisableScriptScanning `
            -DisableArchiveScanning -LowThreatDefaultAction -ModerateThreatDefaultAction `
            -HighThreatDefaultAction -SevereThreatDefaultAction -ErrorAction Stop
    }
    Invoke-Step 'Application Sécurité Windows : réinitialisation' {
        $app = Get-AppxPackage -AllUsers -Name 'Microsoft.SecHealthUI'
        if ($app -and (Get-Command -Name Reset-AppxPackage -ErrorAction SilentlyContinue)) { $app | Reset-AppxPackage }
        else { Write-Host '  Intégrée à cette version de Windows, déjà vérifiée par SFC.' }
    }
    if (-not $WhatIfPreference -and -not ($report | Where-Object { $_.Resultat -like 'Erreur*' })) {
        Remove-Item -Path $repairFlag -ErrorAction SilentlyContinue
    }
}

if (-not (Test-DefenderPrimary (Get-DefenderStatus))) {
    Save-Report
    Write-Warning "Defender n'est pas actif : le durcissement est arrêté ici. Redémarrez, puis relancez le script."
    if ($WhatIfPreference) { exit 0 } else { exit 1 }
}
$mpBefore = Get-MpPreference -ErrorAction Stop

# --- 5. Réglages Defender ---------------------------------------------------------------
# Value = valeur à appliquer ; Expected = valeur numérique attendue à la relecture
$settings = @(
    @{ Name = 'DisableRealtimeMonitoring'; Value = $false;     Expected = 0 }
    @{ Name = 'MAPSReporting';             Value = 'Advanced'; Expected = 2 }
)
switch ($choice.SampleSubmission) {
    'Safe' { $settings += @{ Name = 'SubmitSamplesConsent'; Value = 'SendSafeSamples'; Expected = 1 } }
    'All'  { $settings += @{ Name = 'SubmitSamplesConsent'; Value = 'SendAllSamples';  Expected = 3 } }
}
$settings += @{ Name = 'DisableBlockAtFirstSeen'; Value = $false; Expected = 0 }
switch ($choice.CloudLevel) {
    'High'          { $settings += @{ Name = 'CloudBlockLevel'; Value = 'High';          Expected = 2 } }
    'HighPlus'      { $settings += @{ Name = 'CloudBlockLevel'; Value = 'HighPlus';      Expected = 4 } }
    'ZeroTolerance' { $settings += @{ Name = 'CloudBlockLevel'; Value = 'ZeroTolerance'; Expected = 6 } }
}
$settings += @{ Name = 'CloudExtendedTimeout';                Value = 50;    Expected = 50 }
$settings += @{ Name = 'SignatureUpdateInterval';             Value = 1;     Expected = 1 }
$settings += @{ Name = 'CheckForSignaturesBeforeRunningScan'; Value = $true; Expected = 1 }
switch ($choice.UnwantedApps) {
    'Block' { $settings += @{ Name = 'PUAProtection'; Value = 'Enabled';   Expected = 1 } }
    'Audit' { $settings += @{ Name = 'PUAProtection'; Value = 'AuditMode'; Expected = 2 } }
}
switch ($choice.FolderAccess) {
    'Block' { $settings += @{ Name = 'EnableControlledFolderAccess'; Value = 'Enabled';   Expected = 1 } }
    'Audit' { $settings += @{ Name = 'EnableControlledFolderAccess'; Value = 'AuditMode'; Expected = 2 } }
}

foreach ($s in $settings) {
    $s.Before = $mpBefore.($s.Name)
    if (Test-Setting $s.Before $s.Expected) {
        $s.Result = 'Déjà conforme'
    }
    elseif (-not $cmdlet.ShouldProcess($s.Name, "Définir à $($s.Value)")) {
        $s.Result = 'Non appliqué (simulation)'
    }
    else {
        $arguments = @{ ($s.Name) = $s.Value }
        try {
            Set-MpPreference @arguments -ErrorAction Stop
            $s.Result = 'Appliqué'
        }
        catch {
            $s.Result = "Erreur : $($_.Exception.Message)"
        }
    }
}

# Relecture : Windows peut ignorer un réglage sans renvoyer d'erreur
if (-not $WhatIfPreference) { Start-Sleep -Seconds 2 }
$mpAfter = Get-MpPreference -ErrorAction Stop
foreach ($s in $settings) {
    $current = $mpAfter.($s.Name)
    if ($s.Result -eq 'Appliqué' -and -not (Test-Setting $current $s.Expected)) {
        $s.Result = 'Ignoré (GPO, Intune ou protection contre les falsifications déjà active)'
    }
    Add-Result $s.Name $s.Before $current $s.Result
}

# --- 6. SmartScreen ---------------------------------------------------------------------
if ($choice.SmartScreen -ne 'Skip') {
    $system  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
    $edge    = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
    $store   = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppHost'
    $prevent = [int]($choice.SmartScreen -eq 'Block')

    Set-RegistryValue 'SmartScreen Windows'                 $system 'EnableSmartScreen'     1
    Set-RegistryValue 'SmartScreen Windows, niveau'         $system 'ShellSmartScreenLevel' $choice.SmartScreen 'String'
    Set-RegistryValue 'SmartScreen Edge'                    $edge   'SmartScreenEnabled'    1
    Set-RegistryValue 'SmartScreen Edge, indésirables'      $edge   'SmartScreenPuaEnabled' 1
    Set-RegistryValue 'SmartScreen Edge, sites bloqués'     $edge   'PreventSmartScreenPromptOverride'         $prevent
    Set-RegistryValue 'SmartScreen Edge, fichiers bloqués'  $edge   'PreventSmartScreenPromptOverrideForFiles' $prevent
    Set-RegistryValue 'SmartScreen Store (utilisateur)'     $store  'EnableWebContentEvaluation' 1

    if (-not $managed) {
        Write-Warning "Poste non géré : Edge peut ignorer ses stratégies SmartScreen, à vérifier dans les paramètres d'Edge."
    }
}

# --- 7. ASLR obligatoire ----------------------------------------------------------------
if ($choice.MandatoryAslr -eq 'On') {
    $label = 'ASLR obligatoire'
    try {
        $old = "$((Get-ProcessMitigation -System).Aslr.ForceRelocateImages)"
        if ($old -eq 'ON') {
            Add-Result $label $old $old 'Déjà conforme'
        }
        elseif (-not $cmdlet.ShouldProcess('Système', "Activer l'ASLR obligatoire")) {
            Add-Result $label $old $old 'Non appliqué (simulation)'
        }
        else {
            Get-ProcessMitigation -RegistryConfigFilePath (Join-Path $logDir "exploit-protection-$stamp.xml")
            Set-ProcessMitigation -System -Enable ForceRelocateImages, BottomUp
            $new = "$((Get-ProcessMitigation -System).Aslr.ForceRelocateImages)"
            if ($new -eq 'ON') { Add-Result $label $old $new 'Appliqué' }
            else               { Add-Result $label $old $new 'Ignoré (GPO ou Intune ?)' }
        }
    }
    catch {
        Add-Result $label $null $null "Erreur : $($_.Exception.Message)"
    }
    if (Test-Path "$env:ProgramFiles\Git\usr\bin\bash.exe") {
        Write-Warning "Git Bash est installé et ne fonctionne pas avec l'ASLR obligatoire : voir les exceptions dans le README."
    }
}

# --- 8. Intégrité de la mémoire (sans verrou UEFI, donc réversible) -----------------------
if ($choice.MemoryIntegrity -eq 'On') {
    $guard = Get-CimInstance -ClassName Win32_DeviceGuard -Namespace 'root\Microsoft\Windows\DeviceGuard' -ErrorAction SilentlyContinue
    if ($guard -and $guard.SecurityServicesRunning -contains 2) {
        Add-Result 'Intégrité de la mémoire' 'Active' 'Active' 'Déjà conforme'
    }
    else {
        $vbs  = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
        $hvci = "$vbs\Scenarios\HypervisorEnforcedCodeIntegrity"
        Set-RegistryValue 'VBS'                                  $vbs  'EnableVirtualizationBasedSecurity' 1
        Set-RegistryValue 'VBS, démarrage sécurisé'              $vbs  'RequirePlatformSecurityFeatures'   1 -OnlyIfMissing
        Set-RegistryValue 'VBS, verrou UEFI'                     $vbs  'Locked'       0 -OnlyIfMissing
        Set-RegistryValue 'Intégrité de la mémoire'              $hvci 'Enabled'      1
        Set-RegistryValue 'Intégrité de la mémoire, verrou UEFI' $hvci 'Locked'       0 -OnlyIfMissing
        Set-RegistryValue 'Intégrité de la mémoire, interface'   $hvci 'WasEnabledBy' 2 -OnlyIfMissing
    }
}

# --- 9. Protection contre les falsifications ----------------------------------------------
# En dernier, car une fois active elle verrouille une partie des réglages ci-dessus.
# Microsoft ne permet pas de l'activer en PowerShell : le script ouvre la page, puis vérifie.
if ($choice.TamperProtection -eq 'Guide') {
    $label = 'Protection contre les falsifications'
    $old   = [bool](Get-MpComputerStatus -ErrorAction Stop).IsTamperProtected
    if ($old) {
        Add-Result $label $old $old 'Déjà conforme'
    }
    elseif ($WhatIfPreference) {
        Add-Result $label $old $old 'Non appliqué (simulation)'
    }
    elseif ($Unattended) {
        Add-Result $label $old $old 'À activer dans Sécurité Windows, Intune ou le portail Defender'
    }
    else {
        Write-Host ''
        Write-Host 'Protection contre les falsifications' -ForegroundColor Cyan
        Write-Host '  Windows réserve cet interrupteur à une action humaine. La page va s''ouvrir :'
        Write-Host '  Protection contre les virus et menaces > Gérer les paramètres > Protection contre les falsifications.'
        try   { Start-Process 'windowsdefender://threatsettings' }
        catch { Start-Process 'ms-settings:windowsdefender' }
        Read-Host "Activez l'interrupteur, puis appuyez sur Entrée" | Out-Null
        Start-Sleep -Seconds 2
        $new = [bool](Get-MpComputerStatus -ErrorAction Stop).IsTamperProtected
        if ($new) { Add-Result $label $old $new 'Appliqué' }
        else      { Add-Result $label $old $new 'Toujours inactive' }
    }
}

# --- 10. Bilan --------------------------------------------------------------------------
Save-Report
$status = Get-MpComputerStatus -ErrorAction Stop
if (-not $status.RealTimeProtectionEnabled) { Write-Warning 'La protection en temps réel est inactive.' }
if ($status.AntivirusSignatureAge -gt 1)    { Write-Warning "Les signatures datent de $($status.AntivirusSignatureAge) jours : lancer Windows Update." }

Write-Host 'Test de la connexion au cloud Defender :'
try { Invoke-Tool (Get-MpCmdRun) '-ValidateMapsConnection' }
catch { Write-Warning "Connexion au cloud Defender en échec, l'analyse cloud ne protège pas ce poste : $($_.Exception.Message)" }

$needReboot = $report | Where-Object { $_.Resultat -eq 'Appliqué' -and $_.Reglage -match '^(ASLR|VBS|Intégrité|Moteur|Fichiers)' }
if ($needReboot) {
    Write-Warning "Lancez Windows Update et redémarrez le poste, puis relancez le script avec -WhatIf : tout doit être déjà conforme."
}

# Codes retour : 1 = erreur ou réglage ignoré, 3010 = redémarrage nécessaire, 0 = terminé
if ($report | Where-Object { $_.Resultat -like 'Erreur*' -or $_.Resultat -like 'Ignor*' }) { exit 1 }
if ($needReboot) { exit 3010 }
exit 0
