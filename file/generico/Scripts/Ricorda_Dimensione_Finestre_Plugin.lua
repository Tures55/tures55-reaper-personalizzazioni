-- Ricorda_Dimensione_Finestre_Plugin.lua
-- Script in background per REAPER: memorizza automaticamente posizione e
-- dimensione delle finestre plugin (FX) quando l'utente le sposta o
-- ridimensiona, e le riapplica ogni volta che lo stesso plugin viene
-- riaperto - in QUALSIASI progetto (memoria globale, salvata in reaper.ini
-- via SetExtState persistente, non nel singolo file .rpp).
--
-- Usa le API native TrackFX_GetFloatingWindow / TakeFX_GetFloatingWindow
-- (non il matching sul titolo della finestra) per non dipendere dalla
-- lingua dell'interfaccia REAPER.
-- Copre sia le finestre FX flottanti sulle tracce (incluso master) sia
-- quelle sui singoli item/take.

local EXT_SECTION = "RicordaDimensioneFX"
local SETTLE_TICKS = 20 -- ~0.3-0.5s: riapplica la misura salvata per i primi
                         -- tick dopo l'apertura, perche' alcuni plugin
                         -- ridimensionano la propria GUI un istante dopo
                         -- l'apertura, sovrascrivendo quanto impostato subito

local known = {} -- [hwnd_key] = {name=, x=, y=, w=, h=, settle=}

local function save_rect(name, x, y, w, h)
  reaper.SetExtState(EXT_SECTION, name, string.format("%d,%d,%d,%d", x, y, w, h), true)
end

local function load_rect(name)
  local saved = reaper.GetExtState(EXT_SECTION, name)
  if saved == "" then return nil end
  local x, y, w, h = saved:match("(-?%d+),(-?%d+),(%d+),(%d+)")
  if not x then return nil end
  return tonumber(x), tonumber(y), tonumber(w), tonumber(h)
end

-- Se la posizione salvata sta su un monitor che ora non c'e', riporta la finestra
-- sullo schermo piu' vicino: altrimenti il plugin si aprirebbe dove non si vede.
local function on_screen(x, y, w, h)
  local l, t, r, b = reaper.my_getViewport(x, y, x + w, y + h, x, y, x + w, y + h, true)
  if x + w < l + 40 or x > r - 40 then x = math.max(l, math.min(x, r - w)) end
  if y < t - 10 or y > b - 40 then y = math.max(t, math.min(y, b - h)) end
  return math.floor(x), math.floor(y)
end

local function each_floating_fx(fn)
  -- FX sulle tracce (incluso master)
  local track_count = reaper.CountTracks(0)
  for ti = -1, track_count - 1 do
    local track = (ti == -1) and reaper.GetMasterTrack(0) or reaper.GetTrack(0, ti)
    local fx_count = reaper.TrackFX_GetCount(track)
    for fi = 0, fx_count - 1 do
      local hwnd = reaper.TrackFX_GetFloatingWindow(track, fi)
      if hwnd then
        local _, name = reaper.TrackFX_GetFXName(track, fi, "")
        fn(hwnd, name)
      end
    end
  end

  -- FX sui singoli item/take
  local item_count = reaper.CountMediaItems(0)
  for ii = 0, item_count - 1 do
    local item = reaper.GetMediaItem(0, ii)
    local take_count = reaper.CountTakes(item)
    for tki = 0, take_count - 1 do
      local take = reaper.GetTake(item, tki)
      if take then
        local fx_count = reaper.TakeFX_GetCount(take)
        for fi = 0, fx_count - 1 do
          local hwnd = reaper.TakeFX_GetFloatingWindow(take, fi)
          if hwnd then
            local _, name = reaper.TakeFX_GetFXName(take, fi, "")
            fn(hwnd, name)
          end
        end
      end
    end
  end
end

local function tick()
  local seen = {}

  each_floating_fx(function(hwnd, name)
    local key = tostring(hwnd)
    seen[key] = true

    local ok, x1, y1, x2, y2 = reaper.JS_Window_GetRect(hwnd)
    if ok then
      local w, h = x2 - x1, y2 - y1
      local entry = known[key]

      if not entry then
        -- Finestra appena vista: se abbiamo una misura salvata per questo
        -- plugin, applicala (e ripetila per qualche tick per vincere contro
        -- eventuali resize tardivi del plugin stesso).
        local sx, sy, sw, sh = load_rect(name)
        entry = {name = name, x = x1, y = y1, w = w, h = h, settle = 0}
        known[key] = entry
        if sx then
          sx, sy = on_screen(sx, sy, sw, sh)
          reaper.JS_Window_SetPosition(hwnd, sx, sy, sw, sh)
          entry.x, entry.y, entry.w, entry.h = sx, sy, sw, sh
          entry.settle = SETTLE_TICKS
        end
      elseif entry.settle > 0 then
        -- Fase di assestamento: riimponi la misura salvata, ignora eventuali
        -- resize del plugin in questa fase.
        reaper.JS_Window_SetPosition(hwnd, entry.x, entry.y, entry.w, entry.h)
        entry.settle = entry.settle - 1
      else
        -- Regime normale: se l'utente ha spostato/ridimensionato a mano,
        -- salva subito la nuova misura come preferita per questo plugin.
        if entry.x ~= x1 or entry.y ~= y1 or entry.w ~= w or entry.h ~= h then
          save_rect(name, x1, y1, w, h)
          entry.x, entry.y, entry.w, entry.h = x1, y1, w, h
        end
      end
    end
  end)

  -- Pulizia: rimuovi le finestre chiuse dalla tabella
  for key in pairs(known) do
    if not seen[key] then known[key] = nil end
  end

  reaper.defer(tick)
end

if not reaper.APIExists("JS_Window_GetRect") then
  reaper.MB(
    "Manca l'estensione js_ReaScriptAPI (Extensions > ReaPack > Browse packages).\n" ..
    "Senza questa estensione lo script non puo' funzionare.",
    "Estensione mancante", 0)
  return
end

local is_new, filename, section, cmdID = reaper.get_action_context()
if section and cmdID and cmdID ~= -1 then
  reaper.SetToggleCommandState(section, cmdID, 1)
  reaper.RefreshToolbar2(section, cmdID)
  reaper.atexit(function()
    reaper.SetToggleCommandState(section, cmdID, 0)
    reaper.RefreshToolbar2(section, cmdID)
  end)
end

tick()
