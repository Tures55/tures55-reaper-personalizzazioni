--[[
 * ReaScript Name: Gemini Speech Pause Adjuster (Pannello Madre a 3 Categorie Fonetiche)
 * Description: Regola in blocco le pause del parlato classificandole in 3 fasce
 *              (Micro-pause parole, Virgole, Punti/Fine frase) con anteprima Dynamic Split,
 *              scansione acustica reale AudioAccessor, scaling playrate elastico e ripple.
 *              Si interfaccia direttamente col pannello satellite magnetico Gemini Speech Pause Report.
 * Version: 2.0.0
--]]

if reaper.set_action_options then
    reaper.set_action_options(1)
end

local DYNAMIC_SPLIT_CMD = 40760
local ext_section = "Gemini_SpeechPauseAdjuster"
local preset_section = "Gemini_SpeechPausePresets"

-- Colori per Fascia Fonetica
local COLOR_TIER1 = reaper.ColorToNative(50, 200, 255) | 0x1000000  -- Ciano vivo (Micro-pause parole)
local COLOR_TIER2 = reaper.ColorToNative(255, 160, 40) | 0x1000000  -- Arancione (Virgole e mezze pause)
local COLOR_TIER3 = reaper.ColorToNative(255, 215, 80) | 0x1000000  -- Oro caldo (Punti e fine frase)
local COLOR_SPEECH = 0 -- Default traccia

-- Palette Dark Slate Moderna
local BG          = { 0.08, 0.09, 0.11 }
local CARD_BG     = { 0.13, 0.14, 0.17 }
local ACCENT      = { 0.35, 0.75, 1.0 }
local GOLD        = { 1.0, 0.85, 0.35 }
local GREEN       = { 0.50, 1.0, 0.60 }
local TEXT        = { 0.90, 0.92, 0.95 }
local TEXT_MUTED  = { 0.55, 0.58, 0.63 }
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
-- Parametri
-- ============================================================================
local params = {
    -- Parametri Gate
    { id = "gatethresh", name = "Soglia Apertura Gate", val = -50.0, def = -50.0, min = -80.0, max = -10.0, step = 0.5, unit = "dB", is_float = true,  cat = "gate" },
    { id = "gatehyst",   name = "Isteresi Chiusura",    val = -6.0,  def = -6.0,  min = -20.0, max = 0.0,   step = 0.5, unit = "dB", is_float = true,  cat = "gate" },
    -- Soglie Durate Fasce
    { id = "t_min",      name = "Minimo silenzio reale",val = 90,    def = 90,    min = 30,    max = 200,   step = 5,   unit = "ms", is_float = false, cat = "tier" },
    { id = "t_weak",     name = "Soglia Virgole",       val = 220,   def = 220,   min = 120,   max = 350,   step = 10,  unit = "ms", is_float = false, cat = "tier" },
    { id = "t_strong",   name = "Soglia Punti/Frasi",   val = 550,   def = 550,   min = 350,   max = 900,   step = 10,  unit = "ms", is_float = false, cat = "tier" },
    -- Moltiplicatori
    { id = "m_word",     name = "1. Mult. Parole",      val = 1.00,  def = 1.00,  min = 0.50,  max = 2.00,  step = 0.05,unit = "x",  is_float = true,  cat = "mult" },
    { id = "m_weak",     name = "2. Mult. Virgole",     val = 0.75,  def = 0.75,  min = 0.20,  max = 2.00,  step = 0.05,unit = "x",  is_float = true,  cat = "mult" },
    { id = "m_strong",   name = "3. Mult. Punti",       val = 1.10,  def = 1.10,  min = 0.20,  max = 2.50,  step = 0.05,unit = "x",  is_float = true,  cat = "mult" },
}

local function GetParam(id)
    for _, p in ipairs(params) do
        if p.id == id then return p end
    end
    return nil
end

local function LoadParams()
    for _, p in ipairs(params) do
        local saved = reaper.GetExtState(ext_section, p.id)
        if saved and saved ~= "" then
            p.val = tonumber(saved) or p.val
        end
    end
