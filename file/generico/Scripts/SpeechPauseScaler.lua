--[[
 * ReaScript Name: Speech Pause Scaler (scala le pause tramite le regioni, non item)
 * Description: Le pause vere non sono piu' item colorati - Speech Pause Splitter le
 *              cancella e le sostituisce con una regione di progetto (nome "PAUSA").
 *              Questo script legge tutte le regioni-pausa esistenti (in qualsiasi
 *              momento, anche dopo aver gia' applicato una modifica in precedenza:
 *              niente piu' "funziona una sola volta" per mancanza di un item da
 *              riselezionare a mano) e le mostra in una lista con casella di spunta.
 *              Sulle pause selezionate, cambia la durata in blocco: siccome sono
 *              vuoti veri (non audio), "stirarle" e' solo aritmetica su posizione -
 *              zero rischio di rivelare materiale o toccare il parlato adiacente.
 *              Tutto quello che viene dopo (item ED altre regioni) scorre di
 *              conseguenza (ripple), cosi' resta tutto sincronizzato.
 * Version: 3.0.0
--]]

if reaper.set_action_options then
    reaper.set_action_options(1)
end

-- Deve combaciare ESATTAMENTE col nome che Speech Pause Splitter assegna alla
-- regione quando cancella una pausa vera.
local PAUSE_NAME = "\226\143\184 pausa" -- "⏸ pausa"
local PAUSE_COLOR = reaper.ColorToNative(215, 195, 150) | 0x1000000   -- tenue, non piu' arancio acceso

-- Vedi stesso commento in SpeechPauseSplitter.lua: il righello ha un percorso di
-- invalidazione separato che alcune versioni/temi REAPER ridisegnano comunque ad
-- ogni singola AddProjectMarker2/DeleteProjectMarker, fuori dal controllo dello
-- script anche con PreventUIRefresh attivo (il cursore a clessidra di sistema
-- veniva ripristinato ad ogni ripittura, quindi non restava visibile). Al posto
-- di lottare contro quel ridisegno: una barra di avanzamento vera nel pannello
-- stesso (stile scuro della suite), aggiornata a scaglioni con gfx.update()
-- richiamato a mano durante il ciclo.
local PROG_BG = { 0.08, 0.09, 0.11 }
local PROG_CARD = { 0.13, 0.14, 0.17 }
local PROG_ACCENT = { 0.35, 0.75, 1.0 }
local PROG_TEXT = { 0.90, 0.92, 0.95 }

local function DrawProgressBar(current, total, label)
    gfx.r, gfx.g, gfx.b = PROG_BG[1], PROG_BG[2], PROG_BG[3]
    gfx.rect(0, 0, gfx.w, gfx.h, 1)

    local pad = 14
    local bar_h = 20
    local bar_y = gfx.h / 2 - bar_h / 2
    gfx.r, gfx.g, gfx.b = PROG_CARD[1], PROG_CARD[2], PROG_CARD[3]
    gfx.rect(pad, bar_y, gfx.w - pad * 2, bar_h, 1)

    local frac = total > 0 and (current / total) or 0
    gfx.r, gfx.g, gfx.b = PROG_ACCENT[1], PROG_ACCENT[2], PROG_ACCENT[3]
    gfx.rect(pad, bar_y, math.floor((gfx.w - pad * 2) * frac), bar_h, 1)

    gfx.setfont(1, "Arial", 14, 98)
    gfx.r, gfx.g, gfx.b = PROG_TEXT[1], PROG_TEXT[2], PROG_TEXT[3]
    local tw, th = gfx.measurestr(label)
    gfx.x, gfx.y = (gfx.w - tw) / 2, bar_y - th - 8
    gfx.drawstr(label)

    gfx.update()
end

-- ============================================================================
-- Funzione Grafica: Rettangoli con Bordi Arrotondati (stesso stile della suite)
-- ============================================================================
local function draw_round_rect(x, y, w, h, r, filled)
    r = math.floor(math.min(r or 6, w / 2, h / 2))
    if r <= 0 then
        gfx.rect(x, y, w, h, filled and 1 or 0)
        return
    end
    if filled then
        gfx.rect(x + r, y, w - 2 * r, h, 1)
        gfx.rect(x, y + r, r, h - 2 * r, 1)
        gfx.rect(x + w - r, y + r, r, h - 2 * r, 1)
        gfx.circle(x + r, y + r, r, 1, 1)
        gfx.circle(x + w - r - 1, y + r, r, 1, 1)
        gfx.circle(x + r, y + h - r - 1, r, 1, 1)
        gfx.circle(x + w - r - 1, y + h - r - 1, r, 1, 1)
    else
        if gfx.roundrect then
            gfx.roundrect(x, y, w, h, r, 1)
        else
            gfx.rect(x, y, w, h, 0)
        end
    end
end

local function format_time(sec)
    local m = math.floor(sec / 60)
    local s = sec - m * 60
    return string.format("%d:%05.2f", m, s)
end

-- ============================================================================
-- Lettura Regioni-Pausa (ririlevate ogni frame: sempre aggiornate, mai stantie)
-- ============================================================================
-- checked_state e' tenuto per ID di regione (markrgnindexnumber), stabile finche'
-- la regione non viene cancellata/ricreata - sopravvive tra un frame e l'altro
-- di QUESTA sessione dello script (si riparte vuoto ad ogni riapertura, voluto).
local checked_state = {}

