# Inventario delle personalizzazioni REAPER (21/12/2026, REAPER 7.86 x64)

Rispetto a un REAPER appena installato. Confronto fatto su una copia portable pulita.

## Nel pacchetto — parte generica

### Script (`Scripts\`)
| Script | Cosa fa | Avvio |
|---|---|---|
| Select_Menu_Button.lua | griglia SELECT / LEFT ALL / RIGHT ALL / ALL / P-WORD / LEFT / RIGHT | automatico |
| Empty_Button_Grid.lua | griglia colorata: Split, G-Adjust, G-Report, G-Split, G-Scala | automatico |
| Pannello_Promemoria.lua | tastino PERSONALE con i promemoria | automatico |
| Auto_Unsolo_On_Left_Click.lua | clic sinistro toglie il Solo | automatico |
| Ricorda_Dimensione_Finestre_Plugin.lua | ricorda posizione e misura delle finestre plugin | automatico |
| Conteggio_anonimo.lua | conteggio anonimo dei computer; lanciato a mano lo spegne o lo riaccende | automatico + azione |
| Solo_Traccia_E_Riproduzione.lua | tasto centrale: Solo + Play / Stop | mouse |
| Render_azioni_rapide.lua | menu del pulsante Render viola | barra |
| Renderizza_selezione_e_copia.lua | render della selezione + copia | menu item |
| Renderizza_item_e_copia_su_originale.lua | render dell'item accanto all'originale | azione |
| Apri_cartella_ultimo_render.lua, Copia_ultimo_file_renderizzato.lua | aiuti del render | azioni |
| SpeechPauseAdjuster / Report / Scaler / Splitter / Wheel .lua | pause del parlato (P-WORD) | griglie |
| Gemini_SpeechPauseAdjuster / Report / Scaler / Splitter .lua | variante Gemini (griglia colorata) | griglie |

### Azioni e scorciatoie (`reaper-kb.ini`)
- 19 script registrati come azioni (stessi codici `_RS…` di questo PC, così barre e menu funzionano).
- 2 azioni personalizzate: «Copia / Apri cartella ultimo file renderizzato», «Renderizza item selezionato e copia accanto all'originale».
- Rotellina = scorrimento orizzontale, Alt+rotellina = zoom orizzontale (anche rotellina orizzontale).

### Barre e menu (`reaper-menu.ini`)
- Barra principale personalizzata (20 pulsanti, Render viola con icona `toolbar_render_menu_purple.png`).
- Menu degli item con la voce «Renderizza e copia».

### Mouse (`reaper-mouse.ini`)
- Clic centrale su area di lavoro, item e traccia → Solo_Traccia_E_Riproduzione.

### Tema, lingua, effetti
- Tema `Reaper Echolot Bandlab (selezione classica).ReaperThemeZip` (tema «Echolot_FTC» di mawi, modificato da FTC e poi da noi: selezione classica, bordi, verde chiaro; licenza CC BY-NC-SA 4.0, ridistribuibile gratis con attribuzione) + regolazioni (`reaper-themeconfig.ini`, sezione `[color theme]`).
- Lingua italiana (`File lingua italiano reaper 668.ReaperLangPack`, di Giuseppe Leoni): **non inclusa** (nessuna licenza di ridistribuzione); l'installatore usa quella già presente o quella messa in `lingua\`.
- JSFX `Effects\pitch\formant_shift_phasevocoder.jsfx` (riscritto il 04/12/2026) e `Praat_Vocal_Tract_Formant_Shifter.jsfx`.

### Impostazioni (`REAPER.ini`, 58 chiavi)
Scala interfaccia 1,4, modalità scura e suoi colori, caratteri, etichette degli item, dissolvenze automatiche, allineamento tracce, bordo selezione, normalizzazione (-12), memoria undo, chiusura finestra render, una sola istanza, splash, trasporto agganciato, video (proporzioni), divisione dinamica (`[dynamicsplit]`).

### Stato degli script (`reaper-extstate.ini`)
Posizione delle griglie e dei pannelli, preset delle pause, posizioni delle finestre plugin.

### Estensioni (scaricate dai siti ufficiali, non incluse)
| Estensione | Su questo PC | Installata dal pacchetto |
|---|---|---|
| SWS | 2.12.1.3 (2021) | 2.14.0.7 (ultima; la 2.12 su GitHub non c'è più come .dll) |
| ReaPack | 1.2.6 | 1.2.6 |
| js_ReaScriptAPI | 1.310 | 1.310 |

## Nel pacchetto — parte Tures55 Voice (solo se Voice è installato)
Gli **script** li installa Tures55 Voice; il pacchetto aggiunge ciò che Voice non fa da solo:
- pulsante «T55 V» nella barra (icona `tures55_voice_t55v.png`, anche 150 % e 200 %);
- menu Estensioni: davanti/dietro, Doppiaggio, testo, Metti miniature;
- tasti: Ctrl+Alt+V (davanti/dietro), Ctrl+Alt+Maiusc+T (Doppiaggio), Maiusc+I (Metti miniature);
- avvio automatico di Miniature automatiche, ponte item, contorno menu.

Nota: qui «Metti miniature» e «Miniature automatiche» partivano dalla cartella `Scripts\Claude\` (copie vecchie del 04/12); il pacchetto usa quelle più recenti in `Scripts\Tures55 Voice\`.

## Lasciato fuori (e perché)
| Cosa | Perché |
|---|---|
| Ponte Resolve-REAPER (script, `reaper_ponte_resolve.dll`, voce di menu) | ha il suo installatore |
| Riga di ReaperMCP in `__startup.lua` | strumento separato, percorso privato |
| `Scripts\Claude\`, `_test_*`, `_diag_*`, file `.bak` | prove e copie |
| `Cambia Colore Bordo Menu.lua` | di terzi (WORMHOLE LABS), richiede ReaImGui che non è installato |
| Script ReaTeam `js_Video - …` (3) | di terzi, non usati dagli altri script; si installano da ReaPack se servono |
| `sws_python*.py` | fanno parte di SWS |
| `ffmpeg.exe` in UserPlugins | serve alle miniature di Voice |
| licenza, progetti recenti, scheda audio, editor esterno Praat, posizioni finestre, `S&M.ini` | personali o legati a questo PC |
| altri temi (FM4, Hydra, ReaCoffee2, DYSTYRADO, Echolot originale), keymap DK/German, preset dei plugin | non in uso |

## Da sistemare a parte (trovato durante l'inventario)
- L'installatore di Tures55 Voice copia gli script ma non aggiunge pulsante, menu, tasti e avvio automatico: oggi li mette questo pacchetto.
