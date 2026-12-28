# installa.ps1 - ricrea le personalizzazioni di REAPER su un REAPER appena installato
# Uso:  doppio clic su installa.bat   (oppure: powershell -ExecutionPolicy Bypass -File installa.ps1)
#   -Risorse <cartella>       cartella delle risorse di REAPER (normale: %APPDATA%\REAPER; portable: la cartella di reaper.exe)
#   -SenzaTures55Voice        non aggiunge pulsante, menu, tasti e avvio degli script di Tures55 Voice
#   -SenzaEstensioni          non installa SWS, ReaPack e js_ReaScriptAPI
#   -CartellaEstensioni <c>   prende le estensioni (.dll) da questa cartella invece di scaricarle
#   -SenzaLingua / -SenzaTema non mette la lingua italiana / il tema (la lingua va messa in lingua\, vedi README)
#   -SenzaConteggio           spegne il conteggio anonimo dei computer (vedi README); la scelta resta anche rilanciando
# Prima di cambiare qualcosa fa una copia dei file in <Risorse>\Copie personalizzazioni\<data e ora>.

param(
    [string]$Risorse = "$env:APPDATA\REAPER",
    [switch]$SenzaTures55Voice,
    [switch]$SenzaEstensioni,
    [string]$CartellaEstensioni = '',
    [switch]$SenzaLingua,
    [switch]$SenzaTema,
    [switch]$SenzaConteggio
)
$ErrorActionPreference = 'Stop'
$QUI = $PSScriptRoot
$utf8 = New-Object Text.UTF8Encoding($false)
$ora = Get-Date -Format 'yyyyMMdd_HHmmss'
# percorso completo e senza barra finale: con uno relativo o con le «/» il controllo di REAPER aperto
# non lo riconosceva e i file .ini finivano altrove
$Risorse = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Risorse).TrimEnd('\')
$COPIE = Join-Path $Risorse "Copie personalizzazioni\$ora"

function Scrivi-Riga([string]$t, [string]$colore = 'Gray') { Write-Host $t -ForegroundColor $colore }
function Leggi([string]$f) { if (Test-Path -LiteralPath $f) { [IO.File]::ReadAllLines($f, $utf8) } else { @() } }
function Salva([string]$f, $righe) {
    if (Test-Path -LiteralPath $f) {
        New-Item -ItemType Directory -Force $COPIE | Out-Null
        $dest = Join-Path $COPIE (Split-Path $f -Leaf)
        if (-not (Test-Path -LiteralPath $dest)) { Copy-Item -LiteralPath $f $dest }
    }
    New-Item -ItemType Directory -Force (Split-Path $f -Parent) | Out-Null
    [IO.File]::WriteAllLines($f, [string[]]$righe, $utf8)
}

# ---------- file .ini come elenco di sezioni ----------
function Ini-Leggi([string[]]$righe) {
    $sez = New-Object Collections.ArrayList
    $cur = [pscustomobject]@{ Nome = $null; Righe = (New-Object Collections.Generic.List[string]) }
    [void]$sez.Add($cur)
    foreach ($r in $righe) {
        if ($r -match '^\[(.*)\]\s*$') {
            $cur = [pscustomobject]@{ Nome = $Matches[1]; Righe = (New-Object Collections.Generic.List[string]) }
            [void]$sez.Add($cur)
        } elseif ($r.Trim() -ne '') { $cur.Righe.Add($r) }
    }
    , $sez
}
function Ini-Testo($sez) {
    $out = New-Object Collections.Generic.List[string]
    foreach ($s in $sez) {
        if ($null -eq $s.Nome) { foreach ($r in $s.Righe) { $out.Add($r) }; continue }
        $out.Add("[$($s.Nome)]"); foreach ($r in $s.Righe) { $out.Add($r) }; $out.Add('')
    }
    , $out.ToArray()
}
function Ini-Sezione($sez, [string]$nome, [switch]$Crea) {
    foreach ($s in $sez) { if ($s.Nome -and $s.Nome -ieq $nome) { return $s } }
    if ($Crea) {
        $s = [pscustomobject]@{ Nome = $nome; Righe = (New-Object Collections.Generic.List[string]) }
        [void]$sez.Add($s); return $s
    }
    $null
}
function Ini-Imposta($s, [string]$chiave, [string]$valore) {
    for ($i = 0; $i -lt $s.Righe.Count; $i++) {
        if ($s.Righe[$i].StartsWith("$chiave=", [StringComparison]::OrdinalIgnoreCase)) { $s.Righe[$i] = "$chiave=$valore"; return }
    }
    $s.Righe.Add("$chiave=$valore")
}
# unisce chiave per chiave le sezioni del frammento nel file
function Unisci-Chiavi([string]$file, [string]$frammento) {
    if (-not (Test-Path -LiteralPath $frammento)) { return }
    $dest = Ini-Leggi (Leggi $file)
    foreach ($s in (Ini-Leggi (Leggi $frammento))) {
        if ($null -eq $s.Nome) { continue }
        $d = Ini-Sezione $dest $s.Nome -Crea
        foreach ($r in $s.Righe) {
            if ($r.IndexOf('=') -lt 1) { continue }
            $k = $r.Substring(0, $r.IndexOf('='))
            $v = $r.Substring($r.IndexOf('=') + 1).Replace('{RISORSE}', $Risorse)
            Ini-Imposta $d $k $v
        }
    }
    Salva $file (Ini-Testo $dest)
}

# ---------- reaper-kb.ini: azioni e scorciatoie ----------
function Kb-Chiave([string]$r) {
    $t = $r -split '\s+'
    switch ($t[0]) { 'SCR' { "SCR|$($t[3])" } 'ACT' { "ACT|$($t[3])" } 'KEY' { "KEY|$($t[1])|$($t[2])|$($t[4])" } default { $r } }
}
function Unisci-Kb([string]$frammento) {
    if (-not (Test-Path -LiteralPath $frammento)) { return }
    $file = Join-Path $Risorse 'reaper-kb.ini'
    $righe = New-Object Collections.Generic.List[string]
    foreach ($r in (Leggi $file)) { $righe.Add($r) }
    foreach ($n in (Leggi $frammento)) {
        if ($n.Trim() -eq '') { continue }
        $k = Kb-Chiave $n; $fatto = $false
        for ($i = 0; $i -lt $righe.Count; $i++) { if ((Kb-Chiave $righe[$i]) -eq $k) { $righe[$i] = $n; $fatto = $true; break } }
        if (-not $fatto) { $righe.Add($n) }
    }
    Salva $file $righe.ToArray()
}

# ---------- reaper-menu.ini: barre e menu ----------
function Voci($s) {
    # voci di un menu in ordine: @{Cmd; Testo; Icona; Tbf}
    $v = @{}
    foreach ($r in $s.Righe) {
        if ($r -match '^(item|icon|tbf)_(\d+)=(.*)$') {
            $n = [int]$Matches[2]
            if (-not $v.ContainsKey($n)) { $v[$n] = @{ Riga = $null; Icona = $null; Tbf = $null } }
            switch ($Matches[1]) { 'item' { $v[$n].Riga = $Matches[3] } 'icon' { $v[$n].Icona = $Matches[3] } 'tbf' { $v[$n].Tbf = $Matches[3] } }
        }
    }
    , @($v.Keys | Sort-Object | ForEach-Object { $v[$_] } | Where-Object { $_.Riga })
}
function Unisci-Menu([string]$frammento) {
    if (-not (Test-Path -LiteralPath $frammento)) { return }
    $file = Join-Path $Risorse 'reaper-menu.ini'
    $dest = Ini-Leggi (Leggi $file)
    foreach ($s in (Ini-Leggi (Leggi $frammento))) {
        if ($null -eq $s.Nome) { continue }
        $aggiungi = $s.Righe -contains '__modo=aggiungi'
        $d = Ini-Sezione $dest $s.Nome
        if (-not $aggiungi -or -not $d) {
            # sezione intera (sostituisce quella che c'era)
            if (-not $d) { $d = Ini-Sezione $dest $s.Nome -Crea }
            $d.Righe.Clear(); foreach ($r in $s.Righe) { if ($r -ne '__modo=aggiungi') { $d.Righe.Add($r) } }
            continue
        }
        # aggiunge in fondo le voci che mancano, senza toccare le altre
        $vecchie = Voci $d
        $presenti = @($vecchie | ForEach-Object { ($_.Riga -split ' ', 2)[0] })
        $nuove = Voci $s
        $daAggiungere = New-Object Collections.ArrayList
        $sepInSospeso = $false
        foreach ($v in $nuove) {
            $cmd = ($v.Riga -split ' ', 2)[0]
            if ($cmd -eq '-1') { $sepInSospeso = $true; continue }
            if ($presenti -contains $cmd) { $sepInSospeso = $false; continue }
            if ($sepInSospeso -and ($vecchie.Count + $daAggiungere.Count) -gt 0) { [void]$daAggiungere.Add(@{ Riga = '-1' }) }
            $sepInSospeso = $false
            [void]$daAggiungere.Add($v)
        }
        $n = 0; foreach ($r in $d.Righe) { if ($r -match '^item_(\d+)=') { $n = [Math]::Max($n, [int]$Matches[1] + 1) } }
        foreach ($v in $daAggiungere) {
            $d.Righe.Add("item_$n=$($v.Riga)")
            if ($v.Icona) { $d.Righe.Add("icon_$n=$($v.Icona)") }
            if ($v.Tbf) { $d.Righe.Add("tbf_$n=$($v.Tbf)") }
            $n++
        }
    }
    Salva $file (Ini-Testo $dest)
}

# ---------- __startup.lua: blocco tra due righe-segno ----------
function Unisci-Avvio([string]$gruppo) {
    $frammento = Join-Path $QUI "config\$gruppo\__startup.lua"
    if (-not (Test-Path -LiteralPath $frammento)) { return }
    $file = Join-Path $Risorse 'Scripts\__startup.lua'
    $inizio = "-- >>> personalizzazioni: $gruppo (non modificare a mano fra queste due righe)"
    $fine = "-- <<< personalizzazioni: $gruppo"
    $out = New-Object Collections.Generic.List[string]; $salta = $false
    $prima = @(Leggi $file)
    if ($prima -contains $inizio -and $prima -notcontains $fine) {
        # senza la riga di chiusura si perderebbe tutto quello che viene dopo
        Scrivi-Riga "  ! In $file manca la riga «$fine»: rimettila a mano e rilancia. File non toccato." Yellow; return
    }
    foreach ($r in $prima) {
        if ($r -eq $inizio) { $salta = $true; continue }
        if ($r -eq $fine) { $salta = $false; continue }
        if (-not $salta) { $out.Add($r) }
    }
    $blocco = @($inizio, 'do') + @(Leggi $frammento | ForEach-Object { "    $_" }) + @('end', $fine)
    if ($out.Count -eq 0) { $out.Add('-- __startup.lua: REAPER lo esegue da solo a ogni avvio') }
    foreach ($r in $blocco) { $out.Add($r) }
    Salva $file $out.ToArray()
}

# ---------- copia dei file ----------
function Copia-Gruppo([string]$gruppo) {
    $base = Join-Path $QUI "file\$gruppo"
    if (-not (Test-Path -LiteralPath $base)) { return }
    Get-ChildItem -LiteralPath $base -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($base.Length + 1)
        if ($SenzaTema -and $rel -like 'ColorThemes\*') { return }
        $dest = Join-Path $Risorse $rel
        if (Test-Path -LiteralPath $dest) {
            if ((Get-FileHash -LiteralPath $dest).Hash -eq (Get-FileHash -LiteralPath $_.FullName).Hash) { return }
            $copia = Join-Path $COPIE $rel
            New-Item -ItemType Directory -Force (Split-Path $copia -Parent) | Out-Null
            Copy-Item -LiteralPath $dest $copia -Force
        }
        New-Item -ItemType Directory -Force (Split-Path $dest -Parent) | Out-Null
        Copy-Item -LiteralPath $_.FullName $dest -Force
        Scrivi-Riga "  + $rel"
    }
}

