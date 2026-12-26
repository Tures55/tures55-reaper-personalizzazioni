--[[
 * ReaScript Name: Speech Pause Report (Analytical Panel with Magnet Snapping)
 * Description: Scheda analitica dettagliata delle pause del parlato.
 *              Mostra statistiche per categoria (Micro-pause, Virgole, Punti),
 *              elenco scorrevole di tutte le pause trovate, e funzione CALAMITA
 *              per agganciarsi magneticamente a destra del pannello principale.
 * Version: 1.0.0
--]]

if reaper.set_action_options then
    reaper.set_action_options(1)
end

local function round(val, dec)
    local mult = 10 ^ (dec or 0)
    return math.floor(val * mult + 0.5) / mult
end

local function format_time(sec)
    local m = math.floor(sec / 60)
    local s = sec - (m * 60)
    return string.format("%02d:%05.2f", m, s)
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
-- Sezioni ExtState e Parametri
-- ============================================================================
local ext_main = "SpeechPauseAdjuster"
local ext_report = "SpeechPauseReport"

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
-- Rilevamento Pause nel Segnale Audio (Decodifica Diretta AudioAccessor + Picchi)
-- ============================================================================
local function amp_to_db(v)
    if v <= 0 then return -150.0 end
    return 20 * math.log(v, 10)
