# prepara_da_questo_pc.ps1
# Rifà il pacchetto partendo dalla configurazione REAPER di QUESTO PC (%APPDATA%\REAPER).
# Da lanciare quando cambi script, barre o impostazioni e vuoi aggiornare il pacchetto.
# Copia solo le cose elencate qui sotto: niente licenza, niente progetti recenti, niente percorsi privati.

param(
    [string]$Risorse = "$env:APPDATA\REAPER",
    [string]$Pacchetto = (Split-Path $PSScriptRoot -Parent)
)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding($false)
function Leggi([string]$f) { if (Test-Path -LiteralPath $f) { [IO.File]::ReadAllLines($f, $utf8) } else { @() } }
function Scrivi([string]$f, $righe) {
    New-Item -ItemType Directory -Force (Split-Path $f -Parent) | Out-Null
    [IO.File]::WriteAllLines($f, [string[]]$righe, $utf8)
}
function Sezione([string[]]$righe, [string]$nome) {
    # righe della sezione [nome] (senza l'intestazione), $null se non c'è
    $dentro = $false; $out = New-Object Collections.Generic.List[string]; $trovata = $false
    foreach ($r in $righe) {
        if ($r -match '^\[(.*)\]\s*$') { $dentro = ($Matches[1] -ieq $nome); if ($dentro) { $trovata = $true }; continue }
        if ($dentro -and $r.Trim() -ne '') { $out.Add($r) }
    }
    if ($trovata) { , $out.ToArray() } else { $null }
}
function Copia([string]$da, [string]$a) {
    New-Item -ItemType Directory -Force (Split-Path $a -Parent) | Out-Null
    Copy-Item -LiteralPath $da -Destination $a -Force
}

$F = Join-Path $Pacchetto 'file'
$C = Join-Path $Pacchetto 'config'
# ---------------------------------------------------------------- 1. script generici
$scriptGenerici = @(
    'Select_Menu_Button.lua', 'Empty_Button_Grid.lua', 'Pannello_Promemoria.lua',
    'Auto_Unsolo_On_Left_Click.lua', 'Solo_Traccia_E_Riproduzione.lua', 'Ricorda_Dimensione_Finestre_Plugin.lua',
    'Render_azioni_rapide.lua', 'Renderizza_selezione_e_copia.lua', 'Renderizza_item_e_copia_su_originale.lua',
    'Apri_cartella_ultimo_render.lua', 'Copia_ultimo_file_renderizzato.lua',
    'SpeechPauseAdjuster.lua', 'SpeechPauseReport.lua', 'SpeechPauseScaler.lua', 'SpeechPauseSplitter.lua', 'SpeechPauseWheel.lua',
    'Gemini_SpeechPauseAdjuster.lua', 'Gemini_SpeechPauseReport.lua', 'Gemini_SpeechPauseScaler.lua', 'Gemini_SpeechPauseSplitter.lua'
)
$tema = 'Reaper Echolot Bandlab (selezione classica).ReaperThemeZip'
$voiceCmd = '_RS55de2300841be60357542b06cd659b3f1e7032c8'

# prima si controlla che in REAPER ci sia tutto, poi si cancella il pacchetto vecchio
$servono = @($scriptGenerici | ForEach-Object { "Scripts\$_" }) + @("ColorThemes\$tema", 'Data\toolbar_icons\toolbar_render_menu_purple.png',
    'Effects\pitch\formant_shift_phasevocoder.jsfx', 'Effects\pitch\Praat_Vocal_Tract_Formant_Shifter.jsfx',
    'reaper-kb.ini', 'reaper-menu.ini', 'reaper-mouse.ini', 'reaper-extstate.ini', 'reaper-themeconfig.ini', 'REAPER.ini')
$mancano = @($servono | Where-Object { -not (Test-Path -LiteralPath "$Risorse\$_") })
if ($mancano.Count) { throw "In $Risorse mancano: $($mancano -join ', '). Pacchetto non toccato." }
$barraOra = Sezione (Leggi "$Risorse\reaper-menu.ini") 'Main toolbar'
if (-not ($barraOra -match "^item_\d+=$voiceCmd")) {
    throw 'Nella barra principale di REAPER manca il pulsante di Tures55 Voice: non so dove finisce la barra generica. Pacchetto non toccato.'
}
# il conteggio anonimo vive solo nel pacchetto (in REAPER di questo PC puo' non esserci): si tiene quello che c'e'
$conteggio = [IO.File]::ReadAllBytes("$F\generico\Scripts\Conteggio_anonimo.lua")
if (Test-Path -LiteralPath $F) { Remove-Item -LiteralPath $F -Recurse -Force }
if (Test-Path -LiteralPath $C) { Remove-Item -LiteralPath $C -Recurse -Force }