# ---------- estensioni ----------
$ESTENSIONI = @(
    @{ Nome = 'SWS';              File = 'reaper_sws-x64.dll';             Url = 'https://github.com/reaper-oss/sws/releases/download/v2.14.0.7/reaper_sws-x64.dll' },
    @{ Nome = 'ReaPack';          File = 'reaper_reapack-x64.dll';         Url = 'https://github.com/cfillion/reapack/releases/download/v1.2.6/reaper_reapack-x64.dll' },
    @{ Nome = 'js_ReaScriptAPI';  File = 'reaper_js_ReaScriptAPI64.dll';   Url = 'https://github.com/juliansader/ReaExtensions/raw/master/js_ReaScriptAPI/v1.310/reaper_js_ReaScriptAPI64.dll' }
)
function Installa-Estensioni {
    $up = Join-Path $Risorse 'UserPlugins'
    New-Item -ItemType Directory -Force $up | Out-Null
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    foreach ($e in $ESTENSIONI) {
        $dest = Join-Path $up $e.File
        if (Test-Path -LiteralPath $dest) { Scrivi-Riga "  = $($e.Nome) c'e' gia'"; continue }
        $locale = if ($CartellaEstensioni) { Join-Path $CartellaEstensioni $e.File } else { '' }
        if ($locale -and (Test-Path -LiteralPath $locale)) { Copy-Item -LiteralPath $locale $dest; Scrivi-Riga "  + $($e.Nome) (copiata)"; continue }
        try {
            # prima in un file provvisorio: uno scaricamento interrotto non deve sembrare un'estensione installata
            Invoke-WebRequest -Uri $e.Url -OutFile "$dest.tmp" -UseBasicParsing
            Move-Item -LiteralPath "$dest.tmp" $dest
            Scrivi-Riga "  + $($e.Nome) (scaricata da GitHub)"
        } catch {
            if (Test-Path -LiteralPath "$dest.tmp") { Remove-Item -LiteralPath "$dest.tmp" }
            Scrivi-Riga "  ! $($e.Nome) non scaricata: $($_.Exception.Message)" Yellow
            Scrivi-Riga "    scaricala a mano da $($e.Url) e mettila in $up" Yellow
        }
    }
}

