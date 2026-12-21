--[[
 * ReaScript Name: Gemini Speech Pause Scaler (Compressione/Dilatazione con Ripple Sincronizzato)
 * Description: Prende gli item-pausa verificati e colorati in arancione da Gemini Splitter
 *              e ne scala la durata in blocco agendo sul playback rate del take, con ripple
 *              sub-millimetrico a valle. Non rivela materiale adiacente e ignora tassativamente
 *              qualsiasi item di parlato (anche in caso di selezioni accidentali).
 * Version: 1.0.0
--]]

if reaper.set_action_options then
    reaper.set_action_options(1)
end

-- ============================================================================
-- Costanti e Colori
-- ============================================================================
local ext_section = "Gemini_SpeechPauseScaler"
local COLOR_PAUSE = reaper.ColorToNative(255, 160, 40) | 0x1000000 -- Esatto arancio di Gemini Splitter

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
-- Parametri e Stato Persistente
-- ============================================================================
local factor = tonumber(reaper.GetExtState(ext_section, "factor")) or 1.00
local FACTOR_MIN, FACTOR_MAX, FACTOR_DEF, FACTOR_STEP = 0.10, 4.00, 1.00, 0.05
local ripple_all_tracks = (reaper.GetExtState(ext_section, "ripple_all") == "1")

-- ============================================================================
-- Selezione Sicura: Solo Pause Arancioni
-- ============================================================================
local skipped_wrong_color = 0

local function GetTargetPauseItems()
    local pause_items = {}
    skipped_wrong_color = 0
    local item_cnt = reaper.CountSelectedMediaItems(0)
    for i = 0, item_cnt - 1 do
        local it = reaper.GetSelectedMediaItem(0, i)
        local col = reaper.GetMediaItemInfo_Value(it, "I_CUSTOMCOLOR")
        if col == COLOR_PAUSE then
            table.insert(pause_items, it)
        else
            skipped_wrong_color = skipped_wrong_color + 1
        end
    end
    table.sort(pause_items, function(a, b)
        return reaper.GetMediaItemInfo_Value(a, "D_POSITION") < reaper.GetMediaItemInfo_Value(b, "D_POSITION")
    end)
    return pause_items
end

-- ============================================================================
-- Logica Ripple Sub-millimetrica
-- ============================================================================
local function RippleShift(after_pos, delta, target_track)
    if math.abs(delta) < 0.0002 then return end
    if ripple_all_tracks then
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
    else
        local cnt = reaper.CountTrackMediaItems(target_track)
        local to_move = {}
        for i = 0, cnt - 1 do
            local it = reaper.GetTrackMediaItem(target_track, i)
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

-- ============================================================================
-- Esecuzione Modifica: Scala Durate con Playrate Safe
-- ============================================================================
local function ApplyScale()
    local items = GetTargetPauseItems()
    if #items == 0 then return nil, 0, 0.0 end

    reaper.Undo_BeginBlock()
    reaper.PreventUIRefresh(1)

    local total_delta = 0.0
    local done = 0

    for _, item in ipairs(items) do
        if item and reaper.ValidatePtr2(0, item, "MediaItem*") then
            local take = reaper.GetActiveTake(item)
            local orig_len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
            local orig_end = reaper.GetMediaItemInfo_Value(item, "D_POSITION") + orig_len
            local new_len = math.max(0.005, orig_len * factor)
            local delta = new_len - orig_len

            if take and reaper.ValidatePtr2(0, take, "MediaItem_Take*") and not reaper.TakeIsMIDI(take) then
                local orig_rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
                if orig_rate <= 0 then orig_rate = 1.0 end
                local new_rate = orig_rate * (orig_len / new_len)
                reaper.SetMediaItemTakeInfo_Value(take, "D_PLAYRATE", new_rate)
            end

            reaper.SetMediaItemInfo_Value(item, "D_LENGTH", new_len)

            local track = reaper.GetMediaItem_Track(item)
            RippleShift(orig_end, delta, track)

            total_delta = total_delta + delta
            done = done + 1
        end
    end

    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()

    local sign = total_delta >= 0 and "+" or ""
    local undo_msg = string.format("Gemini Scaler: %.2fx su %d pause (%s%.2fs)", factor, done, sign, total_delta)
    reaper.Undo_EndBlock(undo_msg, -1)

    return done, total_delta
end

-- ============================================================================
-- Gestione Finestra GUI Frameless
-- ============================================================================
local win_name = "Gemini Speech Pause Scaler"
local win_w, win_h = 440, 310
local win_x, win_y = 940, 200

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
    reaper.SetExtState(ext_section, "factor", tostring(factor), true)
    reaper.SetExtState(ext_section, "ripple_all", ripple_all_tracks and "1" or "0", true)
end
reaper.atexit(SaveSettings)