end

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
                local MAX_BACKDATE_FRAMES = 40 -- tetto di sicurezza: 200ms massimi di risalita adattiva
                local thresh_speech_start_0 = LocalThresholds(1)
                local in_speech = (peaks_5ms[1] or 0) >= thresh_speech_start_0
                local silence_start_frame = in_speech and 0 or 1
                local silent_frames_count = 0
                -- "Prova del nove": tiene traccia del picco di ampiezza massimo raggiunto
                -- durante ogni pausa confermata, per calcolare quanto era vicina alla soglia
                -- di "inizio parola" (margine in dB). Un margine piccolo o negativo significa
                -- che quel silenzio ha sfiorato la soglia -> merita un ascolto di verifica.
                local pending_max_amp = 0
                local silence_max_amp = 0

                for i = 1, #peaks_5ms do
                    local amp = peaks_5ms[i]
                    local thresh_speech_start, thresh_speech_end = LocalThresholds(i)
                    if in_speech then
                        if amp < thresh_speech_end then
                            silent_frames_count = silent_frames_count + 1
                            pending_max_amp = (silent_frames_count == 1) and amp or math.max(pending_max_amp, amp)
                            if silent_frames_count >= hangover_frames then
                                in_speech = false
                                silence_start_frame = i - silent_frames_count + 1
                                silence_max_amp = pending_max_amp
                            end
                        else
                            -- Non azzerare di colpo: un singolo picco isolato (rumore/riverbero
                            -- della coda della parola) non deve cancellare tutto il progresso
                            -- verso la conferma del silenzio, altrimenti una coda rumorosa
                            -- ritarda la dichiarazione di "inizio pausa" ben oltre il vero
                            -- inizio del silenzio, lasciando fuori dalla pausa silenzio reale.
                            -- Un ritorno sostenuto del parlato (più frame sopra soglia di fila)
                            -- continua invece a smaltire il conteggio rapidamente.
                            silent_frames_count = math.max(0, silent_frames_count - 2)
                            if silent_frames_count == 0 then pending_max_amp = 0 end
                        end
                    else
                        if amp >= thresh_speech_start then
                            in_speech = true
                            silent_frames_count = 0
                            -- Backdating ADATTIVO (non piu' un numero fisso di ms): risali
                            -- finche' l'ampiezza resta sopra la soglia di "fine parola" — cioe'
                            -- finche' l'attacco della parola e' gia' iniziato, anche se sale
                            -- gradualmente — fino a trovare un frame davvero silenzioso, con
                            -- un tetto di sicurezza per non mangiarsi una pausa breve intera.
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
                                    duration_sec = dur_sec,
                                    margin_db = amp_to_db(thresh_speech_start) - amp_to_db(silence_max_amp)
                                })
                            end
                            silence_max_amp = 0
                        else
                            -- Aggiorna il picco SOLO sui frame che restano sotto soglia: il frame
                            -- che fa scattare il ritorno al parlato (sopra) va escluso, altrimenti
                            -- il margine risulterebbe quasi sempre negativo per costruzione.
                            silence_max_amp = math.max(silence_max_amp, amp)
                        end
                    end
                end

                if not in_speech and silence_start_frame > 0 then
                    local dur_sec = (#peaks_5ms - silence_start_frame + 1) * frame_sec
                    if dur_sec >= t_min_sec then
                        local _, thresh_speech_end_last = LocalThresholds(#peaks_5ms)
                        table.insert(silences, {
                            pos_sec = item_pos + aa_start + (silence_start_frame - 1) * frame_sec,
                            margin_db = amp_to_db(thresh_speech_end_last) - amp_to_db(silence_max_amp) + 6.0, -- stima approssimata: fine file, nessuna parola successiva da cui backdatare la soglia esatta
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
-- Motore di Analisi Ibrido (Inter-Item Gaps + Audio Waveform Silences)
-- ============================================================================
local function AnalyzeSpeech()
    local items = GetTargetItems()
    local count = #items

    local t_min_ms = tonumber(reaper.GetExtState(ext_main, "t_min")) or 110
    local t_weak_ms = tonumber(reaper.GetExtState(ext_main, "t_weak")) or 220
    local t_strong_ms = tonumber(reaper.GetExtState(ext_main, "t_strong")) or 550
    local mult_word = tonumber(reaper.GetExtState(ext_main, "m_word")) or 1.00
    local mult_weak = tonumber(reaper.GetExtState(ext_main, "m_weak")) or 0.75
    local mult_strong = tonumber(reaper.GetExtState(ext_main, "m_strong")) or 1.10

    local t_min_sec = t_min_ms / 1000.0
    local t_weak_sec = t_weak_ms / 1000.0
    local t_strong_sec = t_strong_ms / 1000.0

    local report = {
        total_items = count,
        total_pauses = 0,
        risky_count = 0,
        pauses = {},
        word = { count = 0, total_ms = 0, min_ms = 999999, max_ms = 0, avg_ms = 0 },
        weak = { count = 0, total_ms = 0, min_ms = 999999, max_ms = 0, avg_ms = 0 },
        strong = { count = 0, total_ms = 0, min_ms = 999999, max_ms = 0, avg_ms = 0 },
        orig_total_pause_sec = 0.0,
        new_total_pause_sec = 0.0,
        delta_sec = 0.0,
        params = {
            t_min = t_min_ms,
            t_weak = t_weak_ms,
            t_strong = t_strong_ms,
            m_word = mult_word,
            m_weak = mult_weak,
            m_strong = mult_strong,
        }
    }

    if count == 0 then
        return report
    end

    -- Gap fisici tra un item e il successivo (spazio vuoto vero, nessuna ambiguità)
    local inter_item_gaps = {}
    if count >= 2 then
        local prev_end = reaper.GetMediaItemInfo_Value(items[1], "D_POSITION") + reaper.GetMediaItemInfo_Value(items[1], "D_LENGTH")
        for i = 2, count do
            local start_p = reaper.GetMediaItemInfo_Value(items[i], "D_POSITION")
            local len_p = reaper.GetMediaItemInfo_Value(items[i], "D_LENGTH")
            local gap = start_p - prev_end
            if gap >= t_min_sec then
                table.insert(inter_item_gaps, { pos_sec = prev_end, duration_sec = gap })
            end
            -- Il piu' lontano: un item corto dentro uno lungo non apre un vuoto
            prev_end = math.max(prev_end, start_p + len_p)
        end
    end

    -- Silenzio interno alla waveform di OGNI item, sempre — anche con molti item
    -- già pre-tagliati: un item può avere silenzio residuo attaccato al proprio
    -- bordo (es. dopo un taglio dell'Adjuster) che il solo gap fisico tra item
    -- non vede, lasciando quel pezzo di silenzio reale fuori dal conteggio.
    local raw_pauses = {}
    for _, itm in ipairs(items) do
        local sil = DetectSilencesInItem(itm, t_min_sec)
        for _, s in ipairs(sil) do
            table.insert(raw_pauses, s)
        end
    end
    for _, g in ipairs(inter_item_gaps) do
        table.insert(raw_pauses, g)
    end
    table.sort(raw_pauses, function(a, b) return a.pos_sec < b.pos_sec end)

    -- Un silenzio continuo reale può risultare spezzato in più voci (coda-item +
    -- gap + testa-item successivo): le fondiamo in una sola se si toccano o si
    -- sovrappongono, cosi' viene contato e classificato per quello che è davvero.
    local MERGE_EPS = 0.002 -- 2ms di tolleranza per arrotondamenti in virgola mobile
    local merged = {}
    for _, p in ipairs(raw_pauses) do
        local last = merged[#merged]
        if last and p.pos_sec <= (last.pos_sec + last.duration_sec + MERGE_EPS) then
            local last_end = last.pos_sec + last.duration_sec
            local p_end = p.pos_sec + p.duration_sec
            last.duration_sec = math.max(last_end, p_end) - last.pos_sec
            if last.margin_db == nil then
                last.margin_db = p.margin_db
            elseif p.margin_db ~= nil then
                last.margin_db = math.min(last.margin_db, p.margin_db)
            end
        else
            table.insert(merged, { pos_sec = p.pos_sec, duration_sec = p.duration_sec, margin_db = p.margin_db })
        end
    end
    raw_pauses = merged

    for _, p in ipairs(raw_pauses) do
        report.total_pauses = report.total_pauses + 1
        local gap_ms = math.floor(p.duration_sec * 1000 + 0.5)
        local tier_name = ""
        local mult = 1.0

        if p.duration_sec < t_weak_sec then
            tier_name = "Parola"
            mult = mult_word
            report.word.count = report.word.count + 1
            report.word.total_ms = report.word.total_ms + gap_ms
            if gap_ms < report.word.min_ms then report.word.min_ms = gap_ms end
            if gap_ms > report.word.max_ms then report.word.max_ms = gap_ms end
        elseif p.duration_sec < t_strong_sec then
            tier_name = "Virgola"
            mult = mult_weak
            report.weak.count = report.weak.count + 1
            report.weak.total_ms = report.weak.total_ms + gap_ms
            if gap_ms < report.weak.min_ms then report.weak.min_ms = gap_ms end
            if gap_ms > report.weak.max_ms then report.weak.max_ms = gap_ms end
        else
            tier_name = "Punto"
            mult = mult_strong
            report.strong.count = report.strong.count + 1
            report.strong.total_ms = report.strong.total_ms + gap_ms
            if gap_ms < report.strong.min_ms then report.strong.min_ms = gap_ms end
            if gap_ms > report.strong.max_ms then report.strong.max_ms = gap_ms end
        end

        local new_gap = math.max(0.005, p.duration_sec * mult)
        local new_gap_ms = math.floor(new_gap * 1000 + 0.5)

        report.orig_total_pause_sec = report.orig_total_pause_sec + p.duration_sec
        report.new_total_pause_sec = report.new_total_pause_sec + new_gap

        if p.margin_db and p.margin_db < 2.0 then
            report.risky_count = report.risky_count + 1
        end

        table.insert(report.pauses, {
            index = report.total_pauses,
            pos_sec = p.pos_sec,
            orig_ms = gap_ms,
            tier = tier_name,
            new_ms = new_gap_ms,
            delta_ms = new_gap_ms - gap_ms,
            margin_db = p.margin_db -- nil per i gap fisici tra item: li' non c'e' ambiguita', e' spazio vuoto vero
        })
    end

    report.delta_sec = report.new_total_pause_sec - report.orig_total_pause_sec

    if report.word.count > 0 then
        report.word.avg_ms = math.floor(report.word.total_ms / report.word.count + 0.5)
    else
        report.word.min_ms = 0
    end

    if report.weak.count > 0 then
        report.weak.avg_ms = math.floor(report.weak.total_ms / report.weak.count + 0.5)
    else
        report.weak.min_ms = 0
    end

    if report.strong.count > 0 then
        report.strong.avg_ms = math.floor(report.strong.total_ms / report.strong.count + 0.5)
    else
        report.strong.min_ms = 0
    end

    return report
end

-- ============================================================================
-- Configurazione Finestra e Calamita Snapping
-- ============================================================================
local win_name = "Speech Pause Report"

-- Stato Calamita (1 = Agganciata a destra del pannello principale, 0 = Libera)
local magnet_active = (reaper.GetExtState(ext_report, "magnet") ~= "0")

local function GetMotherWindowInfo()
    local hwnd_m = reaper.JS_Window_Find and reaper.JS_Window_Find("Speech Pause Adjuster", true)
    if hwnd_m and reaper.JS_Window_GetRect then
        local ok, ml, mt, mr, mb = reaper.JS_Window_GetRect(hwnd_m)
        if ok and (mr - ml) > 100 and (mb - mt) > 100 then
            return hwnd_m, ml, mt, mr, mb, (mr - ml), (mb - mt)
        end
    end
    -- Fallback su ExtState se hwnd_m non trovato
    local mx = tonumber(reaper.GetExtState(ext_main, "win_x")) or 450
    local my = tonumber(reaper.GetExtState(ext_main, "win_y")) or 200
    local mw = tonumber(reaper.GetExtState(ext_main, "win_w")) or 480
    local mh = tonumber(reaper.GetExtState(ext_main, "win_h")) or 600
    return nil, mx, my, mx + mw + 16, my + mh + 39, mw + 16, mh + 39
end

local function GetSnappedBounds(report_w)
    local _, ml, mt, mr, mb, mw, mh = GetMotherWindowInfo()
    local target_w = report_w or 480
    local target_h = mh     -- COPIA PERFETTAMENTE L'ALTEZZA DELLA FINESTRA MADRE!
    -- Su Windows 10/11, le finestre hanno 7px di ombra invisibile per lato.
    -- mr - 13 garantisce esattamente 2 pixel di spazio visivo tra i bordi (ultra compatto).
    local target_x = mr - 13
    local target_y = mt     -- Esattamente lo stesso allineamento in alto!

    -- Area utile reale del monitor su cui si trova la finestra madre (multi-monitor safe,
    -- sostituisce il precedente controllo con soglia fissa a 3400px che non funzionava sui monitor standard)
    local vl, vt, vr, vb = target_x, target_y, target_x + target_w, target_y + target_h
    if reaper.my_getViewport then
        vl, vt, vr, vb = reaper.my_getViewport(target_x, target_y, target_x + target_w, target_y + target_h,
            target_x, target_y, target_x + target_w, target_y + target_h, false)
    end

    -- Se esce a destra dell'area utile del monitor, aggancia a sinistra della finestra madre
    if (target_x + target_w) > vr then
        target_x = math.max(vl + 10, ml - target_w + 13)
    end
    -- Clamp verticale entro l'area utile del monitor
    if target_y < vt then
        target_y = vt
    elseif (target_y + target_h) > vb then
        target_y = math.max(vt, vb - target_h)
    end

    return math.floor(target_x), math.floor(target_y), math.floor(target_w), math.floor(target_h)
end

local _, ml, mt, mr, mb, mw, mh = GetMotherWindowInfo()
local client_target_h = math.max(500, math.floor(mh - 39))
local win_w = 590
local win_h = client_target_h

local snap_x, snap_y, snap_w, snap_h = GetSnappedBounds(win_w)

local initial_x, initial_y, initial_w, initial_h
if magnet_active then
    initial_x, initial_y, initial_w, initial_h = snap_x, snap_y, snap_w, snap_h
else
    local sx = tonumber(reaper.GetExtState(ext_report, "win_x"))
    local sy = tonumber(reaper.GetExtState(ext_report, "win_y"))
    if sx and sx > 30 and sy and sy > 30 then
        initial_x, initial_y, initial_w, initial_h = sx, sy, snap_w, snap_h
    else
        initial_x, initial_y, initial_w, initial_h = snap_x, snap_y, snap_w, snap_h
    end
end

-- Cursore di modifica/riproduzione reso rosso vivo durante la verifica delle pause, per
-- individuarlo meglio quando si clicca su una riga della tabella. reaper.SetThemeColor
-- agisce sullo stato GLOBALE di REAPER (non solo su questo script): un contatore in
-- ExtState (non persistito su disco) garantisce che il colore originale venga catturato
-- solo alla prima apertura e ripristinato solo all'ultima chiusura, anche con piu'
-- istanze del pannello aperte insieme.
local CURSOR_COLOR_EXTSTATE = "SpeechPauseReport_CursorColor"
local CURSOR_THEME_KEYS = { "col_cursor", "col_cursor2", "playcursor_color" }

local function ApplyBrightCursorColor()
    local count = tonumber(reaper.GetExtState(CURSOR_COLOR_EXTSTATE, "instances")) or 0
    if count == 0 then
        local saved = {}
        for _, key in ipairs(CURSOR_THEME_KEYS) do
            saved[#saved + 1] = key .. "=" .. tostring(reaper.GetThemeColor(key, 0))
        end
        reaper.SetExtState(CURSOR_COLOR_EXTSTATE, "orig_colors", table.concat(saved, ";"), false)
    end
    reaper.SetExtState(CURSOR_COLOR_EXTSTATE, "instances", tostring(count + 1), false)

    local red = reaper.ColorToNative(255, 25, 25)
    for _, key in ipairs(CURSOR_THEME_KEYS) do
        reaper.SetThemeColor(key, red, 0)
    end
    reaper.UpdateArrange()
end

local function RestoreCursorColor()
    local count = (tonumber(reaper.GetExtState(CURSOR_COLOR_EXTSTATE, "instances")) or 1) - 1
    if count <= 0 then
        local saved = reaper.GetExtState(CURSOR_COLOR_EXTSTATE, "orig_colors")
        if saved and saved ~= "" then
            for pair in saved:gmatch("[^;]+") do
                local key, val = pair:match("^(.-)=(-?%d+)$")
                if key and val then
                    reaper.SetThemeColor(key, tonumber(val), 0)
                end
            end
        end
        reaper.DeleteExtState(CURSOR_COLOR_EXTSTATE, "orig_colors", false)
        reaper.DeleteExtState(CURSOR_COLOR_EXTSTATE, "instances", false)
    else
        reaper.SetExtState(CURSOR_COLOR_EXTSTATE, "instances", tostring(count), false)
    end
    reaper.UpdateArrange()
end

ApplyBrightCursorColor()

gfx.init(win_name, win_w, win_h, 0, initial_x, initial_y)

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
            local px = ok and cl or initial_x
            local py = ok and ct or initial_y
            reaper.JS_Window_SetPosition(hwnd, px, py, w or initial_w, h or initial_h)
        end
    end
end

EnsureWindowStyles(initial_w, initial_h)

local prev_click = 0
local scroll_offset = 0
local current_data = AnalyzeSpeech()

local last_m_left = ml
local last_m_top = mt
local last_m_right = mr
local last_m_bottom = mb

local last_valid_x = initial_x
local last_valid_y = initial_y

local function save_report_settings()
    if last_valid_x and last_valid_x > 30 and last_valid_y and last_valid_y > 30 then
        reaper.SetExtState(ext_report, "win_x", tostring(math.floor(last_valid_x)), true)
        reaper.SetExtState(ext_report, "win_y", tostring(math.floor(last_valid_y)), true)
    end
    reaper.SetExtState(ext_report, "magnet", magnet_active and "1" or "0", true)
end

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

local function CreatePauseRegions(data)
    ClearPauseRegions()
    if not data or not data.pauses or #data.pauses == 0 then return 0 end
    local color = reaper.ColorToNative(30, 190, 255) | 0x1000000
    for i, p in ipairs(data.pauses) do
        local name = string.format("⏸ %d ms (#%d)", p.orig_ms, i)
        local dur = p.duration_sec or (p.orig_ms / 1000.0)
        reaper.AddProjectMarker2(0, true, p.pos_sec, p.pos_sec + dur, name, -1, color)
    end
    reaper.UpdateTimeline()
    regions_active = true
    return #data.pauses
end

local function on_exit()
    if regions_active then
        ClearPauseRegions()
    end
    RestoreCursorColor()
    save_report_settings()
end
reaper.atexit(on_exit)

-- ============================================================================
-- Main Loop della Finestra Report
-- ============================================================================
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

local tooltip_rep_magnet = {
    title = "Calamita Magnetica Intelligente",
    badge = "Docking Automatico 2px",
    sections = {
        { tag = "COS'È QUESTA FUNZIONE", text = "Funzione di aggancio magnetico assistito che allinea e incolla istantaneamente questo pannello analitico al lato destro della finestra madre ('Speech Pause Adjuster')." },
        { tag = "COSA FA FISICAMENTE", text = "• Allineamento: mantiene una distanza visiva perfetta di esattamente 2 pixel senza sovrapposizioni né fessure sgradevoli.\n• Altezza dinamica: copia e adatta in tempo reale l'altezza della finestra madre pixel per pixel, garantendo una visualizzazione affiancata pulita e professionale." },
        { tag = "COME SI USA", text = "• Per staccare: trascina la finestra con il mouse verso destra o lontano dalla madre (>80px).\n• Per riagganciare: riavvicina la finestra al bordo destro (<35px) o fai clic su questo pulsante [Calamita].\n• Lo stato ON/OFF e la posizione vengono memorizzati automaticamente." }
    }
}

local tooltip_rep_close = {
    title = "Chiudi Finestra Report",
    badge = "Uscita Veloce",
    sections = {
        { tag = "COS'È", text = "Salva la configurazione corrente (coordinate finestra e stato calamita) e chiude questo pannello." },
        { tag = "COME RIAPRIRE", text = "Puoi riaprire il report in qualunque momento premendo il tasto 'ANALIZZA' nel pannello principale comandi." }
    }
}

local tooltip_rep_overview = {
    title = "Report Analitico del Parlato",
    badge = "Diagnosi Audio Completa",
    sections = {
        { tag = "COS'È E A COSA SERVE", text = "È il modulo diagnostico di Speech Pause Adjuster: scansiona il parlato ed effettua una radiografia acustica millisecondo per millisecondo di ogni singola pausa presente nella registrazione audio." },
        { tag = "COSA FA SUL PROGETTO", text = "Calcola in tempo reale la simulazione matematica esatta di come i cursori del pannello madre modificheranno il brano: mostra quante pause verranno ridotte, la durata prima/dopo e i secondi effettivi guadagnati sulla traccia." },
        { tag = "NAVIGAZIONE AUDIO INTERATTIVA", text = "Fai clic su una qualsiasi riga della tabella in basso: REAPER sposterà all'istante l'Edit Cursor a quel secondo esatto della timeline, permettendoti di ascoltare la pausa prima e dopo!" }
    }
}

local function get_tooltip_word(data)
    local cur_tmin = (data and data.params and data.params.t_min) or 70
    local cur_tweak = (data and data.params and data.params.t_weak) or 220
    local cur_mult = (data and data.params and data.params.m_word) or 1.00
    local cur_cnt = (data and data.word and data.word.count) or 0
    local cur_avg = (data and data.word and data.word.avg_ms) or 0
    return {
        title = "Categoria 1: Micro-pause tra Parole",
        badge = string.format("%d ms ➔ %d ms (Mult: %.2fx)", cur_tmin, cur_tweak, cur_mult),
        sections = {
            { tag = "COS'È QUESTA VOCE", text = string.format("Rappresenta i micro-stacchi fonetici e le fisiologiche separazioni d'articolazione tra singole parole (intervallo da %d ms a %d ms). Nel file corrente ne sono state individuate %d, con una durata media di %d ms.", cur_tmin, cur_tweak, cur_cnt, cur_avg) },
            { tag = "COSA FA SUL PARLATO", text = "Nel parlato naturale, tra una parola e la successiva si creano minuscoli vuoti d'aria. Se questi intervalli vengono eliminati o accorciati a caso, le parole si fondono tra loro e la voce assume un tono metallico, affrettato o robotico ('effetto mitragliatrice')." },
            { tag = "COME AGISCE IL CONTROLLO", text = string.format("Il cursore '4. Mult. parole' del pannello principale (attualmente impostato a %.2fx) agisce su questo gruppo. Mantenere il valore a 1.00x garantisce la massima chiarezza e trasparenza fonetica senza incollare le sillabe.", cur_mult) },
            { tag = "CONSIGLIO D'USO", text = "Se l'oratore ha un ritmo sonnolento o scandisce eccessivamente le sillabe, riduci a 0.85x - 0.90x. Non scendere sotto 0.80x. Fai clic su questa scheda o sull'icona [?] per bloccare questa guida." }
        }
    }
end

local function get_tooltip_weak(data)
    local cur_tweak = (data and data.params and data.params.t_weak) or 220
    local cur_tstrong = (data and data.params and data.params.t_strong) or 550
    local cur_mult = (data and data.params and data.params.m_weak) or 0.75
    local cur_cnt = (data and data.weak and data.weak.count) or 0
    local cur_avg = (data and data.weak and data.weak.avg_ms) or 0
    return {
        title = "Categoria 2: Pause Medie (Virgole)",
        badge = string.format("%d ms ➔ %d ms (Mult: %.2fx)", cur_tweak, cur_tstrong, cur_mult),
        sections = {
            { tag = "COS'È QUESTA VOCE", text = string.format("Raggruppa le pause sintattiche intermedie: respiri veloci tra proposizioni, virgole, incisi e congiunzioni (intervallo da %d ms a %d ms). Nel file corrente ne sono state individuate %d, con una durata media di %d ms.", cur_tweak, cur_tstrong, cur_cnt, cur_avg) },
            { tag = "COSA FA SUL PARLATO", text = "Queste pause sono il punto debole tipico di chi legge o parla al microfono: contengono spesso inspirazioni prolungate o piccole esitazioni che appesantiscono l'ascolto e allungano inutilmente la registrazione." },
            { tag = "COME AGISCE IL CONTROLLO", text = string.format("Il cursore '5. Mult. virgole' (attualmente a %.2fx) accorcia selettivamente queste pause (a 0.75x vengono ridotte del 25%%). Questo produce un discorso serrato, fluido e autorevole eliminando i tempi morti.", cur_mult) },
            { tag = "CONSIGLIO D'USO", text = "0.75x è il bilanciamento ideale per podcast, audiolibri e doppiaggio: fornisce oltre il 60% dell'intero risparmio di tempo calcolato sulla timeline. Fai clic su questa scheda o sull'icona [?] per bloccare la guida." }
        }
    }
end

local function get_tooltip_strong(data)
    local cur_tstrong = (data and data.params and data.params.t_strong) or 550
    local cur_mult = (data and data.params and data.params.m_strong) or 1.10
    local cur_cnt = (data and data.strong and data.strong.count) or 0
    local cur_avg = (data and data.strong and data.strong.avg_ms) or 0
    return {
        title = "Categoria 3: Pause Lunghe (Punti)",
        badge = string.format("> %d ms (Mult: %.2fx)", cur_tstrong, cur_mult),
        sections = {
            { tag = "COS'È QUESTA VOCE", text = string.format("Identifica i silenzi ampi di fine periodo, punti fermi, cambi di argomento, paragrafi o esitazioni prolungate (oltre %d ms). Nel file corrente ne sono state individuate %d, con durata media di %d ms.", cur_tstrong, cur_cnt, cur_avg) },
            { tag = "COSA FA SUL PARLATO", text = "I punti fermi sono indispensabili all'ascoltatore per metabolizzare i concetti. Se vengono compressi indiscriminatamente, l'oratore sembra soffocare e non prendere mai fiato." },
            { tag = "COME AGISCE IL CONTROLLO", text = string.format("Il cursore '6. Mult. punti' (attualmente a %.2fx) permette di gestire separatamente queste pause: aumentandole (es. 1.10x) si dà respiro teatrale al testo, mentre riducendole (es. 0.80x) si adatta il parlato a format YouTube rapidi.", cur_mult) },
            { tag = "CONSIGLIO D'USO", text = "Per audiolibri mantieni 1.05x - 1.15x per dare solennità. Per corsi o video aziendali usa 0.85x. Fai clic su questa scheda o sull'icona [?] per bloccare la guida." }
        }
    }
end

local function get_tooltip_time_box(data)
    local delta_sec = (data and data.delta_sec) or 0.0
    local total_p = (data and data.total_pauses) or 0
    local sign = delta_sec >= 0 and "+" or ""
    return {
        title = "Bilancio Complessivo Durata Timeline",
        badge = string.format("Totale: %d pause | %s%.2fs", total_p, sign, delta_sec),
        sections = {
            { tag = "COS'È QUESTA SCHEDA", text = string.format("È il calcolatore matematico dell'impatto cumulativo sull'intero progetto audio. Mostra che su %d pause totali rilevate, l'applicazione dei parametri comporterà una variazione temporale netta di %s%.2f secondi.", total_p, sign, delta_sec) },
            { tag = "COSA FA REAPER SULLA TIMELINE", text = "Premendo 'APPLICA PAUSE' nel pannello principale, REAPER esegue un Ripple Edit non distruttivo: ritaglia o dilata la durata dei silenzi e fa scorrere a catena tutti i blocchi audio successivi richiudendo i buchi senza sfasare il montaggio." },
            { tag = "PROTEZIONE ANTI-CLICK E FADE", text = "Su ciascun taglio REAPER applica automaticamente una micro-dissolvenza incrociata (Fade parametrico) per scongiurare qualsiasi scoppiettio digitale o click sui passaggi per lo zero." },
            { tag = "SICUREZZA UNDO", text = "L'operazione crea un punto di ripristino dedicato nella cronologia di REAPER: puoi annullare in qualsiasi istante premendo Ctrl+Z." }
        }
    }
end

local tooltip_rep_tbl_header = {
    title = "Guida alle Colonne della Tabella",
    badge = "Ispezione Dettagliata Singola Pausa",
    sections = {
        { tag = "COS'È QUESTA TABELLA", text = "È il registro cronologico di tutte le pause riscontrate nel segnale, ordinate dal primo all'ultimo secondo del brano." },
        { tag = "SIGNIFICATO DELLE COLONNE", text = "• #: Indice sequenziale numerico della pausa.\n• Timeline: Minutaggio esatto in REAPER (minuti:secondi.centesimi) in cui si verifica il silenzio.\n• Attuale: Durata originale misurata prima dell'elaborazione (in ms).\n• Tipo: Categoria assegnata (Parola, Virgola, Punto).\n• Prevista: Nuova durata ricalcolata dopo l'applicazione del rispettivo moltiplicatore.\n• Margine (\"prova del nove\"): quanto il punto piu' rumoroso dentro la pausa era distante dalla soglia di 'inizio parola', in dB. Verde = silenzio sicuro. Arancio (<6dB) = borderline, consigliato un ascolto. Rosso (<2dB) = ha quasi toccato la soglia, verificare per primo. '--' = gap fisico tra due item separati, nessuna ambiguita' possibile." },
        { tag = "ASCOLTO IMMEDIATO CON UN CLIC", text = "Fai clic con il mouse su una qualsiasi riga della tabella per posizionare l'Edit Cursor di REAPER esattamente su quel silenzio e ascoltarlo all'istante sulla traccia!" },
        { tag = "SCORRIMENTO", text = "Usa la rotellina del mouse sopra la tabella per scorrere rapidamente verso l'alto o verso il basso l'elenco completo." }
    }
}

local tooltip_rep_refresh = {
    title = "Riscansiona Audio e Aggiorna Dati",
    badge = "Analisi Live",
    sections = {
        { tag = "COS'È E COSA FA", text = "Rilegge istantaneamente gli item audio selezionati in REAPER (la selezione è indispensabile), decodifica il segnale sonoro con l'AudioAccessor ad alta risoluzione e ricalcola tutte le statistiche." },
        { tag = "QUANDO USARLO", text = "• Se muovi i cursori o selezioni un altro preset nel pannello principale.\n• Se tagli, incolli o sposti manualmente blocchi audio sulla timeline.\n• Se selezioni un file o una traccia differente." }
    }
}

local tooltip_rep_close_btn = {
    title = "Chiudi Finestra Report",
    badge = "Uscita",
    sections = {
        { tag = "COS'È", text = "Salva la posizione della finestra e lo stato calamita nelle preferenze di REAPER e chiude questo pannello." },
        { tag = "COME RIAPRIRE", text = "Puoi riaprire questa scheda in qualunque istante premendo il pulsante 'ANALIZZA' nel pannello principale comandi." }
    }
}

local locked_tooltip = nil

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
        elseif s.tag:find("PARLATO") or s.tag:find("SEGNALE") or s.tag:find("PROGETTO") or s.tag:find("COLONNE") or s.tag:find("SIGNIFICATO") then
            gfx.r, gfx.g, gfx.b = 0.35, 0.85, 1.0
        elseif s.tag:find("EFFETTO") or s.tag:find("MOSTRA") or s.tag:find("SICUREZZA") or s.tag:find("CONTROLLO") or s.tag:find("ASCOLTO") or s.tag:find("NAVIGAZIONE") then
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

local current_font_scale = -1

local function update_fonts(scale)
    if math.abs(scale - current_font_scale) > 0.03 then
        current_font_scale = scale
        local unified_size = math.max(14, math.floor(16 * scale))
        gfx.setfont(1, "Arial", unified_size, 98) -- Titoli e Pulsanti
        gfx.setfont(2, "Arial", unified_size, 98) -- Dati e intestazioni
        gfx.setfont(3, "Arial", unified_size, 98) -- Tabella e righe
        gfx.setfont(4, "Arial", unified_size, 0)  -- Tooltip corpo (uguale ai widget)
        gfx.setfont(5, "Arial", unified_size, 98) -- Tooltip titoli sezioni
        gfx.setfont(6, "Arial", math.max(10, math.floor(11 * scale)), 98) -- Tooltip badge e [?]
    end
end

local function main_gui()
    local char = gfx.getchar()
    if char < 0 or char == 27 then -- Escape
        save_report_settings()
        return
    end

    local scale_w = gfx.w / 460.0
    local scale_h = gfx.h / 580.0
    local scale = math.max(0.88, math.min(scale_w, scale_h))
    update_fonts(scale)

    local mouse_down = (gfx.mouse_cap & 1) == 1
    local clicked = (mouse_down and prev_click == 0)
    local mouse_wheel = gfx.mouse_wheel
    gfx.mouse_wheel = 0

    local hovered_tooltip = nil
    local any_q_clicked = false

    frame_count = frame_count + 1
    if frame_count <= 5 then
        EnsureWindowStyles(gfx.w, gfx.h)
    end

    -- Traccia coordinate correnti della finestra
    local cur_x, cur_y = gfx.clienttoscreen(0, 0)
    if cur_x and cur_y and cur_x > 30 and cur_y > 30 and gfx.w >= 300 and gfx.h >= 300 then
        last_valid_x = cur_x
        last_valid_y = cur_y
    end

    -- Controllo aggiornamento richiesto dal pannello madre
    if reaper.GetExtState(ext_report, "need_refresh") == "1" then
        reaper.DeleteExtState(ext_report, "need_refresh", false)
        current_data = AnalyzeSpeech()
        scroll_offset = 0
    end

    -- GESTIONE CALAMITA (MAGNET SNAPPING DINAMICA & ADATTAMENTO ALTEZZA)
    local hwnd_m, ml, mt, mr, mb, mw, mh = GetMotherWindowInfo()
    if hwnd and reaper.JS_Window_GetRect and reaper.JS_Window_SetPosition then
        local ok, rl, rt, rr, rb = reaper.JS_Window_GetRect(hwnd)
        if ok then
            local cur_rep_w = math.max(440, rr - rl)
            local target_snap_x, target_snap_y, _, target_snap_h = GetSnappedBounds(cur_rep_w)

            if magnet_active then
                -- Se la finestra madre si è mossa o ridimensionata in altezza o larghezza
                local mother_changed = (ml ~= last_m_left or mt ~= last_m_top or mr ~= last_m_right or mb ~= last_m_bottom)
                if mother_changed and not is_dragging_win then
                    last_m_left, last_m_top, last_m_right, last_m_bottom = ml, mt, mr, mb
                    reaper.JS_Window_SetPosition(hwnd, target_snap_x, target_snap_y, cur_rep_w, target_snap_h)
                end

                -- Se l'utente trascina manualmente il report lontano dalla madre (>80px), stacca la calamita
                local dist = math.abs(rl - target_snap_x) + math.abs(rt - target_snap_y)
                if dist > 80 then
                    magnet_active = false
                end
            else
                -- Se la calamita è spenta ma l'utente trascina il report vicino al bordo della madre (<35px)
                local dist = math.abs(rl - target_snap_x) + math.abs(rt - target_snap_y)
                if dist < 35 and not is_dragging_win then
                    magnet_active = true
                    last_m_left, last_m_top, last_m_right, last_m_bottom = ml, mt, mr, mb
                    reaper.JS_Window_SetPosition(hwnd, target_snap_x, target_snap_y, cur_rep_w, target_snap_h)
                end
            end
        end
    end

    -- 1. Sfondo Finestra Grigio Scuro elegante
    gfx.r, gfx.g, gfx.b, gfx.a = 0.17, 0.18, 0.21, 1.0
    gfx.rect(0, 0, gfx.w, gfx.h, 1)

    -- 2. Bordo Pannello Arrotondato AZZURRO CIANO (Distingue il report!)
    local pad = 3
    local r_rad = math.floor(10 * scale)
    gfx.r, gfx.g, gfx.b = 0.20, 0.65, 1.0 -- Azzurro Ciano luminoso
    draw_round_rect(pad, pad, gfx.w - pad * 2, gfx.h - pad * 2, r_rad, false)
    draw_round_rect(pad + 1, pad + 1, gfx.w - (pad + 1) * 2, gfx.h - (pad + 1) * 2, r_rad - 1, false)

    -- 3. Barra Superiore Titolo con Tasto Calamita e Tasto Chiudi
    local title_h = math.floor(40 * scale)
    gfx.r, gfx.g, gfx.b = 0.13, 0.14, 0.16
    draw_round_rect(pad + 2, pad + 2, gfx.w - (pad + 2) * 2, title_h, r_rad - 2, true)
    gfx.r, gfx.g, gfx.b = 0.25, 0.45, 0.65
    gfx.line(pad + 2, title_h + pad + 2, gfx.w - pad - 2, title_h + pad + 2)

    -- Titolo
    gfx.setfont(1, "Arial", math.max(14, math.floor(15 * scale)), 98)
    gfx.r, gfx.g, gfx.b = 0.35, 0.80, 1.0 -- Ciano brillante
    local title_str = "REPORT ANALITICO PAUSE"
    local tw, th = gfx.measurestr(title_str)
    gfx.x = math.floor(16 * scale)
    gfx.y = pad + (title_h - th) / 2
    gfx.drawstr(title_str)

    -- Tasto [?] Guida Report Generale
    local q_title_w = math.floor(18 * scale)
    local q_title_h = math.floor(18 * scale)
    local q_title_x = math.floor(16 * scale) + tw + math.floor(8 * scale)
    local q_title_y = pad + math.floor((title_h - q_title_h) / 2)
    local on_q_title = (gfx.mouse_x >= q_title_x and gfx.mouse_x <= q_title_x + q_title_w and
                        gfx.mouse_y >= q_title_y and gfx.mouse_y <= q_title_y + q_title_h)
    local is_locked_title = (locked_tooltip == tooltip_rep_overview)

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
        hovered_tooltip = tooltip_rep_overview
    end
    if on_q_title and clicked then
        locked_tooltip = is_locked_title and nil or tooltip_rep_overview
        any_q_clicked = true
    end

    -- Tasto Calamita [🧲] nella barra superiore
    local mag_w = math.floor(125 * scale)
    local mag_h = math.floor(26 * scale)
    local mag_x = gfx.w - mag_w - math.floor(46 * scale)
    local mag_y = pad + math.floor(7 * scale)
    local mouse_on_mag = (gfx.mouse_x >= mag_x and gfx.mouse_x <= mag_x + mag_w and
                          gfx.mouse_y >= mag_y and gfx.mouse_y <= mag_y + mag_h)

    if mouse_on_mag then
        hovered_tooltip = tooltip_rep_magnet
    end

    if magnet_active then
        gfx.r, gfx.g, gfx.b = 0.18, 0.45, 0.70 -- Ciano attivo
    else
        gfx.r, gfx.g, gfx.b = 0.24, 0.25, 0.28 -- Grigio inattivo
    end
    draw_round_rect(mag_x, mag_y, mag_w, mag_h, 5, true)
    gfx.r, gfx.g, gfx.b = 0.40, 0.75, 1.0
    draw_round_rect(mag_x, mag_y, mag_w, mag_h, 5, false)

    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local mag_txt = magnet_active and "Calamita: ON" or "Calamita: OFF"
    local mw, mh = gfx.measurestr(mag_txt)
    gfx.x = mag_x + (mag_w - mw) / 2
    gfx.y = mag_y + (mag_h - mh) / 2
    gfx.drawstr(mag_txt)

    if mouse_on_mag and clicked then
        magnet_active = not magnet_active
        any_q_clicked = true
        if magnet_active then
            if hwnd and reaper.JS_Window_GetRect and reaper.JS_Window_SetPosition then
                local ok, rl, rt, rr, rb = reaper.JS_Window_GetRect(hwnd)
                local cur_w = (ok and (rr - rl) >= 440) and (rr - rl) or 480
                local target_snap_x, target_snap_y, _, target_snap_h = GetSnappedBounds(cur_w)
                reaper.JS_Window_SetPosition(hwnd, target_snap_x, target_snap_y, cur_w, target_snap_h)
                local _, ml, mt, mr, mb = GetMotherWindowInfo()
                last_m_left, last_m_top, last_m_right, last_m_bottom = ml, mt, mr, mb
            end
        end
    end

    -- Tasto Chiudi [X]
    local close_w = math.floor(30 * scale)
    local close_h = math.floor(26 * scale)
    local close_x = gfx.w - close_w - math.floor(10 * scale)
    local close_y = pad + math.floor(7 * scale)
    local mouse_on_close = (gfx.mouse_x >= close_x and gfx.mouse_x <= close_x + close_w and
                            gfx.mouse_y >= close_y and gfx.mouse_y <= close_y + close_h)
    if mouse_on_close then
        hovered_tooltip = tooltip_rep_close
    end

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
        save_report_settings()
        return
    end

    -- Supporto drag frameless da barra del titolo
    local is_header_drag_area = (gfx.mouse_y >= 0 and gfx.mouse_y <= (title_h + pad + 2) and gfx.mouse_x >= 0 and not mouse_on_close and not mouse_on_mag and not on_q_title)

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
                reaper.SetExtState(ext_report, "win_x", tostring(math.floor(cur_x)), true)
                reaper.SetExtState(ext_report, "win_y", tostring(math.floor(cur_y)), true)
            end
        end
    end

    -- 4. Quadro Riassuntivo in Alto (3 Schede Arrotondate con [?] interattivo)
    local cards_y = title_h + math.floor(14 * scale)
    local card_w = math.floor((gfx.w - 38 * scale) / 3)
    local card_h = math.floor(76 * scale)

    local function draw_stat_card(cx, title, count, avg, min_v, max_v, accent_r, accent_g, accent_b, tip_func)
        local tip_obj = tip_func and tip_func(current_data)
        local on_card = (gfx.mouse_x >= cx and gfx.mouse_x <= cx + card_w and
                         gfx.mouse_y >= cards_y and gfx.mouse_y <= cards_y + card_h)

        local q_w = math.floor(18 * scale)
        local q_h = math.floor(18 * scale)
        local q_x = cx + card_w - q_w - math.floor(6 * scale)
        local q_y = cards_y + math.floor(6 * scale)
        local on_q = (gfx.mouse_x >= q_x and gfx.mouse_x <= q_x + q_w and
                      gfx.mouse_y >= q_y and gfx.mouse_y <= q_y + q_h)

        -- La guida viene ricreata a ogni giro: si riconosce dal titolo, non dalla tabella
        local is_locked = (locked_tooltip ~= nil and tip_obj ~= nil and locked_tooltip.title == tip_obj.title)

        gfx.r, gfx.g, gfx.b = 0.14, 0.15, 0.18
        draw_round_rect(cx, cards_y, card_w, card_h, 6, true)
        if on_card or is_locked then
            gfx.r, gfx.g, gfx.b = accent_r, accent_g, accent_b
        else
            gfx.r, gfx.g, gfx.b = accent_r * 0.7, accent_g * 0.7, accent_b * 0.7
        end
        draw_round_rect(cx, cards_y, card_w, card_h, 6, false)

        -- Titolo scheda
        gfx.setfont(2, "Arial", unified_size, 98)
        gfx.r, gfx.g, gfx.b = accent_r, accent_g, accent_b
        gfx.x = cx + math.floor(8 * scale)
        gfx.y = cards_y + math.floor(6 * scale)
        gfx.drawstr(title)

        -- Badge [?] in alto a destra
        if is_locked or on_q then
            gfx.r, gfx.g, gfx.b = accent_r, accent_g, accent_b
            draw_round_rect(q_x, q_y, q_w, q_h, 4, true)
            gfx.r, gfx.g, gfx.b = 0.10, 0.11, 0.14
        else
            gfx.r, gfx.g, gfx.b = 0.19, 0.20, 0.24
            draw_round_rect(q_x, q_y, q_w, q_h, 4, true)
            gfx.r, gfx.g, gfx.b = accent_r * 0.6, accent_g * 0.6, accent_b * 0.6
            draw_round_rect(q_x, q_y, q_w, q_h, 4, false)
            gfx.r, gfx.g, gfx.b = 0.85, 0.90, 1.0
        end
        gfx.setfont(6, "Arial", math.max(10, math.floor(11 * scale)), 98)
        local qw, qh = gfx.measurestr("?")
        gfx.x = q_x + (q_w - qw) / 2
        gfx.y = q_y + (q_h - qh) / 2
        gfx.drawstr("?")
        gfx.setfont(2, "Arial", unified_size, 98)

        -- Conteggio
        gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
        local cnt_str = string.format("N°: %d", count)
        gfx.x = cx + math.floor(8 * scale)
        gfx.y = cards_y + math.floor(28 * scale)
        gfx.drawstr(cnt_str)

        -- Media
        gfx.r, gfx.g, gfx.b = 1.0, 0.90, 0.40 -- Giallo oro
        local avg_str = string.format("Media: %d ms", avg)
        gfx.x = cx + math.floor(8 * scale)
        gfx.y = cards_y + math.floor(50 * scale)
        gfx.drawstr(avg_str)

        if tip_obj and (on_card or on_q) then
            hovered_tooltip = tip_obj
        end
        if tip_obj and (on_q or on_card) and clicked then
            locked_tooltip = is_locked and nil or tip_obj
            any_q_clicked = true
        end
    end

    draw_stat_card(math.floor(14 * scale), "Parole", current_data.word.count, current_data.word.avg_ms, current_data.word.min_ms, current_data.word.max_ms, 0.75, 0.45, 1.0, get_tooltip_word)
    draw_stat_card(math.floor(14 * scale) + card_w + math.floor(5 * scale), "Virgole", current_data.weak.count, current_data.weak.avg_ms, current_data.weak.min_ms, current_data.weak.max_ms, 0.35, 0.75, 1.0, get_tooltip_weak)
    draw_stat_card(math.floor(14 * scale) + (card_w + math.floor(5 * scale)) * 2, "Punti", current_data.strong.count, current_data.strong.avg_ms, current_data.strong.min_ms, current_data.strong.max_ms, 1.0, 0.65, 0.25, get_tooltip_strong)

    -- 5. Scheda Bilancio Durata Totale (con [?] interattivo)
    local time_box_y = cards_y + card_h + math.floor(10 * scale)
    local time_box_w = gfx.w - math.floor(28 * scale)
    local time_box_h = math.floor(36 * scale)
    local time_box_x = math.floor(14 * scale)

    local on_tb = (gfx.mouse_x >= time_box_x and gfx.mouse_x <= time_box_x + time_box_w and
                   gfx.mouse_y >= time_box_y and gfx.mouse_y <= time_box_y + time_box_h)
    local tb_tip = get_tooltip_time_box(current_data)
    local is_locked_tb = (locked_tooltip ~= nil and locked_tooltip.title == tb_tip.title)

    gfx.r, gfx.g, gfx.b = 0.12, 0.13, 0.16
    draw_round_rect(time_box_x, time_box_y, time_box_w, time_box_h, 6, true)
    if on_tb or is_locked_tb then
        gfx.r, gfx.g, gfx.b = 0.40, 0.85, 1.0
    else
        gfx.r, gfx.g, gfx.b = 0.35, 0.45, 0.55
    end
    draw_round_rect(time_box_x, time_box_y, time_box_w, time_box_h, 6, false)

    local delta_str = current_data.delta_sec >= 0 and string.format("+%.2fs", current_data.delta_sec) or string.format("%.2fs", current_data.delta_sec)
    local risky_str = (current_data.risky_count and current_data.risky_count > 0)
        and string.format("  |  %d da verificare", current_data.risky_count) or ""
    local time_info = string.format("Pause Totali: %d  |  Variazione Tempo Prevista: %s%s", current_data.total_pauses, delta_str, risky_str)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local ti_w, ti_h = gfx.measurestr(time_info)
    gfx.x = time_box_x + (time_box_w - ti_w) / 2
    gfx.y = time_box_y + (time_box_h - ti_h) / 2
    gfx.drawstr(time_info)

    -- Badge [?] Time Box
    local q_tb_w = math.floor(18 * scale)
    local q_tb_h = math.floor(18 * scale)
    local q_tb_x = time_box_x + time_box_w - q_tb_w - math.floor(6 * scale)
    local q_tb_y = time_box_y + math.floor((time_box_h - q_tb_h) / 2)
    local on_q_tb = (gfx.mouse_x >= q_tb_x and gfx.mouse_x <= q_tb_x + q_tb_w and
                     gfx.mouse_y >= q_tb_y and gfx.mouse_y <= q_tb_y + q_tb_h)
    if is_locked_tb or on_q_tb then
        gfx.r, gfx.g, gfx.b = 0.30, 0.70, 1.0
        draw_round_rect(q_tb_x, q_tb_y, q_tb_w, q_tb_h, 4, true)
        gfx.r, gfx.g, gfx.b = 0.10, 0.11, 0.14
    else
        gfx.r, gfx.g, gfx.b = 0.19, 0.20, 0.24
        draw_round_rect(q_tb_x, q_tb_y, q_tb_w, q_tb_h, 4, true)
        gfx.r, gfx.g, gfx.b = 0.40, 0.50, 0.65
        draw_round_rect(q_tb_x, q_tb_y, q_tb_w, q_tb_h, 4, false)
        gfx.r, gfx.g, gfx.b = 0.70, 0.85, 1.0
    end
    gfx.setfont(6, "Arial", math.max(10, math.floor(11 * scale)), 98)
    local qbw, qbh = gfx.measurestr("?")
    gfx.x = q_tb_x + (q_tb_w - qbw) / 2
    gfx.y = q_tb_y + (q_tb_h - qbh) / 2
    gfx.drawstr("?")
    gfx.setfont(2, "Arial", unified_size, 98)

    if on_tb or on_q_tb then
        hovered_tooltip = tb_tip
    end
    if (on_tb or on_q_tb) and clicked then
        locked_tooltip = is_locked_tb and nil or tb_tip
        any_q_clicked = true
    end

    -- 6. Intestazione Tabella Analitica Dettagliata (con [?] interattivo)
    local tbl_y = time_box_y + time_box_h + math.floor(12 * scale)
    local tbl_w = time_box_w
    local tbl_x = time_box_x
    local col_hdr_h = math.floor(28 * scale)

    local on_hdr = (gfx.mouse_x >= tbl_x and gfx.mouse_x <= tbl_x + tbl_w and
                    gfx.mouse_y >= tbl_y and gfx.mouse_y <= tbl_y + col_hdr_h)
    local is_locked_hdr = (locked_tooltip == tooltip_rep_tbl_header)

    gfx.r, gfx.g, gfx.b = 0.20, 0.22, 0.28
    draw_round_rect(tbl_x, tbl_y, tbl_w, col_hdr_h, 5, true)
    if on_hdr or is_locked_hdr then
        gfx.r, gfx.g, gfx.b = 0.50, 0.85, 1.0
    else
        gfx.r, gfx.g, gfx.b = 0.40, 0.50, 0.65
    end
    draw_round_rect(tbl_x, tbl_y, tbl_w, col_hdr_h, 5, false)

    gfx.r, gfx.g, gfx.b = 0.40, 0.85, 1.0 -- Ciano chiaro per colonne
    local c1_x = tbl_x + math.floor(8 * scale)
    local c2_x = tbl_x + math.floor(45 * scale)
    local c3_x = tbl_x + math.floor(145 * scale)
    local c4_x = tbl_x + math.floor(255 * scale)
    local c5_x = tbl_x + math.floor(340 * scale)
    local c6_x = tbl_x + math.floor(430 * scale)

    gfx.x = c1_x; gfx.y = tbl_y + math.floor(5 * scale); gfx.drawstr("#")
    gfx.x = c2_x; gfx.y = tbl_y + math.floor(5 * scale); gfx.drawstr("Timeline")
    gfx.x = c3_x; gfx.y = tbl_y + math.floor(5 * scale); gfx.drawstr("Attuale")
    gfx.x = c4_x; gfx.y = tbl_y + math.floor(5 * scale); gfx.drawstr("Tipo")
    gfx.x = c5_x; gfx.y = tbl_y + math.floor(5 * scale); gfx.drawstr("Prevista")
    gfx.x = c6_x; gfx.y = tbl_y + math.floor(5 * scale); gfx.drawstr("Margine")

    -- Badge [?] Header Tabella
    local q_th_w = math.floor(18 * scale)
    local q_th_h = math.floor(18 * scale)
    local q_th_x = tbl_x + tbl_w - q_th_w - math.floor(6 * scale)
    local q_th_y = tbl_y + math.floor((col_hdr_h - q_th_h) / 2)
    local on_q_th = (gfx.mouse_x >= q_th_x and gfx.mouse_x <= q_th_x + q_th_w and
                     gfx.mouse_y >= q_th_y and gfx.mouse_y <= q_th_y + q_th_h)
    if is_locked_hdr or on_q_th then
        gfx.r, gfx.g, gfx.b = 0.30, 0.70, 1.0
        draw_round_rect(q_th_x, q_th_y, q_th_w, q_th_h, 4, true)
        gfx.r, gfx.g, gfx.b = 0.10, 0.11, 0.14
    else
        gfx.r, gfx.g, gfx.b = 0.19, 0.20, 0.24
        draw_round_rect(q_th_x, q_th_y, q_th_w, q_th_h, 4, true)
        gfx.r, gfx.g, gfx.b = 0.40, 0.50, 0.65
        draw_round_rect(q_th_x, q_th_y, q_th_w, q_th_h, 4, false)
        gfx.r, gfx.g, gfx.b = 0.70, 0.85, 1.0
    end
    gfx.setfont(6, "Arial", math.max(10, math.floor(11 * scale)), 98)
    local qthw, qthh = gfx.measurestr("?")
    gfx.x = q_th_x + (q_th_w - qthw) / 2
    gfx.y = q_th_y + (q_th_h - qthh) / 2
    gfx.drawstr("?")
    gfx.setfont(3, "Arial", unified_size, 98)

    if on_hdr or on_q_th then
        hovered_tooltip = tooltip_rep_tbl_header
    end
    if (on_hdr or on_q_th) and clicked then
        locked_tooltip = is_locked_hdr and nil or tooltip_rep_tbl_header
        any_q_clicked = true
    end

    -- 7. Elenco Righe Scorrevole (con Clic per Saltare alla Pausa in REAPER)
    local list_y = tbl_y + col_hdr_h + math.floor(4 * scale)
    local list_h = gfx.h - list_y - math.floor(58 * scale)
    local item_row_h = math.floor(28 * scale)
    local max_visible = math.floor(list_h / item_row_h)

    -- Gestione Rotellina Mouse
    local max_scroll = math.max(0, #current_data.pauses - max_visible)
    if mouse_wheel ~= 0 then
        scroll_offset = math.max(0, math.min(max_scroll, scroll_offset - (mouse_wheel > 0 and 2 or -2)))
    end

    if #current_data.pauses == 0 then
        gfx.r, gfx.g, gfx.b = 0.65, 0.68, 0.72
        local no_p
        if current_data.total_items == 0 then
            no_p = "Nessun item selezionato (seleziona uno o più item audio)"
        else
            no_p = "Nessuna pausa trovata sopra i valori di soglia"
        end
        local np_w, np_h = gfx.measurestr(no_p)
        gfx.x = tbl_x + (tbl_w - np_w) / 2
        gfx.y = list_y + math.floor(30 * scale)
        gfx.drawstr(no_p)
    else
        for i = 1, max_visible do
            local idx = i + scroll_offset
            local p = current_data.pauses[idx]
            if not p then break end

            local row_y = list_y + (i - 1) * item_row_h
            local on_row = (gfx.mouse_x >= tbl_x and gfx.mouse_x <= tbl_x + tbl_w and
                            gfx.mouse_y >= row_y and gfx.mouse_y <= row_y + item_row_h - 2)

            -- Sfondo riga alternato con evidenziazione al passaggio mouse
            if on_row then
                gfx.r, gfx.g, gfx.b = 0.24, 0.28, 0.35
            elseif (idx % 2) == 0 then
                gfx.r, gfx.g, gfx.b = 0.15, 0.16, 0.19
            else
                gfx.r, gfx.g, gfx.b = 0.18, 0.19, 0.23
            end
            gfx.rect(tbl_x, row_y, tbl_w, item_row_h - 2, 1)

            -- Cliccando su una riga sposta l'Edit Cursor di REAPER e porta il focus sulla
            -- finestra principale, cosi' si puo' premere Spazio e avviare subito la
            -- riproduzione senza dover prima cliccare sulla finestra di REAPER. Il cursore
            -- va posizionato esattamente sopra l'inizio della pausa (non spostato prima)
            -- per restare allineato con la regione/marcatore reale: un eventuale click
            -- all'avvio della riproduzione e' solo l'artefatto normale di "partenza a
            -- freddo" su un valore non-zero, non un problema nel file.
            if on_row and clicked then
                reaper.SetEditCurPos(p.pos_sec, true, false)
                reaper.UpdateTimeline()
                if reaper.JS_Window_SetFocus then
                    reaper.JS_Window_SetFocus(reaper.GetMainHwnd())
                end
                any_q_clicked = true
            end

            -- Valori riga
            gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
            gfx.x = c1_x; gfx.y = row_y + math.floor(5 * scale); gfx.drawstr(tostring(p.index))
            gfx.x = c2_x; gfx.y = row_y + math.floor(5 * scale); gfx.drawstr(format_time(p.pos_sec))

            gfx.r, gfx.g, gfx.b = 1.0, 0.90, 0.40 -- Giallo oro
            gfx.x = c3_x; gfx.y = row_y + math.floor(5 * scale); gfx.drawstr(p.orig_ms .. " ms")

            -- Colore categoria
            if p.tier == "Parola" then
                gfx.r, gfx.g, gfx.b = 0.80, 0.55, 1.0 -- Viola
            elseif p.tier == "Virgola" then
                gfx.r, gfx.g, gfx.b = 0.40, 0.80, 1.0 -- Ciano
            else
                gfx.r, gfx.g, gfx.b = 1.0, 0.70, 0.30 -- Arancio
            end
            gfx.x = c4_x; gfx.y = row_y + math.floor(5 * scale); gfx.drawstr(p.tier)

            gfx.r, gfx.g, gfx.b = 0.50, 1.0, 0.60 -- Verde nuova durata
            gfx.x = c5_x; gfx.y = row_y + math.floor(5 * scale); gfx.drawstr(p.new_ms .. " ms")

            -- Margine "prova del nove": quanto il picco piu' alto dentro la pausa era
            -- lontano dalla soglia di "inizio parola". Verde = sicuro, arancio = borderline
            -- (merita un ascolto), rosso = ha quasi toccato la soglia (verificare per primo).
            if p.margin_db then
                local margin_str = string.format("%+.1f dB", p.margin_db)
                if p.margin_db < 2.0 then
                    gfx.r, gfx.g, gfx.b = 1.0, 0.35, 0.35 -- Rosso
                elseif p.margin_db < 6.0 then
                    gfx.r, gfx.g, gfx.b = 1.0, 0.70, 0.30 -- Arancio
                else
                    gfx.r, gfx.g, gfx.b = 0.55, 0.85, 0.55 -- Verde tenue
                end
                gfx.x = c6_x; gfx.y = row_y + math.floor(5 * scale); gfx.drawstr(margin_str)
            else
                gfx.r, gfx.g, gfx.b = 0.50, 0.53, 0.58
                gfx.x = c6_x; gfx.y = row_y + math.floor(5 * scale); gfx.drawstr("--")
            end
        end
    end

    -- 8. Pulsanti Inferiori [ ↺ AGGIORNA ], [ 🏷️ REGIONI TIMELINE ] e [ CHIUDI ]
    local btm_y = gfx.h - math.floor(48 * scale)
    local refresh_w = math.floor(130 * scale)
    local refresh_h = math.floor(34 * scale)
    local refresh_x = math.floor(14 * scale)

    local rgn_w = math.floor(175 * scale)
    local rgn_h = refresh_h
    local rgn_x = refresh_x + refresh_w + math.floor(8 * scale)

    local cl_w = math.floor(95 * scale)
    local cl_h = refresh_h
    local cl_x = gfx.w - cl_w - math.floor(14 * scale)

    local on_refresh = (gfx.mouse_x >= refresh_x and gfx.mouse_x <= refresh_x + refresh_w and
                        gfx.mouse_y >= btm_y and gfx.mouse_y <= btm_y + refresh_h)
    local on_rgn = (gfx.mouse_x >= rgn_x and gfx.mouse_x <= rgn_x + rgn_w and
                    gfx.mouse_y >= btm_y and gfx.mouse_y <= btm_y + rgn_h)
    local on_cl = (gfx.mouse_x >= cl_x and gfx.mouse_x <= cl_x + cl_w and
                   gfx.mouse_y >= btm_y and gfx.mouse_y <= btm_y + cl_h)

    if on_refresh then
        hovered_tooltip = tooltip_rep_refresh
    end
    if on_cl then
        hovered_tooltip = tooltip_rep_close_btn
    end

    -- PULSANTE 1: AGGIORNA
    if on_refresh then
        gfx.r, gfx.g, gfx.b = 0.25, 0.65, 1.0
    else
        gfx.r, gfx.g, gfx.b = 0.16, 0.48, 0.80
    end
    draw_round_rect(refresh_x, btm_y, refresh_w, refresh_h, 7, true)
    gfx.r, gfx.g, gfx.b = 0.50, 0.85, 1.0
    draw_round_rect(refresh_x, btm_y, refresh_w, refresh_h, 7, false)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local ref_str = "↺ AGGIORNA"
    local rw, rh = gfx.measurestr(ref_str)
    gfx.x = refresh_x + (refresh_w - rw) / 2
    gfx.y = btm_y + (refresh_h - rh) / 2
    gfx.drawstr(ref_str)

    if on_refresh and clicked then
        current_data = AnalyzeSpeech()
        scroll_offset = 0
        any_q_clicked = true
    end

    -- PULSANTE 2: MOSTRA/NASCONDI REGIONI SULLA TIMELINE
    if regions_active then
        gfx.r, gfx.g, gfx.b = on_rgn and 0.18 or 0.12, on_rgn and 0.50 or 0.38, on_rgn and 0.70 or 0.55
    else
        gfx.r, gfx.g, gfx.b = on_rgn and 0.28 or 0.18, on_rgn and 0.32 or 0.22, on_rgn and 0.40 or 0.28
    end
    draw_round_rect(rgn_x, btm_y, rgn_w, rgn_h, 7, true)
    gfx.r, gfx.g, gfx.b = regions_active and 0.40 or 0.50, regions_active and 0.90 or 0.70, regions_active and 1.0 or 0.85
    draw_round_rect(rgn_x, btm_y, rgn_w, rgn_h, 7, false)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local rgn_lbl = regions_active and "🏷️ NASCONDI REGIONI" or "🏷️ REGIONI TIMELINE"
    local rgw, rgh = gfx.measurestr(rgn_lbl)
    gfx.x = rgn_x + (rgn_w - rgw) / 2
    gfx.y = btm_y + (rgn_h - rgh) / 2
    gfx.drawstr(rgn_lbl)

    if on_rgn and clicked then
        if regions_active then
            ClearPauseRegions()
        else
            CreatePauseRegions(current_data)
        end
        any_q_clicked = true
    end

    -- PULSANTE 3: CHIUDI
    if on_cl then
        gfx.r, gfx.g, gfx.b = 0.38, 0.40, 0.46
    else
        gfx.r, gfx.g, gfx.b = 0.25, 0.26, 0.30
    end
    draw_round_rect(cl_x, btm_y, cl_w, cl_h, 7, true)
    gfx.r, gfx.g, gfx.b = 0.70, 0.74, 0.82
    draw_round_rect(cl_x, btm_y, cl_w, cl_h, 7, false)
    gfx.r, gfx.g, gfx.b = 1.0, 1.0, 1.0
    local close_lbl = "CHIUDI"
    local cw, ch = gfx.measurestr(close_lbl)
    gfx.x = cl_x + (cl_w - cw) / 2
    gfx.y = btm_y + (cl_h - ch) / 2
    gfx.drawstr(close_lbl)

    if on_cl and clicked then
        save_report_settings()
        return
    end

    -- Dismiss locked tooltip se si clicca altrove
    if clicked and not any_q_clicked then
        locked_tooltip = nil
    end

    -- Disegna Popup / Tooltip Informativo Completo in Primo Piano
    local active_tip = locked_tooltip or (hovered_tooltip and (gfx.mouse_cap & 1 == 0) and hovered_tooltip)
    if active_tip then
        draw_popup_tooltip(active_tip, scale)
    end

    prev_click = (mouse_down and 1 or 0)
    gfx.update()
    reaper.defer(main_gui)
end

-- Avvio
main_gui()
