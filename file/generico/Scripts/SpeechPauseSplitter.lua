--[[
 * ReaScript Name: Speech Pause Splitter (Dynamic Split nativo + rimozione pause vere)
 * Description: Applica il motore nativo "Dynamic split items" di REAPER (gate a soglia/isteresi)
 *              con parametri regolabili via slider, poi classifica ogni item risultante
 *              misurandone il picco reale (NF_GetMediaItemMaxPeak, SWS) - non per alternanza:
 *              Dynamic Split inserisce solo tagli fisici, nessuna etichetta parlato/pausa,
 *              quindi assumere un'alternanza rigida va fuori fase al primo taglio saltato
 *              (es. per Minimo slice) e resta storta per tutto il resto del file.
 *              Le pause vere vengono CANCELLATE (vero vuoto, zero ingombro visivo) e
 *              sostituite da una regione di progetto che ne conserva posizione/durata,
 *              cosi' Speech Pause Scaler le puo' ririleggere in qualsiasi momento.
 * Version: 3.0.0
--]]

if reaper.set_action_options then
    reaper.set_action_options(1)
end

-- ============================================================================
-- ID azione nativa "Item: Dynamic split items..." (verificato su lista azioni REAPER)
-- ============================================================================
local DYNAMIC_SPLIT_CMD = 40760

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

-- ============================================================================
-- Selezione Target (regola di sicurezza: mai nessun ripiego automatico)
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

-- ============================================================================
-- Parametri (valori di default = quelli tarati e verificati sul file di prova)
-- ============================================================================
local ext_section = "SpeechPauseSplitter"

-- is_reaper_var: true = scritto davvero nel dialogo nativo via SNM_SetIntConfigVar
-- (verificato oggi dal vivo: gatethresh/gatehyst funzionano, minslice/minsilence no
-- - la scrittura non ha effetto, il dialogo li ignora silenziosamente). false = solo
-- uso interno di questo script (filtro Lua, non tocca REAPER).
local params = {
    { id = "gatethresh", name = "Soglia", val = -50.1, def = -50.1, min = -80.0, max = -10.0, step = 0.5, unit = "dB", is_float = true, is_reaper_var = true },
    { id = "gatehyst",   name = "Isteresi", val = -6.0, def = -6.0, min = -20.0, max = 0.0, step = 0.5, unit = "dB", is_float = true, is_reaper_var = true },
    { id = "minpause",   name = "Durata minima pausa reale", val = 90, def = 90, min = 20, max = 500, step = 10, unit = "ms", is_float = false, is_reaper_var = false },
    { id = "peakthresh", name = "Soglia riconoscimento parlato (picco)", val = -45.0, def = -45.0, min = -70.0, max = -20.0, step = 1.0, unit = "dB", is_float = true, is_reaper_var = false },
}

-- Alla prima apertura, leggi i valori GIA' presenti nel dialogo nativo di REAPER
-- (cosi' lo slider parte sempre allineato a quello che useresti aprendo Taglio dinamico
-- oggetto a mano); alle aperture successive di QUESTO script, prevale quanto salvato qui.
local function LoadInitialParams()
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
LoadInitialParams()

-- ============================================================================
-- Scrive i parametri nel dialogo nativo REAPER (SNM_SetIntConfigVar, verificato
-- funzionante fuori dalla sezione [REAPER] su questa installazione: gatethresh
-- letto per test ha restituito -5010, confermando che vale anche per [dynamicsplit])
-- ============================================================================
local function PushParamsToReaper()
    if not reaper.SNM_SetIntConfigVar then return false end
    for _, p in ipairs(params) do
        if p.is_reaper_var then
            reaper.SNM_SetIntConfigVar(p.id, math.floor(p.val * 100 + 0.5))
        end
    end
    -- splitflag = 6 -> "Al transiente" spento, "Quando il gate apre/chiude" accesi (rilevamento pause, non battiti)
    reaper.SNM_SetIntConfigVar("splitflag", 6)
    return true
end

