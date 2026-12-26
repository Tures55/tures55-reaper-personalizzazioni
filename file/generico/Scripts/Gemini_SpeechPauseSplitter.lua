--[[
 * ReaScript Name: Gemini Speech Pause Splitter (Dynamic Split + Verifica Acustica Reale)
 * Description: Rileva ed etichetta le vere pause del parlato combinando l'anteprima visiva
 *              di Dynamic Split con la verifica acustica reale (AudioAccessor) per ogni singolo
 *              blocco. Risolve alla radice l'inversione di parita' a 180° e riconosce sempre
 *              il vero parlato senza alternanze cieche.
 * Version: 1.0.0
--]]

if reaper.set_action_options then
    reaper.set_action_options(1)
end

-- ============================================================================
-- Costanti e Comandi
-- ============================================================================
local DYNAMIC_SPLIT_CMD = 40760 -- Azione nativa "Item: Dynamic split items..."
local ext_section = "Gemini_SpeechPauseSplitter"

local COLOR_PAUSE  = reaper.ColorToNative(255, 160, 40) | 0x1000000  -- Arancione acceso
local COLOR_SPEECH = 0 -- Colore neutro/default tema traccia

-- Palette Grafica Dark Modern Frameless
local BG          = { 0.08, 0.09, 0.11 }
local CARD_BG     = { 0.13, 0.14, 0.17 }
local ACCENT      = { 0.35, 0.75, 1.0 }  -- Ciano
local GOLD        = { 1.0, 0.85, 0.35 }
local GREEN       = { 0.50, 1.0, 0.60 }
local TEXT        = { 0.90, 0.92, 0.95 }
local TEXT_MUTED  = { 0.55, 0.58, 0.63 }
local PAUSE_ORANGE= { 1.0, 0.63, 0.16 }
local RED         = { 1.0, 0.38, 0.38 }

-- ============================================================================
-- Funzioni Grafiche di Base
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

-- ============================================================================
-- Gestione Parametri & SWS ConfigVars
-- ============================================================================
local params = {
    { id = "gatethresh", name = "Soglia Apertura Gate", val = -50.0, def = -50.0, min = -80.0, max = -10.0, step = 0.5, unit = "dB", is_float = true, is_reaper_var = true },
    { id = "gatehyst",   name = "Isteresi Chiusura Gate", val = -6.0,  def = -6.0,  min = -20.0, max = 0.0,   step = 0.5, unit = "dB", is_float = true, is_reaper_var = true },
    { id = "minpause",   name = "Durata Minima Pausa",   val = 90,    def = 90,    min = 20,   max = 500,   step = 10,  unit = "ms", is_float = false, is_reaper_var = false },
}

local function LoadParams()
    for _, p in ipairs(params) do
        local saved = reaper.GetExtState(ext_section, p.id)
        if saved and saved ~= "" then
            p.val = tonumber(saved) or p.val
        elseif p.is_reaper_var and reaper.SNM_GetIntConfigVar then
            local raw = reaper.SNM_GetIntConfigVar(p.id, -999999)
            if raw ~= -999999 then
                p.val = raw / 100.0
            end
        end
    end
end
LoadParams()

local function PushParamsToReaper()
    if not reaper.SNM_SetIntConfigVar then return false end
    for _, p in ipairs(params) do
        if p.is_reaper_var then
            reaper.SNM_SetIntConfigVar(p.id, math.floor(p.val * 100 + 0.5))
        end
    end
    -- splitflag = 6 -> Gate Open (2) + Gate Close (4) attivi; Transienti (1), Silenze remove (8), Reduce slices (16) disattivi
    reaper.SNM_SetIntConfigVar("splitflag", 6)
    return true
end

-- ============================================================================
-- Selezione e Analisi Acustica dei Blocchi (AudioAccessor Nativo)
-- ============================================================================
local function GetTargetItems()
    local items = {}
    local item_cnt = reaper.CountSelectedMediaItems(0)
    for i = 0, item_cnt - 1 do
        table.insert(items, reaper.GetSelectedMediaItem(0, i))
    end
    table.sort(items, function(a, b)
        return reaper.GetMediaItemInfo_Value(a, "D_POSITION") < reaper.GetMediaItemInfo_Value(b, "D_POSITION")
    end)
    return items
