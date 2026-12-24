<#
.SYNOPSIS
    Analyse les scripts du dépôt avec PSScriptAnalyzer et écrit le résultat au format SARIF 2.1.0,
    attendu par Code scanning. À lancer depuis la racine du dépôt, avec PowerShell 7.
#>
[CmdletBinding()]
param([Parameter(Mandatory)] [string]$Sortie)

$ErrorActionPreference = 'Stop'
$niveaux = @{ ParseError = 'error'; Error = 'error'; Warning = 'warning'; Information = 'note' }
$racine  = (Get-Location).Path
$alertes = @(Invoke-ScriptAnalyzer -Path $racine -Recurse -Settings (Join-Path $racine 'PSScriptAnalyzerSettings.psd1'))

$regles = @($alertes | Select-Object -ExpandProperty RuleName -Unique | ForEach-Object {
    [ordered]@{ id = $_; shortDescription = @{ text = $_ } }
})
$resultats = @($alertes | ForEach-Object {
    [ordered]@{
        ruleId    = $_.RuleName
        level     = $niveaux["$($_.Severity)"]
        message   = @{ text = $_.Message }
        locations = @(@{
            physicalLocation = @{
                artifactLocation = @{ uri = [IO.Path]::GetRelativePath($racine, $_.ScriptPath).Replace('\', '/') }
                region           = @{ startLine = [Math]::Max(1, [int]$_.Line) }
            }
        })
    }
})

[ordered]@{
    '$schema' = 'https://json.schemastore.org/sarif-2.1.0.json'
    version   = '2.1.0'
    runs      = @([ordered]@{
        tool    = @{ driver = [ordered]@{
            name           = 'PSScriptAnalyzer'
            informationUri = 'https://github.com/PowerShell/PSScriptAnalyzer'
            rules          = $regles
        } }
        results = $resultats
    })
} | ConvertTo-Json -Depth 12 | Set-Content -Path $Sortie -Encoding utf8

Write-Host "$($alertes.Count) alerte(s)"
