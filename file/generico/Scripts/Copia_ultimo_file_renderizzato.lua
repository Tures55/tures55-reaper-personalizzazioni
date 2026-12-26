-- Copia negli appunti di Windows l'ultimo file renderizzato
-- (per data di modifica) dalla cartella di rendering del progetto,
-- cosi' puoi incollarlo (Ctrl+V) altrove come farebbe "Copia" in Esplora File.

-- Testo sicuro dentro una stringa PowerShell tra apici singoli: apici raddoppiati e
-- lettere accentate scritte come codice (os.execute e io.popen non passano l'UTF-8).
local function ps_escape(s)
  s = s:gsub("'", "''")
  return (s:gsub(utf8.charpattern, function(c)
    if #c > 1 then return "'+[char]::ConvertFromUtf32(" .. utf8.codepoint(c) .. ")+'" end
  end))
end

-- Cartella del progetto, da cui REAPER fa partire quella di rendering. Non basta GetProjectPath:
-- da' la cartella delle registrazioni (di solito la sottocartella «Media»).
local function project_folder()
  local _, rpp = reaper.EnumProjects(-1, "")
  return (rpp or ""):match("^(.*)[\\/]") or reaper.GetProjectPath("")
end

local retval, folder = reaper.GetSetProjectInfo_String(0, "RENDER_FILE", "", false)

if not retval or folder == "" then
  folder = project_folder()
end
-- Una cartella di rendering relativa parte da quella del progetto
if folder ~= "" and not folder:match("^%a:") and not folder:match("^[\\/][\\/]") then
  folder = project_folder() .. "\\" .. folder
end

if not folder or folder == "" then
  reaper.MB("Impossibile determinare la cartella di rendering del progetto.\nControlla le impostazioni di rendering (Fonte/Uscita).", "Errore", 0)
  return
end

local ps_cmd = string.format(
  'powershell -NoProfile -WindowStyle Hidden -Command "$f = Get-ChildItem -LiteralPath (\'%s\') -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1; if ($f) { Set-Clipboard -LiteralPath $f.FullName; exit 0 } else { exit 1 }"',
  ps_escape(folder))

local ok = os.execute(ps_cmd)

if ok then
  reaper.MB("File copiato: ora puoi incollarlo (Ctrl+V).", "Copia completata", 0)
else
  reaper.MB("Nessun file trovato nella cartella di rendering.", "Errore", 0)
end
