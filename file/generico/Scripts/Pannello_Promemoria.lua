-- Pannello_Promemoria.lua (Promemoria Modifiche)
-- Pannello a scomparsa: di norma è solo un piccolo tastino "PERSONALE".
-- Il tastino resta visibile anche da aperto (in alto a sinistra, accanto al
-- titolo): lo stesso click che apre il pannello lo richiude. La maniglia in
-- alto serve solo a trascinarlo (un suo click senza trascinare fa comunque
-- da scorciatoia in più per aprire/chiudere). Stessa logica di aggancio di
-- Select_Menu_Button.lua: dentro la finestra REAPER, posizione e stato
-- aperto/chiuso ricordati tra un riavvio e l'altro.
--
-- Per aggiungere un promemoria in futuro: basta aggiungere una stringa
-- alla tabella "righe" qui sotto, il pannello espanso si ridimensiona da solo.

local win_name = "Promemoria Modifiche"
local ext_section = "PromemoriaPanel"

local righe = {
    "Tasto centrale: Solo esclusivo + sposta cursore + Play",
    "Click sinistro: toglie il Solo automaticamente",
    "SELECT: Sinistra del cursore / Tutto / Destra del cursore",
    "Selezione bloccata? Controlla il lucchetto in alto",
    "Alt+trascina bordo item: velocizza/rallenta (stira)",
}

---------------------------------------------------------
-- Dimensioni dei due stati
---------------------------------------------------------
local handle_h = 10

-- Stato chiuso: solo un tastino
local margin_c = 8
local btn_w, btn_h = 120, 32
local collapsed_w = margin_c * 2 + btn_w
local collapsed_h = handle_h + margin_c * 2 + btn_h

