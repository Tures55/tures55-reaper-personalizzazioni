-- Empty_Button_Grid.lua (Custom_Button_Grid_Vuota)
-- Griglia di 12 pulsanti vuoti (senza testo), pronti per azioni future.
-- 3 colonne x 4 righe (stessa forma del pannello SELECT): colonna 1 viola,
-- colonna 2 gialla, colonna 3 verde (bande verticali).
-- Stessa logica di Select_Menu_Button.lua: agganciata dentro REAPER,
-- trascinabile dalla maniglia in alto, posizione ricordata tra i riavvii.

local win_name = "Empty Button Grid"
local ext_section = "EmptyButtonGrid"
local col_count = 3
local row_count = 4

local btn_w = 60
local btn_h = 20
local pad_x = 5
local pad_y = 5
local margin = 6
local handle_h = 10

local win_w = margin * 2 + col_count * btn_w + (col_count - 1) * pad_x
local win_h = handle_h + margin * 2 + row_count * btn_h + (row_count - 1) * pad_y

-- Colore del bordino per colonna (1 = viola, 2 = giallo, 3 = verde)
local col_colors = {
    { 0.60, 0.25, 0.95 }, -- colonna 1: viola
    { 0.95, 0.85, 0.10 }, -- colonna 2: giallo
    { 0.20, 0.80, 0.30 }, -- colonna 3: verde
}

local anchor_x = tonumber(reaper.GetExtState(ext_section, "anchor_x")) or 220
local anchor_y = tonumber(reaper.GetExtState(ext_section, "anchor_y")) or 2

-- Lancia uno script gfx come istanza REAPER indipendente (mai dofile: questo
-- pannello ha gia' la propria gfx window, dofile romperebbe/sostituirebbe quella
-- dello script lanciato nello stesso contesto - vedi reaper_tasto_centrale_griglia_bottoni).
local function launch_script(rel_path)
    local script_path = reaper.GetResourcePath() .. "/Scripts/" .. rel_path
    if reaper.AddRemoveReaScript then
        local cmd_id = reaper.AddRemoveReaScript(true, 0, script_path, true)
        if cmd_id and cmd_id > 0 then
            reaper.Main_OnCommand(cmd_id, 0)
        end
    end
end

gfx.init(win_name, win_w, win_h, 0, 200, 200)
gfx.setfont(1, "Arial", 11, 98)

local hwnd = reaper.JS_Window_Find and reaper.JS_Window_Find(win_name, true)
local main_hwnd = reaper.GetMainHwnd()
if hwnd and main_hwnd and reaper.JS_Window_SetParent then
    local ex_style = reaper.JS_Window_GetLong(hwnd, "EXSTYLE")
    if ex_style then
        reaper.JS_Window_SetLong(hwnd, "EXSTYLE", ex_style | 0x00000080) -- WS_EX_TOOLWINDOW
    end
    local style = reaper.JS_Window_GetLong(hwnd, "STYLE")
    if style then
        reaper.JS_Window_SetLong(hwnd, "STYLE", (style & ~0x00CF0000) | 0x40000000) -- WS_CHILD
    end
    reaper.JS_Window_SetParent(hwnd, main_hwnd)
    reaper.JS_Window_SetPosition(hwnd, anchor_x, anchor_y, win_w, win_h)
end