# =================================================================== via
Scrivi-Riga "Personalizzazioni REAPER -> $Risorse" Cyan
if (-not (Test-Path -LiteralPath $Risorse)) {
    Scrivi-Riga "La cartella $Risorse non c'e'. Avvia REAPER una volta e chiudilo, poi rilancia." Red; exit 1
}
# REAPER deve essere chiuso, altrimenti all'uscita riscrive i file e annulla il lavoro
$aperti = Get-Process reaper -ErrorAction SilentlyContinue | Where-Object {
    if (-not $_.Path) { return $true }   # aperto da amministratore: non si sa quale sia, meglio fermarsi
    $dir = Split-Path $_.Path -Parent
    $portable = Test-Path -LiteralPath (Join-Path $dir 'reaper.ini')
    ($portable -and ($dir -ieq $Risorse)) -or (-not $portable -and ($Risorse -ieq "$env:APPDATA\REAPER"))
}
if ($aperti) { Scrivi-Riga "REAPER e' aperto: chiudilo (salvando il progetto) e rilancia." Red; exit 1 }

$voice = (-not $SenzaTures55Voice) -and (Test-Path -LiteralPath (Join-Path $Risorse 'Scripts\Tures55 Voice\Tures55 Voice (REAPER).lua'))

Scrivi-Riga 'File:' White
Copia-Gruppo 'generico'
if ($voice) { Copia-Gruppo 'tures55voice' }

