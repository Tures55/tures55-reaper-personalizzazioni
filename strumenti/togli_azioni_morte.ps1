# togli_azioni_morte.ps1
# Toglie da reaper-kb.ini le azioni (righe SCR) che puntano a script che non esistono più,
# e le scorciatoie (KEY) legate a quelle azioni. Fa prima una copia reaper-kb.ini.bak-<data>.
# REAPER riscrive reaper-kb.ini: lo script lavora solo a REAPER chiuso.
#   -Aspetta   se REAPER è aperto, aspetta che venga chiuso (fino a 24 ore) invece di uscire
param(
    [string]$Risorse = "$env:APPDATA\REAPER",
    [switch]$Aspetta
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding($false)
$Risorse = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Risorse).TrimEnd('\')
$kb = Join-Path $Risorse 'reaper-kb.ini'

$limite = (Get-Date).AddHours(24)
while (Get-Process reaper -ErrorAction SilentlyContinue | Where-Object {
        ($Risorse -ieq "$env:APPDATA\REAPER" -and $_.Path -notlike '*\Temp\*') -or ($_.Path -and (Split-Path $_.Path -Parent) -ieq $Risorse) }) {
    if (-not $Aspetta) { Write-Host "REAPER e' aperto: chiudilo (salvando) e rilancia."; exit 1 }
    if ((Get-Date) -gt $limite) { Write-Host 'REAPER e'' rimasto aperto per 24 ore: rinuncio.'; exit 1 }
    Start-Sleep -Seconds 20
}
Start-Sleep -Seconds 5   # lascia a REAPER il tempo di finire di scrivere i file

$righe = [IO.File]::ReadAllLines($kb, $utf8)
$morti = @{}
foreach ($r in $righe) {
    if ($r -match '^SCR\s+\S+\s+\S+\s+(\S+)\s+"[^"]*"\s+(.+)$') {
        $f = $Matches[2].Trim().Trim('"')
        $p = if ([IO.Path]::IsPathRooted($f)) { $f } else { Join-Path (Join-Path $Risorse 'Scripts') $f }
        # disco scollegato: lo script potrebbe esserci ancora, non e' un'azione morta
        $radice = [IO.Path]::GetPathRoot($p)
        if ($radice -and -not (Test-Path -LiteralPath $radice)) { continue }
        if (-not (Test-Path -LiteralPath $p)) { $morti[$Matches[1]] = $f }
    }
}
if ($morti.Count -eq 0) { Write-Host 'Nessuna azione morta.'; exit 0 }
$tenute = foreach ($r in $righe) {
    if ($r -match '^SCR\s+\S+\s+\S+\s+(\S+)\s' -and $morti.ContainsKey($Matches[1])) { continue }
    if ($r -match '^KEY\s+\S+\s+\S+\s+_?(\S+)\s' -and $morti.ContainsKey($Matches[1])) { continue }
    $r
}
Copy-Item -LiteralPath $kb "$kb.bak-$(Get-Date -Format yyyyMMdd_HHmmss)"
[IO.File]::WriteAllLines($kb, [string[]]$tenute, $utf8)
Write-Host "Tolte $($morti.Count) azioni morte ($($righe.Count - @($tenute).Count) righe):"
$morti.Values | Sort-Object | ForEach-Object { Write-Host "  - $_" }
