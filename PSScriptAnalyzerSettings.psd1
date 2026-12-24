@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # Script interactif : le menu et le bilan s'affichent à l'écran
        'PSAvoidUsingWriteHost'
        # La simulation (-WhatIf) est gérée par le script lui-même, pas par chaque fonction
        'PSUseShouldProcessForStateChangingFunctions'
        'PSShouldProcess'
        # « Antivirus » est pris à tort pour un pluriel anglais
        'PSUseSingularNouns'
    )
    Rules        = @{
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.4')
        }
    }
}