---------------------------------------------------------
-- Definizione dei 12 Bottoni Vuoti (3 colonne x 4 righe)
---------------------------------------------------------
local buttons = {}
for row = 1, row_count do
    for col = 1, col_count do
        buttons[#buttons + 1] = { col = col, row = row, label = "", action = nil }
    end
end

-- Riga 1 (colonna 1): Speech Pause Splitter di Claude (colonna 2 libera - Scaler si apre da dentro Splitter)
-- Riga 2 (colonne 1-2): Nuova Suite Avanzata Gemini (Adjuster + Report Magnetico)
-- Riga 3 (colonne 1-2): Moduli Rapidi Gemini (Splitter Acustico + Scaler)
for _, btn in ipairs(buttons) do
    if btn.row == 1 and btn.col == 1 then
        btn.label = "Split"
        btn.action = function() launch_script("SpeechPauseSplitter.lua") end
        -- Scala si apre da dentro Splitter (pulsante 3), non serve piu' un bottone dedicato qui
    elseif btn.row == 2 and btn.col == 1 then
        btn.label = "G-Adjust"
        btn.action = function() launch_script("Gemini_SpeechPauseAdjuster.lua") end
    elseif btn.row == 2 and btn.col == 2 then
        btn.label = "G-Report"
        btn.action = function() launch_script("Gemini_SpeechPauseReport.lua") end
    elseif btn.row == 3 and btn.col == 1 then
        btn.label = "G-Split"
        btn.action = function() launch_script("Gemini_SpeechPauseSplitter.lua") end
    elseif btn.row == 3 and btn.col == 2 then
        btn.label = "G-Scala"
        btn.action = function() launch_script("Gemini_SpeechPauseScaler.lua") end
    end
end

local prev_click = 0
local dragging = false
local drag_off_x, drag_off_y = 0, 0
local last_saved_x, last_saved_y = anchor_x, anchor_y
local applied_x, applied_y = nil, nil -- ultima posizione realmente impostata (evita sfarfallio)

local function save_position()
    if anchor_x ~= last_saved_x or anchor_y ~= last_saved_y then
        reaper.SetExtState(ext_section, "anchor_x", tostring(anchor_x), true)
        reaper.SetExtState(ext_section, "anchor_y", tostring(anchor_y), true)
        last_saved_x, last_saved_y = anchor_x, anchor_y
    end
end

reaper.atexit(save_position)

local function main()
    local char = gfx.getchar()
    if char < 0 or char == 27 then
        save_position()
        return
    end

    local mouse_down = (gfx.mouse_cap & 1) == 1
    local on_handle = (gfx.mouse_y >= 0 and gfx.mouse_y < handle_h)

    if mouse_down and prev_click == 0 and on_handle then
        dragging = true
        drag_off_x, drag_off_y = gfx.mouse_x, gfx.mouse_y
    elseif not mouse_down then
        if dragging then save_position() end
        dragging = false
    end

    if dragging and hwnd and main_hwnd then
        anchor_x = anchor_x + (gfx.mouse_x - drag_off_x)
        anchor_y = anchor_y + (gfx.mouse_y - drag_off_y)
        if reaper.JS_Window_GetClientSize then
            local ok, main_w, main_h = reaper.JS_Window_GetClientSize(main_hwnd)
            if ok and main_w and main_w > 0 and main_h and main_h > 0 then
                anchor_x = math.max(0, math.min(anchor_x, main_w - win_w))
                anchor_y = math.max(0, math.min(anchor_y, main_h - win_h))
            end
        end
    end

    if hwnd and (anchor_x ~= applied_x or anchor_y ~= applied_y) then
        reaper.JS_Window_SetPosition(hwnd, anchor_x, anchor_y, win_w, win_h)
        applied_x, applied_y = anchor_x, anchor_y
    end

    -- Sfondo scuro compatto
    gfx.r, gfx.g, gfx.b, gfx.a = 0.10, 0.10, 0.13, 1
    gfx.rect(0, 0, gfx.w, gfx.h, 1)

    -- Maniglia di trascinamento
    if on_handle then
        gfx.r, gfx.g, gfx.b = 0.35, 0.35, 0.40
    else
        gfx.r, gfx.g, gfx.b = 0.22, 0.22, 0.26
    end
    gfx.rect(0, 0, gfx.w, handle_h, 1)

    local clicked_btn = nil

    for _, btn in ipairs(buttons) do
        local x = margin + (btn.col - 1) * (btn_w + pad_x)
        local y = handle_h + margin + (btn.row - 1) * (btn_h + pad_y)

        local mouse_in = (gfx.mouse_x >= x and gfx.mouse_x <= x + btn_w and
                          gfx.mouse_y >= y and gfx.mouse_y <= y + btn_h)

        if mouse_in and mouse_down and prev_click == 0 and btn.action then
            clicked_btn = btn
        end

        local rc = col_colors[btn.col] or { 0.5, 0.5, 0.5 }

        -- Sfondo del bottone
        if mouse_in then
            gfx.r, gfx.g, gfx.b = 0.24, 0.24, 0.28
        else
            gfx.r, gfx.g, gfx.b = 0.16, 0.16, 0.20
        end
        gfx.rect(x, y, btn_w, btn_h, 1)

        -- Bordino colorato per riga
        gfx.r, gfx.g, gfx.b = rc[1], rc[2], rc[3]
        gfx.rect(x, y, btn_w, btn_h, 0)

        if btn.label ~= "" then
            gfx.setfont(1, "Arial", 11, 98)
            gfx.r, gfx.g, gfx.b = 0.92, 0.92, 0.95
            local tw, th = gfx.measurestr(btn.label)
            gfx.x = x + (btn_w - tw) / 2
            gfx.y = y + (btn_h - th) / 2
            gfx.drawstr(btn.label)
        end
    end

    if clicked_btn and clicked_btn.action then
        clicked_btn.action()
    end

    prev_click = (mouse_down and 1 or 0)
    gfx.update()
    reaper.defer(main)
end

main()
