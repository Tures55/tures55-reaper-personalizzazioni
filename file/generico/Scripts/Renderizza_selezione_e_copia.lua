-- Renderizza SOLO la selezione temporale corrente (o, se non c'e' selezione
-- temporale, l'estensione dell'item selezionato), usando le altre impostazioni
-- di rendering piu' recenti (formato, cartella, sorgente ecc.), poi copia il
-- file risultante negli appunti di Windows, pronto per essere incollato
-- (Ctrl+V) ovunque. Il nome del file esportato viene impostato sul nome del
-- file sorgente importato in REAPER (dell'item selezionato), cosi' il render
-- si riconosce facilmente.
--
-- FIX v3:
-- - Il vecchio comando "render veloce senza finestra" (42230) ignora le
--   impostazioni di bounds/selezione temporale impostate via script: usa una
--   cache separata aggiornata SOLO da un vero click nella finestra di
--   rendering. Per questo ora pilotiamo la vera finestra "Rendering su
--   file" tramite l'estensione js_ReaScriptAPI, che simula un click reale
--   sul pulsante "Render 1 file" e poi chiude la finestra da sola.
-- - Mette in SOLO la traccia dell'item selezionato (se presente)
-- - Usa controllo TIMESTAMP per trovare solo file creati DOPO il render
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

-- Esegue un render reale pilotando la vera finestra "Rendering su file"
-- (necessario perche' il render "veloce" 42230 ignora le impostazioni
-- impostate via script). Richiede l'estensione js_ReaScriptAPI.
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

-- Se e' selezionato un item, usa il nome del suo file sorgente come nome
-- del file di output (sovrascrive il pattern di rendering corrente).
if sel_item then
  local take = reaper.GetActiveTake(sel_item)
  if take then
    local source = reaper.GetMediaItemTake_Source(take)
    local filename = reaper.GetMediaSourceFileName(source, "")
    local basename = filename:match("([^\\/]+)$") or filename
    basename = basename:gsub("%.%w+$", "")
    if basename and basename ~= "" then
      reaper.GetSetProjectInfo_String(0, "RENDER_PATTERN", basename, true)
    end
  end
end

local time_start, time_end = reaper.GetSet_LoopTimeRange(false, false, 0, 0, false)

-- Se non c'e' una selezione temporale valida, usa l'estensione dell'item
-- selezionato come selezione temporale.
if time_end <= time_start then
  if sel_item then
    local item_pos = reaper.GetMediaItemInfo_Value(sel_item, "D_POSITION")
    local item_len = reaper.GetMediaItemInfo_Value(sel_item, "D_LENGTH")
    reaper.GetSet_LoopTimeRange(true, false, item_pos, item_pos + item_len, false)
    time_start, time_end = item_pos, item_pos + item_len
  else
    reaper.MB("Seleziona prima una porzione di tempo (trascina sulla barra del tempo o sull'item) oppure un item, e riprova.", "Nessuna selezione", 0)
    return
  end
end

-- NON toccare RENDER_BOUNDSFLAG via script: anche solo scriverlo invalida
-- la cache "ultime impostazioni realmente confermate" nella vera finestra
-- di rendering, azzerandola a "Progetto intero" anche se poi non legge
-- affatto il valore appena scritto (verificato empiricamente). Basta che
-- "Tempo selezionato" sia gia' stato confermato una volta con un vero
-- click nella finestra.

-- ============================================================
-- SOLO: se c'e' un item selezionato, isola la sua traccia
-- Salva lo stato solo di TUTTE le tracce per ripristinarlo dopo
-- ============================================================
local num_tracks = reaper.CountTracks(0)
local solo_states = {}
local did_solo = false

if sel_item then
  local item_track = reaper.GetMediaItem_Track(sel_item)
  did_solo = true
  for i = 0, num_tracks - 1 do
    local tr = reaper.GetTrack(0, i)
    solo_states[i] = reaper.GetMediaTrackInfo_Value(tr, "I_SOLO")
    if tr == item_track then
      reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", 2) -- 2 = solo in place
    else
      reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", 0)
    end
  end
end

local retval, folder = reaper.GetSetProjectInfo_String(0, "RENDER_FILE", "", false)
if not retval or folder == "" then
  folder = project_folder()
end
-- Una cartella di rendering relativa parte da quella del progetto
if folder ~= "" and not folder:match("^%a:") and not folder:match("^[\\/][\\/]") then
  folder = project_folder() .. "\\" .. folder
end
if not folder or folder == "" then
  -- Ripristina prima di uscire
  if did_solo then
    for i = 0, num_tracks - 1 do
      local tr = reaper.GetTrack(0, i)
      reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", solo_states[i])
    end
  end
  reaper.MB("Impossibile determinare la cartella di rendering del progetto.\nControlla le impostazioni di rendering (Fonte/Uscita).", "Errore", 0)
  return
end

-- ============================================================
-- TIMESTAMP: segna il momento PRIMA del render
-- ============================================================
local timestamp_before = os.time()

-- Renderizza con le impostazioni correnti, pilotando la vera finestra
do_real_render()

-- ============================================================
-- RIPRISTINO: rimetti lo stato solo originale di tutte le tracce
-- ============================================================
if did_solo then
  for i = 0, num_tracks - 1 do
    local tr = reaper.GetTrack(0, i)
    reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", solo_states[i])
  end
end

-- ============================================================
-- COPIA negli appunti: cerca solo file creati DOPO il timestamp
-- ============================================================
local ps_cmd = string.format(
  'powershell -NoProfile -WindowStyle Hidden -Command "' ..
  '$folder = \'%s\'; $ts = %d; ' ..
  '$cutoff = [datetime]::new(1970,1,1,0,0,0,[DateTimeKind]::Utc).AddSeconds($ts - 5).ToLocalTime(); ' ..
  '$f = Get-ChildItem -LiteralPath $folder -File | Where-Object { $_.LastWriteTime -ge $cutoff } | Sort-Object LastWriteTime -Descending | Select-Object -First 1; ' ..
  'if ($f) { Set-Clipboard -LiteralPath $f.FullName; exit 0 } else { exit 1 }' ..
  '"',
  ps_escape(folder), timestamp_before)

local ok = os.execute(ps_cmd)

if ok then
  reaper.MB("File copiato: ora puoi incollarlo (Ctrl+V).", "Copia completata", 0)
else
  reaper.MB(
    "Il rendering potrebbe essere fallito: nessun nuovo file trovato nella cartella di rendering.\n\n" ..
    "Cartella: " .. folder .. "\n\n" ..
    "Suggerimento: apri File > Renderizza, verifica che i Limiti siano su 'Selezione temporale' e prova a fare un render manuale una volta, poi riprova.",
    "Errore - Nessun file nuovo", 0)
end
