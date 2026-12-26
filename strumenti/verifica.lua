-- verifica.lua - controlla che le personalizzazioni ci siano e scrive un rapporto in
-- <cartella risorse>/verifica_personalizzazioni.txt. Si lancia da Azioni > Carica ReaScript,
-- oppure da riga di comando: reaper.exe verifica.lua   (con "chiudi" in ExtState chiude REAPER alla fine)
local out = {}
local function riga(s) out[#out + 1] = s end
local function si(b) return b and "OK " or "NO " end

local t0 = reaper.time_precise()
local function controlla()
  riga("REAPER " .. reaper.GetAppVersion() .. "   risorse: " .. reaper.GetResourcePath())
  riga(si(reaper.CF_GetSWSVersion ~= nil) .. "SWS " .. (reaper.CF_GetSWSVersion and reaper.CF_GetSWSVersion() or ""))
  riga(si(reaper.JS_ReaScriptAPI_Version ~= nil) .. "js_ReaScriptAPI " .. (reaper.JS_ReaScriptAPI_Version and tostring(reaper.JS_ReaScriptAPI_Version()) or ""))
  riga(si(reaper.ReaPack_GetOwner ~= nil) .. "ReaPack")
  local tema = reaper.GetLastColorThemeFile() or ""
  riga(si(tema:find("Echolot Bandlab %(selezione classica%)") ~= nil) .. "tema: " .. tema:match("[^\\/]*$"))
  local _, lingua = reaper.get_config_var_string("langpack")
  riga(si((lingua or ""):lower():find("ital") ~= nil) .. "lingua: " .. tostring(lingua))
  local azioni = {
    "_RSa1b2c3d4e5f678901234567890abcdef12345678", "_RS3ed1d5f233deae45b74575b6cf6d7561df2910db",
    "_RS832d0a0fb8565b2747bc562d2e6f7668a282a9b1", "_RSfc3eb0e8ba5f6904f266f7528c22a2a80a7eaf55",
    "_RSc3d4e5f678901234567890abcdef1234567890a", "_RS9f8a7b6c5d4e3f2a1b0c9d8e7f6a5b4c3d2e1f0a",
    "_df4b5e2cca946f48b1c7ae461c3e5b7e", "_7765073cec139e4fbe32ceff3d4172b8",
    "_RSe0768d7c6de50d9333982514d7b0423e39c6de21", "_RS55de2300841be60357542b06cd659b3f1e7032c8",
    "_RSd92c091aa043b8b2aa3be2b3b730968c9bb5a1ea",
  }
  local mancanti = 0
  for _, id in ipairs(azioni) do
    if reaper.NamedCommandLookup(id) == 0 then mancanti = mancanti + 1; riga("NO azione " .. id) end
  end
  riga(si(mancanti == 0) .. "azioni registrate: " .. (#azioni - mancanti) .. "/" .. #azioni)
  if reaper.JS_Window_Find then
    for _, n in ipairs({ "Custom Button Grid", "Empty Button Grid", "Promemoria Modifiche" }) do
      riga(si(reaper.JS_Window_Find(n, true) ~= nil) .. "pannello aperto: " .. n)
    end
  end
  local f = io.open(reaper.GetResourcePath() .. "/verifica_personalizzazioni.txt", "w")
  f:write(table.concat(out, "\n"), "\n"); f:close()
end

local function aspetta()
  if reaper.time_precise() - t0 < 8 then return reaper.defer(aspetta) end
  controlla()
  if reaper.GetExtState("verifica_personalizzazioni", "chiudi") == "1" or os.getenv("VERIFICA_CHIUDI") == "1" then
    reaper.Main_OnCommand(40004, 0) -- File: Esci
  else
    reaper.ShowConsoleMsg(table.concat(out, "\n") .. "\n")
  end
end
aspetta()