end
LoadParams()

local function PushGateToReaper()
    if not reaper.SNM_SetIntConfigVar then return false end
    local p_th = GetParam("gatethresh")
    local p_hy = GetParam("gatehyst")
    if p_th then reaper.SNM_SetIntConfigVar("gatethresh", math.floor(p_th.val * 100 + 0.5)) end
    if p_hy then reaper.SNM_SetIntConfigVar("gatehyst", math.floor(p_hy.val * 100 + 0.5)) end
    reaper.SNM_SetIntConfigVar("splitflag", 6)
    return true
end

-- ============================================================================
-- Preset Rapidi
-- ============================================================================
local presets = {
    { name = "Default",            m1 = 1.00, m2 = 0.75, m3 = 1.10 },
    { name = "Audiolibro Naturale",m1 = 1.00, m2 = 0.85, m3 = 1.15 },
    { name = "Podcast Dinamico",   m1 = 0.90, m2 = 0.65, m3 = 0.90 },
    { name = "Voce Veloce / Web",  m1 = 0.85, m2 = 0.50, m3 = 0.75 },
}
local cur_preset_idx = 1

local function ApplyPreset(idx)
    cur_preset_idx = idx
    local pr = presets[idx]
    if pr then
        GetParam("m_word").val = pr.m1
        GetParam("m_weak").val = pr.m2
        GetParam("m_strong").val = pr.m3
    end
end

-- ============================================================================
-- Analisi Acustica con AudioAccessor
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
-- Scansione & Categorizzazione a 3 Fasce (Acustica Reale)
-- ============================================================================
local last_scan_data = nil

