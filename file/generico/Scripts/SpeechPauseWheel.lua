--[[
 * ReaScript Name: Speech Pause Elastic Wheel (Micro-Editing Timeline Tool)
 * Description: Regolazione chirurgica elastica delle pause sulla timeline di REAPER.
 *              FUNZIONA ANCHE SU TRACCIA CONTINUA SENZA MODIFICHE PREVENTIVE!
 *              1° Clic o tasti [ ◀ Prec ] / [ Succ ▶ ]: seleziona la pausa come oggetto
 *              (Time Selection + Edit Cursor centrato + Item evidenziati + Tooltip).
 *              Rotellina del mouse: allarga (+15ms) o restringe (-15ms) la pausa quando il cursore è sul pannello HUD.
 *              Lo zoom nativo di REAPER sulla timeline (rotellina su Arrange View) è sempre libero e intatto al 100%!
 *              Tasto [ 🏷️ Regioni ]: mostra subito tutte le pause con banner colorati sulla timeline ruler.
 *              Tasto [ ✂️ Separa 1.0x ]: separa fisicamente gli spazi lasciando la durata originale (0% modifiche).
 *              2° Clic (o tasto BLOCCA): deseleziona e blocca la pausa.
 * Version: 1.3.0
--]]

if reaper.set_action_options then
    reaper.set_action_options(1)
end

-- ============================================================================
-- Funzioni Grafiche Helper
-- ============================================================================
local function round(val, dec)
    local mult = 10 ^ (dec or 0)
    return math.floor(val * mult + 0.5) / mult
