-- Copia negli appunti di Windows l'ultimo file renderizzato
-- (per data di modifica) dalla cartella di rendering del progetto,
-- cosi' puoi incollarlo (Ctrl+V) altrove come farebbe "Copia" in Esplora File.

local retval, folder = reaper.GetSetProjectInfo_String(0, "RENDER_FILE", "", false)

if not retval or folder == "" then
  folder = reaper.GetProjectPath("")
end

if not folder or folder == "" then
  reaper.MB("Impossibile determinare la cartella di rendering del progetto.\nControlla le impostazioni di rendering (Fonte/Uscita).", "Errore", 0)
  return
end

local ps_cmd = string.format(
  'powershell -NoProfile -WindowStyle Hidden -Command "$f = Get-ChildItem -LiteralPath \'%s\' -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1; if ($f) { Set-Clipboard -LiteralPath $f.FullName; exit 0 } else { exit 1 }"',
  folder)

local ok = os.execute(ps_cmd)

if ok then
  reaper.MB("File copiato: ora puoi incollarlo (Ctrl+V).", "Copia completata", 0)
else
  reaper.MB("Nessun file trovato nella cartella di rendering.", "Errore", 0)
end