end

-- Scansiona il take con AudioAccessor a 2000Hz (risoluzione 0.5ms) e calcola il picco massimo in dBFS
local function GetItemMaxPeakDB(item)
    local take = reaper.GetActiveTake(item)
    if not take or reaper.TakeIsMIDI(take) then return 0.0 end -- niente audio da misurare: non e' una pausa
    local accessor = reaper.CreateTakeAudioAccessor(take)
    if not accessor then return -150.0 end

    local s_time = reaper.GetAudioAccessorStartTime(accessor)
    local e_time = reaper.GetAudioAccessorEndTime(accessor)
    local dur = e_time - s_time
    if dur <= 0.001 then
        reaper.DestroyAudioAccessor(accessor)
        return -150.0
    end

    local srate = 2000
    local total_samples = math.floor(dur * srate)
    if total_samples <= 0 then
        reaper.DestroyAudioAccessor(accessor)
        return -150.0
    end

    local nch = 2 -- entrambi i canali: con 1 solo si ascolterebbe soltanto il sinistro
    local block_size = math.min(total_samples, 2048)
    local buf = reaper.new_array(block_size * nch)
    local max_amp = 0.0
    local pos = 0
    while pos < total_samples do
        local num = math.min(block_size, total_samples - pos)
        local cur_t = s_time + (pos / srate)
        local ok = reaper.GetAudioAccessorSamples(accessor, srate, nch, cur_t, num, buf)
        if ok > 0 then
            local tbl = buf.table()
            for i = 1, #tbl do
                local a = math.abs(tbl[i])
                if a > max_amp then max_amp = a end
            end
        elseif ok < 0 then
            break
        end
        pos = pos + num
    end
    reaper.DestroyAudioAccessor(accessor)

    if max_amp <= 0.000001 then return -150.0 end
    return 20.0 * math.log(max_amp, 10)
end

-- ============================================================================
-- Motore di Classificazione Intelligente: Verifica Acustica Reale
-- ============================================================================
local function ClassifyAndColorItems()
    local items = GetTargetItems()
    if #items == 0 then return nil end

    local thresh_db = params[1].val
    local min_pause_sec = params[3].val / 1000.0

    local stats = {
        total = #items,
        pauses = 0,
        speech = 0,
        micro_pauses = 0,
        total_pause_sec = 0.0,
        max_pause_peak_db = -150.0
    }

    reaper.Undo_BeginBlock()
    reaper.PreventUIRefresh(1)

    for _, it in ipairs(items) do
        local len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
        local peak_db = GetItemMaxPeakDB(it)

        -- Tolleranza di 0.5dB per micro-code di decadimento al bordo del taglio
        local is_quiet = (peak_db < (thresh_db + 0.5))

        if is_quiet then
            if len >= min_pause_sec then
                -- Vera Pausa Confermata
                reaper.SetMediaItemInfo_Value(it, "I_CUSTOMCOLOR", COLOR_PAUSE)
                reaper.SetMediaItemSelected(it, true)
                stats.pauses = stats.pauses + 1
                stats.total_pause_sec = stats.total_pause_sec + len
                if peak_db > stats.max_pause_peak_db then
                    stats.max_pause_peak_db = peak_db
                end
            else
                -- Micro-pausa (sotto soglia durata): mantenuta neutra, non toccata
                reaper.SetMediaItemInfo_Value(it, "I_CUSTOMCOLOR", COLOR_SPEECH)
                reaper.SetMediaItemSelected(it, false)
                stats.micro_pauses = stats.micro_pauses + 1
            end
        else
            -- Parlato Inequivocabile (es. blocco con picco -9.64 dB)
            reaper.SetMediaItemInfo_Value(it, "I_CUSTOMCOLOR", COLOR_SPEECH)
            reaper.SetMediaItemSelected(it, false)
            stats.speech = stats.speech + 1
        end
    end

    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
    reaper.Undo_EndBlock(string.format("Gemini Splitter: %d pause verificate su %d item", stats.pauses, stats.total), -1)

    return stats