end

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
-- Rilevatore Audio Waveform (Decodifica Diretta AudioAccessor 1000 Hz)
-- ============================================================================
local function DetectSilencesInItem(item, t_min_sec)
    if not item then return {} end
    local take = reaper.GetActiveTake(item)
    if not take or reaper.TakeIsMIDI(take) then return {} end

    local silences = {}
    -- I tempi dell'AudioAccessor di una take partono dall'inizio dell'item, non dal
    -- progetto: senza sommare la posizione dell'item le pause risultano fuori posto.
    local item_pos = reaper.GetMediaItemInfo_Value(item, "D_POSITION")

    -- Metodo 1: AudioAccessor (decodifica diretta 1000 Hz, risoluzione 5ms con Isteresi VAD)
    local accessor = reaper.CreateTakeAudioAccessor(take)
    if accessor then
        local aa_start = reaper.GetAudioAccessorStartTime(accessor)
        local aa_end = reaper.GetAudioAccessorEndTime(accessor)
        local aa_dur = aa_end - aa_start
        if aa_dur > 0.05 then
            local srate = 1000 -- 1000 Hz = 1ms per sample
            local block_size = 1000
            local nch = 2 -- entrambi i canali: con 1 solo si ascolterebbe soltanto il sinistro
            local buf_acc = reaper.new_array(block_size * nch)
            local total_samples = math.floor(aa_dur * srate)
            local sample_pos = 0
            local step = 5 -- frame ad alta risoluzione temporale (5ms)
            local frame_sec = step / srate -- 0.005s

            local peaks_5ms = {}
            while sample_pos < total_samples do
                local num_to_read = math.min(block_size, total_samples - sample_pos)
                local cur_sec = sample_pos / srate
                local cur_time = aa_start + cur_sec
                local ok = reaper.GetAudioAccessorSamples(accessor, srate, nch, cur_time, num_to_read, buf_acc)
                if ok > 0 then
                    local tbl = buf_acc.table()
                    -- L'ultimo blocco e' piu' corto: oltre num_to_read il buffer contiene ancora
                    -- i campioni del blocco precedente, che inventavano pause dopo la fine dell'item.
                    local t_len = math.min(#tbl, num_to_read * nch)
                    local p = 1
                    while p <= t_len do
                        local max_a = 0
                        local end_p = math.min(t_len, p + step * nch - 1)
                        for k = p, end_p do
                            local v = math.abs(tbl[k] or 0)
                            if v > max_a then max_a = v end
                        end
                        table.insert(peaks_5ms, max_a)
                        p = p + step * nch
                    end
                elseif ok == 0 then
                    local num_frames = math.floor(num_to_read / step)
                    for _ = 1, num_frames do
                        table.insert(peaks_5ms, 0.0)
                    end
                else
                    break
                end
                sample_pos = sample_pos + num_to_read
            end
            reaper.DestroyAudioAccessor(accessor)

            if #peaks_5ms > 20 then
                -- Rumore di fondo e picco calcolati PER FINESTRE LOCALI di qualche secondo,
                -- non su tutto il file in un colpo solo: una soglia unica per l'intero item
                -- risultava troppo severa per le parole pronunciate piu' piano rispetto al
                -- resto della registrazione (es. un item con passaggi sia forti che sommessi),
                -- facendole sparire dentro il "silenzio" anche se ben udibili all'orecchio.
                local WINDOW_SEC = 1.5
                local window_frames = math.max(40, math.floor(WINDOW_SEC / frame_sec))
                local num_windows = math.max(1, math.ceil(#peaks_5ms / window_frames))
                local win_noise_floor, win_max_peak = {}, {}
                for w = 1, num_windows do
                    local w_start = (w - 1) * window_frames + 1
                    local w_end = math.min(#peaks_5ms, w * window_frames)
                    local sample_sub = {}
                    local stride = math.max(1, math.floor((w_end - w_start + 1) / 60))
                    for i = w_start, w_end, stride do
                        table.insert(sample_sub, peaks_5ms[i])
                    end
                    table.sort(sample_sub)
                    local floor_idx = math.max(1, math.floor(#sample_sub * 0.10))
                    win_noise_floor[w] = sample_sub[floor_idx] or 0.003
                    win_max_peak[w] = sample_sub[#sample_sub] or 0.5
                end

                -- ISTERESI FONETICA SCHMITT TRIGGER ULTRA-PROTETTA, ricalcolata per la
                -- finestra locale del frame corrente:
                -- 1) Soglia Inizio Parola: sensibile (-50 dB o 1.3x rumore locale) — abbassata
                --    da -42dB/2.2x perche' troppo severa sia per parole pronunciate piano
                --    (es. -46dB con rumore di fondo a -87dB) sia per prese d'aria/respiri
                --    (energia moderata ma comunque sopra il rumore vero) che finivano
                --    inghiottiti dentro il conteggio della pausa. Finestra di rumore
                --    accorciata a 1.5s (invece di 3s) per non farla "inquinare" dalla
                --    coda di decadimento di un respiro lungo, che alzerebbe la stima
                --    del rumore locale rendendo la soglia meno sensibile del dovuto.
                -- 2) Soglia Fine Parola: -56 dB o 0.75x rumore locale
                local function LocalThresholds(frame_idx)
                    local w = math.min(num_windows, math.floor((frame_idx - 1) / window_frames) + 1)
                    local noise_floor = win_noise_floor[w]
                    local max_peak = win_max_peak[w]

                    local t_start = math.max(10 ^ (-50.0 / 20.0), noise_floor * 1.3)
                    if t_start > (max_peak * 0.30) then t_start = max_peak * 0.30 end

                    local t_end = math.max(10 ^ (-56.0 / 20.0), noise_floor * 0.75)
                    if t_end >= t_start then t_end = t_start * 0.5 end

                    return t_start, t_end
                end

                -- VAD State Machine con Hangover (code) e Backdating Pre-Roll (inizi parola)
                local hangover_frames = 6 -- 30ms di conferma prima di dichiarare silenzio (protegge code parole)
                local preroll_frames = 5  -- 25ms di backdating prima dell'attacco (protegge inizi parola al 100%)
                local thresh_speech_start_0 = LocalThresholds(1)
                local in_speech = (peaks_5ms[1] or 0) >= thresh_speech_start_0
                local silence_start_frame = in_speech and 0 or 1
                local silent_frames_count = 0

                for i = 1, #peaks_5ms do
                    local amp = peaks_5ms[i]
                    local thresh_speech_start, thresh_speech_end = LocalThresholds(i)
                    if in_speech then
                        if amp < thresh_speech_end then
                            silent_frames_count = silent_frames_count + 1
                            if silent_frames_count >= hangover_frames then
                                in_speech = false
                                silence_start_frame = i - silent_frames_count + 1
                            end
                        else
                            silent_frames_count = 0
                        end
                    else
                        if amp >= thresh_speech_start then
                            in_speech = true
                            silent_frames_count = 0
                            -- Backdating di 25ms: la pausa termina PRIMA dell'attacco fonetico della parola!
                            local silence_end_frame = math.max(silence_start_frame + 1, i - preroll_frames)
                            local dur_sec = (silence_end_frame - silence_start_frame) * frame_sec
                            if dur_sec >= t_min_sec then
                                table.insert(silences, {
                                    pos_sec = item_pos + aa_start + (silence_start_frame - 1) * frame_sec,
                                    duration_sec = dur_sec
                                })
                            end
                        end
                    end
                end

                if not in_speech and silence_start_frame > 0 then
                    local dur_sec = (#peaks_5ms - silence_start_frame + 1) * frame_sec
                    if dur_sec >= t_min_sec then
                        table.insert(silences, {
                            pos_sec = item_pos + aa_start + (silence_start_frame - 1) * frame_sec,
                            duration_sec = dur_sec
                        })
                    end
                end
            end
        else
            reaper.DestroyAudioAccessor(accessor)
        end
    end

    return silences
end

-- ============================================================================
-- Ricerca e Identificazione Gap (Sia Spazi Fisici che Silenzi su Traccia Intatta)
-- ============================================================================
local function GetAllGapsOnTrack(track)
    if not track or not reaper.ValidatePtr2(0, track, "MediaTrack*") then return {} end
    local num_items = reaper.CountTrackMediaItems(track)
    if num_items == 0 then return {} end

    local t_min_ms = tonumber(reaper.GetExtState("SpeechPauseAdjuster", "t_min")) or 110
    local t_min_sec = t_min_ms / 1000.0

    local items = {}
    for i = 0, num_items - 1 do
        table.insert(items, reaper.GetTrackMediaItem(track, i))
    end
    table.sort(items, function(a, b)
        return reaper.GetMediaItemInfo_Value(a, "D_POSITION") < reaper.GetMediaItemInfo_Value(b, "D_POSITION")
    end)

    local all_pauses = {}

    -- 1. Controlla i gap fisici esistenti tra item separati
    if #items >= 2 then
        local max_end = 0 -- fine piu' lontana finora: un item corto dentro uno lungo non apre un vuoto
        for i = 1, #items - 1 do
            local item_a = items[i]
            local item_b = items[i + 1]
            local a_pos = reaper.GetMediaItemInfo_Value(item_a, "D_POSITION")
            local a_len = reaper.GetMediaItemInfo_Value(item_a, "D_LENGTH")
            max_end = math.max(max_end, a_pos + a_len)
            local a_end = max_end
            local b_pos = reaper.GetMediaItemInfo_Value(item_b, "D_POSITION")

            if b_pos > (a_end + 0.003) then
                local dur = b_pos - a_end
                table.insert(all_pauses, {
                    track = track,
                    item_a = item_a,
                    item_b = item_b,
                    gap_start = a_end,
                    gap_end = b_pos,
                    duration = dur,
                    orig_duration = dur,
                    is_waveform_silence = false,
                })
            end
        end
    end

    -- 2. Scansiona ogni item per rilevare i silenzi interni alla forma d'onda (traccia intonsa o item lunghi)
    for _, it in ipairs(items) do
        local it_pos = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
        local it_len = reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
        local it_end = it_pos + it_len
        -- Scansiona solo se l'item ha una lunghezza sufficiente a contenere audio + silenzio + audio
        if it_len > (t_min_sec + 0.100) then
            local silences = DetectSilencesInItem(it, t_min_sec)
            for _, s in ipairs(silences) do
                local s_start = s.pos_sec
                local s_end = s.pos_sec + s.duration_sec
                -- Il silenzio DEVE essere strettamente interno: non deve toccare il bordo iniziale o finale dell'item
                if s_start >= (it_pos + 0.040) and s_end <= (it_end - 0.040) then
                    -- Verifica che non si sovrapponga a nessun gap fisico già censito
                    local overlaps_physical = false
                    for _, pg in ipairs(all_pauses) do
                        if not pg.is_waveform_silence then
                            if math.max(s_start, pg.gap_start) < math.min(s_end, pg.gap_end) + 0.040 then
                                overlaps_physical = true
                                break
                            end
                        end
                    end
                    if not overlaps_physical then
                        table.insert(all_pauses, {
                            track = track,
                            item = it,
                            item_a = it,
                            gap_start = s_start,
                            gap_end = s_end,
                            duration = s.duration_sec,
                            orig_duration = s.duration_sec,
                            is_waveform_silence = true,
                        })
                    end
                end
            end
        end
    end

    -- Ordina tutte le pause cronologicamente
    table.sort(all_pauses, function(a, b)
        return a.gap_start < b.gap_start
    end)

    for i, p in ipairs(all_pauses) do
        p.index = i
    end

    return all_pauses
end

-- ============================================================================
-- Evidenziazione Istantanea degli Spazi tramite Razor Edit Native di REAPER
-- (nessun testo, nessun ingombro sul righello: colore nativo REAPER direttamente
-- nella traccia, sempre visibile e sincronizzato con lo zoom nativo)
-- ============================================================================
local razor_track = nil

local function ClearRazorEdits(track)
    if track and reaper.ValidatePtr2(0, track, "MediaTrack*") and reaper.GetSetMediaTrackInfo_String then
        reaper.GetSetMediaTrackInfo_String(track, "P_RAZOREDITS", "", true)
    end
end

local function RefreshGapRazorEdits(track)
    if not reaper.GetSetMediaTrackInfo_String then return end
    if razor_track and razor_track ~= track then
        ClearRazorEdits(razor_track)
    end
    if not track or not reaper.ValidatePtr2(0, track, "MediaTrack*") then
        razor_track = nil
        return
    end
    local gaps = GetAllGapsOnTrack(track)
    local parts = {}
    for _, g in ipairs(gaps) do
        if g.gap_end > g.gap_start then
            table.insert(parts, string.format('%.6f %.6f ""', g.gap_start, g.gap_end))
        end
    end
    reaper.GetSetMediaTrackInfo_String(track, "P_RAZOREDITS", table.concat(parts, " "), true)
    razor_track = track
end

local function FindBestGap(pos_sec, clicked_track)
    if not pos_sec or not clicked_track then return nil, 0 end
    if reaper.CountTrackMediaItems(clicked_track) == 0 then return nil, 0 end

    -- Analizziamo SOLO ED ESCLUSIVAMENTE la traccia su cui si è cliccato (mai saltare su altre tracce!)
    local gaps = GetAllGapsOnTrack(clicked_track)
    if #gaps == 0 then return nil, 0 end

    -- Controllo CHIRURGICO: il clic deve cadere RIGOROSAMENTE DENTRO lo spazio della pausa!
    -- Nessuna tolleranza estesa: se clicchi su una parola parlata o su spazio vuoto, NON si attiva nulla!
    for _, g in ipairs(gaps) do
        if pos_sec >= (g.gap_start - 0.015) and pos_sec <= (g.gap_end + 0.015) then
            return g, #gaps
        end
    end

    -- Clic su parola parlata o fuori dallo spazio: NESSUNA ATTIVAZIONE
    return nil, #gaps
end

-- ============================================================================
-- Gestione Regioni Visive sulla Timeline di REAPER
-- ============================================================================
local regions_active = false

local function ClearPauseRegions()
    local num_total = reaper.CountProjectMarkers(0)
    for i = num_total - 1, 0, -1 do
        local retval, isrgn, pos, rgnend, name, markrgnidx = reaper.EnumProjectMarkers(i)
        if retval and isrgn and name:find("^⏸ %-?%d+ ms") then
            reaper.DeleteProjectMarker(0, markrgnidx, isrgn)
        end
    end
    reaper.UpdateTimeline()
    regions_active = false
end

local function CreatePauseRegions(track)
    ClearPauseRegions()
    local gaps = GetAllGapsOnTrack(track)
    if #gaps == 0 then return 0 end
    local color = reaper.ColorToNative(30, 190, 255) | 0x1000000 -- Azzurro ciano brillante
    for i, g in ipairs(gaps) do
        local ms = math.floor(g.duration * 1000 + 0.5)
        local name = string.format("⏸ %d ms (#%d)", ms, i)
        reaper.AddProjectMarker2(0, true, g.gap_start, g.gap_end, name, -1, color)
    end
    reaper.UpdateTimeline()
    regions_active = true
    return #gaps
end

-- ============================================================================
-- Separazione Neutra degli Spazi (Fattore 1.0x - Nessuna Modifica ai Tempi)
-- ============================================================================
local function SplitAllPausesNeutral(track)
    if not track then return 0 end
    local gaps = GetAllGapsOnTrack(track)
    local waveform_silences = {}
    for _, g in ipairs(gaps) do
        if g.is_waveform_silence then
            table.insert(waveform_silences, g)
        end
    end
    if #waveform_silences == 0 then return 0 end

    reaper.PreventUIRefresh(1)
    reaper.Undo_BeginBlock()

    local fade_len = 0.003
    local count_split = 0

    -- Taglio neutro al centro esatto del silenzio: ZERO campioni audio eliminati (0.000% perdite)
    -- Ogni parola conserva il 100% del proprio room tone naturale intatto!
    for i = #waveform_silences, 1, -1 do
        local g = waveform_silences[i]
        local dur = g.gap_end - g.gap_start
        if dur >= 0.080 and g.item and reaper.ValidatePtr2(0, g.item, "MediaItem*") then
            local mid_cut = g.gap_start + (dur * 0.5)
            local it_pos = reaper.GetMediaItemInfo_Value(g.item, "D_POSITION")
            local it_len = reaper.GetMediaItemInfo_Value(g.item, "D_LENGTH")
            if mid_cut > (it_pos + 0.025) and mid_cut < (it_pos + it_len - 0.025) then
                local split_after = reaper.SplitMediaItem(g.item, mid_cut)
                if split_after and reaper.ValidatePtr2(0, split_after, "MediaItem*") then
                    reaper.SetMediaItemInfo_Value(split_after, "D_FADEINLEN", fade_len)
                    reaper.SetMediaItemInfo_Value(split_after, "C_FADEINSHAPE", 3)
                    count_split = count_split + 1
                end
                if g.item and reaper.ValidatePtr2(0, g.item, "MediaItem*") then
                    reaper.SetMediaItemInfo_Value(g.item, "D_FADEOUTLEN", fade_len)
                    reaper.SetMediaItemInfo_Value(g.item, "C_FADEOUTSHAPE", 3)
                end
            end
        end
    end

    reaper.Undo_EndBlock("Separa Spazi Audio (Neutro 1.0x)", -1)
    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
    RefreshGapRazorEdits(track)
    return count_split
end

-- ============================================================================
-- Regolazione Gap e Ripple Edit
-- ============================================================================
-- Sposta di delta secondi gli item che iniziano da from_pos in poi, sulla traccia della
-- pausa oppure (ripple su tutte) su ogni traccia del progetto.
local function MoveItemsFrom(track, from_pos, delta, all_tracks)
    local first, last = 0, 0
    if all_tracks then last = reaper.CountTracks(0) - 1 end
    for t = first, last do
        local tr = all_tracks and reaper.GetTrack(0, t) or track
        local items_to_move = {}
        for i = 0, reaper.CountTrackMediaItems(tr) - 1 do
            local it = reaper.GetTrackMediaItem(tr, i)
            local cur_p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
            if cur_p >= (from_pos - 0.002) then
                table.insert(items_to_move, { it = it, pos = cur_p })
            end
        end
        for _, entry in ipairs(items_to_move) do
            reaper.SetMediaItemPosition(entry.it, entry.pos + delta, false)
        end
    end
end

local function ApplyGapAdjustment(gap, delta_sec, ripple_all_tracks)
    if not gap or not gap.track or delta_sec == 0 then return false end

    local new_gap = math.max(0.005, gap.duration + delta_sec)
    local actual_delta = new_gap - gap.duration
    if math.abs(actual_delta) < 0.0002 then return false end

    local track = gap.track
    reaper.PreventUIRefresh(1)

    if gap.is_waveform_silence then
        -- Il silenzio si trova dentro un blocco continuo: esegui il taglio al volo
        if not gap.item or not reaper.ValidatePtr2(0, gap.item, "MediaItem*") then
            reaper.PreventUIRefresh(-1)
            return false
        end

        local p_start = gap.gap_start
        local p_end = gap.gap_end
        local it_pos = reaper.GetMediaItemInfo_Value(gap.item, "D_POSITION")
        local it_len = reaper.GetMediaItemInfo_Value(gap.item, "D_LENGTH")
        local it_end = it_pos + it_len

        -- Verifichiamo che i punti di taglio siano rigorosamente all'interno dell'item
        if p_start <= (it_pos + 0.005) or p_end >= (it_end - 0.005) then
            reaper.PreventUIRefresh(-1)
            return false
        end

        local dur = p_end - p_start
        local mid_cut = p_start + (dur * 0.5)
        local fade_len = 0.003

        if actual_delta >= 0 then
            -- ALLARGAMENTO (Il caso d'uso principale): ZERO campioni eliminati!
            -- Taglio al centro esatto del silenzio, mantenendo il 100% del room tone su entrambi i lati
            local split_after = reaper.SplitMediaItem(gap.item, mid_cut)
            if not (split_after and reaper.ValidatePtr2(0, split_after, "MediaItem*")) then
                -- Lo split è fallito: non aggiornare lo stato del gap, l'audio non è stato toccato
                reaper.PreventUIRefresh(-1)
                return false
            end

            MoveItemsFrom(track, mid_cut, actual_delta, ripple_all_tracks)
            reaper.SetMediaItemInfo_Value(split_after, "D_FADEINLEN", fade_len)
            reaper.SetMediaItemInfo_Value(split_after, "C_FADEINSHAPE", 3)

            if gap.item and reaper.ValidatePtr2(0, gap.item, "MediaItem*") then
                reaper.SetMediaItemInfo_Value(gap.item, "D_FADEOUTLEN", fade_len)
                reaper.SetMediaItemInfo_Value(gap.item, "C_FADEOUTSHAPE", 3)
            end

            gap.is_waveform_silence = false
            gap.item_a = gap.item
            gap.item_b = split_after
            gap.duration = new_gap
            gap.gap_end = gap.gap_start + new_gap
        else
            -- ACCORCIAMENTO: asporta SOLO la fetta centrale lasciando almeno 70ms di margine vitale
            local to_remove = math.min(-actual_delta, math.max(0, dur - 0.070))
            if to_remove < 0.005 then
                reaper.PreventUIRefresh(-1)
                return false
            end
            local cut_start = p_start + (dur - to_remove) * 0.5
            local cut_end = cut_start + to_remove

            local split_after = reaper.SplitMediaItem(gap.item, cut_end)
            if not (split_after and reaper.ValidatePtr2(0, split_after, "MediaItem*")) then
                -- Lo split di uscita è fallito: non tagliare nulla e non aggiornare lo stato del gap
                reaper.PreventUIRefresh(-1)
                return false
            end

            local silence_slice = reaper.SplitMediaItem(gap.item, cut_start)
            if not (silence_slice and reaper.ValidatePtr2(0, silence_slice, "MediaItem*")) then
                -- Lo split della fetta da rimuovere è fallito: stato audio già modificato da split_after,
                -- ma nessun campione è stato eliminato, quindi è sicuro annullare l'aggiornamento del gap
                reaper.PreventUIRefresh(-1)
                return false
            end
            reaper.DeleteTrackMediaItem(track, silence_slice)

            MoveItemsFrom(track, cut_end, -to_remove, ripple_all_tracks)
            reaper.SetMediaItemInfo_Value(split_after, "D_FADEINLEN", fade_len)
            reaper.SetMediaItemInfo_Value(split_after, "C_FADEINSHAPE", 3)

            if gap.item and reaper.ValidatePtr2(0, gap.item, "MediaItem*") then
                reaper.SetMediaItemInfo_Value(gap.item, "D_FADEOUTLEN", fade_len)
                reaper.SetMediaItemInfo_Value(gap.item, "C_FADEOUTSHAPE", 3)
            end

            gap.is_waveform_silence = false
            gap.item_a = gap.item
            gap.item_b = split_after
            gap.duration = dur - to_remove
            gap.gap_end = gap.gap_start + gap.duration
        end

        reaper.SelectAllMediaItems(0, false)
        if gap.item_a and reaper.ValidatePtr2(0, gap.item_a, "MediaItem*") then
            reaper.SetMediaItemSelected(gap.item_a, true)
        end
        if gap.item_b and reaper.ValidatePtr2(0, gap.item_b, "MediaItem*") then
            reaper.SetMediaItemSelected(gap.item_b, true)
        end
    else
        -- Spazio fisico già esistente tra item_a e item_b
        if not gap.item_b or not reaper.ValidatePtr2(0, gap.item_b, "MediaItem*") then
            reaper.PreventUIRefresh(-1)
            return false
        end

        local b_start_orig = reaper.GetMediaItemInfo_Value(gap.item_b, "D_POSITION")

        if ripple_all_tracks then
            local num_tracks = reaper.CountTracks(0)
            for t = 0, num_tracks - 1 do
                local tr = reaper.GetTrack(0, t)
                local t_cnt = reaper.CountTrackMediaItems(tr)
                local items_to_move = {}
                for i = 0, t_cnt - 1 do
                    local it = reaper.GetTrackMediaItem(tr, i)
                    if it and reaper.ValidatePtr2(0, it, "MediaItem*") then
                        local cur_p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
                        if cur_p >= (b_start_orig - 0.002) then
                            items_to_move[#items_to_move + 1] = { item = it, pos = cur_p }
                        end
                    end
                end
                for _, entry in ipairs(items_to_move) do
                    if entry.item and reaper.ValidatePtr2(0, entry.item, "MediaItem*") then
                        reaper.SetMediaItemPosition(entry.item, entry.pos + actual_delta, false)
                    end
                end
            end
        else
            local t_cnt = reaper.CountTrackMediaItems(track)
            local items_to_move = {}
            for i = 0, t_cnt - 1 do
                local it = reaper.GetTrackMediaItem(track, i)
                if it and reaper.ValidatePtr2(0, it, "MediaItem*") then
                    local cur_p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
                    if cur_p >= (b_start_orig - 0.002) then
                        items_to_move[#items_to_move + 1] = { item = it, pos = cur_p }
                    end
                end
            end
            for _, entry in ipairs(items_to_move) do
                if entry.item and reaper.ValidatePtr2(0, entry.item, "MediaItem*") then
                    reaper.SetMediaItemPosition(entry.item, entry.pos + actual_delta, false)
                end
            end
        end

        gap.duration = new_gap
        gap.gap_end = gap.gap_start + new_gap
    end

    gap.modified = true -- c'e' qualcosa da registrare nell'Undo

    -- Feedback visivo su REAPER Timeline
    reaper.GetSet_LoopTimeRange(true, false, gap.gap_start, gap.gap_end, false)
    RefreshGapRazorEdits(track)

    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
    return true
end

-- ============================================================================
-- Setup Finestra Grafica HUD Fluttuante (Frameless Topmost)
-- ============================================================================
local win_name = "Speech Pause Elastic Wheel"
local win_w = 780
local win_h_compact = 98
local win_h_expanded = 252
local current_win_h = win_h_compact

local sx = tonumber(reaper.GetExtState("SpeechPauseWheel", "win_x"))
local sy = tonumber(reaper.GetExtState("SpeechPauseWheel", "win_y"))
local init_x = (sx and sx > 30) and sx or 450
local init_y = (sy and sy > 30) and sy or 120

if not reaper.JS_Mouse_GetState then
    reaper.MB(
        "L'estensione 'js_ReaScriptAPI' non risulta installata (o REAPER deve essere riavviato dopo l'installazione).\n\n" ..
        "Senza questa estensione il clic sulla timeline per selezionare/armare una pausa NON funziona: lo strumento resterà silenziosamente inerte al clic.\n\n" ..
        "Installala da Extensions > ReaPack > Browse packages (cerca 'js_ReaScriptAPI').",
        "Speech Pause Wheel: estensione mancante",
        0
    )
end


gfx.init(win_name, win_w, current_win_h, 0, init_x, init_y)

local hwnd_self = reaper.JS_Window_Find and reaper.JS_Window_Find(win_name, true)

local function EnsureWindowStyles(w, h)
    if not hwnd_self then
        hwnd_self = reaper.JS_Window_Find and reaper.JS_Window_Find(win_name, true)
    end
    if hwnd_self then
        -- Rimuove la barra bianca di Windows (WS_CAPTION) per renderla frameless POPUP
        if reaper.JS_Window_SetStyle then
            reaper.JS_Window_SetStyle(hwnd_self, "POPUP")
        elseif reaper.JS_Window_GetLong and reaper.JS_Window_SetLong then
            local style = reaper.JS_Window_GetLong(hwnd_self, "STYLE")
            if style then
                reaper.JS_Window_SetLong(hwnd_self, "STYLE", style & ~0x00CF0000)
            end
        end
        if reaper.BR_Win32_SetWindowPos then
            local HWND_TOPMOST = -1
            local SWP_NOMOVE = 0x0002
            local SWP_NOSIZE = 0x0001
            local SWP_FRAMECHANGED = 0x0020
            reaper.BR_Win32_SetWindowPos(hwnd_self, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED)
        end
        if reaper.JS_Window_SetPosition then
            local ok, cl, ct = reaper.JS_Window_GetRect(hwnd_self)
            local px = ok and cl or init_x
            local py = ok and ct or init_y
            reaper.JS_Window_SetPosition(hwnd_self, px, py, w or win_w, h or current_win_h)
        end
    end
end

EnsureWindowStyles(win_w, current_win_h)

local hwnd_main = reaper.GetMainHwnd()
local hwnd_arrange = reaper.JS_Window_FindChildByID and reaper.JS_Window_FindChildByID(hwnd_main, 1000)

-- Imposta il cursore/playhead al minimo spessore (1 pixel hairline)
if reaper.SNM_SetIntConfigVar then
    reaper.SNM_SetIntConfigVar("playcursormode", 1)
end

local is_armed = false
local active_gap = nil
local intercept_active = false
local ripple_all = false
local prev_mouse_l = 0
local prev_mouse_gfx = 0   -- stato precedente del clic DENTRO il pannello
local panel_clicked = false -- clic nel pannello in questo giro
local last_wheel_time = 0
local last_status_text = "Pronto: seleziona una pausa cliccando sulla timeline o usa [ ◀ Prec ] / [ Succ ▶ ]"
local active_tooltip = nil
local frame_count = 0

local is_dragging_win = false
local drag_mouse_start_x = 0
local drag_mouse_start_y = 0
local drag_win_start_x = 0
local drag_win_start_y = 0

local BUTTON_TOOLTIPS = {
    prev = {
        title = "Pulsante [ ◀ Prec ] (Pausa Precedente)",
        badge = "NAVIGAZIONE",
        sections = {
            { tag = "COS'È:", text = "Seleziona e centra la pausa o lo spazio audio precedente sulla traccia." },
            { tag = "COME FUNZIONA:", text = "Centra l'Arrange View lasciando l'interno dello spazio libero da linee. Scorciatoia: tasto 'A' o 'P'." }
        }
    },
    next = {
        title = "Pulsante [ Succ ▶ ] (Pausa Successiva)",
        badge = "NAVIGAZIONE",
        sections = {
            { tag = "COS'È:", text = "Seleziona e centra la pausa o lo spazio audio successivo sulla traccia." },
            { tag = "COME FUNZIONA:", text = "Salta al prossimo silenzio per revisionare il parlato con la rotellina. Scorciatoia: tasto 'D' o 'N'." }
        }
    },
    minus15 = {
        title = "Pulsante [ -15ms ] (Riduci Spazio)",
        badge = "MICRO-EDIT",
        sections = {
            { tag = "COS'È:", text = "Accorcia lo spazio attualmente selezionato di 15 millisecondi esatti." },
            { tag = "COME FUNZIONA:", text = "Avvicina l'audio con Ripple Edit. Equivalente a 1 scatto indietro di rotellina o al tasto 'S'." }
        }
    },
    plus15 = {
        title = "Pulsante [ +15ms ] (Allarga Spazio)",
        badge = "MICRO-EDIT",
        sections = {
            { tag = "COS'È:", text = "Espande lo spazio attualmente selezionato di 15 millisecondi esatti." },
            { tag = "COME FUNZIONA:", text = "Allontana l'audio con Ripple Edit. Equivalente a 1 scatto in avanti di rotellina o al tasto 'W'." }
        }
    },
    lock = {
        title = "Pulsante [ 🔒 BLOCCA / ATTIVA ]",
        badge = "SICUREZZA & UNDO",
        sections = {
            { tag = "COS'È:", text = "Blocca e conferma la regolazione dello spazio, registrando l'Undo in REAPER." },
            { tag = "COME FUNZIONA:", text = "Rilascia la rotellina e deseleziona lo spazio. Puoi bloccare anche con un clic o con 'Spazio'." }
        }
    },
    ripple = {
        title = "Pulsante [ Modalità Ripple Edit ]",
        badge = "TRACCE",
        sections = {
            { tag = "COS'È:", text = "Alterna lo spostamento degli item tra '1 Traccia' o 'Tutte le Tracce'." },
            { tag = "COME FUNZIONA:", text = "In '1 Traccia' muove solo la traccia attiva. In 'Tutte le Tracce' preserva l'allineamento dell'intero progetto." }
        }
    },
    regions = {
        title = "Pulsante [ 🏷️ Regioni Timeline ]",
        badge = "VISUALIZZAZIONE",
        sections = {
            { tag = "COS'È:", text = "Mostra o nasconde banner azzurri con la durata in ms sul righello superiore della timeline." },
            { tag = "COME FUNZIONA:", text = "Mostra all'istante tutte le pause e gli spazi lungo tutto il brano per vederli e cliccarli subito." }
        }
    },
    split = {
        title = "Pulsante [ ✂️ Separa 1.0x (Neutro) ]",
        badge = "STRUTTURA",
        sections = {
            { tag = "COS'È:", text = "Taglia e separa fisicamente gli spazi lasciando la durata originale inalterata (1.0x)." },
            { tag = "COME FUNZIONA:", text = "Converte una traccia continua in item separati con micro-fade anti-click (0% modifiche ai tempi)." }
        }
    }
}

local function ToggleTooltip(tip_id)
    if active_tooltip == tip_id then
        active_tooltip = nil
    else
        active_tooltip = tip_id
    end

    local target_h = active_tooltip and win_h_expanded or win_h_compact
    if target_h ~= current_win_h then
        current_win_h = target_h
        if hwnd_self and reaper.JS_Window_GetRect and reaper.JS_Window_SetPosition then
            local ok, l, t, r, b = reaper.JS_Window_GetRect(hwnd_self)
            if ok then
                reaper.JS_Window_SetPosition(hwnd_self, l, t, win_w, current_win_h)
            end
        end
        gfx.init(win_name, win_w, current_win_h)
        EnsureWindowStyles(win_w, current_win_h)
    end
end

local function DrawExplanationPanel(tip, panel_x, panel_y, panel_w, panel_h)
    if not tip then return end

    -- Ombra morbida
    gfx.r, gfx.g, gfx.b, gfx.a = 0.04, 0.04, 0.06, 0.70
    draw_round_rect(panel_x - 2, panel_y - 2, panel_w + 4, panel_h + 4, 8, true)

    -- Sfondo scuro elegante
    gfx.r, gfx.g, gfx.b, gfx.a = 0.09, 0.10, 0.13, 0.98
    draw_round_rect(panel_x, panel_y, panel_w, panel_h, 7, true)

    -- Bordo ciano brillante
    gfx.r, gfx.g, gfx.b, gfx.a = 0.32, 0.72, 1.0, 0.90
    draw_round_rect(panel_x, panel_y, panel_w, panel_h, 7, false)

    local pad = 12
    local cy = panel_y + 8

    -- Titolo
    gfx.setfont(1, "Arial", 14, 98)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    gfx.x = panel_x + pad
    gfx.y = cy
    gfx.drawstr(tip.title)

    -- Badge
    if tip.badge then
        gfx.setfont(2, "Arial", 11, 98)
        local bw, bh = gfx.measurestr(tip.badge)
        local bx = panel_x + panel_w - bw - 92
        local by = cy - 1
        gfx.r, gfx.g, gfx.b = 0.16, 0.32, 0.48
        draw_round_rect(bx - 6, by - 2, bw + 12, bh + 4, 4, true)
        gfx.r, gfx.g, gfx.b = 0.40, 0.80, 1.0
        draw_round_rect(bx - 6, by - 2, bw + 12, bh + 4, 4, false)
        gfx.r, gfx.g, gfx.b = 0.85, 0.95, 1.0
        gfx.x = bx
        gfx.y = by
        gfx.drawstr(tip.badge)
    end

    -- Tasto [ ✕ Chiudi ]
    local close_w = 64
    local close_h = 20
    local close_x = panel_x + panel_w - close_w - pad
    local close_y = cy - 2
    local on_close = (gfx.mouse_x >= close_x and gfx.mouse_x <= close_x + close_w and gfx.mouse_y >= close_y and gfx.mouse_y <= close_y + close_h)
    gfx.r, gfx.g, gfx.b = on_close and 0.48 or 0.22, on_close and 0.22 or 0.24, on_close and 0.22 or 0.26
    draw_round_rect(close_x, close_y, close_w, close_h, 4, true)
    gfx.r, gfx.g, gfx.b = on_close and 0.95 or 0.50, on_close and 0.40 or 0.40, on_close and 0.40 or 0.45
    draw_round_rect(close_x, close_y, close_w, close_h, 4, false)
    gfx.setfont(2, "Arial", 11, 98)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local c_txt = "✕ Chiudi"
    local cw, ch = gfx.measurestr(c_txt)
    gfx.x = close_x + (close_w - cw) / 2
    gfx.y = close_y + (close_h - ch) / 2
    gfx.drawstr(c_txt)
    if on_close and panel_clicked then
        ToggleTooltip(nil)
        return
    end

    -- Linea orizzontale separatore
    cy = cy + 24
    gfx.r, gfx.g, gfx.b = 0.24, 0.28, 0.36
    gfx.line(panel_x + pad, cy, panel_x + panel_w - pad, cy)
    cy = cy + 8

    -- Sezioni di testo
    for _, sec in ipairs(tip.sections) do
        gfx.setfont(1, "Arial", 14, 98)
        if sec.tag:find("COS") then
            gfx.r, gfx.g, gfx.b = 1.0, 0.85, 0.35 -- Oro
        else
            gfx.r, gfx.g, gfx.b = 0.35, 0.88, 1.0 -- Ciano
        end
        gfx.x = panel_x + pad
        gfx.y = cy
        gfx.drawstr(sec.tag)

        local tw = gfx.measurestr(sec.tag)
        gfx.setfont(4, "Arial", 14, 0)
        gfx.r, gfx.g, gfx.b = 0.90, 0.93, 0.96
        gfx.x = panel_x + pad + tw + 8
        gfx.y = cy
        gfx.drawstr(sec.text)

        cy = cy + 24
    end
end

-- Registra nell'Undo le modifiche fatte alla pausa attiva. Va chiamata ogni volta che si
-- lascia una pausa (blocco, passaggio a un'altra, chiusura del pannello), altrimenti
-- Ctrl+Z non puo' annullarle.
local function RecordUndo()
    if not (active_gap and active_gap.modified) then return end
    active_gap.modified = nil
    local diff = math.floor(active_gap.duration * 1000 + 0.5) - math.floor(active_gap.orig_duration * 1000 + 0.5)
    reaper.Undo_OnStateChangeEx2(0, "Speech Pause Elastic Wheel: " .. (diff >= 0 and "+" .. diff or tostring(diff)) .. " ms", -1, -1)
end

-- Niente JS_WindowMessage_ReleaseAll: libera le intercettazioni di TUTTI gli script
-- (per esempio doppio clic e tasto destro di Tures55 Voice), non solo le nostre.
local function DisarmGap()
    if intercept_active and hwnd_arrange and reaper.JS_WindowMessage_Release then
        reaper.JS_WindowMessage_Release(hwnd_arrange, "WM_MOUSEWHEEL")
        intercept_active = false
    end

    if active_gap then
        local final_ms = math.floor(active_gap.duration * 1000 + 0.5)
        local orig_ms = math.floor(active_gap.orig_duration * 1000 + 0.5)
        local diff = final_ms - orig_ms
        local diff_str = (diff >= 0 and "+" .. diff or tostring(diff)) .. " ms"
        last_status_text = string.format("🔒 Pausa Bloccata: %d ms (%s). Modifica registrata!", final_ms, diff_str)
        RecordUndo()
    end

    reaper.GetSet_LoopTimeRange(true, false, 0, 0, false)
    reaper.SelectAllMediaItems(0, false)
    reaper.UpdateArrange()

    is_armed = false
    active_gap = nil
end

local function ArmGap(gap)
    if not gap then return end
    is_armed = true
    active_gap = gap

    local dur_ms = math.floor(gap.duration * 1000 + 0.5)

    -- A. Imposta il cursore/playhead al minimo spessore possibile (1 pixel)
    if reaper.SNM_SetIntConfigVar then
        reaper.SNM_SetIntConfigVar("playcursormode", 1)
    end

    -- B. Time Selection esattamente sullo spazio (evidenzia l'area in modo pulito)
    reaper.GetSet_LoopTimeRange(true, false, gap.gap_start, gap.gap_end, false)

    -- C. Non posizionare la linea del cursore dentro lo spazio ristretto:
    -- Spostiamo il cursore appena prima della pausa (sul bordo dell'item precedente)
    reaper.SetEditCurPos(math.max(0, gap.gap_start - 0.005), false, false)

    -- D. Evidenzia gli item
    reaper.SelectAllMediaItems(0, false)
    if gap.is_waveform_silence then
        if gap.item and reaper.ValidatePtr2(0, gap.item, "MediaItem*") then
            reaper.SetMediaItemSelected(gap.item, true)
        end
    else
        if gap.item_a and reaper.ValidatePtr2(0, gap.item_a, "MediaItem*") then
            reaper.SetMediaItemSelected(gap.item_a, true)
        end
        if gap.item_b and reaper.ValidatePtr2(0, gap.item_b, "MediaItem*") then
            reaper.SetMediaItemSelected(gap.item_b, true)
        end
    end
    reaper.UpdateArrange()

    -- E. Tooltip al mouse (Zoom nativo della timeline SEMPRE libero)
    if reaper.TrackCtl_SetToolTip then
        local tip = string.format("🟢 PAUSA: %d ms\n[Tasti [-15ms]/[+15ms], Frecce ↓/↑, o rotellina sul pannello]\n(Zoom timeline REAPER nativo al 100%%)", dur_ms)
        local mx, my = reaper.GetMousePosition()
        reaper.TrackCtl_SetToolTip(tip, mx + 15, my + 15, true)
    end

    last_status_text = string.format("🟢 SPAZIO: %d ms | Regola con [-15ms]/[+15ms], Frecce ↓/↑ o rotellina sul pannello", dur_ms)
end

local function NavigateGap(direction)
    local tr = (active_gap and active_gap.track) or reaper.GetSelectedTrack(0, 0)
    if not tr then
        local num_tr = reaper.CountTracks(0)
        for t = 0, num_tr - 1 do
            local cand = reaper.GetTrack(0, t)
            if reaper.CountTrackMediaItems(cand) > 0 then tr = cand break end
        end
    end
    if not tr then
        last_status_text = "Nessuna traccia audio rilevata."
        return
    end

    local gaps = GetAllGapsOnTrack(tr)
    if #gaps == 0 then
        last_status_text = "Nessuna pausa trovata su questa traccia sotto la soglia di silenzio."
        return
    end

    local target_idx = 1
    if active_gap then
        local cur_idx = nil
        for i, g in ipairs(gaps) do
            if math.abs(g.gap_start - active_gap.gap_start) < 0.050 then
                cur_idx = i
                break
            end
        end
        if cur_idx then
            target_idx = cur_idx + direction
        elseif direction < 0 then
            -- La pausa appena regolata cambia inizio (o non e' piu' un vuoto): non si
            -- ritrova nell'elenco, quindi si riparte dalla sua posizione, non dalla prima.
            target_idx = 0
            for i, g in ipairs(gaps) do
                if g.gap_end <= active_gap.gap_start + 0.001 then target_idx = i end
            end
        else
            target_idx = #gaps + 1
            for i, g in ipairs(gaps) do
                if g.gap_start >= active_gap.gap_end - 0.001 then target_idx = i break end
            end
        end
        if target_idx < 1 then target_idx = #gaps end
        if target_idx > #gaps then target_idx = 1 end
    else
        local cur_pos = reaper.GetCursorPosition()
        local best_dist = 999999
        for i, g in ipairs(gaps) do
            local mid = (g.gap_start + g.gap_end) / 2
            local dist = math.abs(cur_pos - mid)
            if dist < best_dist then
                best_dist = dist
                target_idx = i
            end
        end
    end

    local target_gap = gaps[target_idx]
    if target_gap then
        RecordUndo()
        ArmGap(target_gap)
        -- Centra la vista sull'Arrange View senza posizionare il cursore dentro lo spazio
        if reaper.GetSet_ArrangeView2 then
            local start_time, end_time = reaper.GetSet_ArrangeView2(0, false, 0, 0, 0, 0)
            local view_len = end_time - start_time
            local mid = (target_gap.gap_start + target_gap.gap_end) / 2
            local new_start = math.max(0, mid - view_len / 2)
            local new_end = new_start + view_len
            reaper.GetSet_ArrangeView2(0, true, 0, 0, new_start, new_end)
        else
            reaper.SetEditCurPos(math.max(0, target_gap.gap_start - 0.005), true, false)
        end
        local dur_ms = math.floor(target_gap.duration * 1000 + 0.5)
        last_status_text = string.format("🟢 Pausa %d di %d: %d ms | Gira la rotellina!", target_idx, #gaps, dur_ms)
    end
end

local function cleanup()
    RecordUndo()
    ClearRazorEdits(razor_track)
    razor_track = nil
    if intercept_active and hwnd_arrange and reaper.JS_WindowMessage_Release then
        reaper.JS_WindowMessage_Release(hwnd_arrange, "WM_MOUSEWHEEL")
        intercept_active = false
    end
    if is_armed then
        reaper.GetSet_LoopTimeRange(true, false, 0, 0, false)
        reaper.SelectAllMediaItems(0, false)
        reaper.UpdateArrange()
        is_armed = false -- cleanup passa due volte (chiusura e atexit)
        active_gap = nil
    end
    local cur_x, cur_y = gfx.clienttoscreen(0, 0)
    if cur_x and cur_y and cur_x > 30 and cur_y > 30 then
        reaper.SetExtState("SpeechPauseWheel", "win_x", tostring(math.floor(cur_x)), true)
        reaper.SetExtState("SpeechPauseWheel", "win_y", tostring(math.floor(cur_y)), true)
    end
    gfx.quit()
end

reaper.atexit(cleanup)

-- ============================================================================
-- Main Loop Interattivo
-- ============================================================================
local function main_loop()
    local char = gfx.getchar()
    if char < 0 or char == 27 then -- Finestra chiusa o Escape
        cleanup()
        return
    end

    -- La traccia della pausa attiva puo' essere stata eliminata: si lascia la pausa
    if active_gap and not reaper.ValidatePtr2(0, active_gap.track, "MediaTrack*") then
        is_armed, active_gap = false, nil
    end

    -- Evidenzia sempre gli spazi della traccia attiva (Razor Edit native, nessun click richiesto)
    local desired_razor_track = (active_gap and active_gap.track) or reaper.GetSelectedTrack(0, 0)
    if desired_razor_track ~= razor_track then
        RefreshGapRazorEdits(desired_razor_track)
    end

    -- Scorciatoie da tastiera
    if char == 1818584692 or char == string.byte("a") or char == string.byte("A") or char == string.byte("p") then
        NavigateGap(-1)
    elseif char == 1919379572 or char == string.byte("d") or char == string.byte("D") or char == string.byte("n") then
        NavigateGap(1)
    elseif char == 30064 or char == string.byte("w") or char == string.byte("W") then
        if is_armed and active_gap then ApplyGapAdjustment(active_gap, 0.015, ripple_all) end
    elseif char == 1685026670 or char == string.byte("s") or char == string.byte("S") then
        if is_armed and active_gap then ApplyGapAdjustment(active_gap, -0.015, ripple_all) end
    elseif char == 32 or char == 13 then
        if is_armed then DisarmGap() else NavigateGap(0) end
    end

    local mouse_down_gfx = (gfx.mouse_cap & 1) == 1
    local clicked_gfx = (mouse_down_gfx and prev_mouse_gfx == 0)
    prev_mouse_gfx = mouse_down_gfx and 1 or 0
    panel_clicked = clicked_gfx
    local mouse_wheel_gfx = gfx.mouse_wheel
    gfx.mouse_wheel = 0

    local is_over_gfx = (gfx.mouse_x >= 0 and gfx.mouse_x <= gfx.w and gfx.mouse_y >= 0 and gfx.mouse_y <= gfx.h)

    -- 1. Rilevamento Clic Esterno sulla Timeline di REAPER
    local global_mouse_l = reaper.JS_Mouse_GetState and (reaper.JS_Mouse_GetState(1) & 1) or 0
    local clicked_global = (global_mouse_l == 1 and prev_mouse_l == 0)
    prev_mouse_l = global_mouse_l

    if clicked_global and not is_over_gfx then
        local in_arrange = false
        if reaper.BR_GetMouseCursorContext then
            local ctx = reaper.BR_GetMouseCursorContext()
            if ctx == "arrange" or ctx == "ruler" then
                in_arrange = true
            end
        end

        if not in_arrange and hwnd_arrange and reaper.JS_Window_GetRect then
            local mx, my = reaper.GetMousePosition()
            local ok, al, at, ar, ab = reaper.JS_Window_GetRect(hwnd_arrange)
            if ok and mx >= al and mx <= ar and my >= at and my <= ab then
                in_arrange = true
            end
        end

        if in_arrange then
            local m_pos = reaper.BR_GetMouseCursorContext_Position and reaper.BR_GetMouseCursorContext_Position()
            if not m_pos or m_pos < 0 then
                m_pos = reaper.GetCursorPosition()
            end
            local m_track = reaper.BR_GetMouseCursorContext_Track and reaper.BR_GetMouseCursorContext_Track()

            if is_armed then
                -- Se una pausa era già attiva, qualsiasi clic (su parole, tracce vuote o timeline) deseleziona e blocca!
                local next_gap = FindBestGap(m_pos, m_track)
                local old_start = active_gap and active_gap.gap_start
                DisarmGap()
                -- Se ha cliccato DIRETTAMENTE dentro un'altra pausa valida, attiva direttamente quella nuova
                if next_gap and (not old_start or math.abs(next_gap.gap_start - old_start) > 0.040) then
                    ArmGap(next_gap)
                end
            else
                -- Si attiva UNICAMENTE se il clic cade rigorosamente dentro uno spazio/pausa della traccia cliccata
                local gap = FindBestGap(m_pos, m_track)
                if gap then
                    ArmGap(gap)
                end
            end
        end
    end

    -- 2. Regolazione Spazio tramite Rotellina del Mouse:
    -- La rotellina sulla timeline di REAPER è libera al 100% per lo ZOOM nativo.
    -- La rotellina regola la pausa SOLO ed esclusivamente quando il mouse è sopra il pannello HUD (gfx.mouse_wheel),
    -- oppure tramite i pulsanti [-15ms]/[+15ms] o le frecce da tastiera.
    local wheel_delta_steps = 0
    if mouse_wheel_gfx ~= 0 then
        wheel_delta_steps = wheel_delta_steps + (mouse_wheel_gfx > 0 and 1 or -1)
    end

    if is_armed and active_gap and wheel_delta_steps ~= 0 then
        local mouse_state = reaper.JS_Mouse_GetState and reaper.JS_Mouse_GetState(12) or 0
        local step_val = 0.015
        if (mouse_state & 4) == 4 or (gfx.mouse_cap & 4) == 4 then
            step_val = 0.005 -- Fine micro-edit con Ctrl (5ms)
        elseif (mouse_state & 8) == 8 or (gfx.mouse_cap & 8) == 8 then
            step_val = 0.050 -- Macro adjust con Shift (50ms)
        end

        local step_sec = wheel_delta_steps * step_val
        ApplyGapAdjustment(active_gap, step_sec, ripple_all)
        local cur_ms = math.floor(active_gap.duration * 1000 + 0.5)
        local diff = cur_ms - math.floor(active_gap.orig_duration * 1000 + 0.5)
        local diff_str = (diff >= 0 and "+" .. diff or tostring(diff)) .. " ms"
        last_status_text = string.format("🟢 PAUSA REGOLATA: %d ms (%s) | 2° Clic per bloccare", cur_ms, diff_str)
    end

    frame_count = frame_count + 1
    if frame_count <= 5 then
        EnsureWindowStyles(win_w, current_win_h)
    end

    -- Supporto drag frameless da barra superiore
    local is_on_close_btn = (gfx.mouse_x >= gfx.w - 32 and gfx.mouse_x <= gfx.w - 8 and gfx.mouse_y >= 4 and gfx.mouse_y <= 26)
    local is_header_drag_area = (gfx.mouse_y >= 0 and gfx.mouse_y <= 28 and gfx.mouse_x >= 0 and not is_on_close_btn)

    if clicked_gfx and is_header_drag_area then
        is_dragging_win = true
        local mx, my = reaper.GetMousePosition()
        drag_mouse_start_x = mx
        drag_mouse_start_y = my
        if hwnd_self and reaper.JS_Window_GetRect then
            local ok, l, t, r, b = reaper.JS_Window_GetRect(hwnd_self)
            if ok then
                drag_win_start_x = l
                drag_win_start_y = t
            end
        end
    end

    if is_dragging_win then
        if (gfx.mouse_cap & 1) == 1 then
            local mx, my = reaper.GetMousePosition()
            local nx = drag_win_start_x + (mx - drag_mouse_start_x)
            local ny = drag_win_start_y + (my - drag_mouse_start_y)
            if hwnd_self and reaper.JS_Window_SetPosition then
                reaper.JS_Window_SetPosition(hwnd_self, nx, ny, win_w, current_win_h)
            end
        else
            is_dragging_win = false
            local cur_x, cur_y = gfx.clienttoscreen(0, 0)
            if cur_x and cur_y and cur_x > 30 and cur_y > 30 then
                reaper.SetExtState("SpeechPauseWheel", "win_x", tostring(math.floor(cur_x)), true)
                reaper.SetExtState("SpeechPauseWheel", "win_y", tostring(math.floor(cur_y)), true)
            end
        end
    end

    -- ========================================================================
    -- Rendering Grafico HUD
    -- ========================================================================
    gfx.r, gfx.g, gfx.b, gfx.a = 0.11, 0.12, 0.15, 1.0
    gfx.rect(0, 0, gfx.w, gfx.h, 1)

    -- Bordo esterno dinamico
    if is_armed then
        gfx.r, gfx.g, gfx.b = 0.25, 1.0, 0.55
    else
        gfx.r, gfx.g, gfx.b = 0.20, 0.65, 1.0
    end
    draw_round_rect(1, 1, gfx.w - 2, gfx.h - 2, 7, false)
    draw_round_rect(2, 2, gfx.w - 4, gfx.h - 4, 6, false)

    -- 1. Titolo in Alto a Sinistra (lasciato com'era)
    gfx.setfont(1, "Arial", 14, 98)
    if is_armed then
        gfx.r, gfx.g, gfx.b = 0.30, 1.0, 0.60
    else
        gfx.r, gfx.g, gfx.b = 0.40, 0.85, 1.0
    end
    local title = is_armed and "● ELASTIC WHEEL: SPAZIO SELEZIONATO COME OGGETTO" or "○ ELASTIC WHEEL: MICRO-EDITING TIMELINE"
    gfx.x = 12
    gfx.y = 7
    gfx.drawstr(title)

    -- Badge valore pausa (se armato)
    if is_armed and active_gap then
        local dur_ms = math.floor(active_gap.duration * 1000 + 0.5)
        local orig_ms = math.floor(active_gap.orig_duration * 1000 + 0.5)
        local diff = dur_ms - orig_ms
        local diff_str = (diff >= 0 and "+" .. diff or tostring(diff)) .. " ms"
        local val_str = string.format("%d ms (%s)", dur_ms, diff_str)
        gfx.setfont(2, "Arial", 13, 98)
        local vw, vh = gfx.measurestr(val_str)
        local bx = gfx.w - vw - 46
        local by = 5
        gfx.r, gfx.g, gfx.b = 0.10, 0.35, 0.20
        draw_round_rect(bx - 6, by - 1, vw + 12, vh + 2, 4, true)
        gfx.r, gfx.g, gfx.b = 0.30, 1.0, 0.60
        draw_round_rect(bx - 6, by - 1, vw + 12, vh + 2, 4, false)
        gfx.x = bx
        gfx.y = by
        gfx.drawstr(val_str)
    end

    -- Pulsante [ ✕ ] Chiusura Finestra Integrato (sostituisce la barra bianca di Windows)
    local close_win_x = gfx.w - 28
    local close_win_y = 5
    local close_win_w = 20
    local close_win_h = 20
    local on_close_win = (gfx.mouse_x >= close_win_x and gfx.mouse_x <= close_win_x + close_win_w and gfx.mouse_y >= close_win_y and gfx.mouse_y <= close_win_y + close_win_h)

    if on_close_win then
        gfx.r, gfx.g, gfx.b = 0.85, 0.22, 0.22
        draw_round_rect(close_win_x, close_win_y, close_win_w, close_win_h, 4, true)
        gfx.r, gfx.g, gfx.b = 1.0, 0.65, 0.65
        draw_round_rect(close_win_x, close_win_y, close_win_w, close_win_h, 4, false)
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    else
        gfx.r, gfx.g, gfx.b = 0.22, 0.24, 0.28
        draw_round_rect(close_win_x, close_win_y, close_win_w, close_win_h, 4, true)
        gfx.r, gfx.g, gfx.b = 0.38, 0.44, 0.52
        draw_round_rect(close_win_x, close_win_y, close_win_w, close_win_h, 4, false)
        gfx.r, gfx.g, gfx.b = 0.75, 0.80, 0.88
    end

    gfx.setfont(2, "Arial", 12, 98)
    local cxw, cxh = gfx.measurestr("✕")
    gfx.x = close_win_x + (close_win_w - cxw) / 2
    gfx.y = close_win_y + (close_win_h - cxh) / 2
    gfx.drawstr("✕")

    if on_close_win and clicked_gfx then
        cleanup()
        return
    end

    -- Linea divisoria orizzontale
    gfx.r, gfx.g, gfx.b = 0.22, 0.26, 0.34
    gfx.line(8, 29, gfx.w - 8, 29)

    -- 2. Linea di Informazioni e Stato (Unica Riga, Stessa Altezza, Font Unificato)
    local info_y = 35

    if is_armed and active_gap then
        local dur_ms = math.floor(active_gap.duration * 1000 + 0.5)
        local orig_ms = math.floor(active_gap.orig_duration * 1000 + 0.5)
        local diff = dur_ms - orig_ms
        local diff_str = (diff >= 0 and "+" .. diff or tostring(diff)) .. " ms"

        gfx.setfont(1, "Arial", 14, 98)
        local txt_label = "Pausa: "
        local w_label = gfx.measurestr(txt_label)

        local txt_val = string.format("%d ms (%s)", dur_ms, diff_str)
        local w_val = gfx.measurestr(txt_val)

        gfx.setfont(4, "Arial", 14, 0)
        local txt_hint = "  •  Gira la rotellina (1 scatto = ±15ms)  •  Clicca per confermare"
        local w_hint = gfx.measurestr(txt_hint)

        local total_w = w_label + w_val + w_hint
        local start_x = math.max(12, (gfx.w - total_w) / 2)

        -- Scrittura bianca
        gfx.setfont(1, "Arial", 14, 98)
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        gfx.x = start_x; gfx.y = info_y; gfx.drawstr(txt_label)

        -- Valore oro/giallo brillante
        gfx.r, gfx.g, gfx.b = 1.0, 0.88, 0.35
        gfx.x = start_x + w_label; gfx.y = info_y; gfx.drawstr(txt_val)

        -- Scrittura grigiolina elegante
        gfx.setfont(4, "Arial", 14, 0)
        gfx.r, gfx.g, gfx.b = 0.72, 0.78, 0.86
        gfx.x = start_x + w_label + w_val; gfx.y = info_y; gfx.drawstr(txt_hint)
    else
        gfx.setfont(1, "Arial", 14, 98)
        local txt_label = "Pronto: "
        local w_label = gfx.measurestr(txt_label)

        gfx.setfont(4, "Arial", 14, 0)
        local txt_hint = "Clicca su uno spazio nella timeline o usa i tasti [ ◀ Prec ] / [ Succ ▶ ]"
        local w_hint = gfx.measurestr(txt_hint)

        local total_w = w_label + w_hint
        local start_x = math.max(12, (gfx.w - total_w) / 2)

        -- Scrittura bianca
        gfx.setfont(1, "Arial", 14, 98)
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        gfx.x = start_x; gfx.y = info_y; gfx.drawstr(txt_label)

        -- Scrittura grigiolina elegante
        gfx.setfont(4, "Arial", 14, 0)
        gfx.r, gfx.g, gfx.b = 0.72, 0.78, 0.86
        gfx.x = start_x + w_label; gfx.y = info_y; gfx.drawstr(txt_hint)
    end

    -- 3. Pulsanti Sottili con Rispetto Tasto [?] di Spiegazione
    local btn_y = 62
    local b_h = 26
    local q_w = 18

    local btn_groups = {
        { id = "prev", text = "◀ Prec", w = 62, on_click = function() NavigateGap(-1) end },
        { id = "next", text = "Succ ▶", w = 62, on_click = function() NavigateGap(1) end },
        { id = "minus15", text = "-15ms", w = 50, on_click = function() if is_armed and active_gap then ApplyGapAdjustment(active_gap, -0.015, ripple_all) end end },
        { id = "plus15", text = "+15ms", w = 50, on_click = function() if is_armed and active_gap then ApplyGapAdjustment(active_gap, 0.015, ripple_all) end end },
        { id = "lock", text = is_armed and "🔒 BLOCCA" or "○ In Attesa", w = 86, is_lock = true, on_click = function() if is_armed then DisarmGap() end end },
        { id = "ripple", text = ripple_all and "All Tracks" or "1 Traccia", w = 88, on_click = function()
            ripple_all = not ripple_all
            last_status_text = ripple_all and "Ripple: Tutte le tracce" or "Ripple: Solo traccia corrente"
        end },
        { id = "regions", text = regions_active and "Nascondi Reg" or "🏷️ Regioni", w = 84, on_click = function()
            local tr = (active_gap and active_gap.track) or reaper.GetSelectedTrack(0, 0)
            if not tr then
                local num_tr = reaper.CountTracks(0)
                for t = 0, num_tr - 1 do
                    local cand = reaper.GetTrack(0, t)
                    if reaper.CountTrackMediaItems(cand) > 0 then tr = cand break end
                end
            end
            if regions_active then
                ClearPauseRegions()
                last_status_text = "Regioni rimosse dalla timeline."
            else
                if tr then
                    local count = CreatePauseRegions(tr)
                    last_status_text = string.format("Create %d regioni visive sulla timeline!", count)
                end
            end
        end },
        { id = "split", text = "✂️ Separa 1.0x", w = 86, on_click = function()
            local tr = (active_gap and active_gap.track) or reaper.GetSelectedTrack(0, 0)
            if not tr then
                local num_tr = reaper.CountTracks(0)
                for t = 0, num_tr - 1 do
                    local cand = reaper.GetTrack(0, t)
                    if reaper.CountTrackMediaItems(cand) > 0 then tr = cand break end
                end
            end
            if tr then
                if is_armed then DisarmGap() end -- il taglio cambia gli item della pausa attiva
                local n_cuts = SplitAllPausesNeutral(tr)
                last_status_text = string.format("Separati %d spazi visivi (1.0x invariato)!", n_cuts)
            end
        end }
    }

    local cur_bx = 9
    for _, btn in ipairs(btn_groups) do
        local on_main = (gfx.mouse_x >= cur_bx and gfx.mouse_x <= cur_bx + btn.w and gfx.mouse_y >= btn_y and gfx.mouse_y <= btn_y + b_h)
        local on_q = (gfx.mouse_x >= cur_bx + btn.w + 2 and gfx.mouse_x <= cur_bx + btn.w + 2 + q_w and gfx.mouse_y >= btn_y and gfx.mouse_y <= btn_y + b_h)
        local is_tip_active = (active_tooltip == btn.id)

        -- Disegna il pulsante d'azione (sottile 26px)
        if btn.is_lock then
            if is_armed then
                gfx.r, gfx.g, gfx.b = on_main and 0.22 or 0.16, on_main and 0.65 or 0.50, on_main and 0.35 or 0.25
            else
                gfx.r, gfx.g, gfx.b = 0.20, 0.22, 0.25
            end
            draw_round_rect(cur_bx, btn_y, btn.w, b_h, 4, true)
            gfx.r, gfx.g, gfx.b = is_armed and 0.40 or 0.35, is_armed and 0.95 or 0.45, is_armed and 0.55 or 0.50
            draw_round_rect(cur_bx, btn_y, btn.w, b_h, 4, false)
        elseif btn.id == "regions" and regions_active then
            gfx.r, gfx.g, gfx.b = on_main and 0.18 or 0.12, on_main and 0.48 or 0.36, on_main and 0.65 or 0.50
            draw_round_rect(cur_bx, btn_y, btn.w, b_h, 4, true)
            gfx.r, gfx.g, gfx.b = 0.40, 0.85, 1.0
            draw_round_rect(cur_bx, btn_y, btn.w, b_h, 4, false)
        else
            gfx.r, gfx.g, gfx.b = on_main and 0.28 or 0.18, on_main and 0.38 or 0.24, on_main and 0.55 or 0.36
            draw_round_rect(cur_bx, btn_y, btn.w, b_h, 4, true)
            gfx.r, gfx.g, gfx.b = on_main and 0.55 or 0.38, on_main and 0.75 or 0.52, on_main and 1.0 or 0.72
            draw_round_rect(cur_bx, btn_y, btn.w, b_h, 4, false)
        end

        gfx.setfont(2, "Arial", 13, 98)
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        local tw, th = gfx.measurestr(btn.text)
        gfx.x = cur_bx + (btn.w - tw) / 2
        gfx.y = btn_y + (b_h - th) / 2
        gfx.drawstr(btn.text)

        if on_main and clicked_gfx then
            btn.on_click()
        end

        -- Disegna il punto interrogativo [?] attaccato al tasto
        local q_x = cur_bx + btn.w + 2
        if is_tip_active or on_q then
            gfx.r, gfx.g, gfx.b = 0.20, 0.55, 0.90
            draw_round_rect(q_x, btn_y, q_w, b_h, 4, true)
            gfx.r, gfx.g, gfx.b = 0.60, 0.90, 1.0
            draw_round_rect(q_x, btn_y, q_w, b_h, 4, false)
            gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        else
            gfx.r, gfx.g, gfx.b = 0.18, 0.20, 0.24
            draw_round_rect(q_x, btn_y, q_w, b_h, 4, true)
            gfx.r, gfx.g, gfx.b = 0.32, 0.40, 0.50
            draw_round_rect(q_x, btn_y, q_w, b_h, 4, false)
            gfx.r, gfx.g, gfx.b = 0.65, 0.80, 0.95
        end

        gfx.setfont(2, "Arial", 12, 98)
        local qw, qh = gfx.measurestr("?")
        gfx.x = q_x + (q_w - qw) / 2
        gfx.y = btn_y + (b_h - qh) / 2
        gfx.drawstr("?")

        if on_q and clicked_gfx then
            ToggleTooltip(btn.id)
        end

        cur_bx = cur_bx + btn.w + q_w + 5
    end

    -- 4. Pannello di Spiegazione Sottostante (mai sopra, si posiziona sotto i pulsanti)
    if active_tooltip and BUTTON_TOOLTIPS[active_tooltip] then
        DrawExplanationPanel(BUTTON_TOOLTIPS[active_tooltip], 10, 94, gfx.w - 20, 148)
    end

    gfx.update()
    reaper.defer(main_loop)
end

-- Avvio loop
main_loop()