-- ============================================================================
-- Componenti GUI
-- ============================================================================
local is_dragging_win = false
local drag_mouse_start_x, drag_mouse_start_y = 0, 0
local drag_win_start_x, drag_win_start_y = 0, 0
local dragging_slider = false

local status_msg = "Seleziona gli item-pausa (arancioni), regola il fattore e applica."
local status_is_err = false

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
    if not mouse_down then dragging_slider = false end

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
    gfx.drawstr("Gemini Speech Pause Scaler")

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

    -- Stato Live Selezione
    local pause_items = GetTargetPauseItems()
    local total_cur_dur = 0.0
    for _, it in ipairs(pause_items) do
        total_cur_dur = total_cur_dur + reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
    end

    gfx.setfont(1, "Arial", 13, 98)
    gfx.r, gfx.g, gfx.b = PAUSE_ORANGE[1], PAUSE_ORANGE[2], PAUSE_ORANGE[3]
    gfx.x, gfx.y = pad, y

    local sel_txt = string.format("%d pause arancioni selezionate (%.2fs)", #pause_items, total_cur_dur)
    if skipped_wrong_color > 0 then
        sel_txt = sel_txt .. string.format("  [%d non-arancio ignorati]", skipped_wrong_color)
    end
    gfx.drawstr(sel_txt)
    y = y + 24

    -- Slider Fattore di Scala
    local slider_h = 50
    local sx, sy, sw, sh = pad, y, gfx.w - pad * 2, slider_h
    local over_slider = gfx.mouse_x >= sx and gfx.mouse_x <= sx + sw and gfx.mouse_y >= sy and gfx.mouse_y <= sy + sh

    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    draw_round_rect(sx, sy, sw, sh, 6, true)
    gfx.r, gfx.g, gfx.b = 0.22, 0.24, 0.28
    draw_round_rect(sx, sy, sw, sh, 6, false)

    gfx.setfont(1, "Arial", 14, 98)
    gfx.r, gfx.g, gfx.b = TEXT[1], TEXT[2], TEXT[3]
    gfx.x, gfx.y = sx + 10, sy + 6
    gfx.drawstr("Fattore di Scala")

    local factor_str = string.format("%.2fx", factor)
    local delta_est = total_cur_dur * (factor - 1.0)
    local sign_est = delta_est >= 0 and "+" or ""
    local est_str = string.format("%s (%s%.2fs)", factor_str, sign_est, delta_est)

    local vw = gfx.measurestr(est_str)
    gfx.r, gfx.g, gfx.b = GOLD[1], GOLD[2], GOLD[3]
    gfx.x = sx + sw - vw - 10
    gfx.y = sy + 6
    gfx.drawstr(est_str)

    local track_x = sx + 10
    local track_y = sy + sh - 18
    local track_w = sw - 20
    local track_h = 6

    gfx.r, gfx.g, gfx.b = 0.28, 0.28, 0.32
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

    local handle_x = track_x + fill_w
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    gfx.rect(handle_x - 2, track_y - 4, 4, track_h + 8, 1)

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

    y = y + slider_h + 12

    -- Toggle Ripple: 1 Traccia / Tutte le Tracce
    local toggle_w = (gfx.w - pad * 2 - 8) / 2
    local toggle_h = 30
    if draw_button(pad, y, toggle_w, toggle_h, "1 Sola Traccia", (not ripple_all_tracks) and ACCENT or CARD_BG, clicked) then
        ripple_all_tracks = false
    end
    if draw_button(pad + toggle_w + 8, y, toggle_w, toggle_h, "Tutte le Tracce", ripple_all_tracks and ACCENT or CARD_BG, clicked) then
        ripple_all_tracks = true
    end
    y = y + toggle_h + 12

    -- Pulsante Principale: APPLICA SCALA
    local btn_h = 34
    if draw_button(pad, y, gfx.w - pad * 2, btn_h, "APPLICA SCALA RIPPLE", GREEN, clicked) then
        local count, delta = ApplyScale()
        if not count or count == 0 then
            status_msg = "Nessuna pausa valida selezionata: seleziona almeno un blocco arancione."
            status_is_err = true
        else
            local s = delta >= 0 and "+" or ""
            status_msg = string.format("Fatto! %d pause scalate a %.2fx (%s%.2fs sulla timeline).", count, factor, s, delta)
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

    -- Status Bar
    gfx.setfont(1, "Arial", 12, 0)
    gfx.r, gfx.g, gfx.b = status_is_err and RED[1] or (status_is_err == false and GREEN[1] or TEXT_MUTED[1]),
                          status_is_err and RED[2] or (status_is_err == false and GREEN[2] or TEXT_MUTED[2]),
                          status_is_err and RED[3] or (status_is_err == false and GREEN[3] or TEXT_MUTED[3])
    gfx.x, gfx.y = pad, y
    gfx.drawstr(status_msg)

    prev_click = mouse_down and 1 or 0
    prev_middle = middle_down and 1 or 0

    gfx.update()
    reaper.defer(main_gui)
end

main_gui()