end

-- ============================================================================
-- Gestione Finestra GUI Frameless
-- ============================================================================
local win_name = "Gemini Speech Pause Splitter"
local win_w, win_h = 470, 480
local win_x, win_y = 450, 200

local saved_x = tonumber(reaper.GetExtState(ext_section, "win_x"))
local saved_y = tonumber(reaper.GetExtState(ext_section, "win_y"))
if saved_x and saved_x > 30 and saved_y and saved_y > 30 then
    win_x, win_y = saved_x, saved_y
end

gfx.init(win_name, win_w, win_h, 0, win_x, win_y)
local hwnd = reaper.JS_Window_Find and reaper.JS_Window_Find(win_name, true)

local function EnsureWindowStyles()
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
    end
end
EnsureWindowStyles()

local function SaveSettings()
    local cx, cy = gfx.clienttoscreen(0, 0)
    if cx and cy and cx > 30 and cy > 30 then
        reaper.SetExtState(ext_section, "win_x", tostring(math.floor(cx)), true)
        reaper.SetExtState(ext_section, "win_y", tostring(math.floor(cy)), true)
    end
    for _, p in ipairs(params) do
        reaper.SetExtState(ext_section, p.id, tostring(p.val), true)
    end
end
reaper.atexit(SaveSettings)

-- ============================================================================
-- Rendering Componenti GUI
-- ============================================================================
local is_dragging_win = false
local drag_mouse_start_x, drag_mouse_start_y = 0, 0
local drag_win_start_x, drag_win_start_y = 0, 0
local dragging_param = nil

local status_msg = "Seleziona l'audio, imposta i parametri e premi [1) APRI DYNAMIC SPLIT]."
local status_is_err = false
local last_stats = nil

local function fmt_val(p)
    if p.is_float then
        return string.format("%.1f %s", p.val, p.unit)
    else
        return string.format("%d %s", math.floor(p.val + 0.5), p.unit)
    end
end

local function draw_slider(p, x, y, w, h, mouse_down, clicked, wheel, middle_clicked)
    local over = gfx.mouse_x >= x and gfx.mouse_x <= x + w and gfx.mouse_y >= y and gfx.mouse_y <= y + h

    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    draw_round_rect(x, y, w, h, 6, true)
    gfx.r, gfx.g, gfx.b = 0.22, 0.24, 0.28
    draw_round_rect(x, y, w, h, 6, false)

    gfx.setfont(1, "Arial", 14, 98)
    gfx.r, gfx.g, gfx.b = TEXT[1], TEXT[2], TEXT[3]
    gfx.x = x + 10
    gfx.y = y + 6
    gfx.drawstr(p.name)

    local val_str = fmt_val(p)
    local vw = gfx.measurestr(val_str)
    gfx.r, gfx.g, gfx.b = GOLD[1], GOLD[2], GOLD[3]
    gfx.x = x + w - vw - 10
    gfx.y = y + 6
    gfx.drawstr(val_str)

    local track_x = x + 10
    local track_y = y + h - 16
    local track_w = w - 20
    local track_h = 6

    gfx.r, gfx.g, gfx.b = 0.28, 0.28, 0.32
    gfx.line(track_x, track_y, track_x + track_w, track_y)
    gfx.r, gfx.g, gfx.b = 0.18, 0.18, 0.20
    gfx.line(track_x, track_y + track_h, track_x + track_w, track_y + track_h)

    local frac = (p.val - p.min) / (p.max - p.min)
    frac = math.max(0, math.min(1, frac))
    local fill_w = math.floor(track_w * frac)
    if fill_w > 0 then
        gfx.r, gfx.g, gfx.b = ACCENT[1], ACCENT[2], ACCENT[3]
        gfx.rect(track_x, track_y, fill_w, track_h, 1)
    end

    local handle_x = track_x + fill_w
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    gfx.rect(handle_x - 2, track_y - 4, 4, track_h + 8, 1)

    if mouse_down and (over or dragging_param == p.id) then
        if clicked then dragging_param = p.id end
        if dragging_param == p.id then
            local rel = (gfx.mouse_x - track_x) / track_w
            rel = math.max(0, math.min(1, rel))
            local raw = p.min + rel * (p.max - p.min)
            local steps = math.floor((raw - p.min) / p.step + 0.5)
            p.val = p.min + steps * p.step
            if p.val < p.min then p.val = p.min end
            if p.val > p.max then p.val = p.max end
        end
    end

    if over and wheel ~= 0 then
        p.val = p.val + (wheel > 0 and p.step or -p.step)
        if p.val < p.min then p.val = p.min end
        if p.val > p.max then p.val = p.max end
    end

    if over and middle_clicked then
        p.val = p.def
    end
