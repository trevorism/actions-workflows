param(
    [Parameter(Mandatory)]
    [string]$AppYaml
)

$ErrorActionPreference = 'Stop'

$lines = [System.Collections.Generic.List[string]]::new(
    [string[]]@(Get-Content -LiteralPath $AppYaml | Where-Object { $_ -notmatch '^service_account:' })
)

function Set-SingleInstance([System.Collections.Generic.List[string]]$Lines) {
    if ($Lines.FindIndex([Predicate[string]] { param($line) $line -match '^manual_scaling:' }) -ge 0) {
        return 'manual_scaling left unchanged'
    }

    $header = $Lines.FindIndex([Predicate[string]] { param($line) $line -match '^(automatic|basic)_scaling:' })
    if ($header -lt 0) {
        $Lines.Add('automatic_scaling:')
        $Lines.Add('  max_instances: 1')
        return 'automatic_scaling capped at one instance'
    }

    $indent = '  '
    $existing = -1
    $child = $header + 1
    while ($child -lt $Lines.Count -and $Lines[$child] -match '^(\s+)\S') {
        if ($child -eq $header + 1) { $indent = $Matches[1] }
        if ($Lines[$child] -match '^\s+max_instances:') { $existing = $child }
        $child++
    }

    if ($existing -ge 0) {
        $Lines[$existing] = "${indent}max_instances: 1"
    } else {
        $Lines.Insert($header + 1, "${indent}max_instances: 1")
    }
    return ($Lines[$header] -replace ':.*$', ' capped at one instance')
}

$outcome = Set-SingleInstance $lines
Set-Content -LiteralPath $AppYaml -Value $lines
Write-Host "Candidate runs as the default App Engine service account; $outcome"
