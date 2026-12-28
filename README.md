# Tures55 Personalizzazioni REAPER

🇮🇹 Italiano · [🇬🇧 English](README.en.md)

**Un REAPER già pronto per lavorare sulla voce e sul doppiaggio: griglie di pulsanti, strumenti per le pause del parlato, render rapidi, tema scuro e tasti comodi, messi su un REAPER appena installato con un doppio clic.**
Gratis, per Windows. Fatto per lavorare insieme a **[Tures55 Voice](https://github.com/Tures55/tures55-voice-windows)** (sintesi vocale e doppiaggio con REAPER), ma funziona anche da solo.

### ⬇️ [Scarica l'ultima versione](https://github.com/Tures55/tures55-reaper-personalizzazioni/releases/latest/download/Tures55-Personalizzazioni-REAPER.zip)

Scompatta lo zip in una cartella qualsiasi e fai doppio clic su `installa.bat`. Non servono permessi di amministratore.

![REAPER dopo l'installazione](presentazione/reaper.png)

## Cosa trovi in REAPER dopo

- **Griglia SELECT** (in alto, bordi arancioni): SELECT, LEFT ALL, RIGHT ALL, ALL per tutte le tracce; P-WORD, LEFT, RIGHT per la traccia selezionata.
- **Griglia colorata**: Split, G-Adjust, G-Report, G-Split, G-Scala, strumenti per misurare, dividere e allungare o accorciare le pause del parlato.
- **Tastino PERSONALE**: apre i promemoria.
- **Tasto centrale del mouse**: Solo della traccia sotto il mouse e Play (di nuovo: Stop). Il clic sinistro toglie il Solo.
- **Pulsante Render** (viola) nella barra: menu con render rapido e apertura delle cartelle.
- **Menu degli item** (tasto destro): voce «Renderizza e copia».
- **Rotellina**: scorre in orizzontale; Alt+rotellina fa zoom.
- Le finestre dei plugin si riaprono dove le avevi lasciate.
- Tema scuro **Echolot** ritoccato, interfaccia più grande (1,4), effetti JSFX per spostare le formanti della voce.
- Si installano da soli **SWS**, **ReaPack** e **js_ReaScriptAPI** (scaricati dalle loro pagine ufficiali su GitHub).

### Con Tures55 Voice
Se sul PC c'è [Tures55 Voice](https://github.com/Tures55/tures55-voice-windows) (e hai aperto una volta il suo doppiaggio in REAPER), l'installatore aggiunge anche:
- il pulsante **T55 V** nella barra (porta Voice davanti / dietro);
- le voci di Voice nel menu **Estensioni** (Doppiaggio, testo, Metti miniature);
- i tasti **Ctrl+Alt+V** (davanti/dietro), **Ctrl+Alt+Maiusc+T** (Doppiaggio), **Maiusc+I** (Metti miniature);
- l'avvio automatico delle miniature dei video, del ponte degli item e del contorno dei menu.

Se installi Voice dopo, basta rilanciare `installa.bat`.

## Come si installa

1. Installa **REAPER 7** (64 bit), **aprilo una volta e chiudilo**, così crea la sua cartella.
2. Se usi Tures55 Voice: installalo e apri una volta il doppiaggio in REAPER, così mette i suoi script.
3. **Lingua italiana** (facoltativa): scarica il file della lingua italiana da [reaper.fm/langpack](https://www.reaper.fm/langpack/) (REAPER Stash, voce «Italian») e mettilo nella cartella `lingua` del pacchetto. Se in REAPER avevi già una lingua italiana, la usa da solo.
4. Con REAPER **chiuso**, fai doppio clic su `installa.bat`.
5. Apri REAPER. La prima volta SWS potrebbe proporre un aggiornamento e ReaPack la finestra dei repository: puoi chiuderle.

> Windows potrebbe chiedere conferma prima di eseguire uno script scaricato: è normale.

Prima di cambiare un file, l'installatore ne mette una copia in `Copie personalizzazioni\<data e ora>` dentro la cartella di REAPER. Si può rilanciare quante volte si vuole: non crea doppioni.

### Aggiornare da una versione precedente
Rilanciare `installa.bat` rimette anche barra, tasti e impostazioni del pacchetto, comprese quelle delle finestre delle pause (la copia di prima resta in `Copie personalizzazioni`).
Se hai personalizzato REAPER e vuoi **solo gli script nuovi**: chiudi REAPER e copia i file di `file\generico\Scripts` nella cartella `Scripts` di REAPER (in REAPER: Opzioni › Mostra percorso risorse REAPER), sostituendo quelli che ci sono.

### Opzioni

| Opzione | Cosa fa |
|---|---|
| `-Risorse <cartella>` | per un REAPER portatile: la cartella di `reaper.exe` |
| `-SenzaTures55Voice` | non tocca nulla di Tures55 Voice |
| `-SenzaEstensioni` | non installa SWS, ReaPack e js_ReaScriptAPI |
| `-CartellaEstensioni <c>` | prende le estensioni da una cartella invece di scaricarle |
| `-SenzaLingua`, `-SenzaTema` | lascia lingua o tema come sono |
| `-SenzaConteggio` | spegne il conteggio anonimo dei computer (vedi sotto) |

Esempio: `installa.bat -Risorse "D:\REAPER portatile" -SenzaTures55Voice`

### Conteggio anonimo dei computer
Una volta al giorno il programma scarica un file di pochi byte da GitHub: serve solo a contare quanti computer lo usano. Non manda nomi, codici o contenuti. Come per ogni scaricamento, GitHub vede l'indirizzo Internet; noi vediamo solo il totale.

È acceso di serie. **Per spegnerlo** (o riaccenderlo): in REAPER, Azioni › Mostra elenco azioni, cerca «Conteggio», doppio clic su `Conteggio_anonimo.lua` e rispondi Sì. Oppure installa con `installa.bat -SenzaConteggio`. La scelta resta anche rilanciando l'installatore. Senza Internet il conteggio salta e basta.

### Cosa resta da fare a mano
- Scheda audio (Opzioni › Preferenze › Dispositivo).
- Editor esterno Praat, se lo usi (Preferenze › Editor esterni).
- La licenza di REAPER.

## Cosa serve
- **Windows 10 o 11** a 64 bit.
- **REAPER 7** a 64 bit. Provato con la **7.86**.
- Internet al primo avvio dell'installatore, per scaricare le estensioni (oppure `-CartellaEstensioni`). Dopo serve solo al conteggio anonimo, che si può spegnere.

## Che cosa c'è dentro
Elenco completo in [INVENTARIO.md](INVENTARIO.md). In breve: `file\` (script, tema, icone, effetti), `config\` (azioni, barre, menu, mouse, impostazioni da unire), `installa.ps1`, e in `strumenti\` lo script che rifà il pacchetto dal proprio REAPER e una verifica.

Qui il codice è visibile: sono script di REAPER, che senza il loro codice non funzionano.

---

☕ Se ti è utile: https://buymeacoffee.com/tures1955 · Problemi: [Issues](https://github.com/Tures55/tures55-reaper-personalizzazioni/issues)

### Licenza e terze parti
Gratuito per uso personale. Puoi condividerlo gratis indicando questa pagina: https://github.com/Tures55/tures55-reaper-personalizzazioni
Il tema è di altri autori e ha la sua licenza (CC BY-NC-SA 4.0): vedi [AVVISI-TERZE-PARTI.md](AVVISI-TERZE-PARTI.md). Le estensioni si scaricano dalle loro pagine ufficiali e restano sotto le loro licenze.

Progetto indipendente, non collegato a Cockos. REAPER è un marchio di Cockos Incorporated.