local function GetPauseRegions()
    local regions = {}
    local i = 0
    while true do
        local retval, isrgn, pos, rgnend, name, idx = reaper.EnumProjectMarkers3(0, i)
        if retval == 0 then break end
        if isrgn and name == PAUSE_NAME then
            table.insert(regions, { idx = idx, pos = pos, rgnend = rgnend, len = rgnend - pos })
        end
        i = i + 1
    end
    table.sort(regions, function(a, b) return a.pos < b.pos end)
    return regions
end

-- Rilettura LIVE (non dalla lista congelata) della posizione attuale di una
-- regione per ID: indispensabile quando si applica a piu' pause in un colpo
-- solo, perche' il ripple della prima pausa scalata sposta anche le posizioni
-- di quelle successive nell'elenco - usare valori congelati le farebbe partire
-- dal punto sbagliato (stesso principio per cui la vecchia versione a item
-- rileggeva sempre D_POSITION dal vivo dentro il loop, non da una copia).
local function GetMarkerLiveByIdx(target_idx)
    local i = 0
    while true do
        local retval, isrgn, pos, rgnend, name, idx = reaper.EnumProjectMarkers3(0, i)
        if retval == 0 then return nil end
        if idx == target_idx and isrgn then
            return pos, rgnend
        end
        i = i + 1
    end
end

-- ============================================================================
-- Ripple: sposta item (su una o tutte le tracce) E altri marker/regioni che si
-- trovano dopo la posizione indicata, di delta secondi. La regione appena
-- scalata viene esclusa (la sua nuova fine si imposta separatamente).
-- ============================================================================
-- Una regione-pausa non appartiene a una traccia specifica (e' un concetto di
-- progetto, non di traccia) - a differenza della vecchia versione basata su item,
-- qui il ripple e' sempre su tutte le tracce: e' l'unica scelta che ha senso.
local function RippleItemsAfter(after_pos, delta)
    local num_tracks = reaper.CountTracks(0)
    for t = 0, num_tracks - 1 do
        local tr = reaper.GetTrack(0, t)
        local cnt = reaper.CountTrackMediaItems(tr)
        local to_move = {}
        for i = 0, cnt - 1 do
            local it = reaper.GetTrackMediaItem(tr, i)
            local pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
            if pos >= (after_pos - 0.0005) then
                table.insert(to_move, { it = it, pos = pos })
            end
        end
        for _, e in ipairs(to_move) do
            reaper.SetMediaItemPosition(e.it, e.pos + delta, false)
        end
    end
end

local function RippleMarkersAfter(after_pos, delta, skip_idx)
    local i = 0
    local touched = {}
    while true do
        local retval, isrgn, pos, rgnend, name, idx, color = reaper.EnumProjectMarkers3(0, i)
        if retval == 0 then break end
        if not (isrgn and idx == skip_idx) and pos >= (after_pos - 0.0005) then
            table.insert(touched, { idx = idx, isrgn = isrgn, pos = pos, rgnend = rgnend, name = name, color = color })
        elseif isrgn and idx ~= skip_idx and name ~= PAUSE_NAME and rgnend >= (after_pos - 0.0005) then
            -- Regione che contiene la pausa (es. un capitolo): resta dov'e', ma la
            -- sua fine segue il contenuto che si sposta.
            table.insert(touched, { idx = idx, isrgn = true, pos = pos, rgnend = rgnend, name = name, color = color, only_end = true })
        end
        i = i + 1
    end
    for _, m in ipairs(touched) do
        local new_pos = m.only_end and m.pos or (m.pos + delta)
        local new_end = m.isrgn and (m.rgnend + delta) or new_pos
        reaper.SetProjectMarker4(0, m.idx, m.isrgn, new_pos, new_end, m.name, m.color, 0)
    end
end

-- ============================================================================
-- Ricalcolo: se sposti a mano gli item (drag manuale, non tramite questo
-- script), le regioni-pausa restano dove erano e vanno fuori sincrono. Questa
-- funzione butta via TUTTE le regioni-pausa esistenti e le ricostruisce da
-- zero guardando i vuoti REALI attualmente presenti tra gli item della
-- traccia - pura geometria (posizione/lunghezza), non serve rianalizzare
-- l'audio. Funziona sempre, qualunque cosa tu abbia spostato a mano.
-- ============================================================================
local MIN_GAP_SEC = 0.005 -- 5ms: sotto questa soglia e' solo arrotondamento, non un vuoto vero

local function FindTargetTrack()
    local tr = reaper.GetSelectedTrack(0, 0)
    if tr and reaper.CountTrackMediaItems(tr) > 0 then return tr end
    local nt = reaper.CountTracks(0)
    for t = 0, nt - 1 do
        local cand = reaper.GetTrack(0, t)
        if reaper.CountTrackMediaItems(cand) > 0 then return cand end
    end
    return nil
end