local function ScanAndCategorizeItems()
    local items = GetTargetItems()
    if #items == 0 then return nil end

    local thresh_db = GetParam("gatethresh").val
    local t_min_sec = GetParam("t_min").val / 1000.0
    local t_weak_sec = GetParam("t_weak").val / 1000.0
    local t_strong_sec = GetParam("t_strong").val / 1000.0

    local m_word = GetParam("m_word").val
    local m_weak = GetParam("m_weak").val
    local m_strong = GetParam("m_strong").val

    local scan = {
        total_items = #items,
        speech_count = 0,
        micro_count = 0,
        pauses = {},
        tier1 = { count = 0, total_sec = 0.0 }, -- Parole
        tier2 = { count = 0, total_sec = 0.0 }, -- Virgole
        tier3 = { count = 0, total_sec = 0.0 }, -- Punti
        total_pause_sec = 0.0,
        new_total_pause_sec = 0.0,
        delta_sec = 0.0,
    }

    reaper.Undo_BeginBlock()
    reaper.PreventUIRefresh(1)

    for _, it in ipairs(items) do
        local len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
        local pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
        local peak_db = GetItemMaxPeakDB(it)

        local is_quiet = (peak_db < (thresh_db + 0.5))

        if is_quiet then
            if len >= t_min_sec then
                local tier, color, mult = "", 0, 1.0
                if len < t_weak_sec then
                    tier = "Parola"
                    color = COLOR_TIER1
                    mult = m_word
                    scan.tier1.count = scan.tier1.count + 1
                    scan.tier1.total_sec = scan.tier1.total_sec + len
                elseif len < t_strong_sec then
                    tier = "Virgola"
                    color = COLOR_TIER2
                    mult = m_weak
                    scan.tier2.count = scan.tier2.count + 1
                    scan.tier2.total_sec = scan.tier2.total_sec + len
                else
                    tier = "Punto"
                    color = COLOR_TIER3
                    mult = m_strong
                    scan.tier3.count = scan.tier3.count + 1
                    scan.tier3.total_sec = scan.tier3.total_sec + len
                end

                local new_len = math.max(0.005, len * mult)
                scan.total_pause_sec = scan.total_pause_sec + len
                scan.new_total_pause_sec = scan.new_total_pause_sec + new_len

                reaper.SetMediaItemInfo_Value(it, "I_CUSTOMCOLOR", color)
                reaper.SetMediaItemSelected(it, true)

                table.insert(scan.pauses, {
                    item = it,
                    pos_sec = pos,
                    orig_len = len,
                    orig_ms = math.floor(len * 1000 + 0.5),
                    tier = tier,
                    color = color,
                    mult = mult,
                    new_len = new_len,
                    new_ms = math.floor(new_len * 1000 + 0.5),
                    delta_ms = math.floor((new_len - len) * 1000 + 0.5),
                    peak_db = peak_db
                })
            else
                -- Micro-stacco sotto t_min: protetto come parlato
                reaper.SetMediaItemInfo_Value(it, "I_CUSTOMCOLOR", COLOR_SPEECH)
                reaper.SetMediaItemSelected(it, false)
                scan.micro_count = scan.micro_count + 1
            end
        else
            -- Parlato confermato
            reaper.SetMediaItemInfo_Value(it, "I_CUSTOMCOLOR", COLOR_SPEECH)
            reaper.SetMediaItemSelected(it, false)
            scan.speech_count = scan.speech_count + 1
        end
    end

    scan.delta_sec = scan.new_total_pause_sec - scan.total_pause_sec

    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
    reaper.Undo_EndBlock("Gemini Adjuster: Scansione Acustica a 3 Fasce", -1)

    -- Serializza le pause in ExtState per il pannello Report magnetico
    local report_lines = {}
    for i, p in ipairs(scan.pauses) do
        table.insert(report_lines, string.format("%d|%.3f|%d|%s|%d|%d|%.1f",
            i, p.pos_sec, p.orig_ms, p.tier, p.new_ms, p.delta_ms, p.peak_db))
    end
    reaper.SetExtState(ext_section, "report_data", table.concat(report_lines, ";"), false)
    reaper.SetExtState(ext_section, "report_summary", string.format("%d|%d|%d|%d|%.2f|%.2f",
        #scan.pauses, scan.tier1.count, scan.tier2.count, scan.tier3.count, scan.total_pause_sec, scan.delta_sec), false)

    last_scan_data = scan
    return scan
end

-- ============================================================================
-- Modifica Scaler con Ripple Sub-millimetrico
-- ============================================================================
local ripple_all_tracks = false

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

local function ApplyAdjustments()
    if not last_scan_data or #last_scan_data.pauses == 0 then
        -- Ricalcola se necessario
        local res = ScanAndCategorizeItems()
        if not res or #res.pauses == 0 then return 0, 0.0 end
    end

    reaper.Undo_BeginBlock()
    reaper.PreventUIRefresh(1)

    local total_delta = 0.0
    local done = 0

    local m_word = GetParam("m_word").val
    local m_weak = GetParam("m_weak").val
    local m_strong = GetParam("m_strong").val
    local t_weak_sec = GetParam("t_weak").val / 1000.0
    local t_strong_sec = GetParam("t_strong").val / 1000.0

    -- Rileggi le pause selezionate attuali (identificate dal colore)
    local items = GetTargetItems()
    for _, item in ipairs(items) do
        local col = reaper.GetMediaItemInfo_Value(item, "I_CUSTOMCOLOR")
        if col == COLOR_TIER1 or col == COLOR_TIER2 or col == COLOR_TIER3 then
            local orig_len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
            local mult = 1.0
            if col == COLOR_TIER1 then mult = m_word
            elseif col == COLOR_TIER2 then mult = m_weak
            else mult = m_strong end

            local new_len = math.max(0.005, orig_len * mult)
            local delta = new_len - orig_len
            local orig_end = reaper.GetMediaItemInfo_Value(item, "D_POSITION") + orig_len

            local take = reaper.GetActiveTake(item)
            if take and not reaper.TakeIsMIDI(take) then
                local orig_rate = reaper.GetMediaItemTakeInfo_Value(take, "D_PLAYRATE")
                if orig_rate <= 0 then orig_rate = 1.0 end
                local new_rate = orig_rate * (orig_len / new_len)
                reaper.SetMediaItemTakeInfo_Value(take, "D_PLAYRATE", new_rate)
            end

            reaper.SetMediaItemInfo_Value(item, "D_LENGTH", new_len)
            local tr = reaper.GetMediaItem_Track(item)
            RippleShift(orig_end, delta, tr)

            total_delta = total_delta + delta
            done = done + 1
        end
    end

    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()

    local sign = total_delta >= 0 and "+" or ""
    local undo_msg = string.format("Gemini Adjuster: %d pause regolate (%s%.2fs)", done, sign, total_delta)
    reaper.Undo_EndBlock(undo_msg, -1)

    return done, total_delta
end

-- ============================================================================
-- Lancio del Pannello Satellite Magnetico Report
-- ============================================================================
local function ToggleReportWindow()
    local hwnd_rep = reaper.JS_Window_Find and reaper.JS_Window_Find("Gemini Speech Pause Report", true)
    if hwnd_rep then
        -- Se già aperto, chiudilo
        if reaper.JS_WindowMessage_Send then
            reaper.JS_WindowMessage_Send(hwnd_rep, "WM_CLOSE", 0, 0, 0, 0)
        end
        return
    end
    -- Altrimenti avvia lo script report
    local script_path = reaper.GetResourcePath() .. "/Scripts/Gemini_SpeechPauseReport.lua"
    if reaper.AddRemoveReaScript then
        local cmd_id = reaper.AddRemoveReaScript(true, 0, script_path, true)
        if cmd_id and cmd_id > 0 then
            reaper.Main_OnCommand(cmd_id, 0)
        end
    end
end

-- ============================================================================
-- Gestione Finestra GUI Frameless
-- ============================================================================
local win_name = "Gemini Speech Pause Adjuster"
local win_w, win_h = 470, 620
local win_x, win_y = 450, 200

local saved_x = tonumber(reaper.GetExtState(ext_section, "win_x"))
local saved_y = tonumber(reaper.GetExtState(ext_section, "win_y"))
if saved_x and saved_x > 30 and saved_y and saved_y > 30 then
    win_x, win_y = saved_x, saved_y
end

reaper.SetExtState(ext_section, "win_w", tostring(win_w), false)
reaper.SetExtState(ext_section, "win_h", tostring(win_h), false)
reaper.SetExtState(ext_section, "win_x", tostring(win_x), false)
reaper.SetExtState(ext_section, "win_y", tostring(win_y), false)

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
-- Componenti GUI
-- ============================================================================
local is_dragging_win = false
local drag_mouse_start_x, drag_mouse_start_y = 0, 0
local drag_win_start_x, drag_win_start_y = 0, 0
local dragging_param = nil

local status_msg = "Seleziona l'audio, regola i parametri, poi clicca [1) ANTEPRIMA DYNAMIC SPLIT]."
local status_is_err = false

local function fmt_val(p)
    if p.unit == "x" then
        return string.format("%.2fx", p.val)
    elseif p.is_float then
        return string.format("%.1f %s", p.val, p.unit)
    else
        return string.format("%d %s", math.floor(p.val + 0.5), p.unit)
    end
end

local function draw_slider_card(p, x, y, w, h, mouse_down, clicked, wheel, middle_clicked, badge_color)
    local over = gfx.mouse_x >= x and gfx.mouse_x <= x + w and gfx.mouse_y >= y and gfx.mouse_y <= y + h

    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    draw_round_rect(x, y, w, h, 6, true)
    gfx.r, gfx.g, gfx.b = 0.22, 0.24, 0.28
    draw_round_rect(x, y, w, h, 6, false)

    -- Badge colore categoria
    if badge_color then
        gfx.r, gfx.g, gfx.b = badge_color[1], badge_color[2], badge_color[3]
        gfx.rect(x + 4, y + 8, 4, h - 16, 1)
    end

    gfx.setfont(1, "Arial", 13, 98)
    gfx.r, gfx.g, gfx.b = TEXT[1], TEXT[2], TEXT[3]
    gfx.x = x + (badge_color and 14 or 10)
    gfx.y = y + 5
    gfx.drawstr(p.name)

    local val_str = fmt_val(p)
    local vw = gfx.measurestr(val_str)
    gfx.r, gfx.g, gfx.b = GOLD[1], GOLD[2], GOLD[3]
    gfx.x = x + w - vw - 10
    gfx.y = y + 5
    gfx.drawstr(val_str)

    local track_x = x + 10
    local track_y = y + h - 14
    local track_w = w - 20
    local track_h = 5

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

local function draw_btn(x, y, w, h, label, bg_col, clicked_now)
    local over = gfx.mouse_x >= x and gfx.mouse_x <= x + w and gfx.mouse_y >= y and gfx.mouse_y <= y + h
    local pressed = over and (gfx.mouse_cap & 1) == 1

    local r, g, b = bg_col[1], bg_col[2], bg_col[3]
    if pressed then r, g, b = r * 0.7, g * 0.7, b * 0.7
    elseif over then r, g, b = math.min(1, r * 1.2), math.min(1, g * 1.2), math.min(1, b * 1.2) end

    gfx.r, gfx.g, gfx.b = r, g, b
    draw_round_rect(x, y, w, h, 5, true)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    draw_round_rect(x, y, w, h, 5, false)

    local luminance = 0.299 * r + 0.587 * g + 0.114 * b
    if luminance > 0.6 then
        gfx.r, gfx.g, gfx.b = 0.06, 0.10, 0.07
    else
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    end

    gfx.setfont(1, "Arial", 13, 98)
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
    gfx.drawstr("Gemini Speech Pause Adjuster")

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

    local pad = 12
    local y = title_h + 8

    -- SEZIONE 1: Dynamic Split & Soglie Gate
    gfx.setfont(1, "Arial", 12, 98)
    gfx.r, gfx.g, gfx.b = ACCENT[1], ACCENT[2], ACCENT[3]
    gfx.x, gfx.y = pad, y
    gfx.drawstr("SOGLIE GATE & RILEVAMENTO")
    y = y + 18

    local half_w = math.floor((gfx.w - pad * 2 - 8) / 2)
    local slider_h_sm = 40

    draw_slider_card(GetParam("gatethresh"), pad, y, half_w, slider_h_sm, mouse_down, clicked, wheel, middle_clicked, nil)
    draw_slider_card(GetParam("gatehyst"), pad + half_w + 8, y, half_w, slider_h_sm, mouse_down, clicked, wheel, middle_clicked, nil)
    y = y + slider_h_sm + 6

    local third_w = math.floor((gfx.w - pad * 2 - 12) / 3)
    draw_slider_card(GetParam("t_min"), pad, y, third_w, slider_h_sm, mouse_down, clicked, wheel, middle_clicked, nil)
    draw_slider_card(GetParam("t_weak"), pad + third_w + 6, y, third_w, slider_h_sm, mouse_down, clicked, wheel, middle_clicked, nil)
    draw_slider_card(GetParam("t_strong"), pad + (third_w + 6) * 2, y, third_w, slider_h_sm, mouse_down, clicked, wheel, middle_clicked, nil)
    y = y + slider_h_sm + 12

    -- SEZIONE 2: I 3 Moltiplicatori per Categoria
    gfx.setfont(1, "Arial", 12, 98)
    gfx.r, gfx.g, gfx.b = GOLD[1], GOLD[2], GOLD[3]
    gfx.x, gfx.y = pad, y
    gfx.drawstr("MOLTIPLICATORI PER CATEGORIA FONETICA")
    y = y + 18

    local slider_h_lg = 44
    draw_slider_card(GetParam("m_word"), pad, y, gfx.w - pad * 2, slider_h_lg, mouse_down, clicked, wheel, middle_clicked, { 0.2, 0.8, 1.0 })
    y = y + slider_h_lg + 6
    draw_slider_card(GetParam("m_weak"), pad, y, gfx.w - pad * 2, slider_h_lg, mouse_down, clicked, wheel, middle_clicked, { 1.0, 0.63, 0.16 })
    y = y + slider_h_lg + 6
    draw_slider_card(GetParam("m_strong"), pad, y, gfx.w - pad * 2, slider_h_lg, mouse_down, clicked, wheel, middle_clicked, { 1.0, 0.85, 0.35 })
    y = y + slider_h_lg + 10

    -- SEZIONE 3: Preset Rapidi
    local p_w = math.floor((gfx.w - pad * 2 - 18) / 4)
    local p_h = 24
    for i, pr in ipairs(presets) do
        local px = pad + (i - 1) * (p_w + 6)
        local is_sel = (cur_preset_idx == i)
        if draw_btn(px, y, p_w, p_h, pr.name, is_sel and ACCENT or CARD_BG, clicked) then
            ApplyPreset(i)
        end
    end
    y = y + p_h + 12

    -- SEZIONE 4: Pulsanti di Azione Principali
    local btn_h = 32

    -- Riga A: 1) Anteprima Dynamic Split + 2) Scansiona Acustico
    if draw_btn(pad, y, half_w, btn_h, "1) DYNAMIC SPLIT", ACCENT, clicked) then
        local items = GetTargetItems()
        if #items == 0 then
            status_msg = "Seleziona prima il blocco audio sulla traccia."
            status_is_err = true
        else
            PushGateToReaper()
            reaper.Main_OnCommand(DYNAMIC_SPLIT_CMD, 0)
            status_msg = "Dialogo aperto: verifica l'anteprima, conferma 'Dividi' in REAPER, poi clicca [2) SCANSIONA]."
            status_is_err = false
        end
    end

    if draw_btn(pad + half_w + 8, y, half_w, btn_h, "2) SCANSIONA ACUSTICO", GOLD, clicked) then
        local res = ScanAndCategorizeItems()
        if not res or #res.pauses == 0 then
            status_msg = "Nessuna pausa trovata o nessun item selezionato."
            status_is_err = true
        else
            local s = res.delta_sec >= 0 and "+" or ""
            status_msg = string.format("Rilevate: %d pause (%d parole, %d virgole, %d punti). Stima: %s%.2fs",
                #res.pauses, res.tier1.count, res.tier2.count, res.tier3.count, s, res.delta_sec)
            status_is_err = false
        end
    end
    y = y + btn_h + 8

    -- Riga B: 3) Applica Modifiche Ripple + 📊 Analizza / Report
    if draw_btn(pad, y, half_w, btn_h, "3) APPLICA MODIFICHE", GREEN, clicked) then
        local count, delta = ApplyAdjustments()
        if count == 0 then
            status_msg = "Nessuna pausa regolata: esegui prima la scansione."
            status_is_err = true
        else
            local s = delta >= 0 and "+" or ""
            status_msg = string.format("Fatto! %d pause regolate con ripple (%s%.2fs sulla timeline).", count, s, delta)
            status_is_err = false
        end
    end

    if draw_btn(pad + half_w + 8, y, half_w, btn_h, "📊 ANALIZZA / REPORT", { 0.55, 0.35, 0.90 }, clicked) then
        ToggleReportWindow()
    end
    y = y + btn_h + 8

    -- Riga C: Chiudi Finestra
    if draw_btn(pad, y, gfx.w - pad * 2, 26, "Chiudi", CARD_BG, clicked) then
        SaveSettings()
        gfx.quit()
        return
    end
    y = y + 26 + 10

    -- Status Bar
    gfx.setfont(1, "Arial", 11, 0)
    gfx.r, gfx.g, gfx.b = status_is_err and RED[1] or (last_scan_data and GREEN[1] or TEXT_MUTED[1]),
                          status_is_err and RED[2] or (last_scan_data and GREEN[2] or TEXT_MUTED[2]),
                          status_is_err and RED[3] or (last_scan_data and GREEN[3] or TEXT_MUTED[3])
    gfx.x, gfx.y = pad, y
    gfx.drawstr(status_msg)

    prev_click = mouse_down and 1 or 0
    prev_middle = middle_down and 1 or 0

    gfx.update()
    reaper.defer(main_gui)
end

main_gui()
