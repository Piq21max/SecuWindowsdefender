#Requires -Version 5.1
# Banc de test simulé : le vrai script est exécuté, seules les commandes qui touchent
# Windows sont remplacées par un poste factice (Defender, registre, logiciels, réponses).
# Aucune modification du poste qui lance les tests. Session administrateur nécessaire.

BeforeAll {
    $script:Cible = Join-Path (Split-Path -Path $PSScriptRoot -Parent) 'Set-DefenderHardening.ps1'
    $script:VraiProgramData = $env:ProgramData

    # Lance le script et renvoie son code retour
    function Invoke-Cible {
        param([hashtable]$Options = @{})
        $global:LASTEXITCODE = 0
        & $script:Cible @Options *> $null
        return $global:LASTEXITCODE
    }

    # Lignes du rapport CSV écrit par le script
    function Get-Rapport {
        $dossier = Join-Path $env:ProgramData 'DefenderHardening'
        Get-ChildItem -Path $dossier -Filter 'rapport-*.csv' | Sort-Object -Property LastWriteTime |
            Select-Object -Last 1 | ForEach-Object { Import-Csv -Path $_.FullName -UseCulture -Encoding UTF8 }
    }

    function New-Programme {
        param([string]$Nom, [string]$Commande, [string]$Cle = 'Produit')
        [pscustomobject]@{
            DisplayName = $Nom; UninstallString = $Commande; SystemComponent = $null
            PSChildName = $Cle; PSPath = "HKLM:\Uninstall\$Cle"
        }
    }

    $script:Dossiers = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System',
                       'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
}

