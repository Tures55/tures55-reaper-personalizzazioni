-- Select_Menu_Button.lua (Custom_Button_Grid)
-- Griglia modulare di pulsanti personalizzati REAPER con bordi arancioni
-- Bottoni 60x20 pixel, 4 bottoni per colonna, memoria della posizione e barra titolo sottile.

local win_name = "Custom Button Grid"
local col_count = 3
local row_count = 4 -- 4 bottoni per colonna

-- Dimensioni bottoni richieste: 60x20 pixel
local btn_w = 60
local btn_h = 20
local pad_x = 5
local pad_y = 5
local margin = 6

local win_w = margin * 2 + col_count * btn_w + (col_count - 1) * pad_x
local handle_h = 10 -- maniglia dedicata al trascinamento, sopra la griglia bottoni
local win_h = handle_h + margin * 2 + row_count * btn_h + (row_count - 1) * pad_y

-- Ancorato dentro la finestra principale di REAPER: si trascina con il mouse
-- come prima, ma il movimento resta vincolato dentro l'area client di REAPER
-- (non più libero sul desktop). Posizione (relativa alla finestra REAPER)
-- salvata e ripristinata tra un riavvio e l'altro.
local anchor_x = tonumber(reaper.GetExtState("CustomButtonGrid", "anchor_x")) or 2
local anchor_y = tonumber(reaper.GetExtState("CustomButtonGrid", "anchor_y")) or 2

gfx.init(win_name, win_w, win_h, 0, 200, 200)
gfx.setfont(1, "Arial", 11, 98) -- Font compatto ed elegante per bottoni 60x20
gfx.setfont(2, "Arial", 10)     -- Font per tooltip esplicativo

-- Agganciata come finestra figlia della main window di REAPER via JS_ReaScriptAPI:
-- diventa parte della finestra REAPER, si muove/minimizza/ridimensiona insieme
-- ad essa e non può più finire "in giro" sul desktop.
local hwnd = reaper.JS_Window_Find and reaper.JS_Window_Find(win_name, true)
local main_hwnd = reaper.GetMainHwnd()
if hwnd and main_hwnd and reaper.JS_Window_SetParent then
    local ex_style = reaper.JS_Window_GetLong(hwnd, "EXSTYLE")
    if ex_style then
        reaper.JS_Window_SetLong(hwnd, "EXSTYLE", ex_style | 0x00000080) -- WS_EX_TOOLWINDOW
    end
    local style = reaper.JS_Window_GetLong(hwnd, "STYLE")
    if style then
        -- Toglie la cornice/titolo da finestra top-level, aggiunge WS_CHILD
        reaper.JS_Window_SetLong(hwnd, "STYLE", (style & ~0x00CF0000) | 0x40000000)
    end
    reaper.JS_Window_SetParent(hwnd, main_hwnd)
    reaper.JS_Window_SetPosition(hwnd, anchor_x, anchor_y, win_w, win_h)
end

---------------------------------------------------------
-- Funzioni di Selezione
---------------------------------------------------------
local function select_left()
    reaper.PreventUIRefresh(1)
    reaper.Undo_BeginBlock()
    local cursor_pos = reaper.GetCursorPosition()
    local num_tracks = reaper.CountTracks(0)
    for i = 0, num_tracks - 1 do
        local track = reaper.GetTrack(0, i)
        local num_items = reaper.CountTrackMediaItems(track)
        for j = 0, num_items - 1 do
            local item = reaper.GetTrackMediaItem(track, j)
            local item_pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
            if item_pos < cursor_pos then
                reaper.SetMediaItemSelected(item, true)
            else
                reaper.SetMediaItemSelected(item, false)
            end
        end
    end
    reaper.Undo_EndBlock("Seleziona tutto a sinistra del cursore", -1)
    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
end

local function select_all()
    reaper.PreventUIRefresh(1)
    reaper.Undo_BeginBlock()
    reaper.Main_OnCommand(40182, 0) -- Select all items
    reaper.Undo_EndBlock("Seleziona tutti gli item", -1)
    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
end

local function select_right()
    reaper.PreventUIRefresh(1)
    reaper.Undo_BeginBlock()
    local cursor_pos = reaper.GetCursorPosition()
    local num_tracks = reaper.CountTracks(0)
    for i = 0, num_tracks - 1 do
        local track = reaper.GetTrack(0, i)
        local num_items = reaper.CountTrackMediaItems(track)
        for j = 0, num_items - 1 do
            local item = reaper.GetTrackMediaItem(track, j)
            local item_pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
            local item_end = item_pos + reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
            -- 21/12/2026: solo le clip che INIZIANO dal cursore in poi. Prima bastava che finissero
            -- dopo il cursore, cosi' entravano anche le clip lunghe che partono da 0:00 (Fondo,
            -- Originale, Video): trascinando a sinistra il gruppo sbatteva contro l'inizio.
            if item_pos >= cursor_pos - 0.001 then
                reaper.SetMediaItemSelected(item, true)
            else
                reaper.SetMediaItemSelected(item, false)
            end
        end
    end
    reaper.Undo_EndBlock("Seleziona tutto a destra del cursore", -1)
    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
