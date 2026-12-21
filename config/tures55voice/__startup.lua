local function t55_avvia(nome)
    local path = reaper.GetResourcePath() .. "/Scripts/Tures55 Voice/" .. nome
    if not reaper.file_exists(path) then return end
    local cmd = reaper.AddRemoveReaScript(true, 0, path, true)
    if cmd ~= 0 then reaper.Main_OnCommand(cmd, 0) end
end
t55_avvia("Miniature automatiche.lua")                   -- miniature dei video sempre grandi
t55_avvia("Tures55 Voice - ponte item.lua")              -- ponte degli item con Tures55 Voice
t55_avvia("Tures55 Voice (REAPER) - contorno menu.lua")  -- contorno chiaro dei menu in modalita' scura