local function RecalculateFromGaps()
    local track = FindTargetTrack()
    if not track then
        return nil, "Nessuna traccia con item trovata."
    end

    -- Stesso motivo dello sfarfallio in ProcessSplitResult (Splitter): senza
    -- sospendere il ridisegno, ogni Delete/Add su tante regioni forza un
    -- repaint immediato del righello.
    reaper.Undo_BeginBlock()
    reaper.PreventUIRefresh(1)

    -- Ripulisce le vecchie regioni-pausa (evita doppioni/regioni orfane rimaste
    -- da vuoti che nel frattempo sono stati richiusi a mano)
    local old = GetPauseRegions()
    local old_total = #old
    for i, r in ipairs(old) do
        reaper.DeleteProjectMarker(0, r.idx, true)
        checked_state[r.idx] = nil
        if i % 8 == 0 or i == old_total then
            DrawProgressBar(i, old_total, string.format("Pulizia vecchie pause: %d / %d", i, old_total))
        end
    end

    local cnt = reaper.CountTrackMediaItems(track)
    local items = {}
    for i = 0, cnt - 1 do
        table.insert(items, reaper.GetTrackMediaItem(track, i))
    end
    table.sort(items, function(a, b)
        return reaper.GetMediaItemInfo_Value(a, "D_POSITION") < reaper.GetMediaItemInfo_Value(b, "D_POSITION")
    end)

    local found = 0
    local _, track_name = reaper.GetTrackName(track)
    local total_checks = math.max(0, #items - 1)
    local a_end = -math.huge -- fine piu' avanzata finora: un item corto dentro uno lungo non apre un vuoto
    for i = 1, #items - 1 do
        a_end = math.max(a_end, reaper.GetMediaItemInfo_Value(items[i], "D_POSITION") + reaper.GetMediaItemInfo_Value(items[i], "D_LENGTH"))
        local b_pos = reaper.GetMediaItemInfo_Value(items[i + 1], "D_POSITION")
        if (b_pos - a_end) > MIN_GAP_SEC then
            reaper.AddProjectMarker2(0, true, a_end, b_pos, PAUSE_NAME, -1, PAUSE_COLOR)
            found = found + 1
        end
        if i % 8 == 0 or i == total_checks then
            DrawProgressBar(i, total_checks, string.format("Ricalcolo pause: %d / %d (trovate %d)", i, total_checks, found))
        end
    end

    reaper.PreventUIRefresh(-1)
    reaper.UpdateTimeline()
    reaper.Undo_EndBlock("Speech Pause Scaler: ricalcolo regioni pausa", -1)
    return found, track_name
end

-- ============================================================================
-- Parametro Unico: Fattore di scala
-- ============================================================================
local ext_section = "SpeechPauseScaler"

local factor = tonumber(reaper.GetExtState(ext_section, "factor")) or 1.00
local FACTOR_MIN, FACTOR_MAX, FACTOR_DEF, FACTOR_STEP = 0.10, 4.00, 1.00, 0.05

-- ============================================================================
-- Applica il fattore di scala alle regioni-pausa selezionate (checkbox), in
-- ordine di posizione: ogni ripple successivo parte da posizioni gia' aggiornate.
-- ============================================================================
local status_msg = "Spunta 1, alcune o tutte le pause qui sotto, poi regola il fattore."
local status_is_err = false

local function ApplyScale()
    local regions = GetPauseRegions()
    local targets = {}
    for _, r in ipairs(regions) do
        if checked_state[r.idx] then table.insert(targets, r) end
    end
    if #targets == 0 then
        status_msg = "Nessuna pausa spuntata: seleziona almeno una casella nella lista qui sotto."
        status_is_err = true
        return
    end

    reaper.Undo_BeginBlock()
    reaper.PreventUIRefresh(1)

    local total_delta = 0.0
    local done = 0

    for _, r in ipairs(targets) do
        -- Rilettura live: se una pausa precedente in questo stesso giro e' gia'
        -- stata scalata, il suo ripple ha spostato anche questa - r.pos/r.rgnend
        -- congelati da GetPauseRegions() ad inizio funzione sarebbero stantii.
        local live_pos, live_rgnend = GetMarkerLiveByIdx(r.idx)
        if live_pos then
            local orig_len = live_rgnend - live_pos
            local new_len = math.max(0.005, orig_len * factor)
            local delta = new_len - orig_len

            if math.abs(delta) >= 0.0002 then
                RippleItemsAfter(live_rgnend, delta)
                RippleMarkersAfter(live_rgnend, delta, r.idx)
                reaper.SetProjectMarker4(0, r.idx, true, live_pos, live_pos + new_len, PAUSE_NAME, PAUSE_COLOR, 0)
                total_delta = total_delta + delta
            end
            done = done + 1
        end
    end

    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
    reaper.UpdateTimeline()

    local sign = total_delta >= 0 and "+" or ""
    reaper.Undo_EndBlock(string.format("Speech Pause Scaler: %.2fx su %d pause (%s%.2fs)", factor, done, sign, total_delta), -1)

    status_msg = string.format("Fatto: %d pause scalate a %.2fx (%s%.2fs sulla timeline).", done, factor, sign, total_delta)
    status_is_err = false
end

-- ============================================================================
-- Calamita: stesso meccanismo di SpeechPauseReport.lua (finestra agganciata alla
-- "madre" Speech Pause Splitter), generalizzato ai 4 lati invece del solo destro.
-- ============================================================================
local MOTHER_NAME = "Speech Pause Splitter"
local SNAP_GAP = 13       -- ombra invisibile Win10/11 (~7px/lato) -> ~2px di distanza visiva reale
local SNAP_THRESHOLD = 35 -- entro questa distanza da un bordo al rilascio, si aggancia
-- Sganciare e' immediato appena inizi a trascinare (nessuna soglia di distanza
-- necessaria li' - iniziare a trascinare e' gia' un segnale chiaro d'intenzione).