foreach ($s in $scriptGenerici) { Copia "$Risorse\Scripts\$s" "$F\generico\Scripts\$s" }
[IO.File]::WriteAllBytes("$F\generico\Scripts\Conteggio_anonimo.lua", $conteggio)

# icone, tema, effetti JSFX, lingua
Copia "$Risorse\Data\toolbar_icons\toolbar_render_menu_purple.png" "$F\generico\Data\toolbar_icons\toolbar_render_menu_purple.png"
Copia "$Risorse\ColorThemes\$tema" "$F\generico\ColorThemes\$tema"
foreach ($j in 'formant_shift_phasevocoder.jsfx', 'Praat_Vocal_Tract_Formant_Shifter.jsfx') { Copia "$Risorse\Effects\pitch\$j" "$F\generico\Effects\pitch\$j" }
# la lingua italiana NON va nel pacchetto: è di terzi (Giuseppe Leoni) senza licenza che ne permetta la ridistribuzione.
# L'installatore usa quella che trova già in <Risorse>\LangPack o nella cartella lingua\ del pacchetto.

# togli le righe «Author: …» lasciate dagli assistenti che hanno scritto gli script (scelta dell'utente)
$autori = '^\s*\*?\s*Author:\s*(Gemini \(Google DeepMind\)|Antigravity AI)\s*$|^//author:\s*Antigravity DSP\s*$'
foreach ($p in (Get-ChildItem "$F\generico" -Recurse -File -Include *.lua, *.jsfx)) {
    $testo = [IO.File]::ReadAllText($p.FullName, $utf8)
    $a_capo = if ($testo -match "`r`n") { "`r`n" } else { "`n" }
    $righe = $testo -split "`r?`n"
    $tenute = @($righe | Where-Object { $_ -notmatch $autori })
    if ($tenute.Count -ne $righe.Count) { [IO.File]::WriteAllText($p.FullName, ($tenute -join $a_capo), $utf8) }
}

# ---------------------------------------------------------------- 2. azioni e scorciatoie (reaper-kb.ini)
$kb = Leggi "$Risorse\reaper-kb.ini"
$kbGen = New-Object Collections.Generic.List[string]
$kbVoice = New-Object Collections.Generic.List[string]
foreach ($r in $kb) {
    if ($r -match '^SCR\s') {
        $file = ($r -replace '^SCR\s+\S+\s+\S+\s+\S+\s+"[^"]*"\s+', '').Trim('"')
        $nome = Split-Path $file -Leaf
        if ($file -notmatch '[/\\]' -and $scriptGenerici -contains $nome) { $kbGen.Add($r) }
        elseif ($file -like 'Tures55 Voice/*') { $kbVoice.Add($r) }
        elseif ($file -eq 'Claude/Metti miniature.lua') { $kbVoice.Add(($r -replace '"Claude/Metti miniature.lua"', '"Tures55 Voice/Metti miniature.lua"')) }
    }
    elseif ($r -match '^ACT\s') { $kbGen.Add($r) }
    elseif ($r -match '^KEY\s') {
        if ($r -match '_RS') {
            # scorciatoie degli script di Tures55 Voice
            if ($r -match 'Tures55 Voice|Metti miniature') { $kbVoice.Add($r) }
        } else { $kbGen.Add($r) }
    }
}
$kbGen.Add('SCR 4 0 RS7c0f4e1b92d85a36e07b41cd9f2836a50be1d774 "Custom: Conteggio_anonimo.lua" Conteggio_anonimo.lua')
Scrivi "$C\generico\reaper-kb.ini" $kbGen
Scrivi "$C\tures55voice\reaper-kb.ini" $kbVoice

