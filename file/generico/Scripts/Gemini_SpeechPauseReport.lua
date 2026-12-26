--[[
 * ReaScript Name: Gemini Speech Pause Report (Dashboard Analitica Satellite con Calamita)
 * Description: Scheda analitica avanzata per Gemini Speech Pause Adjuster.
 *              Si aggancia magneticamente a destra della finestra madre a 2px,
 *              mostra statistiche per fascia (Parole, Virgole, Punti),
 *              tabella interattiva scorrevole con SALTO DELL'EDIT CURSOR al clic,
 *              e generazione regioni colorate sulla timeline di REAPER.
 * Version: 2.0.0
--]]

if reaper.set_action_options then
    reaper.set_action_options(1)
end

local ext_main = "Gemini_SpeechPauseAdjuster"
local ext_report = "Gemini_SpeechPauseReport"

-- Palette Dark Slate
local BG          = { 0.08, 0.09, 0.11 }
local CARD_BG     = { 0.13, 0.14, 0.17 }
local ACCENT      = { 0.35, 0.75, 1.0 }
local GOLD        = { 1.0, 0.85, 0.35 }
local GREEN       = { 0.50, 1.0, 0.60 }
local TEXT        = { 0.90, 0.92, 0.95 }
local TEXT_MUTED  = { 0.55, 0.58, 0.63 }
local RED         = { 1.0, 0.38, 0.38 }

local TIER_COLORS = {
    ["Parola"]  = { 0.20, 0.80, 1.00 },
    ["Virgola"] = { 1.00, 0.63, 0.16 },
    ["Punto"]   = { 1.00, 0.85, 0.35 },
}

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
-- Calamita Snapping: Aggancio Magnetico alla Finestra Madre
-- ============================================================================
local magnet_active = (reaper.GetExtState(ext_report, "magnet") ~= "0")

local function GetMotherWindowInfo()
    local hwnd_m = reaper.JS_Window_Find and reaper.JS_Window_Find("Gemini Speech Pause Adjuster", true)
    if hwnd_m and reaper.JS_Window_GetRect then
        local ok, ml, mt, mr, mb = reaper.JS_Window_GetRect(hwnd_m)
        if ok and (mr - ml) > 100 and (mb - mt) > 100 then
            return hwnd_m, ml, mt, mr, mb, (mr - ml), (mb - mt)
        end
    end
    local mx = tonumber(reaper.GetExtState(ext_main, "win_x")) or 450
    local my = tonumber(reaper.GetExtState(ext_main, "win_y")) or 200
    local mw = tonumber(reaper.GetExtState(ext_main, "win_w")) or 470
    local mh = tonumber(reaper.GetExtState(ext_main, "win_h")) or 620
    return nil, mx, my, mx + mw + 16, my + mh + 39, mw + 16, mh + 39
end

local function GetSnappedBounds(report_w)
    local _, ml, mt, mr, mb, mw, mh = GetMotherWindowInfo()
    local target_w = report_w or 580
    local target_h = mh
    local target_x = mr - 13 -- 2 pixel visivi di stacco
    local target_y = mt

    if reaper.my_getViewport then
        local vl, vt, vr, vb = reaper.my_getViewport(target_x, target_y, target_x + target_w, target_y + target_h,
            target_x, target_y, target_x + target_w, target_y + target_h, false)
        if (target_x + target_w) > vr then
            target_x = math.max(vl + 10, ml - target_w + 13)
        end
        if target_y < vt then target_y = vt
        elseif (target_y + target_h) > vb then target_y = math.max(vt, vb - target_h) end
    end

    return math.floor(target_x), math.floor(target_y), math.floor(target_w), math.floor(target_h)
end

-- ============================================================================
-- Cursore Edit Rosso Vivo durante la verifica
-- ============================================================================
local CURSOR_KEYS = { "col_cursor", "col_cursor2", "playcursor_color" }
local function SetBrightCursor()
    local red = reaper.ColorToNative(255, 30, 30)
    for _, key in ipairs(CURSOR_KEYS) do
        reaper.SetThemeColor(key, red, 0)
    end
    reaper.UpdateArrange()
