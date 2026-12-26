--[[
 * ReaScript Name: Speech Pause Adjuster (Scalable GFX UI with Rounded Corners & Sliders)
 * Description: Finestra personalizzata con bordi arrotondati, slider ultrasottili
 *              +20% più visibili e definiti, bordini pulsanti potenziati,
 *              font unico ingrandito, reset rotellina e gestione preset.
 * Version: 3.2.0
--]]

if reaper.set_action_options then
    reaper.set_action_options(1)
end

local function round(val, dec)
    local mult = 10 ^ (dec or 0)
    return math.floor(val * mult + 0.5) / mult
end

-- ============================================================================
-- Funzione Grafica: Rettangoli con Bordi Arrotondati
-- ============================================================================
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
-- Funzioni Selezione Intelligente (Item o Traccia)
-- ============================================================================
local function GetTargetItems()
    -- Condizione indispensabile: deve esserci almeno un item selezionato esplicitamente.
    -- Nessun ripiego su traccia selezionata o "prima traccia del progetto": senza un
    -- item selezionato non deve partire nessuna analisi né modifica.
    local items = {}
    local item_cnt = reaper.CountSelectedMediaItems(0)
    for i = 0, item_cnt - 1 do
        table.insert(items, reaper.GetSelectedMediaItem(0, i))
    end

    table.sort(items, function(a, b)
        return reaper.GetMediaItemInfo_Value(a, "D_POSITION") < reaper.GetMediaItemInfo_Value(b, "D_POSITION")
    end)
    return items
end