end

-- 21/12/2026: RIGHT T = a destra del cursore SOLO sulla traccia indicata: le tracce selezionate
-- (clic sul nome della traccia, Ctrl+clic per piu' tracce); se nessuna traccia e' selezionata,
-- le tracce delle clip gia' selezionate. Sulle altre tracce non cambia niente.
local function select_side_track(destra)
    local cursor_pos = reaper.GetCursorPosition()
    local scelte = {}
    for i = 0, reaper.CountSelectedTracks(0) - 1 do scelte[reaper.GetSelectedTrack(0, i)] = true end
    if next(scelte) == nil then
        for i = 0, reaper.CountSelectedMediaItems(0) - 1 do
            scelte[reaper.GetMediaItem_Track(reaper.GetSelectedMediaItem(0, i))] = true
        end
    end
    if next(scelte) == nil then
        reaper.MB("Seleziona prima la traccia (clic sul suo nome) o una clip su quella traccia.", destra and "RIGHT" or "LEFT", 0)
        return
    end
    reaper.PreventUIRefresh(1)
    reaper.Undo_BeginBlock()
    reaper.Main_OnCommand(40289, 0) -- Unselect all items
    for track in pairs(scelte) do
        for j = 0, reaper.CountTrackMediaItems(track) - 1 do
            local item = reaper.GetTrackMediaItem(track, j)
            local pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")
            if (destra and pos >= cursor_pos - 0.001) or (not destra and pos < cursor_pos - 0.001) then
                reaper.SetMediaItemSelected(item, true)
            end
        end
    end
    reaper.Undo_EndBlock(destra and "Seleziona a destra del cursore sulla traccia indicata"
        or "Seleziona a sinistra del cursore sulla traccia indicata", -1)
    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
end

local function select_right_track() select_side_track(true) end
local function select_left_track() select_side_track(false) end

local function show_select_menu()
    local menu = "Seleziona tutto a sinistra|Seleziona tutto|Seleziona tutto a destra"
    gfx.x, gfx.y = gfx.mouse_x, gfx.mouse_y
    local selection = gfx.showmenu(menu)
    if selection == 1 then
        select_left()
    elseif selection == 2 then
        select_all()
    elseif selection == 3 then
        select_right()
    end
end

local function run_pause_adjuster()
    local script_path = reaper.GetResourcePath() .. "/Scripts/SpeechPauseAdjuster.lua"
    if reaper.AddRemoveReaScript then
        local cmd_id = reaper.AddRemoveReaScript(true, 0, script_path, true)
        if cmd_id and cmd_id > 0 then
            reaper.Main_OnCommand(cmd_id, 0)
            return
        end
    end
    -- Fallback se AddRemoveReaScript non disponibile
    local f = loadfile(script_path)
    if f then f() end
end

---------------------------------------------------------
-- Definizione dei Bottoni (60x20 pixel, 4 righe)
---------------------------------------------------------
local buttons = {
    -- Colonna 1 (4 bottoni): tutte le tracce
    { col = 1, row = 1, label = "SELECT", action = show_select_menu, active = true },
    { col = 1, row = 2, label = "LEFT ALL", action = select_left, active = true, tooltip = "Tutte le tracce: le clip che iniziano prima del cursore" },
    { col = 1, row = 3, label = "RIGHT ALL", action = select_right, active = true, tooltip = "Tutte le tracce: le clip che iniziano dal cursore in poi" },
    { col = 1, row = 4, label = "ALL", action = select_all, active = true, tooltip = "Tutte le clip del progetto" },

    -- Colonna 2 (4 bottoni): solo la traccia indicata
    { col = 2, row = 1, label = "P-WORD", action = run_pause_adjuster, active = true, tooltip = "Pause: accorcia/allunga i silenzi\nsecondo quanto durano (non legge\nil testo). Clip o traccia selezionata." },
    { col = 2, row = 2, label = "LEFT", action = select_left_track, active = true, tooltip = "Solo la traccia selezionata: le clip che iniziano prima del cursore" },
    { col = 2, row = 3, label = "RIGHT", action = select_right_track, active = true, tooltip = "Solo la traccia selezionata: le clip che iniziano dal cursore in poi" },
    { col = 2, row = 4, label = "+", action = nil, active = false },

    -- Colonna 3 (4 bottoni disponibili)
    { col = 3, row = 1, label = "+", action = nil, active = false },
    { col = 3, row = 2, label = "+", action = nil, active = false },
    { col = 3, row = 3, label = "+", action = nil, active = false },
    { col = 3, row = 4, label = "+", action = nil, active = false },
}

local prev_click = 0
local dragging = false
local drag_off_x, drag_off_y = 0, 0
local last_saved_x, last_saved_y = anchor_x, anchor_y
local applied_x, applied_y = nil, nil -- ultima posizione realmente impostata (evita sfarfallio)

local function save_position()
    if anchor_x ~= last_saved_x or anchor_y ~= last_saved_y then
        reaper.SetExtState("CustomButtonGrid", "anchor_x", tostring(anchor_x), true)
        reaper.SetExtState("CustomButtonGrid", "anchor_y", tostring(anchor_y), true)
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
        -- Sposta l'ancora in base al trascinamento, poi la vincola dentro
        -- l'area client della finestra principale di REAPER.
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

    -- Maniglia di trascinamento (striscia in alto, più chiara al passaggio)
    if on_handle then
        gfx.r, gfx.g, gfx.b = 0.35, 0.35, 0.40
    else
        gfx.r, gfx.g, gfx.b = 0.22, 0.22, 0.26
    end
    gfx.rect(0, 0, gfx.w, handle_h, 1)

    local clicked_btn = nil
    local hovered_btn = nil

    -- Disegna i bottoni 60x20
    for _, btn in ipairs(buttons) do
        local x = margin + (btn.col - 1) * (btn_w + pad_x)
        local y = handle_h + margin + (btn.row - 1) * (btn_h + pad_y)

        local mouse_in = (gfx.mouse_x >= x and gfx.mouse_x <= x + btn_w and
                          gfx.mouse_y >= y and gfx.mouse_y <= y + btn_h)

        if mouse_in and mouse_down and prev_click == 0 and btn.action then
            clicked_btn = btn
        end

        if mouse_in and btn.active and btn.tooltip then
            hovered_btn = btn
        end

        -- Sfondo del bottone
        if btn.active then
            if mouse_in then
                gfx.r, gfx.g, gfx.b = 0.26, 0.26, 0.32
            else
                gfx.r, gfx.g, gfx.b = 0.16, 0.16, 0.20
            end
        else
            if mouse_in then
                gfx.r, gfx.g, gfx.b = 0.18, 0.18, 0.22
            else
                gfx.r, gfx.g, gfx.b = 0.12, 0.12, 0.15
            end
        end
        gfx.rect(x, y, btn_w, btn_h, 1)

        -- Bordino Arancione nitido
        if btn.active then
            gfx.r, gfx.g, gfx.b = 1.0, 0.55, 0.0 -- Arancione nitido
            gfx.rect(x, y, btn_w, btn_h, 0)
        else
            gfx.r, gfx.g, gfx.b = 0.30, 0.22, 0.12 -- Tenue per slot vuoti
            gfx.rect(x, y, btn_w, btn_h, 0)
        end

        -- Testo centrato
        if btn.active then
            gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        else
            gfx.r, gfx.g, gfx.b = 0.4, 0.4, 0.4
        end
        local str_w, str_h = gfx.measurestr(btn.label)
        gfx.x = x + (btn_w - str_w) / 2
        gfx.y = y + (btn_h - str_h) / 2
        gfx.drawstr(btn.label)
    end

    -- Disegna tooltip se il mouse è sopra un bottone attivo con descrizione
    if hovered_btn and hovered_btn.tooltip then
        gfx.setfont(2, "Arial", 10)
        local tw, th = gfx.measurestr(hovered_btn.tooltip)
        local tx = math.max(4, math.min(gfx.mouse_x + 6, gfx.w - tw - 8))
        local ty = math.max(handle_h + 2, math.min(gfx.mouse_y + 16, gfx.h - th - 6))
        -- Sfondo tooltip
        gfx.r, gfx.g, gfx.b, gfx.a = 0.06, 0.06, 0.09, 0.95
        gfx.rect(tx, ty, tw + 8, th + 6, 1)
        -- Bordino arancione
        gfx.r, gfx.g, gfx.b = 1.0, 0.55, 0.0
        gfx.rect(tx, ty, tw + 8, th + 6, 0)
        -- Testo tooltip
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        gfx.x = tx + 4
        gfx.y = ty + 3
        gfx.drawstr(hovered_btn.tooltip)
        -- Ripristina font bottoni
        gfx.setfont(1, "Arial", 11, 98)
    end

    -- Esegui azione al click
    if clicked_btn and clicked_btn.action then
        clicked_btn.action()
    end

    prev_click = (mouse_down and 1 or 0)
    gfx.update()
    reaper.defer(main)
end

main()