-- Stato aperto: pannello grande, testo leggibile (spazio non è un problema:
-- corpo quasi quanto il titolo, entrambi grandi). Il tastino resta in alto
-- a sinistra (stessa dimensione di sempre), il titolo gli sta accanto, il
-- testo comincia sotto entrambi.
local margin_e = 18
local header_gap = 14 -- spazio tra la riga tastino/titolo e le righe di testo
local line_h = 36
local expanded_w = 720
local expanded_h = handle_h + margin_e + btn_h + header_gap + (#righe * line_h) + margin_e

local expanded = reaper.GetExtState(ext_section, "expanded") == "1"

-- Ancorato dentro la finestra principale di REAPER, come gli altri pannelli.
local anchor_x = tonumber(reaper.GetExtState(ext_section, "anchor_x")) or 2
local anchor_y = tonumber(reaper.GetExtState(ext_section, "anchor_y")) or 130

local function current_size()
    if expanded then return expanded_w, expanded_h end
    return collapsed_w, collapsed_h
end

-- Posizione del tastino "PERSONALE": stesso tastino in entrambi gli stati,
-- solo il margine cambia (quello stretto da chiuso, quello largo da aperto).
local function button_pos()
    if expanded then
        return margin_e, handle_h + margin_e
    end
    return margin_c, handle_h + margin_c
end

local init_w, init_h = current_size()
gfx.init(win_name, init_w, init_h, 0, 200, 200)
gfx.setfont(1, "Arial", 22, 98) -- corpo del testo, quasi quanto il titolo
gfx.setfont(2, "Arial", 24, 98) -- titolo
gfx.setfont(4, "Arial", 14, 98) -- etichetta del tastino "PERSONALE"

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
    reaper.JS_Window_SetPosition(hwnd, anchor_x, anchor_y, init_w, init_h)
end

local prev_click = 0
local dragging = false
local drag_off_x, drag_off_y = 0, 0
local handle_down_x, handle_down_y = 0, 0
local handle_moved = false
local last_saved_x, last_saved_y = anchor_x, anchor_y
local applied_x, applied_y, applied_w, applied_h = nil, nil, nil, nil -- forza la sync al primo frame

local function save_position()
    if anchor_x ~= last_saved_x or anchor_y ~= last_saved_y then
        reaper.SetExtState(ext_section, "anchor_x", tostring(anchor_x), true)
        reaper.SetExtState(ext_section, "anchor_y", tostring(anchor_y), true)
        last_saved_x, last_saved_y = anchor_x, anchor_y
    end
end

local function toggle_expanded()
    expanded = not expanded
    reaper.SetExtState(ext_section, "expanded", expanded and "1" or "0", true)
    -- ri-vincola l'ancora all'area REAPER usando la nuova dimensione
    local w, h = current_size()
    if reaper.JS_Window_GetClientSize and main_hwnd then
        local ok, main_w, main_h = reaper.JS_Window_GetClientSize(main_hwnd)
        if ok and main_w and main_w > 0 and main_h and main_h > 0 then
            anchor_x = math.max(0, math.min(anchor_x, main_w - w))
            anchor_y = math.max(0, math.min(anchor_y, main_h - h))
        end
    end
end

reaper.atexit(save_position)

local function main()
    local char = gfx.getchar()
    if char < 0 or char == 27 then
        save_position()
        return
    end

    local win_w, win_h = current_size()
    local mouse_down = (gfx.mouse_cap & 1) == 1
    local on_handle = (gfx.mouse_y >= 0 and gfx.mouse_y < handle_h)

    local btn_x, btn_y = button_pos()
    local on_button = (gfx.mouse_x >= btn_x and gfx.mouse_x <= btn_x + btn_w and
                       gfx.mouse_y >= btn_y and gfx.mouse_y <= btn_y + btn_h)

    -- Maniglia: press-and-hold-and-move = trascina, press-and-release-in-place = apri/chiudi
    -- (scorciatoia in più, oltre al tastino stesso)
    if mouse_down and prev_click == 0 and on_handle then
        dragging = true
        drag_off_x, drag_off_y = gfx.mouse_x, gfx.mouse_y
        handle_down_x, handle_down_y = gfx.mouse_x, gfx.mouse_y
        handle_moved = false
    elseif not mouse_down then
        if dragging then
            save_position()
            if not handle_moved then
                toggle_expanded()
            end
        end
        dragging = false
    end

    if dragging then
        if not handle_moved and (math.abs(gfx.mouse_x - handle_down_x) > 3 or math.abs(gfx.mouse_y - handle_down_y) > 3) then
            handle_moved = true
        end
        anchor_x = anchor_x + (gfx.mouse_x - drag_off_x)
        anchor_y = anchor_y + (gfx.mouse_y - drag_off_y)
        if reaper.JS_Window_GetClientSize and main_hwnd then
            local ok, main_w, main_h = reaper.JS_Window_GetClientSize(main_hwnd)
            if ok and main_w and main_w > 0 and main_h and main_h > 0 then
                anchor_x = math.max(0, math.min(anchor_x, main_w - win_w))
                anchor_y = math.max(0, math.min(anchor_y, main_h - win_h))
            end
        end
    end

    -- Tastino "PERSONALE": stesso tasto apre da chiuso E chiude da aperto
    if on_button and mouse_down and prev_click == 0 then
        toggle_expanded()
    end

    -- Entrambe possono essere cambiate da toggle_expanded() qui sopra: ricalcolate
    -- prima di disegnare, altrimenti il tastino si disegnerebbe nella posizione
    -- vecchia (e nello stato appena chiuso, anche fuori dal bordo della finestra).
    win_w, win_h = current_size()
    btn_x, btn_y = button_pos()

    if hwnd and (anchor_x ~= applied_x or anchor_y ~= applied_y or win_w ~= applied_w or win_h ~= applied_h) then
        reaper.JS_Window_SetPosition(hwnd, anchor_x, anchor_y, win_w, win_h)
        applied_x, applied_y, applied_w, applied_h = anchor_x, anchor_y, win_w, win_h
    end

    -- Sfondo scuro, stesso tono degli altri pannelli (dimensioni calcolate da noi,
    -- non gfx.w/gfx.h: dopo un resize potrebbero non essere ancora aggiornate nello
    -- stesso fotogramma e disegnerebbero lo sfondo vecchio per un istante)
    gfx.r, gfx.g, gfx.b, gfx.a = 0.10, 0.10, 0.13, 1
    gfx.rect(0, 0, win_w, win_h, 1)

    -- Maniglia di trascinamento (striscia in alto, più chiara al passaggio)
    if on_handle then
        gfx.r, gfx.g, gfx.b = 0.35, 0.35, 0.40
    else
        gfx.r, gfx.g, gfx.b = 0.22, 0.22, 0.26
    end
    gfx.rect(0, 0, win_w, handle_h, 1)

    -- Bordino ciano: distingue "promemoria" dai pannelli bottoni (arancio/viola/giallo/verde)
    gfx.r, gfx.g, gfx.b = 0.20, 0.75, 0.90
    gfx.rect(0, 0, win_w, win_h, 0)

    -- Tastino "PERSONALE" (sempre disegnato, in entrambi gli stati)
    if on_button then
        gfx.r, gfx.g, gfx.b = 0.24, 0.24, 0.30
    else
        gfx.r, gfx.g, gfx.b = 0.16, 0.16, 0.20
    end
    gfx.rect(btn_x, btn_y, btn_w, btn_h, 1)
    gfx.r, gfx.g, gfx.b = 0.20, 0.75, 0.90
    gfx.rect(btn_x, btn_y, btn_w, btn_h, 0)

    gfx.setfont(4)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local str_w, str_h = gfx.measurestr("PERSONALE")
    gfx.x = btn_x + (btn_w - str_w) / 2
    gfx.y = btn_y + (btn_h - str_h) / 2
    gfx.drawstr("PERSONALE")

    if expanded then
        -- Titolo, accanto al tastino sulla stessa riga
        gfx.setfont(2)
        gfx.r, gfx.g, gfx.b = 0.20, 0.85, 1.0
        local title_str = "PROMEMORIA"
        local _, title_str_h = gfx.measurestr(title_str)
        gfx.x = btn_x + btn_w + 16
        gfx.y = btn_y + (btn_h - title_str_h) / 2
        gfx.drawstr(title_str)

        -- Righe di testo, bianco pieno per il massimo contrasto leggibile
        gfx.setfont(1)
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        local y = btn_y + btn_h + header_gap
        for _, riga in ipairs(righe) do
            gfx.x, gfx.y = margin_e, y
            gfx.drawstr(riga)
            y = y + line_h
        end
    end

    prev_click = (mouse_down and 1 or 0)
    gfx.update()
    reaper.defer(main)
end

main()