local function GetMotherRect()
    local hwnd_m = reaper.JS_Window_Find and reaper.JS_Window_Find(MOTHER_NAME, true)
    if hwnd_m and reaper.JS_Window_GetRect then
        local ok, l, t, r, b = reaper.JS_Window_GetRect(hwnd_m)
        if ok and (r - l) > 50 and (b - t) > 50 then
            return l, t, r, b
        end
    end
    return nil
end

-- own_w/own_h = misura "naturale" del pannello sul lato libero (destra/sinistra
-- usano own_w, sopra/sotto usano own_h) - l'altro lato combacia sempre con la madre.
local function ComputeSnappedBounds(side, mL, mT, mR, mB, own_w, own_h)
    if side == "left" then
        return mL - own_w - SNAP_GAP, mT, own_w, (mB - mT)
    elseif side == "top" then
        return mL, mT - own_h - SNAP_GAP, (mR - mL), own_h
    elseif side == "bottom" then
        return mL, mB + SNAP_GAP, (mR - mL), own_h
    else -- "right" (default)
        return mR + SNAP_GAP, mT, own_w, (mB - mT)
    end
end

local magnet_active = (reaper.GetExtState(ext_section, "magnet_active") == "1")
local magnet_side = reaper.GetExtState(ext_section, "magnet_side")
if magnet_side == "" then magnet_side = "right" end

-- ============================================================================
-- Finestra Grafica (stesso stile frameless della suite)
-- ============================================================================
local win_name = "Speech Pause Scaler"

local saved_w = tonumber(reaper.GetExtState(ext_section, "win_w"))
local saved_h = tonumber(reaper.GetExtState(ext_section, "win_h"))
local saved_x = tonumber(reaper.GetExtState(ext_section, "win_x"))
local saved_y = tonumber(reaper.GetExtState(ext_section, "win_y"))

local own_w = (saved_w and saved_w >= 420) and saved_w or 460
local own_h = (saved_h and saved_h >= 320) and saved_h or 560

local win_w, win_h, win_x, win_y

local mL, mT, mR, mB = GetMotherRect()
if magnet_active and mL then
    win_x, win_y, win_w, win_h = ComputeSnappedBounds(magnet_side, mL, mT, mR, mB, own_w, own_h)
else
    magnet_active = false
    win_w, win_h = own_w, own_h
    win_x = (saved_x and saved_x > 30) and saved_x or 950
    win_y = (saved_y and saved_y > 30) and saved_y or 160
end

gfx.init(win_name, win_w, win_h, 0, win_x, win_y)

local hwnd = reaper.JS_Window_Find and reaper.JS_Window_Find(win_name, true)

local function EnsureWindowStyles(w, h)
    if not hwnd then
        hwnd = reaper.JS_Window_Find and reaper.JS_Window_Find(win_name, true)
    end
    if hwnd then
        if reaper.JS_Window_SetStyle then
            reaper.JS_Window_SetStyle(hwnd, "POPUP")
        end
        if reaper.BR_Win32_SetWindowPos then
            local HWND_TOPMOST = -1
            local SWP_NOMOVE = 0x0002
            local SWP_NOSIZE = 0x0001
            local SWP_FRAMECHANGED = 0x0020
            reaper.BR_Win32_SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED)
        end
        if reaper.JS_Window_SetPosition then
            local ok, cl, ct = reaper.JS_Window_GetRect(hwnd)
            local px = ok and cl or win_x
            local py = ok and ct or win_y
            reaper.JS_Window_SetPosition(hwnd, px, py, w or win_w, h or win_h)
        end
    end
end
EnsureWindowStyles(win_w, win_h)

local last_valid_x, last_valid_y, last_valid_w, last_valid_h = win_x, win_y, win_w, win_h

local function save_all_settings()
    if not magnet_active and last_valid_x and last_valid_x > 30 and last_valid_y and last_valid_y > 30 then
        reaper.SetExtState(ext_section, "win_x", tostring(math.floor(last_valid_x)), true)
        reaper.SetExtState(ext_section, "win_y", tostring(math.floor(last_valid_y)), true)
    end
    if own_w and own_w >= 420 and own_h and own_h >= 320 then
        reaper.SetExtState(ext_section, "win_w", tostring(math.floor(own_w)), true)
        reaper.SetExtState(ext_section, "win_h", tostring(math.floor(own_h)), true)
    end
    reaper.SetExtState(ext_section, "factor", tostring(factor), true)
    reaper.SetExtState(ext_section, "magnet_active", magnet_active and "1" or "0", true)
    reaper.SetExtState(ext_section, "magnet_side", magnet_side, true)
