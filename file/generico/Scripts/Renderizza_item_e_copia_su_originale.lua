-- Renderizza SOLO l'item selezionato (la traccia che lo contiene, isolata
-- in solo), poi copia il file risultante nella STESSA cartella del file
-- sorgente originale, con lo stesso nome del file sorgente piu' una
-- numerazione progressiva (-001, -002, ...) per non sovrascrivere nulla.
--
-- FIX v4:
-- - Il vecchio comando "render veloce senza finestra" (42230) ignora le
--   impostazioni di bounds/selezione temporale impostate via script: usa
--   una cache separata aggiornata SOLO da un vero click nella finestra di
--   rendering. Ora pilotiamo la vera finestra tramite js_ReaScriptAPI.
-- - Gli apici singoli nei nomi file/cartella (es. "l'amore-002") vengono
--   raddoppiati prima di finire nel comando PowerShell, altrimenti lo
--   rompono silenziosamente.
-- - Mette in SOLO la traccia dell'item selezionato
-- - Forza RENDER_BOUNDSFLAG a "Selezione temporale"
-- - Usa controllo TIMESTAMP per trovare solo file creati DOPO il render
--   (evita di prendere file vecchi se il render fallisce)
-- - Ripristina tutto dopo il rendering

-- Testo sicuro dentro una stringa PowerShell tra apici singoli: apici raddoppiati e
-- lettere accentate scritte come codice (os.execute e io.popen non passano l'UTF-8).
local function ps_escape(s)
  s = s:gsub("'", "''")
  return (s:gsub(utf8.charpattern, function(c)
    if #c > 1 then return "'+[char]::ConvertFromUtf32(" .. utf8.codepoint(c) .. ")+'" end
  end))
end

-- Cartella del progetto, da cui REAPER fa partire quella di rendering. Non basta GetProjectPath:
-- da' la cartella delle registrazioni (di solito la sottocartella «Media»).
local function project_folder()
  local _, rpp = reaper.EnumProjects(-1, "")
  return (rpp or ""):match("^(.*)[\\/]") or reaper.GetProjectPath("")
end

local function find_child_by_title(hwnd, pattern)
  local ok, list = reaper.JS_Window_ListAllChild(hwnd)
  if not ok then return nil end
  for addr in list:gmatch("[^,]+") do
    local child = reaper.JS_Window_HandleFromAddress(addr)
    if child then
      local t = reaper.JS_Window_GetTitle(child)
      if t and t:match(pattern) then return child end
    end
  end
  return nil
end

local function click_button(btn)
  local ok, l, t, r, b = reaper.JS_Window_GetClientRect(btn)
  if not ok then return false end
  local lparam = math.floor((b - t) / 2) * 65536 + math.floor((r - l) / 2)
  reaper.JS_WindowMessage_Send(btn, "WM_LBUTTONDOWN", 1, 0, lparam, 0)
  reaper.JS_WindowMessage_Send(btn, "WM_LBUTTONUP", 0, 0, lparam, 0)
  return true
end

local function do_real_render()
  if not reaper.APIExists("JS_Window_Find") then
    reaper.MB(
      "Manca l'estensione js_ReaScriptAPI (Extensions > ReaPack > Browse packages).\n" ..
      "Uso il vecchio render veloce, che pero' potrebbe ignorare la selezione temporale.",
      "Estensione mancante", 0)
    reaper.Main_OnCommand(42230, 0)
    return
  end

  reaper.Main_OnCommand(40015, 0) -- File: Render project to disk...

  local hwnd
  local start = reaper.time_precise()
  while not hwnd and reaper.time_precise() - start < 2.0 do
    hwnd = reaper.JS_Window_Find("Rendering su file", true) or reaper.JS_Window_Find("Render to File", true)
  end
  if not hwnd then
    reaper.MB("Impossibile trovare la finestra di rendering.", "Errore", 0)
    return
  end

  local btn = find_child_by_title(hwnd, "^Render %d+ file")
  if not btn then
    reaper.MB(
      "Pulsante 'Render N file' non trovato: controlla che la casella 'Coda' " ..
      "nella finestra di rendering sia disattivata.", "Errore", 0)
    return
  end

  click_button(btn)

  local rstart = reaper.time_precise()
  while reaper.time_precise() - rstart < 1.0 do end

  local cancel = find_child_by_title(hwnd, "^Annulla$") or find_child_by_title(hwnd, "^Cancel$")
  if cancel then click_button(cancel) end
end

local sel_item = reaper.GetSelectedMediaItem(0, 0)

if not sel_item then
  reaper.MB("Seleziona prima un item (elemento audio) e riprova.", "Nessun item selezionato", 0)
  return
end

local take = reaper.GetActiveTake(sel_item)
if not take then
  reaper.MB("L'item selezionato non ha una take attiva.", "Errore", 0)
  return
end

local source = reaper.GetMediaItemTake_Source(take)
local source_path = reaper.GetMediaSourceFileName(source, "")
local source_folder = source_path:match("(.*[\\/])")
local source_filename = source_path:match("([^\\/]+)$") or source_path
local source_basename = source_filename:gsub("%.%w+$", "")

if not source_folder or source_folder == "" then
  reaper.MB("Impossibile determinare la cartella del file sorgente.", "Errore", 0)
  return
end

-- Imposta il pattern di rendering sul nome del file sorgente
reaper.GetSetProjectInfo_String(0, "RENDER_PATTERN", source_basename, true)

-- Usa l'estensione dell'item selezionato come intervallo da renderizzare
local item_pos = reaper.GetMediaItemInfo_Value(sel_item, "D_POSITION")
local item_len = reaper.GetMediaItemInfo_Value(sel_item, "D_LENGTH")
reaper.GetSet_LoopTimeRange(true, false, item_pos, item_pos + item_len, false)

-- NON toccare RENDER_BOUNDSFLAG via script: anche solo scriverlo invalida
-- la cache "ultime impostazioni realmente confermate" nella vera finestra
-- di rendering, azzerandola a "Progetto intero" anche se poi non legge
-- affatto il valore appena scritto (verificato empiricamente). Basta che
-- "Tempo selezionato" sia gia' stato confermato una volta con un vero
-- click nella finestra.

-- ============================================================
-- SOLO: isola la traccia dell'item selezionato
-- Salva lo stato solo di TUTTE le tracce per ripristinarlo dopo
-- ============================================================
local item_track = reaper.GetMediaItem_Track(sel_item)
local num_tracks = reaper.CountTracks(0)
local solo_states = {}

for i = 0, num_tracks - 1 do
  local tr = reaper.GetTrack(0, i)
  solo_states[i] = reaper.GetMediaTrackInfo_Value(tr, "I_SOLO")
  if tr == item_track then
    reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", 2) -- 2 = solo in place
  else
    reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", 0)
  end
end

-- Salva la cartella di rendering attuale
local retval, render_folder = reaper.GetSetProjectInfo_String(0, "RENDER_FILE", "", false)
if not retval or render_folder == "" then
  render_folder = project_folder()
end
-- Una cartella di rendering relativa parte da quella del progetto
if render_folder ~= "" and not render_folder:match("^%a:") and not render_folder:match("^[\\/][\\/]") then
  render_folder = project_folder() .. "\\" .. render_folder
end
if not render_folder or render_folder == "" then
  for i = 0, num_tracks - 1 do
    local tr = reaper.GetTrack(0, i)
    reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", solo_states[i])
  end
  reaper.MB("Impossibile determinare la cartella di rendering del progetto.\nControlla le impostazioni di rendering (Fonte/Uscita).", "Errore", 0)
  return
end

-- ============================================================
-- TIMESTAMP: segna il momento PRIMA del render
-- Cosi' dopo cercheremo solo file creati DOPO questo istante
-- ============================================================
local timestamp_before = os.time()

-- Renderizza con le impostazioni correnti, pilotando la vera finestra
do_real_render()

-- ============================================================
-- RIPRISTINO: rimetti lo stato solo originale di tutte le tracce
-- ============================================================
for i = 0, num_tracks - 1 do
  local tr = reaper.GetTrack(0, i)
  reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", solo_states[i])
end

-- ============================================================
-- COPIA: trova il file APPENA renderizzato (creato DOPO il timestamp)
-- e copialo nella cartella del file sorgente con numerazione progressiva
-- ============================================================
local ps_cmd = string.format(
  'powershell -NoProfile -WindowStyle Hidden -Command "' ..
  '$renderFolder = \'%s\'; $destFolder = \'%s\'; $baseName = \'%s\'; $ts = %d; ' ..
  '$cutoff = [datetime]::new(1970,1,1,0,0,0,[DateTimeKind]::Utc).AddSeconds($ts - 5).ToLocalTime(); ' ..
  '$files = Get-ChildItem -LiteralPath $renderFolder -File | Where-Object { $_.LastWriteTime -ge $cutoff } | Sort-Object LastWriteTime -Descending; ' ..
  '$f = $files | Select-Object -First 1; ' ..
  'if (-not $f) { Write-Error \'Nessun file nuovo trovato\'; exit 1 }; ' ..
  '$ext = $f.Extension; $n = 1; ' ..
  'do { $destName = \'{0}-{1:D3}{2}\' -f $baseName, $n, $ext; $destPath = Join-Path $destFolder $destName; $n++ } while (Test-Path -LiteralPath $destPath); ' ..
  'Copy-Item -LiteralPath $f.FullName -Destination $destPath; ' ..
  '[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false; Write-Output $destPath' ..
  '"',
  ps_escape(render_folder), ps_escape(source_folder), ps_escape(source_basename), timestamp_before)

local handle = io.popen(ps_cmd)
local dest_path = handle and handle:read("*l") or nil
if handle then handle:close() end

if dest_path and dest_path ~= "" then
  reaper.MB("Item renderizzato e copiato in:\n" .. dest_path, "Copia completata", 0)
else
  reaper.MB(
    "Il rendering potrebbe essere fallito: nessun nuovo file trovato nella cartella di rendering.\n\n" ..
    "Cartella di rendering: " .. render_folder .. "\n\n" ..
    "Suggerimento: apri File > Renderizza, verifica che i Limiti siano su 'Selezione temporale' e prova a fare un render manuale una volta, poi riprova con questo pulsante.",
    "Errore - Nessun file nuovo", 0)
end
