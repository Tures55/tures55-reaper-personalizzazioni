-- Menu Render Rapido — un unico pulsante con popup a 4 azioni:
--
--   1) Apri cartella rendering (default)
--   2) Apri cartella file originale
--   3) Renderizza item e copia negli appunti
--   4) Renderizza item e copia nella cartella di origine
--
-- Tutte le azioni di rendering:
-- - Mettono in SOLO la traccia dell'item selezionato
-- - Forzano i limiti su "Selezione temporale"
-- - Pilotano la VERA finestra di rendering (js_ReaScriptAPI), perche' il
--   vecchio "render veloce senza finestra" (comando 42230) ignora le
--   impostazioni di bounds/selezione temporale impostate via script: usa
--   una cache separata aggiornata SOLO da un vero click in quella finestra.
-- - Usano un controllo TIMESTAMP per trovare solo file creati DOPO il render
-- - Ripristinano tutto dopo il rendering

-- ============================================================
-- FUNZIONI COMUNI
-- ============================================================

-- Testo sicuro dentro una stringa PowerShell tra apici singoli: apici raddoppiati e
-- lettere accentate scritte come codice (os.execute e io.popen non passano l'UTF-8).
local function ps_escape(s)
  s = s:gsub("'", "''")
  return (s:gsub(utf8.charpattern, function(c)
    if #c > 1 then return "'+[char]::ConvertFromUtf32(" .. utf8.codepoint(c) .. ")+'" end
  end))
end

local function open_folder(folder)
  if reaper.CF_ShellExecute then -- SWS: regge anche le lettere accentate
    reaper.CF_ShellExecute((folder:gsub("/", "\\")))
  else
    os.execute(string.format('start "" explorer.exe "%s"', folder))
  end
end

-- Cartella del progetto, da cui REAPER fa partire quella di rendering. Non basta GetProjectPath:
-- da' la cartella delle registrazioni (di solito la sottocartella «Media»).
local function project_folder()
  local _, rpp = reaper.EnumProjects(-1, "")
  return (rpp or ""):match("^(.*)[\\/]") or reaper.GetProjectPath("")
end

local function get_render_folder()
  local retval, folder = reaper.GetSetProjectInfo_String(0, "RENDER_FILE", "", false)
  if not retval or folder == "" then
    folder = project_folder()
  end
  -- Una cartella di rendering relativa parte da quella del progetto
  if folder ~= "" and not folder:match("^%a:") and not folder:match("^[\\/][\\/]") then
    folder = project_folder() .. "\\" .. folder
  end
  return folder
end

local function get_source_info()
  local sel_item = reaper.GetSelectedMediaItem(0, 0)
  if not sel_item then return nil, nil, "Seleziona prima un item (elemento audio) e riprova." end

  local take = reaper.GetActiveTake(sel_item)
  if not take then return nil, nil, "L'item selezionato non ha una take attiva." end

  local source = reaper.GetMediaItemTake_Source(take)
  local source_path = reaper.GetMediaSourceFileName(source, "")
  local source_folder = source_path:match("(.*[\\/])")
  local source_filename = source_path:match("([^\\/]+)$") or source_path
  local source_basename = source_filename:gsub("%.%w+$", "")

  if not source_folder or source_folder == "" then
    return nil, nil, "Impossibile determinare la cartella del file sorgente."
  end

  return source_folder, source_basename, nil
end

-- ============================================================
-- Render reale pilotando la vera finestra (js_ReaScriptAPI)
-- ============================================================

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

-- Prepara il rendering: imposta pattern, time range, bounds, solo
local function prepare_render()
  local sel_item = reaper.GetSelectedMediaItem(0, 0)
  if not sel_item then
    reaper.MB("Seleziona prima un item (elemento audio) e riprova.", "Nessun item selezionato", 0)
    return nil
  end

  local take = reaper.GetActiveTake(sel_item)
  if not take then
    reaper.MB("L'item selezionato non ha una take attiva.", "Errore", 0)
    return nil
  end

  local source = reaper.GetMediaItemTake_Source(take)
  local filename = reaper.GetMediaSourceFileName(source, "")
  local basename = filename:match("([^\\/]+)$") or filename
  basename = basename:gsub("%.%w+$", "")
  if basename and basename ~= "" then
    reaper.GetSetProjectInfo_String(0, "RENDER_PATTERN", basename, true)
  end

  local item_pos = reaper.GetMediaItemInfo_Value(sel_item, "D_POSITION")
  local item_len = reaper.GetMediaItemInfo_Value(sel_item, "D_LENGTH")
  reaper.GetSet_LoopTimeRange(true, false, item_pos, item_pos + item_len, false)

  -- NON toccare RENDER_BOUNDSFLAG via script qui: anche solo scriverlo
  -- invalida la cache "ultime impostazioni realmente confermate" che la
  -- vera finestra di rendering usa, azzerandola a "Progetto intero" anche
  -- se poi non legge affatto il valore appena scritto. Basta che l'utente
  -- (o uno script, una volta) abbia gia' confermato "Tempo selezionato"
  -- con un vero click nella finestra: da li' in poi resta valido finche'
  -- nessuno lo tocca via API.

  local item_track = reaper.GetMediaItem_Track(sel_item)
  local num_tracks = reaper.CountTracks(0)
  local solo_states = {}

  for i = 0, num_tracks - 1 do
    local tr = reaper.GetTrack(0, i)
    solo_states[i] = reaper.GetMediaTrackInfo_Value(tr, "I_SOLO")
    if tr == item_track then
      reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", 2)
    else
      reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", 0)
    end
  end

  local render_folder = get_render_folder()
  if not render_folder or render_folder == "" then
    for i = 0, num_tracks - 1 do
      local tr = reaper.GetTrack(0, i)
      reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", solo_states[i])
    end
    reaper.MB("Impossibile determinare la cartella di rendering.\nControlla le impostazioni di rendering.", "Errore", 0)
    return nil
  end

  return render_folder, solo_states, num_tracks, sel_item
end

local function restore_state(solo_states, num_tracks)
  for i = 0, num_tracks - 1 do
    local tr = reaper.GetTrack(0, i)
    reaper.SetMediaTrackInfo_Value(tr, "I_SOLO", solo_states[i])
  end
end

-- Frammento PowerShell condiviso: dato $ts (timestamp Lua os.time()) e la
-- cartella di rendering, trova il file piu' recente creato DOPO il render.
local function find_rendered_file_ps(render_folder, timestamp_before)
  return string.format(
    '$folder = \'%s\'; $ts = %d; ' ..
    '$cutoff = [datetime]::new(1970,1,1,0,0,0,[DateTimeKind]::Utc).AddSeconds($ts - 5).ToLocalTime(); ' ..
    '$f = Get-ChildItem -LiteralPath $folder -File | Where-Object { $_.LastWriteTime -ge $cutoff } | Sort-Object LastWriteTime -Descending | Select-Object -First 1; ',
    ps_escape(render_folder), timestamp_before)
end

-- ============================================================
-- AZIONE 1: Apri cartella rendering (default)
-- ============================================================
local function action_open_render_folder()
  local folder = get_render_folder()
  if not folder or folder == "" then
    reaper.MB("Impossibile determinare la cartella di rendering.", "Errore", 0)
    return
  end
  open_folder(folder)
end

-- ============================================================
-- AZIONE 2: Apri cartella file originale
-- ============================================================
local function action_open_source_folder()
  local source_folder, _, err = get_source_info()
  if not source_folder then
    reaper.MB(err or "Errore", "Errore", 0)
    return
  end
  open_folder(source_folder)
end

-- ============================================================
-- AZIONE 3: Renderizza item e copia negli appunti
-- ============================================================
local function action_render_and_clipboard()
  local render_folder, solo_states, num_tracks = prepare_render()
  if not render_folder then return end

  local timestamp_before = os.time()
  do_real_render()
  restore_state(solo_states, num_tracks)

  local ps_cmd = 'powershell -NoProfile -WindowStyle Hidden -Command "' ..
    find_rendered_file_ps(render_folder, timestamp_before) ..
    'if ($f) { Set-Clipboard -LiteralPath $f.FullName; exit 0 } else { exit 1 }"'

  local ret = os.execute(ps_cmd)

  if ret then
    reaper.MB("File renderizzato e copiato negli appunti.\nOra puoi incollarlo (Ctrl+V).", "Copia completata", 0)
  else
    reaper.MB(
      "Rendering fallito: nessun nuovo file trovato.\n\n" ..
      "Cartella: " .. render_folder .. "\n\n" ..
      "Controlla che l'estensione js_ReaScriptAPI sia installata e che la casella\n" ..
      "'Coda' nella finestra di rendering sia disattivata.",
      "Errore", 0)
  end
end

-- ============================================================
-- AZIONE 4: Renderizza item e copia nella cartella di origine
-- ============================================================
local function action_render_and_copy_to_source()
  local source_folder, source_basename, err = get_source_info()
  if not source_folder then
    reaper.MB(err or "Errore", "Errore", 0)
    return
  end

  local render_folder, solo_states, num_tracks = prepare_render()
  if not render_folder then return end

  local timestamp_before = os.time()
  do_real_render()
  restore_state(solo_states, num_tracks)

  local ps_cmd = 'powershell -NoProfile -WindowStyle Hidden -Command "' ..
    find_rendered_file_ps(render_folder, timestamp_before) ..
    'if (-not $f) { exit 1 }; ' ..
    '$ext = $f.Extension; $n = 1; ' ..
    '$baseName = \'' .. ps_escape(source_basename) .. '\'; $destFolder = \'' .. ps_escape(source_folder) .. '\'; ' ..
    'do { $destName = \'{0}-{1:D3}{2}\' -f $baseName, $n, $ext; ' ..
    '$destPath = Join-Path $destFolder $destName; $n++ } ' ..
    'while (Test-Path -LiteralPath $destPath); ' ..
    'Copy-Item -LiteralPath $f.FullName -Destination $destPath; ' ..
    '[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false; Write-Output $destPath"'

  local handle = io.popen(ps_cmd)
  local dest_path = handle and handle:read("*l") or nil
  if handle then handle:close() end

  if dest_path and dest_path ~= "" then
    reaper.MB("Item renderizzato e copiato in:\n" .. dest_path, "Copia completata", 0)
  else
    reaper.MB(
      "Rendering fallito: nessun nuovo file trovato.\n\n" ..
      "Cartella rendering: " .. render_folder .. "\n\n" ..
      "Controlla che l'estensione js_ReaScriptAPI sia installata e che la casella\n" ..
      "'Coda' nella finestra di rendering sia disattivata.",
      "Errore", 0)
  end
end

-- ============================================================
-- MENU POPUP
-- ============================================================
gfx.init("", 0, 0, 0, 0, 0)
gfx.x, gfx.y = gfx.mouse_x, gfx.mouse_y

local choice = gfx.showmenu(
  "Apri cartella rendering|" ..
  "Apri cartella file originale||" ..
  "Renderizza item > appunti|" ..
  "Renderizza item > cartella originale"
)

gfx.quit()

if choice == 1 then
  action_open_render_folder()
elseif choice == 2 then
  action_open_source_folder()
elseif choice == 3 then
  action_render_and_clipboard()
elseif choice == 4 then
  action_render_and_copy_to_source()
end