end
reaper.atexit(save_all_settings)

local is_dragging_win = false
local drag_mouse_start_x, drag_mouse_start_y = 0, 0
local drag_win_start_x, drag_win_start_y = 0, 0

local ACCENT = { 0.35, 0.75, 1.0 }
local BG = { 0.08, 0.09, 0.11 }
local CARD_BG = { 0.13, 0.14, 0.17 }
local GOLD = { 1.0, 0.85, 0.35 }
local GREEN = { 0.35, 0.58, 0.40 }   -- meno sgargiante del verde acceso originale
local TEXT = { 0.90, 0.92, 0.95 }
local PAUSE_ORANGE = { 1.0, 0.63, 0.16 }

local dragging_slider = false
local scroll_offset = 0

local function draw_button(x, y, w, h, label, bg_col, clicked_now, scale)
    local over = gfx.mouse_x >= x and gfx.mouse_x <= x + w and gfx.mouse_y >= y and gfx.mouse_y <= y + h
    local pressed = over and (gfx.mouse_cap & 1) == 1

    local r, g, b = bg_col[1], bg_col[2], bg_col[3]
    if pressed then r, g, b = r * 0.7, g * 0.7, b * 0.7
    elseif over then r, g, b = math.min(1, r * 1.2), math.min(1, g * 1.2), math.min(1, b * 1.2) end

    gfx.r, gfx.g, gfx.b = r, g, b
    draw_round_rect(x, y, w, h, 6, true)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    draw_round_rect(x, y, w, h, 6, false)

    local luminance = 0.299 * r + 0.587 * g + 0.114 * b
    if luminance > 0.6 then
        gfx.r, gfx.g, gfx.b = 0.06, 0.10, 0.07
    else
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    end

    gfx.setfont(1, "Arial", math.max(13, math.floor(15 * scale)), 98)
    local tw, th = gfx.measurestr(label)
    gfx.x = x + (w - tw) / 2
    gfx.y = y + (h - th) / 2
    gfx.drawstr(label)

    return over and clicked_now
end

-- ============================================================================
-- Main Loop
-- ============================================================================
local prev_click = 0
local prev_middle = 0
local frame_count = 0

-- Chiusura insieme alla madre: se Speech Pause Splitter viene chiuso, questo
-- pannello non deve restare orfano in eterno senza modo di richiuderlo.
-- Serve qualche frame di "madre assente" di fila (non un singolo frame) per
-- non chiudersi per un falso positivo mentre le finestre si stanno aprendo.
local mother_ever_seen = false
local mother_missing_count = 0
local MOTHER_MISSING_CLOSE_THRESHOLD = 10