-- ============================================================================
-- Rilevamento Pause Waveform su Singolo File Audio (AudioAccessor Diretto)
-- ============================================================================
local function DetectSilencesInItem(item, t_min_sec)
    if not item then return {} end
    local take = reaper.GetActiveTake(item)
    if not take or reaper.TakeIsMIDI(take) then return {} end

    local silences = {}
    -- I tempi dell'AudioAccessor di una take partono dall'inizio dell'item, non dal
    -- progetto: senza sommare la posizione dell'item i tagli cadono nel punto sbagliato.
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
                local MAX_BACKDATE_FRAMES = 40 -- tetto di sicurezza: 200ms massimi di risalita adattiva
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
                            -- Non azzerare di colpo: un singolo picco isolato (rumore/riverbero
                            -- della coda della parola) non deve cancellare tutto il progresso
                            -- verso la conferma del silenzio, altrimenti una coda rumorosa
                            -- ritarda la dichiarazione di "inizio pausa" ben oltre il vero
                            -- inizio del silenzio, lasciando fuori dalla pausa silenzio reale.
                            silent_frames_count = math.max(0, silent_frames_count - 2)
                        end
                    else
                        if amp >= thresh_speech_start then
                            in_speech = true
                            silent_frames_count = 0
                            -- Backdating ADATTIVO (non piu' un numero fisso di ms): risali
                            -- finche' l'ampiezza resta sopra la soglia di "fine parola", fino
                            -- a trovare un frame davvero silenzioso, con un tetto di sicurezza
                            -- per non mangiarsi una pausa breve intera.
                            local back = i - 1
                            local limit = math.max(silence_start_frame, i - MAX_BACKDATE_FRAMES)
                            while back > limit and peaks_5ms[back] > thresh_speech_end do
                                back = back - 1
                            end
                            local silence_end_frame = math.max(silence_start_frame + 1, back + 1)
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

    -- Metodo 2: Fallback GetMediaItemTake_Peaks (se AudioAccessor non disponibile)
    -- (solo in quel caso: un item senza pause e' un risultato valido, non un errore)
    if not accessor and reaper.GetMediaItemTake_Peaks then
        local item_len = reaper.GetMediaItemInfo_Value(item, "D_LENGTH")
        local peakrate = 200
        local num_blocks = math.floor(item_len * peakrate)
        if num_blocks >= 10 and num_blocks <= 300000 then
            local buf = reaper.new_array(num_blocks * 2)
            local ok = reaper.GetMediaItemTake_Peaks(take, peakrate, item_pos, 1, num_blocks, 0, buf)
            if ok and ok > 0 then
                local tbl = buf.table()
                -- Nel buffer ci sono prima tutti i massimi, poi tutti i minimi
                local total_b = math.min(num_blocks, ok & 0xFFFFF)
                local in_s = false
                local s_start = 0
                local thresh_amp = 10 ^ (-44.0 / 20.0)
                for b = 1, total_b do
                    local min_v = math.abs(tbl[num_blocks + b] or 0)
                    local max_v = math.abs(tbl[b] or 0)
                    local amp = math.max(min_v, max_v)
                    if amp < thresh_amp then
                        if not in_s then
                            in_s = true
                            s_start = (b - 1) / peakrate
                        end
                    else
                        if in_s then
                            in_s = false
                            local dur = (b - 1) / peakrate - s_start
                            if dur >= t_min_sec then
                                table.insert(silences, {
                                    pos_sec = item_pos + s_start,
                                    duration_sec = dur
                                })
                            end
                        end
                    end
                end
                if in_s then
                    local dur = total_b / peakrate - s_start
                    if dur >= t_min_sec then
                        table.insert(silences, {
                            pos_sec = item_pos + s_start,
                            duration_sec = dur
                        })
                    end
                end
            end
        end
    end

    return silences
end

-- ============================================================================
-- Funzione Regolazione Traccia Completa (Silenzi Interni + Gap Esistenti + Ripple)
-- ============================================================================
local function AdjustTrackPauses(track, t_min_ms, t_weak_ms, t_strong_ms, mult_word, mult_weak, mult_strong, fade_ms)
    local t_min_sec = t_min_ms / 1000.0
    local t_weak_sec = t_weak_ms / 1000.0
    local t_strong_sec = t_strong_ms / 1000.0
    local fade_sec = fade_ms / 1000.0

    local count_word = 0
    local count_weak = 0
    local count_strong = 0
    local total_delta_sec = 0.0

    local num_items = reaper.CountTrackMediaItems(track)
    if num_items == 0 then return false, 0, 0, 0, 0, "Nessun item sulla traccia." end

    -- 1. Raccogli e ordina tutti gli item attuali della traccia
    local track_items = {}
    for i = 0, num_items - 1 do
        table.insert(track_items, reaper.GetTrackMediaItem(track, i))
    end
    table.sort(track_items, function(a, b)
        return reaper.GetMediaItemInfo_Value(a, "D_POSITION") < reaper.GetMediaItemInfo_Value(b, "D_POSITION")
    end)

    -- Fine piu' lontana raggiunta dagli item fino a ciascun indice: con item sovrapposti
    -- (uno corto dentro uno lungo) il vuoto vero parte da li', non dall'item precedente.
    -- Si lavora da destra a sinistra, quindi questi valori restano validi fino all'uso.
    local max_end = {}
    for i, it in ipairs(track_items) do
        local it_end = reaper.GetMediaItemInfo_Value(it, "D_POSITION") + reaper.GetMediaItemInfo_Value(it, "D_LENGTH")
        max_end[i] = math.max(max_end[i - 1] or it_end, it_end)
    end

    -- 2. Scansiona ogni item da destra a sinistra per rilevare e tagliare i silenzi interni
    for it_idx = #track_items, 1, -1 do
        local cur_item = track_items[it_idx]
        local silences = DetectSilencesInItem(cur_item, t_min_sec)

        if #silences > 0 then
            for s_idx = #silences, 1, -1 do
                local s = silences[s_idx]
                local orig_gap = s.duration_sec
                local mult = 1.0

                if orig_gap < t_weak_sec then
                    mult = mult_word
                    count_word = count_word + 1
                elseif orig_gap < t_strong_sec then
                    mult = mult_weak
                    count_weak = count_weak + 1
                else
                    mult = mult_strong
                    count_strong = count_strong + 1
                end

                local new_gap = math.max(0.010, orig_gap * mult)
                local delta = new_gap - orig_gap

                local p_start = s.pos_sec
                local p_end = s.pos_sec + orig_gap

                if math.abs(delta) > 0.001 then
                    if delta < 0 then
                        -- Accorciamento: asporta SOLO la fetta centrale lasciando almeno 70ms di margine vitale
                        local to_remove = math.min(-delta, math.max(0, orig_gap - 0.070))
                        if to_remove >= 0.005 then
                            local cut_start = p_start + (orig_gap - to_remove) * 0.5
                            local cut_end = cut_start + to_remove

                            local split_after = reaper.SplitMediaItem(cur_item, cut_end)
                            local silence_slice = reaper.SplitMediaItem(cur_item, cut_start)

                            if silence_slice and reaper.ValidatePtr2(0, silence_slice, "MediaItem*") then
                                reaper.DeleteTrackMediaItem(track, silence_slice)
                            end

                            if split_after and reaper.ValidatePtr2(0, split_after, "MediaItem*") then
                                local t_cnt = reaper.CountTrackMediaItems(track)
                                local items_to_move = {}
                                for i = 0, t_cnt - 1 do
                                    local it = reaper.GetTrackMediaItem(track, i)
                                    local cur_p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
                                    if cur_p >= (cut_end - 0.002) then
                                        table.insert(items_to_move, { it = it, pos = cur_p })
                                    end
                                end
                                for _, entry in ipairs(items_to_move) do
                                    reaper.SetMediaItemPosition(entry.it, entry.pos - to_remove, false)
                                end
                                -- Conta il tempo tolto davvero (il margine di 70ms puo' ridurlo)
                                total_delta_sec = total_delta_sec - to_remove

                                reaper.SetMediaItemInfo_Value(split_after, "D_FADEINLEN", fade_sec)
                                reaper.SetMediaItemInfo_Value(split_after, "C_FADEINSHAPE", 3)
                            end

                            if cur_item and reaper.ValidatePtr2(0, cur_item, "MediaItem*") then
                                reaper.SetMediaItemInfo_Value(cur_item, "D_FADEOUTLEN", fade_sec)
                                reaper.SetMediaItemInfo_Value(cur_item, "C_FADEOUTSHAPE", 3)
                            end
                        end
                    elseif delta > 0 then
                        -- Allungamento (il caso principale): ZERO campioni audio eliminati!
                        -- Taglia al centro esatto del silenzio ed espande con ripple
                        local mid_cut = p_start + (orig_gap * 0.5)
                        local split_after = reaper.SplitMediaItem(cur_item, mid_cut)
                        if split_after and reaper.ValidatePtr2(0, split_after, "MediaItem*") then
                            local t_cnt = reaper.CountTrackMediaItems(track)
                            local items_to_move = {}
                            for i = 0, t_cnt - 1 do
                                local it = reaper.GetTrackMediaItem(track, i)
                                local cur_p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
                                if cur_p >= (mid_cut - 0.002) then
                                    table.insert(items_to_move, { it = it, pos = cur_p })
                                end
                            end
                            for _, entry in ipairs(items_to_move) do
                                reaper.SetMediaItemPosition(entry.it, entry.pos + delta, false)
                            end
                            total_delta_sec = total_delta_sec + delta

                            reaper.SetMediaItemInfo_Value(split_after, "D_FADEINLEN", fade_sec)
                            reaper.SetMediaItemInfo_Value(split_after, "C_FADEINSHAPE", 3)
                        end
                        if cur_item and reaper.ValidatePtr2(0, cur_item, "MediaItem*") then
                            reaper.SetMediaItemInfo_Value(cur_item, "D_FADEOUTLEN", fade_sec)
                            reaper.SetMediaItemInfo_Value(cur_item, "C_FADEOUTSHAPE", 3)
                        end
                    end
                end
            end
        end

        -- Regola eventuale gap pre-esistente tra questo item e l'item precedente
        if it_idx > 1 then
            local prev_end = max_end[it_idx - 1]
            local cur_start = reaper.GetMediaItemInfo_Value(cur_item, "D_POSITION")
            local pre_gap = cur_start - prev_end
            if pre_gap >= t_min_sec then
                local mult = 1.0
                if pre_gap < t_weak_sec then
                    mult = mult_word
                    count_word = count_word + 1
                elseif pre_gap < t_strong_sec then
                    mult = mult_weak
                    count_weak = count_weak + 1
                else
                    mult = mult_strong
                    count_strong = count_strong + 1
                end
                local new_gap = math.max(0.010, pre_gap * mult)
                local delta = new_gap - pre_gap
                if math.abs(delta) > 0.0005 then
                    total_delta_sec = total_delta_sec + delta
                    local t_cnt = reaper.CountTrackMediaItems(track)
                    local items_to_move = {}
                    for i = 0, t_cnt - 1 do
                        local it = reaper.GetTrackMediaItem(track, i)
                        local cur_p = reaper.GetMediaItemInfo_Value(it, "D_POSITION")
                        if cur_p >= (cur_start - 0.001) then
                            table.insert(items_to_move, { it = it, pos = cur_p })
                        end
                    end
                    for _, entry in ipairs(items_to_move) do
                        reaper.SetMediaItemPosition(entry.it, entry.pos + delta, false)
                    end
                end
            end
        end
    end

    local total_pauses = count_word + count_weak + count_strong
    if total_pauses == 0 then
        return false, 0, 0, 0, 0, "Nessuna pausa rilevata sulla traccia sotto la soglia di silenzio."
    end

    return true, count_word, count_weak, count_strong, total_delta_sec, "OK"
end

-- ============================================================================
-- Funzione Principale AdjustPauses (Elabora Tutte le Tracce Target per Intero)
-- ============================================================================
local function AdjustPauses(items, t_min_ms, t_weak_ms, t_strong_ms, mult_word, mult_weak, mult_strong, fade_ms)
    local tracks_map = {}
    local tracks_list = {}
    for _, it in ipairs(items) do
        local tr = reaper.GetMediaItem_Track(it)
        if tr and not tracks_map[tr] then
            tracks_map[tr] = true
            table.insert(tracks_list, tr)
        end
    end

    if #tracks_list == 0 then
        return false, 0, 0, 0, 0, "Nessuna traccia audio rilevata."
    end

    local total_cw, total_ck, total_cs = 0, 0, 0
    local total_delta = 0.0
    local any_success = false

    for _, tr in ipairs(tracks_list) do
        local ok, cw, ck, cs, delta, msg = AdjustTrackPauses(tr, t_min_ms, t_weak_ms, t_strong_ms, mult_word, mult_weak, mult_strong, fade_ms)
        if ok then
            any_success = true
            total_cw = total_cw + cw
            total_ck = total_ck + ck
            total_cs = total_cs + cs
            total_delta = total_delta + delta
        end
    end

    if not any_success then
        return false, 0, 0, 0, 0, "Nessuna pausa rilevata sull'intera traccia audio."
    end

    return true, total_cw, total_ck, total_cs, total_delta, "OK"
end

-- ============================================================================
-- Parametri e Valori di Default
-- ============================================================================
local ext_section = "SpeechPauseAdjuster"
local preset_section = "SpeechPauseAdjuster_Presets"

local params = {
    {
        id = "t_min", name = "1. Min silenzio", val = 110, def = 110, min = 20, max = 250, step = 5, unit = "ms", is_float = false,
        tooltip = {
            title = "1. Durata Minima Silenzio (Protezione Fonetica)",
            badge = "Filtro Anti-Spezzamento Parole",
            sections = {
                { tag = "COS'È", text = "La durata temporale minima in millisecondi (consigliato 110 ms) affinché un silenzio sia trattato come vera pausa tra parole distinte e non come articolazione fonetica interna." },
                { tag = "COSA FA SUL PARLATO", text = "In italiano, le consonanti occlusive ('p', 't', 'k', 'b', 'd') e le doppie consonanti ('gatto', 'tutto', 'tempo', 'ecco') generano naturalmente una chiusura articolatoria totale della bocca (tenuta occlusiva) di 40–80 ms. Una soglia minima di 110 ms impedisce al sistema di tagliare e rovinare le parole dall'interno." },
                { tag = "EFFETTO PRATICO", text = "I vocaboli rimangono intatti e naturali al 100%. Vengono rilevati e compattati solo gli spazi reali tra una parola e l'altra." },
                { tag = "CONSIGLIO D'USO", text = "100–120 ms (default 110 ms) per parlato naturale, audiolibri e podcast; 80–90 ms solo per oratori estremamente rapidi." }
            }
        }
    },
    {
        id = "t_weak", name = "2. Soglia Virgole", val = 220, def = 220, min = 80, max = 500, step = 10, unit = "ms", is_float = false,
        tooltip = {
            title = "2. Soglia Temporale Virgole",
            badge = "Separatore Parole / Virgole",
            sections = {
                { tag = "COS'È", text = "Il confine temporale (default 220 ms) che separa una micro-pausa tra parole da una pausa di sospensione, respiro o inciso (virgola)." },
                { tag = "COSA FA SUL PARLATO", text = "Tutte le pause con durata compresa tra 'Min silenzio' e questo valore sono classificate come 'Parole'. Le pause tra questo valore e la 'Soglia Punti' sono classificate come 'Virgole'." },
                { tag = "EFFETTO PRATICO", text = "Permette di applicare una velocità differenziata: puoi stringere le virgole per rendere l'eloquio scattante senza toccare il distacco tra le singole parole." },
                { tag = "CONSIGLIO D'USO", text = "Imposta tra 180 ms e 260 ms (default 220 ms) per catturare con precisione la punteggiatura acustica dell'oratore." }
            }
        }
    },
    {
        id = "t_strong", name = "3. Soglia Punti", val = 550, def = 550, min = 250, max = 1500, step = 25, unit = "ms", is_float = false,
        tooltip = {
            title = "3. Soglia Temporale Punti",
            badge = "Separatore Virgole / Punti",
            sections = {
                { tag = "COS'È", text = "La durata temporale (default 550 ms) oltre la quale una pausa viene identificata come fine frase, conclusione di concetto o cambio paragrafo." },
                { tag = "COSA FA SUL PARLATO", text = "Separa i respiri sintattici intermedi all'interno della frase dai silenzi prolungati tra proposizioni indipendenti o cambi argomento." },
                { tag = "EFFETTO PRATICO", text = "Consente di preservare o allargare il respiro a fine periodo (es. con Fattore Punti a 1.10x), mantenendo la narrazione autorevole ed evitando l'effetto fretta/ansia." },
                { tag = "CONSIGLIO D'USO", text = "Range raccomandato: 450 - 650 ms (default 550 ms) per podcast, audiolibri e doppiaggio." }
            }
        }
    },
    {
        id = "m_word", name = "• Fattore Parole", val = 1.00, def = 1.00, min = 0.2, max = 2.5, step = 0.05, unit = "x", is_float = true,
        tooltip = {
            title = "• Fattore Moltiplicatore Parole",
            badge = "Moltiplicatore Micro-pause",
            sections = {
                { tag = "COS'È", text = "Il coefficiente percentuale applicato a tutte le micro-pause tra singole parole (durata tra Min silenzio e Soglia Virgole)." },
                { tag = "COSA FA SUL PARLATO", text = "Modifica la spaziatura tra parola e parola senza intaccare la velocità di pronuncia sillabica e senza alterare il pitch (timbro) della voce." },
                { tag = "EFFETTO PRATICO", text = "• 1.00x: Mantiene la distanza originale inalterata (100% naturale).\n• < 1.00x (es. 0.85x): Rende il parlato più denso, rapido e serrato.\n• > 1.00x (es. 1.15x): Distanzia le parole, utile per corsi didattici o dizione scandita." },
                { tag = "CONSIGLIO D'USO", text = "Lascia a 1.00x nella maggior parte dei casi; riduci a 0.85x-0.90x solo per oratori particolarmente lenti." }
            }
        }
    },
    {
        id = "m_weak", name = "• Fattore Virgole", val = 0.75, def = 0.75, min = 0.2, max = 2.5, step = 0.05, unit = "x", is_float = true,
        tooltip = {
            title = "• Fattore Moltiplicatore Virgole",
            badge = "Moltiplicatore Dinamico Incisi",
            sections = {
                { tag = "COS'È", text = "Il coefficiente moltiplicativo applicato a tutte le pause classificate come virgole o sospensioni (tra Soglia Virgole e Soglia Punti)." },
                { tag = "COSA FA SUL PARLATO", text = "Riduce o allunga i tempi morti e le esitazioni fisiologiche tra le varie proposizioni del discorso." },
                { tag = "EFFETTO PRATICO", text = "Con 0.75x (default, -25%): una pausa di 300 ms viene ridotta a 225 ms. Elimina istantaneamente l'effetto di lentezza e dona un ritmo fluido, professionale e dinamico." },
                { tag = "CONSIGLIO D'USO", text = "0.70x - 0.80x per podcast e video moderni; 0.85x - 0.90x per narrazione teatrale ed audiolibri." }
            }
        }
    },
    {
        id = "m_strong", name = "• Fattore Punti", val = 1.10, def = 1.10, min = 0.2, max = 2.5, step = 0.05, unit = "x", is_float = true,
        tooltip = {
            title = "• Fattore Moltiplicatore Punti",
            badge = "Moltiplicatore Respiro Finale",
            sections = {
                { tag = "COS'È", text = "Il coefficiente applicato ai silenzi prolungati di chiusura frase o cambio periodo (pause oltre la Soglia Punti)." },
                { tag = "COSA FA SUL PARLATO", text = "Regola il tempo di elaborazione concesso all'ascoltatore per assimilare il concetto appena espresso prima della frase successiva." },
                { tag = "EFFETTO PRATICO", text = "Con 1.10x (default, +10%): allarga leggermente il respiro a fine frase. Crea un contrasto ideale con le virgole accorciate, garantendo chiarezza, eleganza e autorevolezza." },
                { tag = "CONSIGLIO D'USO", text = "Imposta 1.00x per mantenere il timing d'autore, 1.10x - 1.20x per documentari o testi complessi." }
            }
        }
    },
    {
        id = "fade", name = "• Micro-fade", val = 4, def = 4, min = 1, max = 25, step = 1, unit = "ms", is_float = false,
        tooltip = {
            title = "• Micro-dissolvenza Incrociata Trasparente",
            badge = "Protezione Anti-Click Trasparente",
            sections = {
                { tag = "COS'È", text = "La lunghezza in millisecondi (default 4 ms) del micro-fade applicato rigorosamente all'interno del room tone di sicurezza." },
                { tag = "COSA FA SUL SEGNALE", text = "Poiché il taglio avviene lasciando 35-45 ms di respiro dalla parola, il micro-fade agisce solo nel rumore di fondo, senza toccare minimamente l'attacco delle consonanti." },
                { tag = "EFFETTO PRATICO", text = "Zero click digitali e zero muffling: le consonanti 'T', 'P', 'C' mantengono il 100% della brillantezza e del punch originale." },
                { tag = "CONSIGLIO D'USO", text = "3–5 ms (default 4 ms) è la misura standard di mastering broadcast." }
            }
        }
    },
}

for _, p in ipairs(params) do
    local saved = reaper.GetExtState(ext_section, p.id)
    if saved and saved ~= "" then
        p.val = tonumber(saved) or p.val
    end
end

-- ============================================================================
-- Gestione Preset
-- ============================================================================
local current_preset_name = reaper.GetExtState(ext_section, "current_preset")
if not current_preset_name or current_preset_name == "" then
    current_preset_name = "Default"
end

local function GetPresetNames()
    local names = {}
    table.insert(names, "Default")
    table.insert(names, "Audiolibro Naturale")
    table.insert(names, "Podcast Dinamico")

    local saved_list = reaper.GetExtState(preset_section, "_list")
    if saved_list and saved_list ~= "" then
        for name in saved_list:gmatch("([^|]+)") do
            local found = false
            for _, existing in ipairs(names) do
                if existing == name then found = true break end
            end
            if not found then table.insert(names, name) end
        end
    end
    return names
end

local function ApplyPresetValues(csv_str)
    local vals = {}
    for v in csv_str:gmatch("([^,]+)") do
        table.insert(vals, tonumber(v))
    end
    if #vals >= 7 then
        for i = 1, 7 do
            if vals[i] then params[i].val = vals[i] end
        end
    end
end

-- Il nome del preset diventa una chiave di reaper-extstate.ini e una voce di menu:
-- «|» lo spezzava in piu' nomi, «=» e «[» lo perdevano al riavvio, e i segni
-- iniziali > < # ! spostavano le voci del menu (si caricava un altro preset).
local BUILTIN_PRESETS = { ["default"] = true, ["audiolibro naturale"] = true, ["podcast dinamico"] = true, ["_list"] = true }
local function CleanPresetName(name)
    name = name:gsub("[|=%[%]%c]", "-"):gsub("^[%s><#!;]+", ""):gsub("%s+$", "")
    return name
end

local function LoadPreset(name)
    if name == "Default" then
        ApplyPresetValues("110,220,550,1.0,0.75,1.10,4")
    elseif name == "Audiolibro Naturale" then
        ApplyPresetValues("120,260,600,1.0,0.85,1.15,4")
    elseif name == "Podcast Dinamico" then
        ApplyPresetValues("100,200,480,0.90,0.65,0.90,4")
    else
        local csv = reaper.GetExtState(preset_section, name)
        if csv and csv ~= "" then
            ApplyPresetValues(csv)
        end
    end
    current_preset_name = name
    reaper.SetExtState(ext_section, "current_preset", name, true)
end

local function SavePreset(name)
    if not name or name == "" then return end
    local parts = {}
    for _, p in ipairs(params) do
        table.insert(parts, tostring(p.val))
    end
    local csv = table.concat(parts, ",")
    reaper.SetExtState(preset_section, name, csv, true)

    local saved_list = reaper.GetExtState(preset_section, "_list") or ""
    local names = {}
    for n in saved_list:gmatch("([^|]+)") do
        if n ~= name then table.insert(names, n) end
    end
    table.insert(names, name)
    reaper.SetExtState(preset_section, "_list", table.concat(names, "|"), true)

    current_preset_name = name
    reaper.SetExtState(ext_section, "current_preset", name, true)
end

-- ============================================================================
-- Setup Finestra Grafica
-- ============================================================================
local win_name = "Speech Pause Adjuster"

local saved_w = tonumber(reaper.GetExtState(ext_section, "win_w"))
local saved_h = tonumber(reaper.GetExtState(ext_section, "win_h"))
local saved_x = tonumber(reaper.GetExtState(ext_section, "win_x"))
local saved_y = tonumber(reaper.GetExtState(ext_section, "win_y"))

local win_w = (saved_w and saved_w >= 440) and saved_w or 480
local win_h = (saved_h and saved_h >= 520) and saved_h or 600
local win_x = (saved_x and saved_x > 30) and saved_x or 450
local win_y = (saved_y and saved_y > 30) and saved_y or 200

reaper.SetExtState(ext_section, "win_w", tostring(win_w), false)
reaper.SetExtState(ext_section, "win_h", tostring(win_h), false)
reaper.SetExtState(ext_section, "win_x", tostring(win_x), false)
reaper.SetExtState(ext_section, "win_y", tostring(win_y), false)

gfx.init(win_name, win_w, win_h, 0, win_x, win_y)

local hwnd = reaper.JS_Window_Find and reaper.JS_Window_Find(win_name, true)

local is_dragging_win = false
local drag_mouse_start_x = 0
local drag_mouse_start_y = 0
local drag_win_start_x = 0
local drag_win_start_y = 0
local frame_count = 0

local function EnsureWindowStyles(w, h)
    if not hwnd then
        hwnd = reaper.JS_Window_Find and reaper.JS_Window_Find(win_name, true)
    end
    if hwnd then
        -- Rimuove la barra bianca di Windows (WS_CAPTION) per renderla frameless POPUP
        if reaper.JS_Window_SetStyle then
            reaper.JS_Window_SetStyle(hwnd, "POPUP")
        elseif reaper.JS_Window_GetLong and reaper.JS_Window_SetLong then
            local style = reaper.JS_Window_GetLong(hwnd, "STYLE")
            if style then
                reaper.JS_Window_SetLong(hwnd, "STYLE", style & ~0x00CF0000)
            end
        end
        if reaper.BR_Win32_SetWindowPos then
            local HWND_TOPMOST = -1
            local SWP_NOMOVE = 0x0002
            local SWP_NOSIZE = 0x0001
            local SWP_FRAMECHANGED = 0x0020
            reaper.BR_Win32_SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED)
        end
        if reaper.JS_Window_SetPosition then
            local ok, cl, ct = reaper.JS_Window_GetRect(hwnd)
            local px = ok and cl or win_x
            local py = ok and ct or win_y
            reaper.JS_Window_SetPosition(hwnd, px, py, w or win_w, h or win_h)
        end
    end
end

EnsureWindowStyles(win_w, win_h)

local prev_click = 0
local prev_middle = 0
local dragging_param = nil
local status_msg = ""
local status_is_err = false

local last_valid_x = win_x
local last_valid_y = win_y
local last_valid_w = win_w
local last_valid_h = win_h

local function save_all_settings()
    if last_valid_x and last_valid_x > 30 and last_valid_y and last_valid_y > 30 then
        reaper.SetExtState(ext_section, "win_x", tostring(math.floor(last_valid_x)), true)
        reaper.SetExtState(ext_section, "win_y", tostring(math.floor(last_valid_y)), true)
    end
    if last_valid_w and last_valid_w >= 440 and last_valid_h and last_valid_h >= 520 then
        reaper.SetExtState(ext_section, "win_w", tostring(math.floor(last_valid_w)), true)
        reaper.SetExtState(ext_section, "win_h", tostring(math.floor(last_valid_h)), true)
    end
    for _, p in ipairs(params) do
        reaper.SetExtState(ext_section, p.id, tostring(p.val), true)
    end
    reaper.SetExtState(ext_section, "current_preset", current_preset_name, true)
end

reaper.atexit(save_all_settings)

local function open_report_window()
    save_all_settings()
    local hwnd_rep = reaper.JS_Window_Find and reaper.JS_Window_Find("Speech Pause Report", true)
    if hwnd_rep then
        if reaper.JS_Window_SetForeground then
            reaper.JS_Window_SetForeground(hwnd_rep)
        elseif reaper.BR_Win32_SetForegroundWindow then
            reaper.BR_Win32_SetForegroundWindow(hwnd_rep)
        end
        reaper.SetExtState("SpeechPauseReport", "need_refresh", "1", false)
        return
    end

    local script_path = reaper.GetResourcePath() .. "/Scripts/SpeechPauseReport.lua"
    if reaper.AddRemoveReaScript then
        local cmd_id = reaper.AddRemoveReaScript(true, 0, script_path, true)
        if cmd_id and cmd_id > 0 then
            reaper.Main_OnCommand(cmd_id, 0)
            return
        end
    end
    local f = loadfile(script_path)
    if f then f() end
end

local function open_wheel_window()
    save_all_settings()
    local hwnd_wheel = reaper.JS_Window_Find and reaper.JS_Window_Find("Speech Pause Elastic Wheel", true)
    if hwnd_wheel then
        if reaper.JS_Window_SetForeground then
            reaper.JS_Window_SetForeground(hwnd_wheel)
        elseif reaper.BR_Win32_SetForegroundWindow then
            reaper.BR_Win32_SetForegroundWindow(hwnd_wheel)
        end
        return
    end

    local script_path = reaper.GetResourcePath() .. "/Scripts/SpeechPauseWheel.lua"
    if reaper.AddRemoveReaScript then
        local cmd_id = reaper.AddRemoveReaScript(true, 0, script_path, true)
        if cmd_id and cmd_id > 0 then
            reaper.Main_OnCommand(cmd_id, 0)
            return
        end
    end
    local f = loadfile(script_path)
    if f then f() end
end


-- ============================================================================
-- Funzioni Word-Wrap e Rendering Popup / Tooltip Informativo Completo
-- ============================================================================
local function wrap_text(text, max_w)
    local lines = {}
    for paragraph in text:gmatch("([^\n]+)") do
        local words = {}
        for word in paragraph:gmatch("%S+") do
            table.insert(words, word)
        end
        local cur_line = ""
        for _, word in ipairs(words) do
            local test_line = (cur_line == "") and word or (cur_line .. " " .. word)
            local w = gfx.measurestr(test_line)
            if w > max_w and cur_line ~= "" then
                table.insert(lines, cur_line)
                cur_line = word
            else
                cur_line = test_line
            end
        end
        if cur_line ~= "" then
            table.insert(lines, cur_line)
        end
    end
    return lines
end

local tooltip_preset = {
    title = "Gestione Preset e Profili",
    badge = "Profili Rapidi",
    sections = {
        { tag = "COS'È", text = "Permette di salvare e richiamare istantaneamente combinazioni calibrate di parametri per contesti vocali specifici." },
        { tag = "PROFILI INCLUSI", text = "• Default: Bilanciamento standard consigliato per parlato generico e doppiaggio.\n• Audiolibro Naturale: Ritmo più morbido ed espressivo per narrazioni rilassate.\n• Podcast Dinamico: Tagli serrati sulle virgole per un parlato moderno, dinamico e privo di esitazioni." },
        { tag = "USO PRATICO", text = "Fai clic per aprire il menu a tendina, scegliere un profilo esistente o salvare la configurazione corrente con un nuovo nome." }
    }
}

local tooltip_reset = {
    title = "Ripristino Parametri di Fabbrica",
    badge = "Reset Globale",
    sections = {
        { tag = "COS'È", text = "Riporta istantaneamente tutti i 7 cursori ai valori predefiniti ottimali (110ms, 220ms, 550ms, 1.00x, 0.75x, 1.10x, 4ms)." },
        { tag = "CONSIGLIO D'USO", text = "Puoi anche resettare un singolo cursore facendo clic con la rotellina del mouse (tasto centrale) sopra la sua scheda." }
    }
}

local tooltip_apply = {
    title = "Applica Regolazione Timeline",
    badge = "Ripple Edit Non Distruttivo",
    sections = {
        { tag = "COS'È", text = "Esegue l'intervento effettivo sui file e sulla traccia di REAPER applicando i fattori selezionati." },
        { tag = "COSA FA SULLA TRACCIA", text = "• Su registrazioni uniche: individua i silenzi, taglia i respiri in eccesso, riposiziona i blocchi a catena (Ripple) e applica i micro-fade anti-click.\n• Su blocchi pre-tagliati: regola la distanza tra gli item mantenendo la sincronia." },
        { tag = "SICUREZZA", text = "L'operazione è non distruttiva e crea un punto di Undo dedicato in REAPER: puoi annullare in qualsiasi momento premendo Ctrl+Z." }
    }
}

local tooltip_report = {
    title = "Report Analitico Dettagliato",
    badge = "Finestra Calamitata a 2px",
    sections = {
        { tag = "COS'È", text = "Apre la scheda analitica calamitata al bordo destro del pannello (a esattamente 2 pixel di distanza con identica altezza)." },
        { tag = "COSA MOSTRA", text = "Fornisce la radiografia completa della voce:\n• Minutaggio timeline preciso per ogni singola pausa trovata.\n• Durata originale in ms, categoria (Parola/Virgola/Punto) e durata prevista.\n• Statistiche complete e tempo totale esatto risparmiato sulla traccia." }
    }
}

local tooltip_close = {
    title = "Salva e Chiudi",
    badge = "Uscita Rapida",
    sections = {
        { tag = "COS'È", text = "Salva automaticamente la posizione dei cursori e le dimensioni della finestra nelle preferenze di REAPER, poi chiude il pannello." }
    }
}

local tooltip_general_master = {
    title = "Speech Pause Adjuster - Guida Master",
    badge = "Panoramica Completa",
    sections = {
        { tag = "COS'È QUESTO PANNELLO", text = "Regola in modo intelligente e selettivo la durata delle pause del parlato (micro-pause tra parole, respiri/virgole e silenzi ampi/punti) senza alterare le parole e senza generare artefatti acustici." },
        { tag = "COME FUNZIONA", text = "• Cursori 1-3 (Soglie ms): definiscono i confini temporali delle tre classi di pause.\n• Cursori 4-6 (Moltiplicatori): contraggono (<1.00x) o allungano (>1.00x) ciascuna classe.\n• Micro-fade: applica una dissolvenza incrociata inudibile sulle giunzioni per eliminare i click." },
        { tag = "PULSANTI CHIAVE", text = "• [APPLICA PAUSE]: esegue l'elaborazione batch con Ripple Edit sulla timeline.\n• [ANALIZZA]: apre la scheda analitica calamitata con istogrammi e conteggi.\n• [🧲 WHEEL]: apre il micro-editing chirurgico con rotellina del mouse direttamente sulla timeline." }
    }
}

local tooltip_wheel_btn = {
    title = "Elastic Wheel - Micro-Editing Timeline",
    badge = "Interazione Diretta",
    sections = {
        { tag = "COS'È", text = "Uno strumento fluttuante e magnetico per rifinire le singole pause direttamente sulla timeline con la rotellina del mouse." },
        { tag = "COME SI USA (2 CLIC SICURI)", text = "1. Clicca in uno spazio vuoto tra due parole: la pausa si evidenzia e la rotellina viene armata.\n2. Gira la rotellina del mouse per allargare (+15ms) o stringere (-15ms) la pausa con spostamento automatico del contesto (Ripple Edit).\n3. Secondo clic: deseleziona e blocca la pausa, impedendo modifiche involontarie e ripristinando il normale zoom di REAPER." },
        { tag = "MODIFICATORI ROTELLINA", text = "• Rotellina: ±15 ms (default)\n• Ctrl + Rotellina: ±5 ms (ritocco chirurgico fine)\n• Shift + Rotellina: ±50 ms (spostamento rapido)" }
    }
}


local locked_tooltip = nil
local last_hover_id = nil
local hover_start_clock = 0

local function draw_popup_tooltip(tip, scale)
    if not tip then return end

    local pad = math.floor(13 * scale)
    local max_box_w = math.min(gfx.w - 16, math.floor(456 * scale))
    local inner_w = max_box_w - (pad * 2)

    local unified_size = math.max(14, math.floor(16 * scale))
    gfx.setfont(4, "Arial", unified_size, 0)
    local _, th_meas = gfx.measurestr("Ag")
    local line_h = math.max(20, math.floor(th_meas * 1.25))

    local rendered_sections = {}
    local total_text_h = 0

    for _, sec in ipairs(tip.sections) do
        local wrapped = wrap_text(sec.text, inner_w)
        table.insert(rendered_sections, { tag = sec.tag, lines = wrapped })
        total_text_h = total_text_h + line_h + (#wrapped * line_h) + math.floor(6 * scale)
    end

    local header_h = math.floor(32 * scale)
    local total_h = pad + header_h + total_text_h + pad

    local box_w = max_box_w
    local box_h = total_h
    local box_x = math.floor((gfx.w - box_w) / 2)

    local box_y
    if gfx.mouse_y > (gfx.h * 0.50) then
        box_y = math.max(8, gfx.mouse_y - box_h - 10)
    else
        box_y = math.min(gfx.h - box_h - 8, gfx.mouse_y + 16)
    end
    box_y = math.max(8, math.min(gfx.h - box_h - 8, box_y))

    -- Ombreggiatura morbida
    gfx.r, gfx.g, gfx.b, gfx.a = 0.02, 0.02, 0.03, 0.70
    draw_round_rect(box_x - 3, box_y - 3, box_w + 6, box_h + 6, 9, true)

    -- Sfondo solido scuro elegante
    gfx.r, gfx.g, gfx.b, gfx.a = 0.10, 0.11, 0.14, 1.0
    draw_round_rect(box_x, box_y, box_w, box_h, 8, true)

    -- Bordo brillante ciano
    gfx.r, gfx.g, gfx.b, gfx.a = 0.35, 0.75, 1.0, 0.95
    draw_round_rect(box_x, box_y, box_w, box_h, 8, false)
    gfx.r, gfx.g, gfx.b = 0.20, 0.50, 0.80, 0.45
    draw_round_rect(box_x + 1, box_y + 1, box_w - 2, box_h - 2, 7, false)

    -- Header del popup
    local cy = box_y + pad
    gfx.setfont(5, "Arial", math.max(14, math.floor(16 * scale)), 98)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    gfx.x = box_x + pad
    gfx.y = cy
    gfx.drawstr(tip.title)

    -- Badge a destra nell'header
    if tip.badge then
        gfx.setfont(6, "Arial", math.max(10, math.floor(11 * scale)), 98)
        local bw, bh = gfx.measurestr(tip.badge)
        local badge_pad_x = 7
        local badge_x = box_x + box_w - pad - bw - (badge_pad_x * 2)
        local badge_y = cy - 2
        local badge_h = bh + 4
        gfx.r, gfx.g, gfx.b = 0.16, 0.32, 0.50
        draw_round_rect(badge_x, badge_y, bw + (badge_pad_x * 2), badge_h, 4, true)
        gfx.r, gfx.g, gfx.b = 0.40, 0.80, 1.0
        draw_round_rect(badge_x, badge_y, bw + (badge_pad_x * 2), badge_h, 4, false)
        gfx.r, gfx.g, gfx.b = 0.85, 0.95, 1.0
        gfx.x = badge_x + badge_pad_x
        gfx.y = badge_y + 2
        gfx.drawstr(tip.badge)
    end

    -- Linea di divisione
    cy = cy + header_h - math.floor(6 * scale)
    gfx.r, gfx.g, gfx.b = 0.25, 0.30, 0.38
    gfx.line(box_x + pad, cy, box_x + box_w - pad, cy)
    cy = cy + math.floor(7 * scale)

    -- Rendering delle sezioni
    for _, s in ipairs(rendered_sections) do
        gfx.setfont(5, "Arial", math.max(14, math.floor(16 * scale)), 98)
        if s.tag:find("COS") then
            gfx.r, gfx.g, gfx.b = 1.0, 0.85, 0.35
        elseif s.tag:find("PARLATO") or s.tag:find("SEGNALE") or s.tag:find("PROGETTO") or s.tag:find("INCLUSI") then
            gfx.r, gfx.g, gfx.b = 0.35, 0.85, 1.0
        elseif s.tag:find("EFFETTO") or s.tag:find("MOSTRA") or s.tag:find("SICUREZZA") or s.tag:find("PULSANTI") then
            gfx.r, gfx.g, gfx.b = 0.50, 1.0, 0.60
        else
            gfx.r, gfx.g, gfx.b = 0.85, 0.65, 1.0
        end
        gfx.x = box_x + pad
        gfx.y = cy
        gfx.drawstr(s.tag)
        cy = cy + line_h

        gfx.setfont(4, "Arial", unified_size, 0)
        gfx.r, gfx.g, gfx.b = 0.88, 0.90, 0.94
        for _, l in ipairs(s.lines) do
            gfx.x = box_x + pad + math.floor(4 * scale)
            gfx.y = cy
            gfx.drawstr(l)
            cy = cy + line_h
        end
        cy = cy + math.floor(5 * scale)
    end
end

-- ============================================================================
-- Misura Font Unica (+20% Ingrandito)
-- ============================================================================
local current_font_scale = -1

local function update_fonts(scale)
    if math.abs(scale - current_font_scale) > 0.03 then
        current_font_scale = scale
        local unified_size = math.max(14, math.floor(16 * scale))
        gfx.setfont(1, "Arial", unified_size, 98)
        gfx.setfont(2, "Arial", unified_size, 98)
        gfx.setfont(3, "Arial", unified_size, 98)
        gfx.setfont(4, "Arial", unified_size, 0)
        gfx.setfont(5, "Arial", unified_size, 98)
        gfx.setfont(6, "Arial", math.max(10, math.floor(11 * scale)), 98)
    end
end

-- ============================================================================
-- Main Loop
-- ============================================================================
local function main_gui()
    local char = gfx.getchar()
    if char < 0 or char == 27 then -- Escape
        save_all_settings()
        return
    end

    if gfx.w >= 440 and gfx.h >= 520 then
        if gfx.w ~= last_valid_w or gfx.h ~= last_valid_h then
            last_valid_w = gfx.w
            last_valid_h = gfx.h
            reaper.SetExtState(ext_section, "win_w", tostring(math.floor(gfx.w)), false)
            reaper.SetExtState(ext_section, "win_h", tostring(math.floor(gfx.h)), false)
        end
    end

    local cur_x, cur_y = gfx.clienttoscreen(0, 0)
    if cur_x and cur_y and cur_x > 30 and cur_y > 30 then
        if cur_x ~= last_valid_x or cur_y ~= last_valid_y then
            last_valid_x = cur_x
            last_valid_y = cur_y
            reaper.SetExtState(ext_section, "win_x", tostring(math.floor(cur_x)), false)
            reaper.SetExtState(ext_section, "win_y", tostring(math.floor(cur_y)), false)
        end
    end

    local scale_w = gfx.w / 480.0
    local scale_h = gfx.h / 600.0
    local scale = math.max(0.88, math.min(scale_w, scale_h))
    update_fonts(scale)

    local mouse_down = (gfx.mouse_cap & 1) == 1
    local clicked = (mouse_down and prev_click == 0)
    local middle_down = (gfx.mouse_cap & 64) == 64
    local middle_clicked = (middle_down and prev_middle == 0)
    local mouse_wheel = gfx.mouse_wheel
    gfx.mouse_wheel = 0

    local hovered_tooltip = nil
    local any_q_clicked = false

    if not mouse_down then
        dragging_param = nil
    end

    frame_count = frame_count + 1
    if frame_count <= 5 then
        EnsureWindowStyles(gfx.w, gfx.h)
    end

    -- 1. Sfondo Finestra Grigio Scuro
    gfx.r, gfx.g, gfx.b, gfx.a = 0.17, 0.18, 0.21, 1.0
    gfx.rect(0, 0, gfx.w, gfx.h, 1)

    -- 2. Bordo Pannello Arrotondato (Arancione nitido, raggio 10px)
    local panel_pad = 3
    local panel_rad = math.floor(10 * scale)
    gfx.r, gfx.g, gfx.b = 0.95, 0.50, 0.12
    draw_round_rect(panel_pad, panel_pad, gfx.w - panel_pad * 2, gfx.h - panel_pad * 2, panel_rad, false)
    draw_round_rect(panel_pad + 1, panel_pad + 1, gfx.w - (panel_pad + 1) * 2, gfx.h - (panel_pad + 1) * 2, panel_rad - 1, false)

    -- 3. Barra Superiore Titolo (Arrotondata in Alto)
    local title_h = math.floor(40 * scale)
    gfx.r, gfx.g, gfx.b = 0.13, 0.14, 0.16
    draw_round_rect(panel_pad + 2, panel_pad + 2, gfx.w - (panel_pad + 2) * 2, title_h, panel_rad - 2, true)
    gfx.r, gfx.g, gfx.b = 0.30, 0.32, 0.38
    gfx.line(panel_pad + 2, title_h + panel_pad + 2, gfx.w - panel_pad - 2, title_h + panel_pad + 2)

    -- Titolo
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local title_str = "SPEECH PAUSE ADJUSTER"
    local tw, th = gfx.measurestr(title_str)
    gfx.x = math.floor(18 * scale)
    gfx.y = panel_pad + (title_h - th) / 2
    gfx.drawstr(title_str)

    -- Icona Badge [?] Guida Generale Master
    local q_title_w = math.floor(18 * scale)
    local q_title_h = math.floor(18 * scale)
    local q_title_x = math.floor(18 * scale) + tw + math.floor(8 * scale)
    local q_title_y = panel_pad + math.floor((title_h - q_title_h) / 2)
    local on_q_title = (gfx.mouse_x >= q_title_x and gfx.mouse_x <= q_title_x + q_title_w and
                        gfx.mouse_y >= q_title_y and gfx.mouse_y <= q_title_y + q_title_h)
    local is_locked_title = (locked_tooltip == tooltip_general_master)

    if is_locked_title or on_q_title then
        gfx.r, gfx.g, gfx.b = 0.30, 0.70, 1.0
        draw_round_rect(q_title_x, q_title_y, q_title_w, q_title_h, 4, true)
        gfx.r, gfx.g, gfx.b = 0.10, 0.11, 0.14
    else
        gfx.r, gfx.g, gfx.b = 0.20, 0.22, 0.26
        draw_round_rect(q_title_x, q_title_y, q_title_w, q_title_h, 4, true)
        gfx.r, gfx.g, gfx.b = 0.40, 0.55, 0.75
        draw_round_rect(q_title_x, q_title_y, q_title_w, q_title_h, 4, false)
        gfx.r, gfx.g, gfx.b = 0.70, 0.85, 1.0
    end
    gfx.setfont(6, "Arial", math.max(10, math.floor(11 * scale)), 98)
    local qtw, qth = gfx.measurestr("?")
    gfx.x = q_title_x + (q_title_w - qtw) / 2
    gfx.y = q_title_y + (q_title_h - qth) / 2
    gfx.drawstr("?")
    local unified_size = math.max(14, math.floor(15 * scale))
    gfx.setfont(1, "Arial", unified_size, 98)

    if on_q_title then
        hovered_tooltip = tooltip_general_master
    end
    if on_q_title and clicked then
        locked_tooltip = is_locked_title and nil or tooltip_general_master
        any_q_clicked = true
    end

    -- Tasto Chiudi [X] (Arrotondato)
    local close_w = math.floor(30 * scale)
    local close_h = math.floor(26 * scale)
    local close_x = gfx.w - close_w - math.floor(12 * scale)
    local close_y = panel_pad + math.floor(7 * scale)
    local mouse_on_close = (gfx.mouse_x >= close_x and gfx.mouse_x <= close_x + close_w and
                            gfx.mouse_y >= close_y and gfx.mouse_y <= close_y + close_h)
    if mouse_on_close then
        gfx.r, gfx.g, gfx.b = 0.88, 0.22, 0.22
    else
        gfx.r, gfx.g, gfx.b = 0.26, 0.27, 0.30
    end
    draw_round_rect(close_x, close_y, close_w, close_h, 5, true)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local xw, xh = gfx.measurestr("X")
    gfx.x = close_x + (close_w - xw) / 2
    gfx.y = close_y + (close_h - xh) / 2
    gfx.drawstr("X")
    if mouse_on_close and clicked then
        save_all_settings()
        return
    end

    -- Supporto drag frameless da barra del titolo
    local is_header_drag_area = (gfx.mouse_y >= 0 and gfx.mouse_y <= (title_h + panel_pad + 2) and gfx.mouse_x >= 0 and not mouse_on_close and not on_q_title)

    if clicked and is_header_drag_area then
        is_dragging_win = true
        local mx, my = reaper.GetMousePosition()
        drag_mouse_start_x = mx
        drag_mouse_start_y = my
        if hwnd and reaper.JS_Window_GetRect then
            local ok, l, t, r, b = reaper.JS_Window_GetRect(hwnd)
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
            if hwnd and reaper.JS_Window_SetPosition then
                reaper.JS_Window_SetPosition(hwnd, nx, ny, gfx.w, gfx.h)
            end
        else
            is_dragging_win = false
            local cur_x, cur_y = gfx.clienttoscreen(0, 0)
            if cur_x and cur_y and cur_x > 30 and cur_y > 30 then
                last_valid_x = cur_x
                last_valid_y = cur_y
                reaper.SetExtState(ext_section, "win_x", tostring(math.floor(cur_x)), true)
                reaper.SetExtState(ext_section, "win_y", tostring(math.floor(cur_y)), true)
            end
        end
    end

    -- 4. Barra dei Preset e Reset (Bordi Arrotondati e Riquadri +20% Più Visibili)
    local preset_bar_y = title_h + math.floor(14 * scale)
    local preset_btn_w = math.floor(220 * scale)
    local preset_btn_h = math.floor(32 * scale)
    local preset_btn_x = math.floor(14 * scale)

    local mouse_on_preset = (gfx.mouse_x >= preset_btn_x and gfx.mouse_x <= preset_btn_x + preset_btn_w and
                             gfx.mouse_y >= preset_bar_y and gfx.mouse_y <= preset_bar_y + preset_btn_h)
    if mouse_on_preset then
        gfx.r, gfx.g, gfx.b = 0.30, 0.33, 0.40
    else
        gfx.r, gfx.g, gfx.b = 0.20, 0.22, 0.26
    end
    draw_round_rect(preset_btn_x, preset_bar_y, preset_btn_w, preset_btn_h, 6, true)
    -- Riquadro +20% più visibile e definito
    gfx.r, gfx.g, gfx.b = 0.65, 0.70, 0.80
    draw_round_rect(preset_btn_x, preset_bar_y, preset_btn_w, preset_btn_h, 6, false)

    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0 -- Bianco nitido
    local p_display = "Preset: " .. current_preset_name .. " ▼"
    local pw, ph = gfx.measurestr(p_display)
    gfx.x = preset_btn_x + (preset_btn_w - pw) / 2
    gfx.y = preset_bar_y + (preset_btn_h - ph) / 2
    gfx.drawstr(p_display)

    if mouse_on_preset and clicked then
        local names = GetPresetNames()
        local menu_items = {
            "Salva impostazioni correnti con nome...",
            "---",
        }
        for _, n in ipairs(names) do
            local mark = (n == current_preset_name) and "!" or ""
            table.insert(menu_items, mark .. n)
        end
        gfx.x = preset_btn_x
        gfx.y = preset_bar_y + preset_btn_h
        local choice = gfx.showmenu(table.concat(menu_items, "|"))
        if choice == 1 then
            local ok, new_name = reaper.GetUserInputs("Salva Preset", 1, "Nome del Preset:,extrawidth=120", "")
            new_name = ok and new_name and CleanPresetName(new_name) or ""
            if BUILTIN_PRESETS[new_name:lower()] then
                -- Un preset incluso ricarica sempre i suoi valori: salvarci sopra li perderebbe
                status_msg = "Nome riservato: scegline un altro"
                status_is_err = true
            elseif new_name ~= "" then
                SavePreset(new_name)
                status_msg = "Preset salvato: " .. current_preset_name
                status_is_err = false
            end
        elseif choice >= 3 then
            local chosen_name = names[choice - 2]
            if chosen_name then
                LoadPreset(chosen_name)
                status_msg = "Caricato preset: " .. chosen_name
                status_is_err = false
            end
        end
    end

    -- Tasto "Reset Defaults" (Arrotondato, Bordo +20% Più Visibile)
    local reset_btn_w = math.floor(180 * scale)
    local reset_btn_h = preset_btn_h
    local reset_btn_x = gfx.w - reset_btn_w - math.floor(14 * scale)

    local mouse_on_reset = (gfx.mouse_x >= reset_btn_x and gfx.mouse_x <= reset_btn_x + reset_btn_w and
                            gfx.mouse_y >= preset_bar_y and gfx.mouse_y <= preset_bar_y + preset_btn_h)
    if mouse_on_reset then
        gfx.r, gfx.g, gfx.b = 0.44, 0.22, 0.22
    else
        gfx.r, gfx.g, gfx.b = 0.28, 0.18, 0.18
    end
    draw_round_rect(reset_btn_x, preset_bar_y, reset_btn_w, reset_btn_h, 6, true)
    -- Riquadro +20% più visibile
    gfx.r, gfx.g, gfx.b = 0.82, 0.45, 0.45
    draw_round_rect(reset_btn_x, preset_bar_y, reset_btn_w, reset_btn_h, 6, false)

    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local rst_text = "↺ Reset Defaults"
    local rw, rh = gfx.measurestr(rst_text)
    gfx.x = reset_btn_x + (reset_btn_w - rw) / 2
    gfx.y = preset_bar_y + (reset_btn_h - rh) / 2
    gfx.drawstr(rst_text)

    if mouse_on_reset and clicked then
        for _, p in ipairs(params) do
            p.val = p.def
        end
        current_preset_name = "Default"
        status_msg = "Tutti i parametri resettati ai valori di default!"
        status_is_err = false
    end

    -- 5. Righe Parametri con Schede Arrotondate e Slider Ultrasottili (+20% Più Visibili)
    local start_y = preset_bar_y + preset_btn_h + math.floor(12 * scale)
    local row_h = math.floor(52 * scale)
    local row_w = gfx.w - math.floor(28 * scale)

    for idx, p in ipairs(params) do
        local ry = start_y + (idx - 1) * row_h
        local rx = math.floor(14 * scale)

        local on_row = (gfx.mouse_x >= rx and gfx.mouse_x <= rx + row_w and
                        gfx.mouse_y >= ry and gfx.mouse_y <= ry + row_h - 2)

        -- Sfondo scheda arrotondata
        if on_row then
            gfx.r, gfx.g, gfx.b = 0.23, 0.25, 0.30
        else
            gfx.r, gfx.g, gfx.b = 0.15, 0.16, 0.19
        end
        draw_round_rect(rx, ry, row_w, row_h - 4, 6, true)

        -- Riquadro scheda +20% più visibile e definito
        if on_row then
            gfx.r, gfx.g, gfx.b = 0.45, 0.50, 0.60
        else
            gfx.r, gfx.g, gfx.b = 0.30, 0.33, 0.40
        end
        draw_round_rect(rx, ry, row_w, row_h - 4, 6, false)

        -- Nome Parametro (BIANCO PURO)
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        gfx.x = rx + math.floor(12 * scale)
        gfx.y = ry + math.floor(5 * scale)
        gfx.drawstr(p.name)

        -- Icona Badge [?] Info interattiva
        local nw, nh = gfx.measurestr(p.name)
        local q_w = math.max(16, math.floor(18 * scale))
        local q_h = q_w
        local q_x = rx + math.floor(14 * scale) + nw
        local q_y = ry + math.floor(6 * scale)
        local on_q = (gfx.mouse_x >= q_x - 3 and gfx.mouse_x <= q_x + q_w + 3 and
                      gfx.mouse_y >= q_y - 2 and gfx.mouse_y <= q_y + q_h + 2)

        local is_locked = (locked_tooltip == p.tooltip)
        if on_q or is_locked then
            gfx.r, gfx.g, gfx.b = 0.22, 0.65, 1.0 -- Ciano attivo
            draw_round_rect(q_x, q_y, q_w, q_h, 4, true)
            gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        else
            gfx.r, gfx.g, gfx.b = 0.20, 0.22, 0.26
            draw_round_rect(q_x, q_y, q_w, q_h, 4, true)
            gfx.r, gfx.g, gfx.b = 0.40, 0.55, 0.75
            draw_round_rect(q_x, q_y, q_w, q_h, 4, false)
            gfx.r, gfx.g, gfx.b = 0.70, 0.85, 1.0
        end
        gfx.setfont(6, "Arial", math.max(11, math.floor(11 * scale)), 98)
        local qw, qh = gfx.measurestr("?")
        gfx.x = q_x + (q_w - qw) / 2
        gfx.y = q_y + (q_h - qh) / 2
        gfx.drawstr("?")
        gfx.setfont(1, "Arial", math.max(14, math.floor(16 * scale)), 98) -- Ripristina font riga

        -- Valore a destra (Giallo chiaro brillante / Oro)
        local val_str = p.is_float and string.format("%.2f %s", p.val, p.unit) or string.format("%d %s", p.val, p.unit)
        local vw, vh = gfx.measurestr(val_str)
        gfx.r, gfx.g, gfx.b = 1.0, 0.88, 0.35
        gfx.x = rx + row_w - vw - math.floor(12 * scale)
        gfx.y = ry + math.floor(5 * scale)
        gfx.drawstr(val_str)

        -- Linea dello Slider Sottile (Minimalista + 20% Più Visibile)
        local track_x = rx + math.floor(12 * scale)
        local track_y = ry + math.floor(33 * scale)
        local track_w = row_w - math.floor(24 * scale)
        local track_h = math.max(4, math.floor(5 * scale))

        -- Sfondo solco scuro
        gfx.r, gfx.g, gfx.b = 0.07, 0.08, 0.10
        draw_round_rect(track_x, track_y, track_w, track_h, 2, true)

        -- Bordino solco +20% più visibile e brillante
        gfx.r, gfx.g, gfx.b = 0.60, 0.65, 0.75
        draw_round_rect(track_x, track_y, track_w, track_h, 2, false)

        local norm = math.max(0.0, math.min(1.0, (p.val - p.min) / (p.max - p.min)))
        local fill_w = math.floor(norm * track_w)

        -- Barra attiva violetto luminescente vivida
        if fill_w > 0 then
            gfx.r, gfx.g, gfx.b = 0.85, 0.42, 1.0
            draw_round_rect(track_x + 1, track_y + 1, fill_w, track_h - 2, 2, true)
        end

        -- Cursore visivo arrotondato (Pill/Capsule)
        local handle_w = math.max(8, math.floor(12 * scale))
        local handle_h = math.max(16, math.floor(20 * scale))
        local handle_x = track_x + fill_w - math.floor(handle_w / 2)
        local handle_y = track_y + math.floor((track_h - handle_h) / 2)

        if handle_x < track_x then handle_x = track_x end
        if handle_x + handle_w > track_x + track_w then handle_x = track_x + track_w - handle_w end

        local mouse_on_slider = (gfx.mouse_x >= track_x - 6 and gfx.mouse_x <= track_x + track_w + 6 and
                                 gfx.mouse_y >= ry + 22 and gfx.mouse_y <= ry + row_h + 4)

        if on_q then
            hovered_tooltip = p.tooltip
        end
        if on_q and clicked then
            any_q_clicked = true
            if locked_tooltip == p.tooltip then
                locked_tooltip = nil
            else
                locked_tooltip = p.tooltip
            end
        end

        if mouse_on_slider or dragging_param == p then
            gfx.r, gfx.g, gfx.b = 1.0, 0.78, 0.22 -- Arancio oro
        else
            gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0   -- Bianco
        end
        draw_round_rect(handle_x, handle_y, handle_w, handle_h, 4, true)

        -- Bordino del cursore +20% più contrastato
        gfx.r, gfx.g, gfx.b = 0.25, 0.28, 0.35
        draw_round_rect(handle_x, handle_y, handle_w, handle_h, 4, false)

        if mouse_on_slider and clicked then
            dragging_param = p
        end

        if dragging_param == p and mouse_down then
            local raw_norm = (gfx.mouse_x - track_x) / track_w
            raw_norm = math.max(0.0, math.min(1.0, raw_norm))
            local raw_val = p.min + raw_norm * (p.max - p.min)
            local stepped_val = round(raw_val / p.step) * p.step
            p.val = math.max(p.min, math.min(p.max, round(stepped_val, 2)))
        end

        if on_row and mouse_wheel ~= 0 then
            local delta = (mouse_wheel > 0) and p.step or -p.step
            p.val = math.max(p.min, math.min(p.max, round(p.val + delta, 2)))
        end

        if on_row and middle_clicked then
            p.val = p.def
            status_msg = "Resettato a default: " .. p.name
            status_is_err = false
        end
    end

    -- 6. Stato / Info (Font Uniforme Grande e Bianco)
    local target_items = GetTargetItems()
    local sel_count = #target_items
    local status_y = start_y + (7 * row_h) + math.floor(4 * scale)

    if status_msg ~= "" then
        if status_is_err then
            gfx.r, gfx.g, gfx.b = 1.0, 0.45, 0.45
        else
            gfx.r, gfx.g, gfx.b = 0.45, 1.0, 0.55
        end
        local sw, sh = gfx.measurestr(status_msg)
        gfx.x = (gfx.w - sw) / 2
        gfx.y = status_y
        gfx.drawstr(status_msg)
    else
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        local info_str
        if sel_count > 1 then
            info_str = string.format("Blocchi audio rilevati: %d", sel_count)
        elseif sel_count == 1 then
            info_str = "Audio rilevato (analisi continua attiva)"
        else
            info_str = "Nessun item selezionato (seleziona un item audio)"
        end
        local iw, ih = gfx.measurestr(info_str)
        gfx.x = (gfx.w - iw) / 2
        gfx.y = status_y
        gfx.drawstr(info_str)
    end

    local hint_str = "Rotellina = Regola | Clic rotellina = Reset singolo"
    gfx.r, gfx.g, gfx.b = 0.85, 0.88, 0.92
    local hw, hh = gfx.measurestr(hint_str)
    gfx.x = (gfx.w - hw) / 2
    gfx.y = status_y + math.floor(22 * scale)
    gfx.drawstr(hint_str)

    -- 7. Pulsanti di Azione in Basso
    local btn_y = status_y + math.floor(48 * scale)
    local apply_w = math.floor(135 * scale) -- Viola compatto
    local apply_h = math.floor(32 * scale)

    local report_w = math.floor(95 * scale) -- Azzurro Ciano ANALIZZA
    local report_h = apply_h

    local wheel_w = math.floor(125 * scale) -- Verde Smeraldo WHEEL EDIT
    local wheel_h = apply_h

    local cancel_w = math.floor(75 * scale) -- Grigio CHIUDI
    local cancel_h = apply_h

    local btn_gap = math.floor(7 * scale)
    local total_btn_w = apply_w + report_w + wheel_w + cancel_w + (btn_gap * 3)
    local apply_x = math.floor((gfx.w - total_btn_w) / 2)
    local report_x = apply_x + apply_w + btn_gap
    local wheel_x = report_x + report_w + btn_gap
    local cancel_x = wheel_x + wheel_w + btn_gap

    local on_apply = (gfx.mouse_x >= apply_x and gfx.mouse_x <= apply_x + apply_w and
                      gfx.mouse_y >= btn_y and gfx.mouse_y <= btn_y + apply_h)
    local on_report = (gfx.mouse_x >= report_x and gfx.mouse_x <= report_x + report_w and
                       gfx.mouse_y >= btn_y and gfx.mouse_y <= btn_y + report_h)
    local on_wheel = (gfx.mouse_x >= wheel_x and gfx.mouse_x <= wheel_x + wheel_w and
                      gfx.mouse_y >= btn_y and gfx.mouse_y <= btn_y + wheel_h)
    local on_cancel = (gfx.mouse_x >= cancel_x and gfx.mouse_x <= cancel_x + cancel_w and
                       gfx.mouse_y >= btn_y and gfx.mouse_y <= btn_y + cancel_h)

    if on_wheel then
        hovered_tooltip = tooltip_wheel_btn
    end

    -- PULSANTE APPLICA (VIOLETTO, COMPATTO ED ELEGANTE)
    if on_apply then
        gfx.r, gfx.g, gfx.b = 0.68, 0.32, 0.96
    else
        gfx.r, gfx.g, gfx.b = 0.54, 0.22, 0.84
    end
    draw_round_rect(apply_x, btn_y, apply_w, apply_h, 7, true)
    -- Bordo lilla luminoso
    gfx.r, gfx.g, gfx.b = 0.92, 0.70, 1.0
    draw_round_rect(apply_x, btn_y, apply_w, apply_h, 7, false)

    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0 -- Scritta bianca
    local ap_str = "APPLICA"
    local aw, ah = gfx.measurestr(ap_str)
    gfx.x = apply_x + (apply_w - aw) / 2
    gfx.y = btn_y + (apply_h - ah) / 2
    gfx.drawstr(ap_str)

    -- PULSANTE ANALIZZA (AZZURRO CIANO LUMINOSO)
    if on_report then
        gfx.r, gfx.g, gfx.b = 0.22, 0.62, 0.95
    else
        gfx.r, gfx.g, gfx.b = 0.12, 0.46, 0.76
    end
    draw_round_rect(report_x, btn_y, report_w, report_h, 7, true)
    -- Bordo ciano luminoso
    gfx.r, gfx.g, gfx.b = 0.45, 0.82, 1.0
    draw_round_rect(report_x, btn_y, report_w, report_h, 7, false)

    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local rep_str = "ANALIZZA"
    local rw, rh = gfx.measurestr(rep_str)
    gfx.x = report_x + (report_w - rw) / 2
    gfx.y = btn_y + (report_h - rh) / 2
    gfx.drawstr(rep_str)

    -- PULSANTE ELASTIC WHEEL (VERDE SMERALDO, MICRO-EDITING TIMELINE)
    if on_wheel then
        gfx.r, gfx.g, gfx.b = 0.18, 0.65, 0.40
    else
        gfx.r, gfx.g, gfx.b = 0.12, 0.50, 0.30
    end
    draw_round_rect(wheel_x, btn_y, wheel_w, wheel_h, 7, true)
    -- Bordo smeraldo brillante
    gfx.r, gfx.g, gfx.b = 0.35, 1.0, 0.60
    draw_round_rect(wheel_x, btn_y, wheel_w, wheel_h, 7, false)

    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local wh_str = "WHEEL EDIT"
    local ww, wh = gfx.measurestr(wh_str)
    gfx.x = wheel_x + (wheel_w - ww) / 2
    gfx.y = btn_y + (wheel_h - wh) / 2
    gfx.drawstr(wh_str)

    -- PULSANTE CHIUDI (CON BORDI ARROTONDATI)
    if on_cancel then
        gfx.r, gfx.g, gfx.b = 0.38, 0.40, 0.46
    else
        gfx.r, gfx.g, gfx.b = 0.25, 0.26, 0.30
    end
    draw_round_rect(cancel_x, btn_y, cancel_w, cancel_h, 8, true)
    -- Bordo +20% più luminoso
    gfx.r, gfx.g, gfx.b = 0.70, 0.74, 0.82
    draw_round_rect(cancel_x, btn_y, cancel_w, cancel_h, 8, false)

    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local cl_str = "CHIUDI"
    local cw, ch = gfx.measurestr(cl_str)
    gfx.x = cancel_x + (cancel_w - cw) / 2
    gfx.y = btn_y + (cancel_h - ch) / 2
    gfx.drawstr(cl_str)


    -- Azione APPLICA
    if (on_apply and clicked) or (char == 13) then
        local target_items = GetTargetItems()
        if #target_items == 0 then
            status_msg = "Attenzione: nessun item selezionato!"
            status_is_err = true
        else
            reaper.PreventUIRefresh(1)
            reaper.Undo_BeginBlock()

            local t_min_ms = params[1].val
            local t_weak_ms = params[2].val
            local t_strong_ms = params[3].val
            local mult_word = params[4].val
            local mult_weak = params[5].val
            local mult_strong = params[6].val
            local fade_ms = params[7].val

            local success, cw, c_wk, c_st, delta_sec, err_msg = AdjustPauses(
                target_items, t_min_ms, t_weak_ms, t_strong_ms, mult_word, mult_weak, mult_strong, fade_ms
            )

            reaper.Undo_EndBlock("Speech Pause Adjuster (3-Tier)", -1)
            reaper.PreventUIRefresh(-1)
            reaper.UpdateArrange()

            if success then
                local delta_str = delta_sec >= 0 and string.format("+%.2fs", delta_sec) or string.format("%.2fs", delta_sec)
                status_msg = string.format("Fatto! P: %d, V: %d, .: %d | Variazione: %s", cw, c_wk, c_st, delta_str)
                status_is_err = false
                save_all_settings()
                reaper.SetExtState("SpeechPauseReport", "need_refresh", "1", false)
            else
                status_msg = err_msg or "Errore durante l'elaborazione."
                status_is_err = true
            end
        end
    end

    -- Azione ANALIZZA (Apre la seconda scheda con Calamita)
    if on_report and clicked then
        open_report_window()
        status_msg = "Aperto Report Analitico con Calamita"
        status_is_err = false
    end

    -- Azione ELASTIC WHEEL (Apre strumento micro-editing timeline)
    if on_wheel and clicked then
        open_wheel_window()
        status_msg = "Aperto Elastic Wheel: Clicca su una pausa nella timeline!"
        status_is_err = false
    end


    -- Azione CHIUDI
    if on_cancel and clicked then
        save_all_settings()
        return
    end

    -- Dismiss tooltip locked state se si clicca altrove
    if clicked and not any_q_clicked then
        locked_tooltip = nil
    end

    -- Disegna Popup / Tooltip Informativo Completo in Primo Piano
    local active_tip = locked_tooltip or (hovered_tooltip and (gfx.mouse_cap & 1 == 0) and hovered_tooltip)
    if active_tip then
        draw_popup_tooltip(active_tip, scale)
    end

    prev_click = (mouse_down and 1 or 0)
    prev_middle = (middle_down and 1 or 0)
    gfx.update()
    reaper.defer(main_gui)
end

-- Avvio
main_gui()