-- ============================================================================
-- Classificazione per MISURA DIRETTA (non piu' per alternanza)
-- ============================================================================
-- L'alternanza "is_speech = not is_speech" presupponeva che Dynamic Split generi
-- SEMPRE coppie perfette parlato/pausa. Falso: REAPER inserisce solo tagli fisici,
-- non etichette - non esiste un "is_silence" nativo. Se anche un solo taglio salta
-- (es. Minimo slice a 20ms che sopprime un micro-transiente, o il primissimo item
-- di lead-in che parte gia' "storto"), tutta l'alternanza da quel punto in poi va
-- fuori fase: parlato vero finisce marcato pausa e viceversa per il resto del file.
-- Verificato dal vivo: un item da 1.15s marcato "pausa" aveva un picco reale di
-- -9.64dB - parlato vero, non silenzio, classificato male per inversione di fase.
-- Fix: ogni item si misura per conto suo (stateless), via NF_GetMediaItemMaxPeak
-- (SWS, legge il picco reale gia' calcolato - niente alternanza, niente stato).
--
-- Le pause vere non vengono piu' colorate: l'item viene CANCELLATO (vero vuoto,
-- niente orologi/maniglie volume-fade di REAPER a ingombrare la vista) e al suo
-- posto nasce una REGIONE di progetto (nome "PAUSE_NAME", colore arancio) che
-- conserva posizione/durata. Cosi' Speech Pause Scaler puo' ririleggere le pause
-- in qualsiasi momento enumerando le regioni - non serve piu' riselezionare a
-- mano gli item ogni volta (che una volta cancellati non esisterebbero piu').
local PAUSE_COLOR = reaper.ColorToNative(215, 195, 150) | 0x1000000   -- tenue, non piu' arancio acceso
local PAUSE_NAME = "\226\143\184 pausa" -- "⏸ pausa"

-- PreventUIRefresh sospende il ridisegno di tracce/item, ma il righello (dove
-- vivono le regioni) ha un suo percorso di invalidazione separato che alcune
-- versioni/temi di REAPER ridisegnano comunque ad ogni singola AddProjectMarker2/
-- DeleteProjectMarker - fuori dal controllo dello script (anche il cursore a
-- clessidra di sistema veniva ripristinato ad ogni ripittura, quindi non restava
-- visibile). Al posto di lottare contro quel ridisegno: una barra di avanzamento
-- vera, disegnata nel pannello stesso (stile scuro della suite, non il bianco
-- arcaico del cursore di sistema), aggiornata a scaglioni con gfx.update()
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

local function IsMeasurableAudio(it)
    local take = reaper.GetActiveTake(it)
    if not take or reaper.TakeIsMIDI(take) then return false end
    local src = reaper.GetMediaItemTake_Source(take)
    if not src then return false end
    return not (reaper.CF_GetMediaSourceOnline and not reaper.CF_GetMediaSourceOnline(src))
end

local function ProcessSplitResult()
    local items = GetTargetItems()
    if #items == 0 then return 0, 0 end

    -- Senza sospendere il ridisegno, ogni singola AddProjectMarker2/Delete su
    -- decine di item forza un repaint immediato del righello - visibile come
    -- uno sfarfallio continuo finche' il ciclo non finisce. Un solo repaint
    -- alla fine invece di uno per ogni pausa trovata.
    reaper.PreventUIRefresh(1)

    local min_pause_sec = params[3].val / 1000.0
    local peak_thresh_db = params[4].val
    local pause_count = 0
    local total = #items
    for idx, it in ipairs(items) do
        local len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
        -- Item vuoti, MIDI o con il file offline danno -150 dB senza essere silenzio:
        -- non sono misurabili, quindi non si toccano mai.
        local is_real_pause = (len >= min_pause_sec) and IsMeasurableAudio(it)
            and (reaper.NF_GetMediaItemMaxPeak(it) < peak_thresh_db)
        if is_real_pause then
            local pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
            local track = reaper.GetMediaItem_Track(it)
            reaper.AddProjectMarker2(0, true, pos, pos + len, PAUSE_NAME, -1, PAUSE_COLOR)
            reaper.DeleteTrackMediaItem(track, it)
            pause_count = pause_count + 1
        elseif reaper.GetMediaItemInfo_Value(it, "I_CUSTOMCOLOR") ~= 0 then
            -- Scrivere I_CUSTOMCOLOR anche quando e' gia' 0 forza comunque un
            -- repaint nativo dell'item. Dynamic Split puo' produrre 300+ frammenti
            -- su un file lungo, quasi tutti parlato (non pausa): scrivere a vuoto
            -- su ognuno di questi era probabilmente la fonte principale dei flash
            -- rapidi durante il ciclo. Si scrive solo se il colore va davvero tolto.
            reaper.SetMediaItemInfo_Value(it, "I_CUSTOMCOLOR", 0)
        end
        if idx % 8 == 0 or idx == total then
            DrawProgressBar(idx, total, string.format("Analisi pause: %d / %d", idx, total))
        end
    end
    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
    return pause_count, #items
end

-- ============================================================================
-- Azione Principale: applica Dynamic Split poi rimuove le pause vere (regioni)
-- ============================================================================
local status_msg = "Seleziona il blocco audio, regola i parametri, poi premi il pulsante 1."
local status_is_err = false

-- Il dialogo nativo "Taglio dinamico oggetto" NON e' modale in questa versione di
-- REAPER (resta aperto, non blocca lo script che lo ha invocato): non possiamo quindi
-- colorare subito dopo averlo aperto, perche' il taglio vero avviene solo quando TU
-- clicchi Dividi dentro il dialogo, in un momento che lo script non puo' prevedere.
-- Percio' i due passi sono separati: 1) apri il dialogo gia' precompilato, fai tu
-- il click di conferma dentro REAPER; 2) torna qui e premi "Colora risultato".
local function OpenSplitDialog()
    local items = GetTargetItems()
    if #items == 0 then
        status_msg = "Nessun item selezionato: seleziona il blocco audio sulla traccia prima di aprire il dialogo."
        status_is_err = true
        return
    end
    PushParamsToReaper()
    reaper.Main_OnCommand(DYNAMIC_SPLIT_CMD, 0)
    status_msg = "Dialogo aperto: scegli 'Dividi oggetti selezionati' e conferma dentro REAPER, poi premi '2) RIMUOVI PAUSE' qui sotto."
    status_is_err = false
end

local function RunColorOnly()
    if not reaper.NF_GetMediaItemMaxPeak then
        -- Senza SWS il picco non si puo' misurare: ogni item sembrerebbe silenzio
        -- e verrebbe cancellato, parlato compreso.
        status_msg = "Serve l'estensione SWS per misurare le pause: nessun item toccato."
        status_is_err = true
        return
    end
    reaper.Undo_BeginBlock()
    local pause_count, total = ProcessSplitResult()
    reaper.Undo_EndBlock("Speech Pause Splitter: pause rimosse + regioni create", -1)

    if total == 0 then
        status_msg = "Nessun item selezionato: dopo aver confermato il taglio in REAPER, gli item risultanti devono restare selezionati."
        status_is_err = true
    else
        status_msg = string.format("Fatto: %d item analizzati, %d pause rimosse (ora regioni). Apri Speech Pause Scaler per gestirle.", total, pause_count)
        status_is_err = false
    end
end

-- ============================================================================
-- Apertura pannello Scaler (stesso pattern di apertura gia' usato nella vecchia
-- suite Adjuster->Report/Wheel: se e' gia' aperto lo porta in primo piano invece
-- di duplicarlo, altrimenti lo registra come azione indipendente e lo lancia -
-- MAI dofile, romperebbe la gfx window di questo stesso script).
-- ============================================================================
local function OpenScalerWindow()
    local hwnd_s = reaper.JS_Window_Find and reaper.JS_Window_Find("Speech Pause Scaler", true)
    if hwnd_s then
        if reaper.JS_Window_SetForeground then
            reaper.JS_Window_SetForeground(hwnd_s)
        elseif reaper.BR_Win32_SetForegroundWindow then
            reaper.BR_Win32_SetForegroundWindow(hwnd_s)
        end
        return
    end
    local script_path = reaper.GetResourcePath() .. "/Scripts/SpeechPauseScaler.lua"
    if reaper.AddRemoveReaScript then
        local cmd_id = reaper.AddRemoveReaScript(true, 0, script_path, true)
        if cmd_id and cmd_id > 0 then
            reaper.Main_OnCommand(cmd_id, 0)
            return
        end
    end
    local f = loadfile(script_path)
    if f then f() end
end

-- ============================================================================
-- Finestra Grafica (stesso stile frameless della suite: popup senza bordo Windows)
-- ============================================================================
local win_name = "Speech Pause Splitter"

local saved_w = tonumber(reaper.GetExtState(ext_section, "win_w"))
local saved_h = tonumber(reaper.GetExtState(ext_section, "win_h"))
local saved_x = tonumber(reaper.GetExtState(ext_section, "win_x"))
local saved_y = tonumber(reaper.GetExtState(ext_section, "win_y"))

local win_w = (saved_w and saved_w >= 420) and saved_w or 460
local win_h = (saved_h and saved_h >= 380) and saved_h or 510
local win_x = (saved_x and saved_x > 30) and saved_x or 450
local win_y = (saved_y and saved_y > 30) and saved_y or 200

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
    if last_valid_x and last_valid_x > 30 and last_valid_y and last_valid_y > 30 then
        reaper.SetExtState(ext_section, "win_x", tostring(math.floor(last_valid_x)), true)
        reaper.SetExtState(ext_section, "win_y", tostring(math.floor(last_valid_y)), true)
    end
    if last_valid_w and last_valid_w >= 420 and last_valid_h and last_valid_h >= 380 then
        reaper.SetExtState(ext_section, "win_w", tostring(math.floor(last_valid_w)), true)
        reaper.SetExtState(ext_section, "win_h", tostring(math.floor(last_valid_h)), true)
    end
    for _, p in ipairs(params) do
        reaper.SetExtState(ext_section, p.id, tostring(p.val), true)
    end
end
reaper.atexit(save_all_settings)

-- ============================================================================
-- Drag finestra (frameless: si sposta trascinando l'area del titolo)
-- ============================================================================
local is_dragging_win = false
local drag_mouse_start_x, drag_mouse_start_y = 0, 0
local drag_win_start_x, drag_win_start_y = 0, 0

-- ============================================================================
-- Widget Slider (stesso linguaggio visivo: card arrotondata, riempimento ciano,
-- rotellina per nudge, click centrale per reset al default)
-- ============================================================================
local ACCENT = { 0.35, 0.75, 1.0 }
local BG = { 0.08, 0.09, 0.11 }
local CARD_BG = { 0.13, 0.14, 0.17 }
local GOLD = { 1.0, 0.85, 0.35 }
local GREEN = { 0.35, 0.58, 0.40 }   -- meno sgargiante del verde acceso originale
local TEXT = { 0.90, 0.92, 0.95 }

local dragging_param = nil

local function fmt_val(p)
    if p.is_float then
        return string.format("%.1f%s", p.val, p.unit)
    else
        return string.format("%d%s", math.floor(p.val + 0.5), p.unit)
    end
end

local function draw_slider(p, x, y, w, h, mouse_down, clicked, wheel, middle_clicked, scale)
    local over = gfx.mouse_x >= x and gfx.mouse_x <= x + w and gfx.mouse_y >= y and gfx.mouse_y <= y + h

    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    draw_round_rect(x, y, w, h, 6, true)
    gfx.r, gfx.g, gfx.b = 0.22, 0.24, 0.28
    draw_round_rect(x, y, w, h, 6, false)

    gfx.setfont(1, "Arial", math.max(13, math.floor(15 * scale)), 98)
    gfx.r, gfx.g, gfx.b = TEXT[1], TEXT[2], TEXT[3]
    gfx.x = x + 10
    gfx.y = y + 6
    gfx.drawstr(p.name)

    local vw = gfx.measurestr(fmt_val(p))
    gfx.r, gfx.g, gfx.b = GOLD[1], GOLD[2], GOLD[3]
    gfx.x = x + w - vw - 10
    gfx.y = y + 6
    gfx.drawstr(fmt_val(p))

    local track_y = y + h - 16
    local track_x = x + 10
    local track_w = w - 20
    local track_h = 6

    -- Solco sottile a due righe (sopra/sotto), non un blocco scuro pieno
    gfx.r, gfx.g, gfx.b = 0.30, 0.30, 0.34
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

    -- Maniglia rettangolare (non tonda)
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

    -- Testo scuro su sfondi chiari, bianco su sfondi scuri: contrasto sempre leggibile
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

local function main_gui()
    local char = gfx.getchar()
    if char < 0 or char == 27 then
        save_all_settings()
        return
    end

    if gfx.w >= 420 and gfx.h >= 380 then
        last_valid_w, last_valid_h = gfx.w, gfx.h
    end

    local scale = math.max(0.85, math.min(gfx.w / 460.0, gfx.h / 420.0))

    local mouse_down = (gfx.mouse_cap & 1) == 1
    local clicked = mouse_down and prev_click == 0
    local middle_down = (gfx.mouse_cap & 64) == 64
    local middle_clicked = middle_down and prev_middle == 0
    local wheel = gfx.mouse_wheel
    gfx.mouse_wheel = 0
    if not mouse_down then dragging_param = nil end

    frame_count = frame_count + 1
    if frame_count <= 5 then
        local cx, cy = gfx.clienttoscreen(0, 0)
        if cx and cy and cx > 30 and cy > 30 then last_valid_x, last_valid_y = cx, cy end
    end

    -- Sfondo
    gfx.r, gfx.g, gfx.b = BG[1], BG[2], BG[3]
    gfx.rect(0, 0, gfx.w, gfx.h, 1)

    -- Titolo (area di trascinamento finestra)
    local title_h = 32
    gfx.r, gfx.g, gfx.b = CARD_BG[1], CARD_BG[2], CARD_BG[3]
    gfx.rect(0, 0, gfx.w, title_h, 1)
    gfx.setfont(1, "Arial", math.max(14, math.floor(16 * scale)), 98)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    gfx.x, gfx.y = 12, 8
    gfx.drawstr("Speech Pause Splitter")

    local over_title = gfx.mouse_y >= 0 and gfx.mouse_y <= title_h
    if clicked and over_title then
        is_dragging_win = true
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
        end
    end

    local pad = 14
    local y = title_h + pad
    local slider_h = 46
    local slider_gap = 8

    for _, p in ipairs(params) do
        draw_slider(p, pad, y, gfx.w - pad * 2, slider_h, mouse_down, clicked, wheel, middle_clicked, scale)
        y = y + slider_h + slider_gap
    end

    y = y + 6

    -- Pulsanti principali (due passi separati: il dialogo nativo non e' modale)
    local btn_h = 32
    if draw_button(pad, y, gfx.w - pad * 2, btn_h, "1) APRI DYNAMIC SPLIT", ACCENT, clicked, scale) then
        OpenSplitDialog()
    end
    y = y + btn_h + 8

    if draw_button(pad, y, gfx.w - pad * 2, btn_h, "2) RIMUOVI PAUSE (CREA REGIONI)", GREEN, clicked, scale) then
        RunColorOnly()
    end
    y = y + btn_h + 8

    if draw_button(pad, y, gfx.w - pad * 2, btn_h, "3) APRI SPEECH PAUSE SCALER", ACCENT, clicked, scale) then
        save_all_settings()
        OpenScalerWindow()
    end
    y = y + btn_h + 8

    if draw_button(pad, y, gfx.w - pad * 2, 30, "Chiudi", CARD_BG, clicked, scale) then
        save_all_settings()
        gfx.quit()
        return
    end
    y = y + 30 + 10

    -- Status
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