# ---------------------------------------------------------------- 3. barre e menu (reaper-menu.ini)
$menu = Leggi "$Risorse\reaper-menu.ini"
$barra = Sezione $menu 'Main toolbar'
# la barra generica senza il pulsante di Tures55 Voice (e senza il separatore che lo precede)
$idxVoice = ($barra | Where-Object { $_ -match "^item_(\d+)=$voiceCmd" } | ForEach-Object { [int]($_ -replace '^item_(\d+)=.*', '$1') })
$barraGen = $barra | Where-Object {
    if ($_ -match '^(item|icon|tbf)_(\d+)=') { [int]$Matches[2] -lt ($idxVoice - 1) } else { $true }
}
$voiceIcon = ($barra | Where-Object { $_ -match "^icon_$idxVoice=" }) -replace "^icon_$idxVoice=", ''
$righeMenuGen = @('[Main toolbar]') + $barraGen + @('', '[Media item context]') + (Sezione $menu 'Media item context')
Scrivi "$C\generico\reaper-menu.ini" $righeMenuGen

$est = Sezione $menu 'Main extensions'
$estVoice = @($est | Where-Object { $_ -match '^item_\d+=(_RS55de2300|_RSe0768d7c|_RS24da738d|-1|_RSd92c091a)' })
while ($estVoice.Count -and $estVoice[-1] -match '=-1$') { $estVoice = @($estVoice[0..($estVoice.Count - 2)]) }
$righeMenuVoice = @('[Main toolbar]', '__modo=aggiungi', 'item_0=-1', "item_1=$voiceCmd Tures55 Voice (davanti / dietro)", "icon_1=$voiceIcon",
    '', '[Main extensions]', '__modo=aggiungi')
$i = 0
foreach ($e in $estVoice) { $righeMenuVoice += ($e -replace '^item_\d+=', "item_$i="); $i++ }
Scrivi "$C\tures55voice\reaper-menu.ini" $righeMenuVoice
foreach ($d in '', '150\', '200\') {
    $ico = "$Risorse\Data\toolbar_icons\$d$voiceIcon"
    if (Test-Path -LiteralPath $ico) { Copia $ico "$F\tures55voice\Data\toolbar_icons\$d$voiceIcon" }
}

# ---------------------------------------------------------------- 4. mouse (tasto centrale = Solo + Play)
$mouse = Leggi "$Risorse\reaper-mouse.ini"
$righeMouse = @()
foreach ($s in 'MM_CTX_ARRANGE_MMOUSE_CLK', 'MM_CTX_ITEM_MMOUSE_CLK', 'MM_CTX_TRACK_MMOUSE_CLK') {
    $v = Sezione $mouse $s
    if ($v) { $righeMouse += @("[$s]") + $v + @('') }
}
$righeMouse += @('[hasimported]', 'MM_CTX_ARRANGE_MMOUSE_CLK=1', 'MM_CTX_ITEM_MMOUSE_CLK=1', 'MM_CTX_TRACK_MMOUSE_CLK=1')
Scrivi "$C\generico\reaper-mouse.ini" $righeMouse

# ---------------------------------------------------------------- 5. stato salvato degli script (reaper-extstate.ini)
$ext = Leggi "$Risorse\reaper-extstate.ini"
$righeExt = @()
foreach ($s in 'CustomButtonGrid', 'EmptyButtonGrid', 'PromemoriaPanel', 'RicordaDimensioneFX', 'SpeechPauseAdjuster', 'SpeechPauseReport',
    'SpeechPauseWheel', 'SpeechPauseSplitter', 'SpeechPauseScaler', 'Gemini_SpeechPauseScaler', 'Gemini_SpeechPauseSplitter') {
    $v = Sezione $ext $s
    if ($v) { $righeExt += @("[$s]") + $v + @('') }
}
Scrivi "$C\generico\reaper-extstate.ini" $righeExt

# ---------------------------------------------------------------- 6. impostazioni (REAPER.ini)
$ini = Leggi "$Risorse\REAPER.ini"
$chiavi = @('langpack', 'uiscale', 'win32hidpi', 'win32hidpiv2', 'fontscaling', 'win32_darkmode', 'win32_darkmode_colors',
    'labelitems2', 'autoxfade', 'splitautoxfade', 'tcpalign', 'timeseledge', 'undomaxmem', 'itemnormmode', 'itemnormtgt', 'itemnormtgt2',
    'renderclosewhendone', 'multinst', 'splash', 'splashfast', 'splashanim', 'splash_options', 'splash2', 'opendlgnewtab', 'numrecent',
    'mixerflag', 'hwoutfx_bypass', 'transport_dock', 'transport_vis', 'rbn', 'help', 'edit_fontsize', 'fxfloat_focus', 'audiothreadpr',
    'automuteval', 'video_colorspace', 'color_tweak_flags', 'ui_img',
    'lb_font', 'lb_font2', 'tl_font', 'trans_font', 'mi_font') + (0..15 | ForEach-Object { "user_font$_" })
