-- Solo_Traccia_E_Riproduzione.lua
-- Script per REAPER: Solo esclusivo della traccia sotto il mouse + Avvio Riproduzione
-- Se sta già suonando: Stop (clic centrale = Play/Stop)

-- Tasto centrale a interruttore (20/12/2026): se sta suonando (o registrando
-- o è in pausa) ferma e basta, senza toccare il solo delle tracce.
if reaper.GetPlayState() ~= 0 then
    reaper.Main_OnCommand(1016, 0) -- Transport: Stop
    return
end

reaper.PreventUIRefresh(1)
reaper.Undo_BeginBlock()

-- Ottieni la posizione attuale del cursore del mouse
local mouse_x, mouse_y = reaper.GetMousePosition()
local track, info = reaper.GetTrackFromPoint(mouse_x, mouse_y)

-- Se non riconosce la traccia direttamente dal punto (es. click su un Media Item), trova l'item sotto il mouse
if not track then
    local item = reaper.GetItemFromPoint(mouse_x, mouse_y, true)
    if item then
        track = reaper.GetMediaItem_Track(item)
    end
end

if track then
    -- Disattiva il Solo su tutte le altre tracce (Solo Esclusivo)
    local num_tracks = reaper.CountTracks(0)
    for i = 0, num_tracks - 1 do
        local t = reaper.GetTrack(0, i)
        if t ~= track then
            reaper.SetMediaTrackInfo_Value(t, "I_SOLO", 0)
        end
    end

    -- Attiva il Solo per la traccia selezionata dal mouse
    reaper.SetMediaTrackInfo_Value(track, "I_SOLO", 1)
    
    -- Seleziona unicamente questa traccia
    reaper.SetOnlyTrackSelected(track)

    -- Sposta il cursore di edit/riproduzione nella posizione del mouse (se nella timeline)
    reaper.Main_OnCommand(40513, 0) -- View: Move edit cursor to mouse cursor

    -- Avvia la riproduzione (Transport: Play)
    reaper.Main_OnCommand(1007, 0)
else
    -- Se cliccato fuori, avvia comunque la riproduzione
    reaper.Main_OnCommand(1007, 0)
end

reaper.Undo_EndBlock("Solo Traccia e Avvio Riproduzione", -1)
reaper.PreventUIRefresh(-1)
reaper.UpdateArrange()