end

local function draw_button(x, y, w, h, label, bg_col, clicked_now)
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

    gfx.setfont(1, "Arial", 14, 98)
    local tw, th = gfx.measurestr(label)
    gfx.x = x + (w - tw) / 2
    gfx.y = y + (h - th) / 2
    gfx.drawstr(label)

    return over and clicked_now
end

-- ============================================================================
-- Main GUI Loop
-- ============================================================================
local prev_click = 0
local prev_middle = 0

local function main_gui()
    local char = gfx.getchar()
    if char < 0 or char == 27 then
        SaveSettings()
        return
    end

    local mouse_down = (gfx.mouse_cap & 1) == 1
    local clicked = mouse_down and prev_click == 0
    local middle_down = (gfx.mouse_cap & 64) == 64
    local middle_clicked = middle_down and prev_middle == 0
    local wheel = gfx.mouse_wheel
    gfx.mouse_wheel = 0
    if not mouse_down then dragging_param = nil end

    -- Sfondo
    gfx.r, gfx.g, gfx.b = BG[1], BG[2], BG[3]
    gfx.rect(0, 0, gfx.w, gfx.h, 1)

    -- Header (Area Trascinamento Finestra)
    local title_h = 34
    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    gfx.rect(0, 0, gfx.w, title_h, 1)
    gfx.setfont(1, "Arial", 15, 98)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    gfx.x, gfx.y = 12, 8
    gfx.drawstr("Gemini Speech Pause Splitter (Acoustic)")

    local over_title = gfx.mouse_y >= 0 and gfx.mouse_y <= title_h
    if clicked and over_title then
        is_dragging_win = true
        drag_mouse_start_x, drag_mouse_start_y = reaper.GetMousePosition()
        local ok, cx, cy = true, gfx.clienttoscreen(0, 0)
        drag_win_start_x, drag_win_start_y = cx, cy
    end
    if is_dragging_win then
        if mouse_down then
            local mx, my = reaper.GetMousePosition()
            local nx = drag_win_start_x + (mx - drag_mouse_start_x)
            local ny = drag_win_start_y + (my - drag_mouse_start_y)
            if hwnd and reaper.JS_Window_SetPosition then
                reaper.JS_Window_SetPosition(hwnd, nx, ny, gfx.w, gfx.h)
            end
        else
            is_dragging_win = false
        end
    end

    local pad = 14
    local y = title_h + pad
    local slider_h = 46
    local slider_gap = 8

    -- Sliders
    for _, p in ipairs(params) do
        draw_slider(p, pad, y, gfx.w - pad * 2, slider_h, mouse_down, clicked, wheel, middle_clicked)
        y = y + slider_h + slider_gap
    end

    y = y + 8

    -- Badge informativo: Motore Acustico Attivo
    local badge_h = 24
    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    draw_round_rect(pad, y, gfx.w - pad * 2, badge_h, 4, true)
    gfx.setfont(1, "Arial", 11, 0)
    gfx.r, gfx.g, gfx.b = ACCENT[1], ACCENT[2], ACCENT[3]
    gfx.x = pad + 10
    gfx.y = y + 5
    gfx.drawstr("✓ MOTORE AUDIOACCESSOR: Verifica acustica indipendente su ogni blocco")
    y = y + badge_h + 12

    -- Pulsante 1: Apri Dynamic Split
    local btn_h = 32
    if draw_button(pad, y, gfx.w - pad * 2, btn_h, "1) APRI DYNAMIC SPLIT (ANTEPRIMA)", ACCENT, clicked) then
        local items = GetTargetItems()
        if #items == 0 then
            status_msg = "Nessun blocco selezionato: seleziona l'audio sulla traccia."
            status_is_err = true
        else
            PushParamsToReaper()
            reaper.Main_OnCommand(DYNAMIC_SPLIT_CMD, 0)
            status_msg = "Finestra aperta: verifica l'anteprima visiva, conferma 'Dividi' in REAPER, poi premi il tasto 2 qui sotto."
            status_is_err = false
        end
    end
    y = y + btn_h + 8

    -- Pulsante 2: Colora & Seleziona con Verifica Acustica Reale
    if draw_button(pad, y, gfx.w - pad * 2, btn_h, "2) COLORA & SELEZIONA PAUSE (VERIFICA ACUSTICA)", GREEN, clicked) then
        local res = ClassifyAndColorItems()
        if not res then
            status_msg = "Nessun item selezionato: lascia selezionati gli item tagliati da REAPER."
            status_is_err = true
        else
            last_stats = res
            status_msg = string.format("Fatto! %d vere pause verificate (arancio), %d parlato, %d micro-stacchi ignorati.", res.pauses, res.speech, res.micro_pauses)
            status_is_err = false
        end
    end
    y = y + btn_h + 8

    -- Pulsante Chiudi
    if draw_button(pad, y, gfx.w - pad * 2, 28, "Chiudi Finestra", CARD_BG, clicked) then
        SaveSettings()
        gfx.quit()
        return
    end
    y = y + 28 + 12

    -- Box Statistiche Analitiche (se disponibili)
    if last_stats then
        local box_h = 44
        gfx.r, gfx.g, gfx.b = 0.10, 0.11, 0.14
        draw_round_rect(pad, y, gfx.w - pad * 2, box_h, 4, true)
        gfx.r, gfx.g, gfx.b = 0.20, 0.22, 0.26
        draw_round_rect(pad, y, gfx.w - pad * 2, box_h, 4, false)

        gfx.setfont(1, "Arial", 11, 0)
        gfx.r, gfx.g, gfx.b = TEXT[1], TEXT[2], TEXT[3]
        gfx.x, gfx.y = pad + 10, y + 6
        gfx.drawstr(string.format("Item totali: %d   |   Pause trovate: %d (%.2fs)", last_stats.total, last_stats.pauses, last_stats.total_pause_sec))

        gfx.x, gfx.y = pad + 10, y + 22
        gfx.r, gfx.g, gfx.b = GOLD[1], GOLD[2], GOLD[3]
        local peak_str = (last_stats.max_pause_peak_db > -140) and string.format("%.1f dB", last_stats.max_pause_peak_db) or "-∞ dB"
        gfx.drawstr(string.format("Picco max pause: %s   |   Parlato protetto: %d blocchi", peak_str, last_stats.speech))

        y = y + box_h + 8
    end

    -- Messaggio di Stato in basso
    gfx.setfont(1, "Arial", 12, 0)
    gfx.r, gfx.g, gfx.b = status_is_err and RED[1] or (last_stats and GREEN[1] or TEXT_MUTED[1]),
                          status_is_err and RED[2] or (last_stats and GREEN[2] or TEXT_MUTED[2]),
                          status_is_err and RED[3] or (last_stats and GREEN[3] or TEXT_MUTED[3])
    gfx.x, gfx.y = pad, y
    gfx.drawstr(status_msg)

    prev_click = mouse_down and 1 or 0
    prev_middle = middle_down and 1 or 0

    gfx.update()
    reaper.defer(main_gui)
end

main_gui()