$reaper = Sezione $ini 'reaper'
$righeIni = @('[reaper]')
foreach ($k in $chiavi) {
    $riga = $reaper | Where-Object { $_ -like "$k=*" } | Select-Object -First 1
    if ($riga) { $righeIni += $riga }
}
$righeIni += "lastthemefn5={RISORSE}\ColorThemes\$tema"
foreach ($s in 'color theme', 'dynamicsplit') {
    $v = Sezione $ini $s
    if ($v) { $righeIni += @('', "[$s]") + $v }
}
$video = Sezione $ini 'reaper_video'
$righeIni += @('', '[reaper_video]') + ($video | Where-Object { $_ -match '^(keep_ar|resize_vidwin)=' })
Scrivi "$C\generico\REAPER.ini" $righeIni

# tema: regolazioni
Copy-Item "$Risorse\reaper-themeconfig.ini" "$C\generico\reaper-themeconfig.ini"

# ---------------------------------------------------------------- 7. avvio automatico (__startup.lua)
Scrivi "$C\generico\__startup.lua" @(
    '-- Lancia uno script come istanza separata (serve ai pannelli con finestra gfx)',
    'local function personalizzazioni_avvia(nome)',
    '    local path = reaper.GetResourcePath() .. "/Scripts/" .. nome',
    '    if not reaper.file_exists(path) then return end',
    '    local cmd = reaper.AddRemoveReaScript(true, 0, path, true)',
    '    if cmd ~= 0 then reaper.Main_OnCommand(cmd, 0) end',
    'end',
    'local function personalizzazioni_esegui(nome)',
    '    local path = reaper.GetResourcePath() .. "/Scripts/" .. nome',
    '    if reaper.file_exists(path) then dofile(path) end',
    'end',
    'personalizzazioni_esegui("Auto_Unsolo_On_Left_Click.lua")          -- clic sinistro: toglie il Solo',
    'personalizzazioni_avvia("Select_Menu_Button.lua")                  -- griglia SELECT / LEFT / RIGHT / ALL / P-WORD',
    'personalizzazioni_esegui("Ricorda_Dimensione_Finestre_Plugin.lua") -- ricorda posizione e misura delle finestre dei plugin',
    'personalizzazioni_avvia("Empty_Button_Grid.lua")                   -- griglia dei pulsanti colorati (Speech Pause Gemini)',
    'personalizzazioni_avvia("Pannello_Promemoria.lua")                 -- tastino PERSONALE con i promemoria',
    'personalizzazioni_esegui("Conteggio_anonimo.lua")                  -- conteggio anonimo dei computer (si spegne dall''azione con lo stesso nome)'
)
Scrivi "$C\tures55voice\__startup.lua" @(
    'local function t55_avvia(nome)',
    '    local path = reaper.GetResourcePath() .. "/Scripts/Tures55 Voice/" .. nome',
    '    if not reaper.file_exists(path) then return end',
    '    local cmd = reaper.AddRemoveReaScript(true, 0, path, true)',
    '    if cmd ~= 0 then reaper.Main_OnCommand(cmd, 0) end',
    'end',
    't55_avvia("Miniature automatiche.lua")                   -- miniature dei video sempre grandi',
    't55_avvia("Tures55 Voice - ponte item.lua")              -- ponte degli item con Tures55 Voice',
    't55_avvia("Tures55 Voice (REAPER) - contorno menu.lua")  -- contorno chiaro dei menu in modalita'' scura'
)

# ---------------------------------------------------------------- 8. controllo: niente dati personali nel pacchetto
$sospetti = Get-ChildItem $Pacchetto -Recurse -File -Include *.ini, *.lua, *.txt, *.md, *.jsfx |
    Where-Object { $_.FullName -notlike '*\strumenti\*' } |
    Select-String -Pattern "\$env:USERNAME\", 'C:\Users', '@gmail', 'nag=', 'reginfo' -SimpleMatch
if ($sospetti) { $sospetti | ForEach-Object { Write-Warning "Da controllare: $($_.Path):$($_.LineNumber): $($_.Line)" } }
"Pacchetto rifatto in $Pacchetto"