end

local function RestoreCursor()
    for _, key in ipairs(CURSOR_KEYS) do
        reaper.SetThemeColor(key, -1, 0) -- Ripristina colore default del tema
    end
    reaper.UpdateArrange()
end
SetBrightCursor()

-- ============================================================================
-- Lettura Dati Analisi
-- ============================================================================
local function ParseReportData()
    local raw = reaper.GetExtState(ext_main, "report_data")
    local sum_raw = reaper.GetExtState(ext_main, "report_summary")
    local list = {}

    if raw and raw ~= "" then
        for line in raw:gmatch("[^;]+") do
            local idx, pos, o_ms, tier, n_ms, d_ms, pk = line:match("^(%d+)|([%d%.]+)|(%d+)|([^|]+)|(%d+)|(%-?%d+)|(%-?[%d%.]+)$")
            if idx then
                table.insert(list, {
                    index = tonumber(idx),
                    pos_sec = tonumber(pos),
                    orig_ms = tonumber(o_ms),
                    tier = tier,
                    new_ms = tonumber(n_ms),
                    delta_ms = tonumber(d_ms),
                    peak_db = tonumber(pk)
                })
            end
        end
    end

    local summary = { total = #list, tier1 = 0, tier2 = 0, tier3 = 0, orig_sec = 0.0, delta_sec = 0.0 }
    if sum_raw and sum_raw ~= "" then
        local tot, t1, t2, t3, o_s, d_s = sum_raw:match("^(%d+)|(%d+)|(%d+)|(%d+)|([%d%.]+)|(%-?[%d%.]+)$")
        if tot then
            summary.total = tonumber(tot)
            summary.tier1 = tonumber(t1)
            summary.tier2 = tonumber(t2)
            summary.tier3 = tonumber(t3)
            summary.orig_sec = tonumber(o_s)
            summary.delta_sec = tonumber(d_s)
        end
    end

    return list, summary
end

-- ============================================================================
-- Gestione Regioni Timeline
-- ============================================================================
local regions_active = false

local function ClearTimelineRegions()
    local cnt = reaper.CountProjectMarkers(0)
    for i = cnt - 1, 0, -1 do
        local retval, isrgn, pos, rgnend, name, markrgnidx = reaper.EnumProjectMarkers(i)
        if retval and isrgn and name:find("^⏸ %-?%d+ ms") then
            reaper.DeleteProjectMarker(0, markrgnidx, isrgn)
        end
    end
    reaper.UpdateTimeline()
    regions_active = false
end

local function CreateTimelineRegions(pauses)
    ClearTimelineRegions()
    if not pauses or #pauses == 0 then return end
    for _, p in ipairs(pauses) do
        local dur = p.orig_ms / 1000.0
        local name = string.format("⏸ %d ms [%s #%d]", p.orig_ms, p.tier, p.index)
        local col_tbl = TIER_COLORS[p.tier] or { 0.5, 0.5, 0.5 }
        local r_col = reaper.ColorToNative(math.floor(col_tbl[1]*255), math.floor(col_tbl[2]*255), math.floor(col_tbl[3]*255)) | 0x1000000
        reaper.AddProjectMarker2(0, true, p.pos_sec, p.pos_sec + dur, name, -1, r_col)
    end
    reaper.UpdateTimeline()
    regions_active = true
end

-- ============================================================================
-- Setup Finestra Grafica Frameless
-- ============================================================================
local win_name = "Gemini Speech Pause Report"
local _, ml, mt, mr, mb, mw, mh = GetMotherWindowInfo()
local win_w = 580
local win_h = math.max(500, math.floor(mh - 39))

local snap_x, snap_y, snap_w, snap_h = GetSnappedBounds(win_w)
local init_x = magnet_active and snap_x or (tonumber(reaper.GetExtState(ext_report, "win_x")) or snap_x)
local init_y = magnet_active and snap_y or (tonumber(reaper.GetExtState(ext_report, "win_y")) or snap_y)

gfx.init(win_name, win_w, win_h, 0, init_x, init_y)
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

local function on_exit()
    if regions_active then ClearTimelineRegions() end
    RestoreCursor()
    local cx, cy = gfx.clienttoscreen(0, 0)
    if cx and cy and cx > 30 and cy > 30 then
        reaper.SetExtState(ext_report, "win_x", tostring(math.floor(cx)), true)
        reaper.SetExtState(ext_report, "win_y", tostring(math.floor(cy)), true)
    end
    reaper.SetExtState(ext_report, "magnet", magnet_active and "1" or "0", true)
end
reaper.atexit(on_exit)

-- ============================================================================
-- Componenti GUI
-- ============================================================================
local is_dragging_win = false
local drag_mouse_start_x, drag_mouse_start_y = 0, 0
local drag_win_start_x, drag_win_start_y = 0, 0
local scroll_y = 0

local function format_time(sec)
    local m = math.floor(sec / 60)
    local s = sec - (m * 60)
    return string.format("%02d:%05.2f", m, s)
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

    gfx.setfont(1, "Arial", 12, 98)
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
local last_clicked_idx = nil

local function main_gui()
    local char = gfx.getchar()
    if char < 0 or char == 27 then
        gfx.quit()
        return
    end

    local mouse_down = (gfx.mouse_cap & 1) == 1
    local clicked = mouse_down and prev_click == 0
    local wheel = gfx.mouse_wheel
    gfx.mouse_wheel = 0

    -- Aggiorna calamita magnetica se attiva
    if magnet_active and not is_dragging_win then
        local sx, sy, sw, sh = GetSnappedBounds(gfx.w)
        if hwnd and reaper.JS_Window_SetPosition then
            reaper.JS_Window_SetPosition(hwnd, sx, sy, gfx.w, sh - 39)
        end
    end

    local pauses, summary = ParseReportData()

    -- Sfondo
    gfx.r, gfx.g, gfx.b = BG[1], BG[2], BG[3]
    gfx.rect(0, 0, gfx.w, gfx.h, 1)

    -- Header (Area Trascinamento)
    local title_h = 34
    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    gfx.rect(0, 0, gfx.w, title_h, 1)
    gfx.setfont(1, "Arial", 14, 98)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    gfx.x, gfx.y = 12, 8
    gfx.drawstr("Gemini Speech Pause Report")

    -- Pulsante Calamita nell'header
    local mag_w = 90
    local mag_x = gfx.w - mag_w - 70
    if draw_btn(mag_x, 5, mag_w, 24, magnet_active and "🧲 Calamita ON" or "Calamita OFF", magnet_active and ACCENT or { 0.22, 0.24, 0.28 }, clicked) then
        magnet_active = not magnet_active
    end

    -- Pulsante Chiudi
    if draw_btn(gfx.w - 60, 5, 50, 24, "Chiudi", CARD_BG, clicked) then
        gfx.quit()
        return
    end

    local over_title = gfx.mouse_y >= 0 and gfx.mouse_y <= title_h and gfx.mouse_x < mag_x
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
            -- Se trascinato lontano dalla madre (>60px), disattiva calamita
            local _, ml, mt, mr = GetMotherWindowInfo()
            if math.abs(nx - (mr - 13)) > 60 then
                magnet_active = false
            end
        else
            is_dragging_win = false
        end
    end

    local pad = 12
    local y = title_h + 8

    -- RIEPILOGO A 3 SCHEDE (Parole / Virgole / Punti)
    local card_w = math.floor((gfx.w - pad * 2 - 12) / 3)
    local card_h = 52

    local function draw_summary_card(x, cx_y, label, count, color)
        gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
        draw_round_rect(x, cx_y, card_w, card_h, 6, true)
        gfx.r, gfx.g, gfx.b = color[1], color[2], color[3]
        gfx.rect(x + 4, cx_y + 8, 4, card_h - 16, 1)

        gfx.setfont(1, "Arial", 11, 98)
        gfx.r, gfx.g, gfx.b = TEXT_MUTED[1], TEXT_MUTED[2], TEXT_MUTED[3]
        gfx.x = x + 14
        gfx.y = cx_y + 6
        gfx.drawstr(label)

        gfx.setfont(1, "Arial", 16, 98)
        gfx.r, gfx.g, gfx.b = color[1], color[2], color[3]
        gfx.x = x + 14
        gfx.y = cx_y + 24
        gfx.drawstr(string.format("%d pause", count or 0))
    end

    draw_summary_card(pad, y, "1. Micro-pause Parole", summary.tier1, TIER_COLORS["Parola"])
    draw_summary_card(pad + card_w + 6, y, "2. Virgole / Mezze", summary.tier2, TIER_COLORS["Virgola"])
    draw_summary_card(pad + (card_w + 6) * 2, y, "3. Punti / Frasi", summary.tier3, TIER_COLORS["Punto"])
    y = y + card_h + 10

    -- BARRA DI STATO RIASSUNTIVA + TASTO REGIONI
    local bar_h = 30
    local reg_w = 140
    local bar_w = gfx.w - pad * 2 - reg_w - 8

    gfx.r, gfx.g, gfx.b = 0.12, 0.13, 0.16
    draw_round_rect(pad, y, bar_w, bar_h, 5, true)
    gfx.setfont(1, "Arial", 12, 98)
    gfx.r, gfx.g, gfx.b = TEXT[1], TEXT[2], TEXT[3]
    gfx.x = pad + 10
    gfx.y = y + 7
    local sign = summary.delta_sec >= 0 and "+" or ""
    gfx.drawstr(string.format("Totale: %d pause  |  Durata: %.2fs  |  Stima variazione: %s%.2fs",
        summary.total, summary.orig_sec, sign, summary.delta_sec))

    if draw_btn(pad + bar_w + 8, y, reg_w, bar_h, regions_active and "🏷️ Rimuovi Regioni" or "🏷️ Mostra Regioni", regions_active and GOLD or ACCENT, clicked) then
        if regions_active then
            ClearTimelineRegions()
        else
            CreateTimelineRegions(pauses)
        end
    end
    y = y + bar_h + 10

    -- TABELLA INTERATTIVA DELLE PAUSE
    local th_h = 24
    gfx.r, gfx.g, gfx.b = 0.16, 0.18, 0.22
    gfx.rect(pad, y, gfx.w - pad * 2, th_h, 1)

    gfx.setfont(1, "Arial", 11, 98)
    gfx.r, gfx.g, gfx.b = TEXT[1], TEXT[2], TEXT[3]
    local cols = {
        { name = "#",       w = 35,  x = pad + 6 },
        { name = "Posizione",w = 75,  x = pad + 45 },
        { name = "Orig.",   w = 70,  x = pad + 125 },
        { name = "Fascia",  w = 80,  x = pad + 200 },
        { name = "Nuovo",   w = 70,  x = pad + 285 },
        { name = "Delta",   w = 70,  x = pad + 360 },
        { name = "Picco",   w = 60,  x = pad + 435 },
    }
    for _, c in ipairs(cols) do
        gfx.x = c.x
        gfx.y = y + 5
        gfx.drawstr(c.name)
    end
    y = y + th_h

    -- Righe Dati Scorrevoli
    local row_h = 22
    local visible_rows = math.floor((gfx.h - y - 10) / row_h)

    if wheel ~= 0 then
        scroll_y = scroll_y - math.floor(wheel / 120 * 3 + 0.5) -- uno scatto della rotella vale 120
    end
    local max_scroll = math.max(0, #pauses - visible_rows)
    scroll_y = math.max(0, math.min(max_scroll, scroll_y))

    if #pauses == 0 then
        gfx.setfont(1, "Arial", 12, 0)
        gfx.r, gfx.g, gfx.b = TEXT_MUTED[1], TEXT_MUTED[2], TEXT_MUTED[3]
        gfx.x = pad + 20
        gfx.y = y + 30
        gfx.drawstr("Nessun dato di analisi disponibile. Apri Gemini Adjuster e premi [2) SCANSIONA ACUSTICO].")
    else
        for r = 1, visible_rows do
            local idx = scroll_y + r
            if idx > #pauses then break end
            local p = pauses[idx]
            local ry = y + (r - 1) * row_h

            local over_row = gfx.mouse_x >= pad and gfx.mouse_x <= (gfx.w - pad) and gfx.mouse_y >= ry and gfx.mouse_y < (ry + row_h)
            local is_selected = (last_clicked_idx == idx)

            if is_selected then
                gfx.r, gfx.g, gfx.b = 0.20, 0.35, 0.50
                gfx.rect(pad, ry, gfx.w - pad * 2, row_h, 1)
            elseif over_row then
                gfx.r, gfx.g, gfx.b = 0.16, 0.18, 0.22
                gfx.rect(pad, ry, gfx.w - pad * 2, row_h, 1)
            else
                if (idx % 2) == 0 then
                    gfx.r, gfx.g, gfx.b = 0.10, 0.11, 0.13
                    gfx.rect(pad, ry, gfx.w - pad * 2, row_h, 1)
                end
            end

            -- Click su una riga: sposta istantaneamente l'Edit Cursor di REAPER
            if over_row and clicked then
                last_clicked_idx = idx
                reaper.SetEditCurPos(p.pos_sec, true, false)
            end

            local tc = TIER_COLORS[p.tier] or TEXT
            gfx.setfont(1, "Arial", 11, 0)

            -- #
            gfx.r, gfx.g, gfx.b = TEXT_MUTED[1], TEXT_MUTED[2], TEXT_MUTED[3]
            gfx.x = cols[1].x
            gfx.y = ry + 4
            gfx.drawstr(tostring(p.index))

            -- Posizione (MM:SS.ms)
            gfx.r, gfx.g, gfx.b = TEXT[1], TEXT[2], TEXT[3]
            gfx.x = cols[2].x
            gfx.y = ry + 4
            gfx.drawstr(format_time(p.pos_sec))

            -- Orig ms
            gfx.x = cols[3].x
            gfx.drawstr(string.format("%d ms", p.orig_ms))

            -- Fascia (Colore Categoria)
            gfx.r, gfx.g, gfx.b = tc[1], tc[2], tc[3]
            gfx.x = cols[4].x
            gfx.drawstr(p.tier)

            -- Nuovo ms
            gfx.r, gfx.g, gfx.b = GOLD[1], GOLD[2], GOLD[3]
            gfx.x = cols[5].x
            gfx.drawstr(string.format("%d ms", p.new_ms))

            -- Delta ms
            local d_sign = p.delta_ms >= 0 and "+" or ""
            gfx.r, gfx.g, gfx.b = (p.delta_ms < 0) and GREEN[1] or (p.delta_ms > 0 and ACCENT[1] or TEXT_MUTED[1]),
                                  (p.delta_ms < 0) and GREEN[2] or (p.delta_ms > 0 and ACCENT[2] or TEXT_MUTED[2]),
                                  (p.delta_ms < 0) and GREEN[3] or (p.delta_ms > 0 and ACCENT[3] or TEXT_MUTED[3])
            gfx.x = cols[6].x
            gfx.drawstr(string.format("%s%d ms", d_sign, p.delta_ms))

            -- Picco dB
            gfx.r, gfx.g, gfx.b = TEXT_MUTED[1], TEXT_MUTED[2], TEXT_MUTED[3]
            gfx.x = cols[7].x
            local pk_str = (p.peak_db > -140) and string.format("%.1f dB", p.peak_db) or "-∞"
            gfx.drawstr(pk_str)
        end
    end

    prev_click = mouse_down and 1 or 0
    gfx.update()
    reaper.defer(main_gui)
end

main_gui()
