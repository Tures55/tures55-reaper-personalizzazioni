-- Apre Esplora File nella cartella di rendering del progetto,
-- selezionando l'ultimo file renderizzato (per data di modifica).

local retval, folder = reaper.GetSetProjectInfo_String(0, "RENDER_FILE", "", false)

if not retval or folder == "" then
  folder = reaper.GetProjectPath("")
end

if not folder or folder == "" then
  reaper.MB("Impossibile determinare la cartella di rendering del progetto.\nControlla le impostazioni di rendering (Fonte/Uscita).", "Errore", 0)
  return
end

local ps_cmd = string.format(
  'powershell -NoProfile -WindowStyle Hidden -Command "$folder = \'%s\'; $f = Get-ChildItem -LiteralPath $folder -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1; if ($f) { Start-Process explorer.exe -ArgumentList (\'/select,\"\' + $f.FullName + \'\"\') } else { Start-Process explorer.exe $folder }; Start-Sleep -Milliseconds 500; $leaf = Split-Path $folder -Leaf; (New-Object -ComObject WScript.Shell).AppActivate($leaf) | Out-Null"',
  folder)

os.execute(ps_cmd)