if (-not $SenzaEstensioni) { Scrivi-Riga 'Estensioni:' White; Installa-Estensioni }

Scrivi-Riga 'Impostazioni, azioni, barre e menu:' White
Unisci-Kb (Join-Path $QUI 'config\generico\reaper-kb.ini')
Unisci-Menu (Join-Path $QUI 'config\generico\reaper-menu.ini')
Unisci-Chiavi (Join-Path $Risorse 'reaper-mouse.ini') (Join-Path $QUI 'config\generico\reaper-mouse.ini')
Unisci-Chiavi (Join-Path $Risorse 'reaper-extstate.ini') (Join-Path $QUI 'config\generico\reaper-extstate.ini')
if ($SenzaConteggio) {
    $f = Join-Path $Risorse 'reaper-extstate.ini'
    $stato = Ini-Leggi (Leggi $f)
    Ini-Imposta (Ini-Sezione $stato 'Tures55_Conteggio' -Crea) 'spento' '1'
    Salva $f (Ini-Testo $stato)
    Scrivi-Riga '  + conteggio anonimo dei computer: spento'
}
if (-not $SenzaTema) { Unisci-Chiavi (Join-Path $Risorse 'reaper-themeconfig.ini') (Join-Path $QUI 'config\generico\reaper-themeconfig.ini') }
# REAPER.ini: senza tema/lingua toglie quelle chiavi dal frammento
$frIni = Join-Path $QUI 'config\generico\REAPER.ini'
$tmp = Join-Path $env:TEMP "personalizzazioni_reaper_$ora.ini"
$righe = Leggi $frIni
# lingua italiana: non è nel pacchetto (licenza del traduttore). Usa quella in lingua\ accanto all'installatore
# oppure una già presente in <Risorse>\LangPack; se non c'è, lascia la lingua com'è e spiega dove prenderla.
$langNome = $null
if (-not $SenzaLingua) {
    $lpDir = Join-Path $Risorse 'LangPack'
    $daQui = @(Get-ChildItem -LiteralPath (Join-Path $QUI 'lingua') -Filter *.ReaperLangPack -File -ErrorAction SilentlyContinue)
    if ($daQui.Count) {
        New-Item -ItemType Directory -Force $lpDir | Out-Null
        $dest = Join-Path $lpDir $daQui[0].Name
        if (-not (Test-Path -LiteralPath $dest)) { Copy-Item -LiteralPath $daQui[0].FullName $dest; Scrivi-Riga "  + LangPack\$($daQui[0].Name)" }
        $langNome = $daQui[0].Name
    } else {
        $gia = @(Get-ChildItem -LiteralPath $lpDir -Filter *.ReaperLangPack -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '(?i)ital' })
        if ($gia.Count) { $langNome = $gia[0].Name }
    }
    if (-not $langNome) {
        Scrivi-Riga "Lingua italiana non trovata: la salto. Scaricala da https://www.reaper.fm/langpack/ (REAPER Stash, 'Italian'), mettila nella cartella lingua\ del pacchetto e rilancia." Yellow
    }
}
if ($langNome) { $righe = $righe | ForEach-Object { if ($_ -like 'langpack=*') { "langpack=$langNome" } else { $_ } } }
else { $righe = $righe | Where-Object { $_ -notlike 'langpack=*' } }
if ($SenzaTema) {
    $t = New-Object Collections.Generic.List[string]; $salta = $false
    foreach ($r in $righe) {
        if ($r -match '^\[(.*)\]') { $salta = ($Matches[1] -ieq 'color theme') }
        if ($salta -or $r -like 'ui_img=*' -or $r -like 'lastthemefn5=*' -or $r -like 'color_tweak_flags=*') { continue }
        $t.Add($r)
    }
    $righe = $t.ToArray()
}
[IO.File]::WriteAllLines($tmp, [string[]]$righe, $utf8)
$iniFile = if (Test-Path -LiteralPath (Join-Path $Risorse 'reaper.ini')) { Join-Path $Risorse 'reaper.ini' } else { Join-Path $Risorse 'REAPER.ini' }
Unisci-Chiavi $iniFile $tmp
Remove-Item $tmp
Unisci-Avvio 'generico'
Scrivi-Riga '  + scorciatoie, barra principale, menu degli item, tasto centrale del mouse, avvio automatico'

if ($voice) {
    Unisci-Kb (Join-Path $QUI 'config\tures55voice\reaper-kb.ini')
    Unisci-Menu (Join-Path $QUI 'config\tures55voice\reaper-menu.ini')
    Unisci-Avvio 'tures55voice'
    Scrivi-Riga '  + Tures55 Voice: pulsante, voci nel menu Estensioni, Ctrl+Alt+V, Ctrl+Alt+Maiusc+T, Maiusc+I, avvio automatico'
} elseif (-not $SenzaTures55Voice) {
    Scrivi-Riga "Tures55 Voice non e' installato: salto pulsante e menu di Voice. Installa Tures55 Voice, aprilo una volta col doppiaggio REAPER, poi rilancia questo installatore." Yellow
}

if (Test-Path -LiteralPath $COPIE) { Scrivi-Riga "Copia dei file di prima: $COPIE" DarkGray }
Scrivi-Riga 'Fatto. Apri REAPER.' Green
