-- Lancia uno script come istanza separata (serve ai pannelli con finestra gfx)
local function personalizzazioni_avvia(nome)
    local path = reaper.GetResourcePath() .. "/Scripts/" .. nome
    if not reaper.file_exists(path) then return end
    local cmd = reaper.AddRemoveReaScript(true, 0, path, true)
    if cmd ~= 0 then reaper.Main_OnCommand(cmd, 0) end
end
local function personalizzazioni_esegui(nome)
    local path = reaper.GetResourcePath() .. "/Scripts/" .. nome
    if reaper.file_exists(path) then dofile(path) end
end
personalizzazioni_esegui("Auto_Unsolo_On_Left_Click.lua")          -- clic sinistro: toglie il Solo
personalizzazioni_avvia("Select_Menu_Button.lua")                  -- griglia SELECT / LEFT / RIGHT / ALL / P-WORD
personalizzazioni_esegui("Ricorda_Dimensione_Finestre_Plugin.lua") -- ricorda posizione e misura delle finestre dei plugin
personalizzazioni_avvia("Empty_Button_Grid.lua")                   -- griglia dei pulsanti colorati (Speech Pause Gemini)
personalizzazioni_avvia("Pannello_Promemoria.lua")                 -- tastino PERSONALE con i promemoria
personalizzazioni_esegui("Conteggio_anonimo.lua")                  -- conteggio anonimo dei computer (si spegne dall'azione con lo stesso nome)