local function main_gui()
    local char = gfx.getchar()
    if char < 0 or char == 27 then
        save_all_settings()
        return
    end

    if GetMotherRect() then
        mother_ever_seen = true
        mother_missing_count = 0
    elseif mother_ever_seen then
        mother_missing_count = mother_missing_count + 1
        if mother_missing_count >= MOTHER_MISSING_CLOSE_THRESHOLD then
            save_all_settings()
            gfx.quit()
            return
        end
    end

    if not magnet_active and gfx.w >= 420 and gfx.h >= 320 then
        -- Solo da libero: se agganciata, la dimensione la impone la calamita
        -- (salvare qui la dimensione "schiacciata" contro la madre corromperebbe
        -- own_w/own_h per la prossima volta che si stacca).
        last_valid_w, last_valid_h = gfx.w, gfx.h
        own_w, own_h = gfx.w, gfx.h
    end

    -- Da own_w/own_h (dimensione naturale), non da gfx.w/gfx.h: quando la calamita
    -- e' attiva, gfx.h viene forzata a combaciare con l'altezza della madre (spesso
    -- piu' bassa dei 560px naturali) - calcolare la scala da li' rimpiccioliva il
    -- testo ogni volta che il pannello era agganciato, anche senza aver toccato le
    -- dimensioni dei font. Il testo deve restare della stessa misura dello script
    -- padre a prescindere da quanto la calamita schiaccia l'altezza visibile.
    local scale = math.max(0.85, math.min(own_w / 460.0, own_h / 560.0))

    local mouse_down = (gfx.mouse_cap & 1) == 1
    local clicked = mouse_down and prev_click == 0
    local middle_down = (gfx.mouse_cap & 64) == 64
    local middle_clicked = middle_down and prev_middle == 0
    local wheel = gfx.mouse_wheel
    gfx.mouse_wheel = 0
    if not mouse_down then dragging_slider = false end

    frame_count = frame_count + 1
    if frame_count <= 5 then
        local cx, cy = gfx.clienttoscreen(0, 0)
        if cx and cy and cx > 30 and cy > 30 then last_valid_x, last_valid_y = cx, cy end
    end

    gfx.r, gfx.g, gfx.b = BG[1], BG[2], BG[3]
    gfx.rect(0, 0, gfx.w, gfx.h, 1)

    local title_h = 32
    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    gfx.rect(0, 0, gfx.w, title_h, 1)
    gfx.setfont(1, "Arial", math.max(14, math.floor(16 * scale)), 98)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    gfx.x, gfx.y = 12, 8
    gfx.drawstr("Speech Pause Scaler")

    -- Pulsante calamita (in alto a destra nel titolo)
    local magnet_btn_w = 30
    local magnet_x = gfx.w - magnet_btn_w - 4
    local magnet_over = gfx.mouse_x >= magnet_x and gfx.mouse_x <= magnet_x + magnet_btn_w and gfx.mouse_y >= 2 and gfx.mouse_y <= title_h - 2
    gfx.r, gfx.g, gfx.b = magnet_active and ACCENT[1] or 0.30, magnet_active and ACCENT[2] or 0.30, magnet_active and ACCENT[3] or 0.34
    draw_round_rect(magnet_x, 4, magnet_btn_w, title_h - 8, 4, true)
    gfx.setfont(1, "Arial", math.max(13, math.floor(15 * scale)), 98)
    gfx.r, gfx.g, gfx.b = magnet_active and 0.05 or 0.85, magnet_active and 0.10 or 0.85, magnet_active and 0.08 or 0.88
    local mtxt = "M"
    local mtw, mth = gfx.measurestr(mtxt)
    gfx.x, gfx.y = magnet_x + (magnet_btn_w - mtw) / 2, 4 + (title_h - 8 - mth) / 2
    gfx.drawstr(mtxt)
    if magnet_over and clicked then
        local rL, rT, rR, rB = GetMotherRect()
        if rL then
            magnet_active = true
            win_x, win_y, win_w, win_h = ComputeSnappedBounds(magnet_side, rL, rT, rR, rB, own_w, own_h)
            if hwnd and reaper.JS_Window_SetPosition then
                reaper.JS_Window_SetPosition(hwnd, win_x, win_y, win_w, win_h)
            end
            last_valid_x, last_valid_y, last_valid_w, last_valid_h = win_x, win_y, win_w, win_h
            status_msg = "Calamita agganciata: " .. magnet_side
            status_is_err = false
        else
            status_msg = "Calamita: apri Speech Pause Splitter per poterti agganciare."
            status_is_err = true
        end
    end

    -- Pulsante chiudi (X, sempre nella barra del titolo: a differenza del "Chiudi"
    -- piu' in basso nel corpo, questo resta raggiungibile anche quando il pannello
    -- e' agganciato alla madre con un'altezza forzata troppo bassa per mostrare
    -- tutto il corpo).
    local close_btn_w = 30
    local close_x = magnet_x - close_btn_w - 6
    local close_over = gfx.mouse_x >= close_x and gfx.mouse_x <= close_x + close_btn_w and gfx.mouse_y >= 2 and gfx.mouse_y <= title_h - 2
    gfx.r, gfx.g, gfx.b = close_over and 0.75 or 0.30, close_over and 0.22 or 0.30, close_over and 0.22 or 0.34
    draw_round_rect(close_x, 4, close_btn_w, title_h - 8, 4, true)
    gfx.setfont(1, "Arial", math.max(13, math.floor(15 * scale)), 98)
    gfx.r, gfx.g, gfx.b = 0.92, 0.92, 0.95
    local xtxt = "X"
    local xtw, xth = gfx.measurestr(xtxt)
    gfx.x, gfx.y = close_x + (close_btn_w - xtw) / 2, 4 + (title_h - 8 - xth) / 2
    gfx.drawstr(xtxt)
    if close_over and clicked then
        save_all_settings()
        gfx.quit()
        return
    end

    local over_title = gfx.mouse_y >= 0 and gfx.mouse_y <= title_h and not magnet_over and not close_over
    if clicked and over_title then
        is_dragging_win = true
        magnet_active = false -- durante il trascinamento segue liberamente il mouse
        drag_mouse_start_x, drag_mouse_start_y = reaper.GetMousePosition()
        drag_win_start_x, drag_win_start_y = last_valid_x, last_valid_y
    end
    if is_dragging_win then
        if mouse_down then
            local mx, my = reaper.GetMousePosition()
            local nx = drag_win_start_x + (mx - drag_mouse_start_x)
            local ny = drag_win_start_y + (my - drag_mouse_start_y)
            if hwnd and reaper.JS_Window_SetPosition then
                reaper.JS_Window_SetPosition(hwnd, nx, ny, gfx.w, gfx.h)
            end
            last_valid_x, last_valid_y = nx, ny
        else
            is_dragging_win = false
            -- Rilascio: se siamo vicini a un bordo della finestra madre, riaggancia
            local rL, rT, rR, rB = GetMotherRect()
            if rL then
                local cx0, cy0, cx1, cy1 = last_valid_x, last_valid_y, last_valid_x + gfx.w, last_valid_y + gfx.h
                local v_overlap = cy0 < rB and cy1 > rT
                local h_overlap = cx0 < rR and cx1 > rL
                local candidates = {}
                if v_overlap then
                    table.insert(candidates, { side = "right", gap = math.abs(cx0 - rR) })
                    table.insert(candidates, { side = "left", gap = math.abs(cx1 - rL) })
                end
                if h_overlap then
                    table.insert(candidates, { side = "top", gap = math.abs(cy1 - rT) })
                    table.insert(candidates, { side = "bottom", gap = math.abs(cy0 - rB) })
                end
                local best = nil
                for _, c in ipairs(candidates) do
                    if c.gap <= SNAP_THRESHOLD and (not best or c.gap < best.gap) then best = c end
                end
                if best then
                    magnet_active = true
                    magnet_side = best.side
                    win_x, win_y, win_w, win_h = ComputeSnappedBounds(magnet_side, rL, rT, rR, rB, own_w, own_h)
                    if hwnd and reaper.JS_Window_SetPosition then
                        reaper.JS_Window_SetPosition(hwnd, win_x, win_y, win_w, win_h)
                    end
                    last_valid_x, last_valid_y, last_valid_w, last_valid_h = win_x, win_y, win_w, win_h
                end
            end
        end
    elseif magnet_active then
        -- Non in trascinamento e calamita attiva: segue la madre se si e' spostata
        local rL, rT, rR, rB = GetMotherRect()
        if rL then
            local nx, ny, nw, nh = ComputeSnappedBounds(magnet_side, rL, rT, rR, rB, own_w, own_h)
            if nx ~= last_valid_x or ny ~= last_valid_y or nw ~= last_valid_w or nh ~= last_valid_h then
                if hwnd and reaper.JS_Window_SetPosition then
                    reaper.JS_Window_SetPosition(hwnd, nx, ny, nw, nh)
                end
                last_valid_x, last_valid_y, last_valid_w, last_valid_h = nx, ny, nw, nh
            end
        else
            magnet_active = false -- la madre e' stata chiusa: sgancia
        end
    end

    local pad = 14
    local y = title_h + pad

    -- Ricalcola: da usare se hai spostato item a mano (fuori da questo script)
    -- e le regioni-pausa non combaciano piu' con i vuoti reali sulla traccia.
    if draw_button(pad, y, gfx.w - pad * 2, 28, "RICALCOLA PAUSE DAI VUOTI ATTUALI", ACCENT, clicked, scale) then
        local found, info = RecalculateFromGaps()
        if not found then
            status_msg = info
            status_is_err = true
        else
            status_msg = string.format("Ricalcolato su '%s': %d pause trovate dai vuoti attuali.", info or "?", found)
            status_is_err = false
        end
    end
    y = y + 28 + 8

    local regions = GetPauseRegions()

    -- Riga contatore + Seleziona tutte / Nessuna
    gfx.setfont(1, "Arial", math.max(13, math.floor(15 * scale)), 98)
    gfx.r, gfx.g, gfx.b = PAUSE_ORANGE[1], PAUSE_ORANGE[2], PAUSE_ORANGE[3]
    gfx.x, gfx.y = pad, y + 6
    gfx.drawstr(string.format("%d pause nel progetto", #regions))

    local mini_w, mini_h = 90, 22
    if draw_button(gfx.w - pad - mini_w * 2 - 6, y, mini_w, mini_h, "Tutte", CARD_BG, clicked, scale) then
        for _, r in ipairs(regions) do checked_state[r.idx] = true end
    end
    if draw_button(gfx.w - pad - mini_w, y, mini_w, mini_h, "Nessuna", CARD_BG, clicked, scale) then
        for _, r in ipairs(regions) do checked_state[r.idx] = false end
    end
    y = y + mini_h + 8

    -- Lista scrollabile delle pause
    local list_h = 190
    local row_h = 30
    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    draw_round_rect(pad, y, gfx.w - pad * 2, list_h, 6, true)

    local over_list = gfx.mouse_x >= pad and gfx.mouse_x <= gfx.w - pad and gfx.mouse_y >= y and gfx.mouse_y <= y + list_h
    if over_list and wheel ~= 0 then
        scroll_offset = scroll_offset - wheel
    end
    local max_scroll = math.max(0, #regions * row_h - list_h)
    scroll_offset = math.max(0, math.min(scroll_offset, max_scroll))

    -- Ritaglio manuale: disegna solo le righe visibili nell'area della lista
    local first_row = math.floor(scroll_offset / row_h) + 1
    local rows_visible = math.ceil(list_h / row_h) + 1
    for i = first_row, math.min(#regions, first_row + rows_visible) do
        local r = regions[i]
        local row_y = y + (i - 1) * row_h - scroll_offset
        if row_y + row_h > y and row_y < y + list_h then
            local row_over = gfx.mouse_x >= pad and gfx.mouse_x <= gfx.w - pad
                and gfx.mouse_y >= math.max(row_y, y) and gfx.mouse_y <= math.min(row_y + row_h, y + list_h)
            if row_over and clicked then
                checked_state[r.idx] = not checked_state[r.idx]
            end
            if row_over then
                gfx.r, gfx.g, gfx.b = 0.17, 0.18, 0.21
                gfx.rect(pad + 2, math.max(row_y, y), gfx.w - pad * 2 - 4, math.min(row_h, y + list_h - math.max(row_y, y)), 1)
            end

            -- Casella di spunta
            local cb = 16
            local cb_y = row_y + (row_h - cb) / 2
            if cb_y >= y - 2 and cb_y + cb <= y + list_h + 2 then
                gfx.r, gfx.g, gfx.b = checked_state[r.idx] and PAUSE_ORANGE[1] or 0.25, checked_state[r.idx] and PAUSE_ORANGE[2] or 0.25, checked_state[r.idx] and PAUSE_ORANGE[3] or 0.28
                draw_round_rect(pad + 10, cb_y, cb, cb, 3, true)
                if checked_state[r.idx] then
                    gfx.r, gfx.g, gfx.b = 0.06, 0.06, 0.06
                    gfx.setfont(1, "Arial", math.max(12, math.floor(13 * scale)), 98)
                    gfx.x, gfx.y = pad + 10 + 3, cb_y - 1
                    gfx.drawstr("v")
                end
            end

            gfx.setfont(1, "Arial", math.max(13, math.floor(15 * scale)), 0)
            gfx.r, gfx.g, gfx.b = TEXT[1], TEXT[2], TEXT[3]
            gfx.x, gfx.y = pad + 10 + cb + 10, row_y + (row_h - 16) / 2
            gfx.drawstr(string.format("Pausa #%d - %s (durata %.2fs)", i, format_time(r.pos), r.len))
        end
    end

    y = y + list_h + pad

    -- Slider fattore di scala
    local slider_h = 50
    local sx, sy, sw, sh = pad, y, gfx.w - pad * 2, slider_h
    local over_slider = gfx.mouse_x >= sx and gfx.mouse_x <= sx + sw and gfx.mouse_y >= sy and gfx.mouse_y <= sy + sh

    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    draw_round_rect(sx, sy, sw, sh, 6, true)
    gfx.r, gfx.g, gfx.b = 0.22, 0.24, 0.28
    draw_round_rect(sx, sy, sw, sh, 6, false)

    gfx.setfont(1, "Arial", math.max(13, math.floor(15 * scale)), 98)
    gfx.r, gfx.g, gfx.b = TEXT[1], TEXT[2], TEXT[3]
    gfx.x, gfx.y = sx + 10, sy + 6
    gfx.drawstr("Fattore di scala")

    local val_str = string.format("%.2fx", factor)
    local vw = gfx.measurestr(val_str)
    gfx.r, gfx.g, gfx.b = GOLD[1], GOLD[2], GOLD[3]
    gfx.x, gfx.y = sx + sw - vw - 10, sy + 6
    gfx.drawstr(val_str)

    local track_x, track_y, track_w, track_h = sx + 10, sy + sh - 18, sw - 20, 6
    gfx.r, gfx.g, gfx.b = 0.30, 0.30, 0.34
    gfx.line(track_x, track_y, track_x + track_w, track_y)
    gfx.r, gfx.g, gfx.b = 0.18, 0.18, 0.20
    gfx.line(track_x, track_y + track_h, track_x + track_w, track_y + track_h)

    local frac = (factor - FACTOR_MIN) / (FACTOR_MAX - FACTOR_MIN)
    frac = math.max(0, math.min(1, frac))
    local fill_w = math.floor(track_w * frac)
    if fill_w > 0 then
        gfx.r, gfx.g, gfx.b = ACCENT[1], ACCENT[2], ACCENT[3]
        gfx.rect(track_x, track_y, fill_w, track_h, 1)
    end
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    gfx.rect(track_x + fill_w - 2, track_y - 4, 4, track_h + 8, 1)

    if mouse_down and (over_slider or dragging_slider) then
        if clicked then dragging_slider = true end
        if dragging_slider then
            local rel = (gfx.mouse_x - track_x) / track_w
            rel = math.max(0, math.min(1, rel))
            local raw = FACTOR_MIN + rel * (FACTOR_MAX - FACTOR_MIN)
            factor = math.floor(raw / FACTOR_STEP + 0.5) * FACTOR_STEP
            if factor < FACTOR_MIN then factor = FACTOR_MIN end
            if factor > FACTOR_MAX then factor = FACTOR_MAX end
        end
    end
    if over_slider and wheel ~= 0 then
        factor = factor + (wheel > 0 and FACTOR_STEP or -FACTOR_STEP)
        if factor < FACTOR_MIN then factor = FACTOR_MIN end
        if factor > FACTOR_MAX then factor = FACTOR_MAX end
    end
    if over_slider and middle_clicked then
        factor = FACTOR_DEF
    end

    y = y + slider_h + pad

    -- Pulsante principale
    local btn_h = 34
    if draw_button(pad, y, gfx.w - pad * 2, btn_h, "APPLICA SCALA", GREEN, clicked, scale) then
        ApplyScale()
    end
    y = y + btn_h + 8

    if draw_button(pad, y, gfx.w - pad * 2, 28, "Chiudi", CARD_BG, clicked, scale) then
        save_all_settings()
        gfx.quit()
        return
    end
    y = y + 28 + 10

    gfx.setfont(1, "Arial", math.max(12, math.floor(13 * scale)), 0)
    gfx.r, gfx.g, gfx.b = status_is_err and 1.0 or GREEN[1], status_is_err and 0.4 or GREEN[2], status_is_err and 0.4 or GREEN[3]
    gfx.x, gfx.y = pad, y
    gfx.drawstr(status_msg)

    prev_click = mouse_down and 1 or 0
    prev_middle = middle_down and 1 or 0

    gfx.update()
    reaper.defer(main_gui)
end

main_gui()
