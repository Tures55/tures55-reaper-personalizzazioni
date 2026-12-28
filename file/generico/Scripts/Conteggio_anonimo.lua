-- Conteggio anonimo dei computer / anonymous computer count (Tures55 Personalizzazioni REAPER)
-- Una volta al giorno (e una al mese, e una la prima volta) scarica un file di pochi byte dalla release «contatore» di
-- Tures55.github.io: GitHub conta gli scaricamenti, e quello e' il numero. Non manda nomi, codici o contenuti.
-- Eseguito da __startup.lua: conta in sottofondo, 2 minuti dopo l'avvio e poi ogni ora finche' non riesce.
-- Lanciato a mano (Azioni > Mostra elenco azioni > «Conteggio_anonimo»): lo spegne o lo riaccende.
local R = reaper
local SEZ, CHIAVE = "Tures55_Conteggio", "spento" -- resta in reaper-extstate.ini; lo scrive anche installa.ps1 -SenzaConteggio
local function spento() return R.GetExtState(SEZ, CHIAVE) == "1" end

if ({ R.get_action_context() })[2]:find("Conteggio_anonimo.lua", 1, true) then
  R.defer(function() end) -- niente voce «annulla»
  local era = spento()
  local r = R.MB("Una volta al giorno il programma scarica un file di pochi byte da GitHub: serve solo a contare quanti computer lo usano. Non manda nomi, codici o contenuti.\n" ..
    (era and "Adesso è SPENTO. Vuoi accenderlo?" or "Adesso è ACCESO. Vuoi spegnerlo?") ..
    "\n\nOnce a day the program downloads a tiny file from GitHub, only to count how many computers use it. It sends no names, identifiers or content.\n" ..
    (era and "It is now OFF. Turn it on?" or "It is now ON. Turn it off?"), "Conteggio anonimo dei computer / Anonymous computer count", 4)
  if r == 6 then R.SetExtState(SEZ, CHIAVE, era and "0" or "1", true) end
  return
end

local PRIMO, OGNI = 2 * 60, 60 * 60 -- secondi
local function leggi(p) local f = io.open(p, "rb") if not f then return "" end local s = f:read("a") f:close() return s end

-- scarica con curl di Windows, di nascosto e senza aspettarlo: il file arrivato e' la prova che il conteggio e' riuscito
local function conta()
  if spento() or os.getenv("TURES55_SENZA_CONTATORE") == "1" then return end
  local curl = (os.getenv("SystemRoot") or "C:\\Windows") .. "\\System32\\curl.exe"
  if not R.file_exists(curl) then return end
  local dove = R.GetResourcePath() .. "\\Conteggio anonimo\\"
  local giorno, mese = leggi(dove .. "ultimo.txt"):match("^(%S+) (%S+)")
  local oggi, ora = os.date("%Y-%m-%d"), os.date("%Y-%m")
  local base = os.getenv("TURES55_CONTATORE_URL") or "https://github.com/Tures55/Tures55.github.io/releases/download/contatore/"
  local riga = ""
  for _, x in ipairs { { "nuovo", true }, { "mese", mese == ora }, { "giorno", giorno == oggi } } do
    local f = dove .. x[1] .. ".txt"
    if not (x[2] and leggi(f) ~= "") then
      os.remove(f)
      riga = riga .. (' -o "%s" "%sreaper-%s.txt"'):format(f, base, x[1])
    end
  end
  if riga == "" then return end
  R.RecursiveCreateDirectory(dove, 0)
  local f = io.open(dove .. "ultimo.txt", "wb")
  if not f then return end -- senza poterlo segnare si conterebbe ogni ora
  f:write(oggi, " ", ora) f:close()
  -- da solo curl aprirebbe una finestra nera (ExecProcess -1 e -2), con un'attesa fermerebbe REAPER: conhost --headless lo tiene nascosto
  R.ExecProcess(('"%s\\System32\\conhost.exe" --headless "%s" -q -sfL --max-time 20%s'):format(os.getenv("SystemRoot") or "C:\\Windows", curl, riga), -1)
end

local prossimo = R.time_precise() + (tonumber(os.getenv("TURES55_CONTATORE_PRIMO") or "") or PRIMO) -- la variabile serve solo alle prove
local function giro()
  if R.time_precise() >= prossimo then
    prossimo = R.time_precise() + OGNI
    pcall(conta)
  end
  R.defer(giro)
end
giro()
