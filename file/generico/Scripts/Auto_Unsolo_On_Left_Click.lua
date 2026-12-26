-- Auto_Unsolo_On_Left_Click.lua
-- Script in background per REAPER: Disattiva automaticamente il Solo quando si clicca col tasto sinistro

-- Senza js_ReaScriptAPI il clic non si puo' leggere: uscire subito, altrimenti l'errore
-- fermerebbe anche il resto di __startup.lua, che esegue questo script.
if not reaper.JS_Mouse_GetState then return end

local prev_mouse_state = 0

local function loop()
    -- JS_Mouse_GetState(1): 1 indica che il Tasto Sinistro del mouse è premuto
    local mouse_state = reaper.JS_Mouse_GetState(1)
    
    -- Fronte di salita: il tasto sinistro è stato appena premuto (da 0 a 1)
    if mouse_state == 1 and prev_mouse_state == 0 then
        -- Verfica se almeno una traccia è in modalità Solo
        local num_tracks = reaper.CountTracks(0)
        local has_solo = false
        for i = 0, num_tracks - 1 do
            local track = reaper.GetTrack(0, i)
            if reaper.GetMediaTrackInfo_Value(track, "I_SOLO") > 0 then
                has_solo = true
                break
            end
        end
        
        -- Se c'è almeno una traccia in Solo, disattiva il Solo su tutte le tracce
        if has_solo then
            reaper.PreventUIRefresh(1)
            for i = 0, num_tracks - 1 do
                local track = reaper.GetTrack(0, i)
                reaper.SetMediaTrackInfo_Value(track, "I_SOLO", 0)
            end
            reaper.PreventUIRefresh(-1)
            reaper.UpdateArrange()
        end
    end
    
    prev_mouse_state = mouse_state
    reaper.defer(loop)
end

-- Imposta lo stato dell'azione su ON nella Action List
local is_running, inputs, section, cmdID = reaper.get_action_context()
if section and cmdID and cmdID ~= -1 then
    reaper.SetToggleCommandState(section, cmdID, 1)
    reaper.RefreshToolbar2(section, cmdID)

    reaper.atexit(function()
        reaper.SetToggleCommandState(section, cmdID, 0)
        reaper.RefreshToolbar2(section, cmdID)
    end)
end

loop()