Describe 'Set-DefenderHardening.ps1' {
    BeforeEach {
        # --- Poste factice : Windows personnel, Defender actif, réglages au minimum
        $env:ProgramData = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $script:Mp = [ordered]@{
            DisableRealtimeMonitoring = $true; MAPSReporting = 0; SubmitSamplesConsent = 2
            DisableBlockAtFirstSeen = $true; CloudBlockLevel = 0; CloudExtendedTimeout = 0
            SignatureUpdateInterval = 0; CheckForSignaturesBeforeRunningScan = $false
            PUAProtection = 0; EnableControlledFolderAccess = 0
            ExclusionPath = @('C:\Jeux'); ExclusionExtension = $null; ExclusionProcess = $null; ExclusionIpAddress = $null
        }
        $script:Etat = [ordered]@{
            AMRunningMode = 'Normal'; AntivirusEnabled = $true; RealTimeProtectionEnabled = $true
            IsTamperProtected = $true; AntivirusSignatureAge = 0
        }
        $script:Registre         = @{}
        $script:Programmes       = @()
        $script:Antivirus        = @()
        $script:Domaine          = $false
        $script:Aslr             = 'NOTSET'
        $script:ServicesVbs      = @(0)
        $script:Refuses          = @()        # réglages que Windows ignore sans erreur
        $script:Signature        = 'Valid'
        $script:CodeSignatures   = 0          # code retour de MpCmdRun -SignatureUpdate
        $script:Lances           = New-Object 'System.Collections.Generic.List[string]'
        $script:Reponses         = New-Object 'System.Collections.Queue'

        # --- Defender
        Mock Get-MpComputerStatus { [pscustomobject]$script:Etat }
        Mock Get-MpPreference { [pscustomobject]$script:Mp }
        Mock Set-MpPreference {
            foreach ($nom in @($PesterBoundParameters.Keys)) {
                if ($script:Mp.Contains($nom) -and $script:Refuses -notcontains $nom) {
                    $valeur = $PesterBoundParameters[$nom]
                    if ($valeur -is [enum]) { $valeur = [int]$valeur }
                    $script:Mp[$nom] = $valeur
                }
            }
        }
        Mock Remove-MpPreference { if ($ExclusionPath) { $script:Mp.ExclusionPath = $null } }
        Mock Get-ProcessMitigation {
            if ($System) { [pscustomobject]@{ Aslr = [pscustomobject]@{ ForceRelocateImages = $script:Aslr } } }
        }
        Mock Set-ProcessMitigation { $script:Aslr = 'ON' }

        # --- Windows
        Mock Get-CimInstance {
            switch ($ClassName) {
                'Win32_ComputerSystem' { [pscustomobject]@{ PartOfDomain = $script:Domaine } }
                'Win32_Service'        { [pscustomobject]@{ PathName = '"C:\Defender\MsMpEng.exe"' } }
                'Win32_DeviceGuard'    { [pscustomobject]@{ SecurityServicesRunning = $script:ServicesVbs } }
                'AntiVirusProduct'     { $script:Antivirus | ForEach-Object { [pscustomobject]@{ displayName = $_ } } }
            }
        }
        Mock dsregcmd.exe { 'AzureAdJoined : NO' }
        Mock Get-ItemProperty {
            if ("$Path" -like '*Uninstall*') { return $script:Programmes }
            $cle = "$Path\$Name"
            if ($script:Registre.ContainsKey($cle)) { [pscustomobject]@{ "$Name" = $script:Registre[$cle] } }
        }
        Mock New-ItemProperty { $script:Registre["$Path\$Name"] = $Value }
        Mock Remove-ItemProperty { $script:Registre.Remove("$Path\$Name") }
        Mock Test-Path {
            if ("$LiteralPath" -like 'HK*') { return $false }     # entrée de désinstallation disparue
            if ("$Path" -like 'HK*') { return $true }
            Microsoft.PowerShell.Management\Test-Path @PesterBoundParameters
        }
        Mock Get-AuthenticodeSignature { [pscustomobject]@{ Status = $script:Signature } }
        Mock Get-AppxPackage { }
        Mock Start-Process {
            $script:Lances.Add("$(Split-Path -Path $FilePath -Leaf) $ArgumentList".Trim())
            if ($PassThru) {
                $code = 0
                if ("$ArgumentList" -like '*-SignatureUpdate*') { $code = $script:CodeSignatures }
                [pscustomobject]@{ ExitCode = $code }
            }
        }
        Mock Start-Sleep { }
        Mock Restart-Computer { }
        Mock Read-Host {
            if ($script:Reponses.Count -eq 0) { throw "Question inattendue : $Prompt" }
            $script:Reponses.Dequeue()
        }
    }

    AfterEach { $env:ProgramData = $script:VraiProgramData }

    Context 'Sans question, sur un poste personnel' {
        It 'applique la valeur la plus stricte à <Nom>' -ForEach @(
            @{ Nom = 'DisableRealtimeMonitoring';           Attendu = 0 }
            @{ Nom = 'MAPSReporting';                       Attendu = 2 }
            @{ Nom = 'SubmitSamplesConsent';                Attendu = 1 }
            @{ Nom = 'DisableBlockAtFirstSeen';             Attendu = 0 }
            @{ Nom = 'CloudBlockLevel';                     Attendu = 4 }
            @{ Nom = 'CloudExtendedTimeout';                Attendu = 50 }
            @{ Nom = 'SignatureUpdateInterval';             Attendu = 1 }
            @{ Nom = 'CheckForSignaturesBeforeRunningScan'; Attendu = 1 }
            @{ Nom = 'PUAProtection';                       Attendu = 1 }
            @{ Nom = 'EnableControlledFolderAccess';        Attendu = 1 }
        ) {
            Invoke-Cible @{ Unattended = $true } | Out-Null
            [int]$script:Mp[$Nom] | Should -Be $Attendu
        }

        It 'bloque les applications inconnues avec SmartScreen, sans contournement' {
            Invoke-Cible @{ Unattended = $true } | Out-Null
            $script:Registre['HKLM:\SOFTWARE\Policies\Microsoft\Windows\System\EnableSmartScreen'] | Should -Be 1
            $script:Registre['HKLM:\SOFTWARE\Policies\Microsoft\Windows\System\ShellSmartScreenLevel'] | Should -Be 'Block'
            $script:Registre['HKLM:\SOFTWARE\Policies\Microsoft\Edge\PreventSmartScreenPromptOverride'] | Should -Be 1
        }

        It 'active l''intégrité de la mémoire sans verrou UEFI' {
            Invoke-Cible @{ Unattended = $true } | Out-Null
            $cle = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard'
            $script:Registre["$cle\Scenarios\HypervisorEnforcedCodeIntegrity\Enabled"] | Should -Be 1
            $script:Registre["$cle\Scenarios\HypervisorEnforcedCodeIntegrity\Locked"] | Should -Be 0
        }

        It 'demande un redémarrage (code 3010), puis ne change plus rien au second passage (code 0)' {
            Invoke-Cible @{ Unattended = $true } | Should -Be 3010
            $script:ServicesVbs = @(2)
            Invoke-Cible @{ Unattended = $true } | Should -Be 0
            (Get-Rapport).Resultat | Sort-Object -Unique | Should -Be 'Déjà conforme'
        }

        It 'ne lance ni remise à neuf ni suppression d''exclusion quand Defender fonctionne' {
            Invoke-Cible @{ Unattended = $true } | Out-Null
            $script:Mp.ExclusionPath | Should -Be 'C:\Jeux'
            $script:Lances -match 'dism|sfc|RemoveDefinitions' | Should -BeNullOrEmpty
        }

        It 'signale un réglage que Windows a ignoré et renvoie 1' {
            $script:Refuses = @('CloudBlockLevel')
            Invoke-Cible @{ Unattended = $true } | Should -Be 1
            (Get-Rapport | Where-Object { $_.Reglage -eq 'CloudBlockLevel' }).Resultat | Should -BeLike 'Ignoré*'
        }

        It 'n''abaisse pas une analyse cloud déjà en tolérance zéro' {
            $script:Mp.CloudBlockLevel = 6
            Invoke-Cible @{ Unattended = $true } | Out-Null
            $script:Mp.CloudBlockLevel | Should -Be 6
        }

        It 'conserve un verrou UEFI déjà posé' {
            $verrou = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Locked'
            $script:Registre[$verrou] = 1
            Invoke-Cible @{ Unattended = $true } | Out-Null
            $script:Registre[$verrou] | Should -Be 1
        }

        It 'signale une connexion au cloud en échec sans s''arrêter' {
            Mock Start-Process { [pscustomobject]@{ ExitCode = 1 } }
            $avertissements = & $script:Cible -Unattended 3>&1 6> $null | Out-String
            $avertissements | Should -Match 'cloud'
        }
    }

    Context 'Choix de l''utilisateur' {
        It 'ne modifie rien avec -WhatIf' {
            Invoke-Cible @{ WhatIf = $true; Unattended = $true; DefenderRepair = 'Repair' } | Should -Be 0
            Should -Invoke Set-MpPreference -Times 0 -Exactly
            Should -Invoke Remove-MpPreference -Times 0 -Exactly
            Should -Invoke New-ItemProperty -Times 0 -Exactly
            Should -Invoke Set-ProcessMitigation -Times 0 -Exactly
            $script:Lances | Where-Object { $_ -notlike '*-ValidateMapsConnection' } | Should -BeNullOrEmpty
            Test-Path -Path $env:ProgramData | Should -BeFalse
        }

        It 'laisse intact ce qui est réglé sur Skip' {
            $options = @{ Unattended = $true; CloudLevel = 'Skip'; FolderAccess = 'Skip'; SmartScreen = 'Skip'
                MandatoryAslr = 'Skip'; MemoryIntegrity = 'Skip' }
            Invoke-Cible $options | Should -Be 0
            $script:Mp.CloudBlockLevel | Should -Be 0
            $script:Mp.EnableControlledFolderAccess | Should -Be 0
            $script:Aslr | Should -Be 'NOTSET'
            $script:Registre.Count | Should -Be 0
        }

        It 'propose un menu : Entrée retient le choix strict, une réponse fausse est redemandée' {
            # Remise à neuf, cloud (9 puis 3 = High), échantillons, applications, dossiers (2 = Audit),
            # SmartScreen, ASLR, mémoire, falsifications, confirmation
            '', '9', '3', '', '', '2', '', '', '', '', 'o' | ForEach-Object { $script:Reponses.Enqueue($_) }
            Invoke-Cible | Should -Be 3010
            $script:Mp.CloudBlockLevel | Should -Be 2
            $script:Mp.EnableControlledFolderAccess | Should -Be 2
            $script:Mp.PUAProtection | Should -Be 1
            $script:Reponses.Count | Should -Be 0
        }

        It 'n''applique rien si le récapitulatif est refusé' {
            1..9 | ForEach-Object { $script:Reponses.Enqueue('') }
            $script:Reponses.Enqueue('n')
            Invoke-Cible | Should -Be 0
            Should -Invoke Set-MpPreference -Times 0 -Exactly
        }

        It 'ouvre Sécurité Windows quand la protection contre les falsifications est inactive' {
            $script:Etat.IsTamperProtected = $false
            1..11 | ForEach-Object { $script:Reponses.Enqueue('') }
            Invoke-Cible | Out-Null
            Should -Invoke Start-Process -ParameterFilter { $FilePath -like 'windowsdefender:*' } -Times 1 -Exactly
            (Get-Rapport | Where-Object { $_.Reglage -like '*falsifications' }).Resultat | Should -Be 'Toujours inactive'
        }
    }

    Context 'Autre antivirus présent' {
        BeforeEach {
            $script:Antivirus  = @('Avast Antivirus')
            $script:Programmes = @(New-Programme -Nom 'Avast Free Antivirus' -Commande '"C:\Program Files\Avast\instup.exe" /uninstall')
            $script:Etat.AMRunningMode = 'Not running'
            $script:Etat.AntivirusEnabled = $false
        }

        It 'ne désinstalle rien sans confirmation humaine (-Unattended) et ne touche pas à Defender' {
            Invoke-Cible @{ Unattended = $true; OtherAntivirus = 'Remove' } | Should -Be 1
            $script:Lances.Count | Should -Be 0
            Should -Invoke Set-MpPreference -Times 0 -Exactly
        }

        It 'lance le programme de l''éditeur après confirmation, puis demande un redémarrage' {
            'o', '', 'n' | ForEach-Object { $script:Reponses.Enqueue($_) }
            Invoke-Cible @{ OtherAntivirus = 'Remove' } | Should -Be 3010
            $script:Lances | Should -Be 'instup.exe /uninstall'
            Should -Invoke Restart-Computer -Times 0 -Exactly
        }

        It 'ne lance rien si la confirmation est refusée' {
            $script:Reponses.Enqueue('')
            Invoke-Cible @{ OtherAntivirus = 'Remove' } | Should -Be 1
            $script:Lances.Count | Should -Be 0
        }

        It 'désinstalle un paquet MSI avec msiexec /x, sans redémarrage forcé' {
            $guid = '{11111111-2222-3333-4444-555555555555}'
            $script:Programmes = @(New-Programme -Nom 'ESET Security' -Commande "MsiExec.exe /I$guid" -Cle $guid)
            'o', '', 'n' | ForEach-Object { $script:Reponses.Enqueue($_) }
            Invoke-Cible @{ OtherAntivirus = 'Remove' } | Out-Null
            $script:Lances | Should -Be "msiexec.exe /x $guid /norestart"
        }

        It 'refuse un programme de désinstallation non signé' {
            $script:Signature = 'NotSigned'
            $script:Reponses.Enqueue('o')
            Invoke-Cible @{ OtherAntivirus = 'Remove' } | Should -Be 1
            $script:Lances.Count | Should -Be 0
        }

        It 'ne désinstalle rien sur un poste géré : <Cas>' -ForEach @(
            @{ Cas = 'domaine'; Domaine = $true;  Jonction = 'AzureAdJoined : NO' }
            @{ Cas = 'Entra';   Domaine = $false; Jonction = 'AzureAdJoined : YES' }
        ) {
            $script:Domaine  = $Domaine
            $script:Jonction = $Jonction
            Mock dsregcmd.exe { $script:Jonction }
            Invoke-Cible @{ OtherAntivirus = 'Remove' } | Should -Be 1
            $script:Lances.Count | Should -Be 0
        }

        It 'propose la remise à neuf au passage qui suit la désinstallation' {
            'o', '', 'n' | ForEach-Object { $script:Reponses.Enqueue($_) }
            Invoke-Cible @{ OtherAntivirus = 'Remove' } | Out-Null
            # Après redémarrage : l'antivirus a disparu, Defender a repris la main
            $script:Antivirus = @(); $script:Programmes = @(); $script:Lances.Clear()
            $script:Etat.AMRunningMode = 'Normal'; $script:Etat.AntivirusEnabled = $true
            Invoke-Cible @{ Unattended = $true } | Out-Null
            $script:Lances -match '^dism' | Should -Not -BeNullOrEmpty
            # Une fois faite, elle n'est plus proposée
            $script:Lances.Clear()
            Invoke-Cible @{ Unattended = $true } | Out-Null
            $script:Lances -match '^dism' | Should -BeNullOrEmpty
        }
    }

    Context 'Remise à neuf de Defender' {
        It 'répare Windows avant Defender, puis retélécharge les signatures' {
            Invoke-Cible @{ Unattended = $true; DefenderRepair = 'Repair' } | Out-Null
            $script:Lances[0..5] | Should -Be @(
                'dism.exe /Online /Cleanup-Image /RestoreHealth', 'sfc.exe /scannow', 'MpCmdRun.exe -ResetPlatform'
                'MpCmdRun.exe -SignatureUpdate', 'MpCmdRun.exe -RemoveDefinitions -All', 'MpCmdRun.exe -SignatureUpdate'
            )
        }

        It 'garde les signatures en place si le téléchargement échoue' {
            $script:CodeSignatures = 2
            Invoke-Cible @{ Unattended = $true; DefenderRepair = 'Repair' } | Should -Be 1
            $script:Lances -match 'RemoveDefinitions' | Should -BeNullOrEmpty
        }

        It 'sauvegarde les exclusions avant de les supprimer' {
            Invoke-Cible @{ Unattended = $true; DefenderRepair = 'Repair' } | Out-Null
            $script:Mp.ExclusionPath | Should -BeNullOrEmpty
            $copie = Get-ChildItem -Path (Join-Path $env:ProgramData 'DefenderHardening') -Filter 'exclusions-*.json'
            (Get-Content -Path $copie.FullName -Raw | ConvertFrom-Json).ExclusionPath | Should -Be 'C:\Jeux'
        }

        It 'supprime la valeur de registre qui désactive Defender' {
            $script:Registre['HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\DisableAntiSpyware'] = 1
            Invoke-Cible @{ Unattended = $true; DefenderRepair = 'Repair' } | Out-Null
            $script:Registre.ContainsKey('HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\DisableAntiSpyware') | Should -BeFalse
        }

        It 'respecte les exclusions et les stratégies d''un poste géré' {
            $script:Domaine = $true
            $script:Registre['HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\DisableAntiSpyware'] = 1
            Invoke-Cible @{ Unattended = $true; DefenderRepair = 'Repair' } | Out-Null
            $script:Mp.ExclusionPath | Should -Be 'C:\Jeux'
            $script:Registre['HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\DisableAntiSpyware'] | Should -Be 1
        }
    }
}
