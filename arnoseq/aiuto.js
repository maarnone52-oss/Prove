// Testo dell'aiuto di ARNOSEQ. A ogni aggiornamento: cambiare «versione», aggiungere una voce in cima a «novita»
// e correggere la guida. La prova automatica controlla che la versione sia la stessa dell'app.
window.AIUTO={versione:'0.12',
it:{
guida:[
['Che cosa fa',[
 'Tu dai il ritmo, il file MIDI dà le note: ogni tocco suona il passo successivo della sequenza.',
 'Un passo è una nota sola, un accordo oppure un vuoto.']],
['Aprire una sequenza',[
 '«Apri…» carica un file .mid. Il file resta sul tuo dispositivo.',
 'Con i menu Traccia e Canale scegli quali note suonare. Puoi cambiarli anche durante l\'ascolto.']],
['Suonare',[
 'Il primo tocco sulla zona grande accende il suono, i successivi suonano. Più in alto tocchi, più la nota è forte.',
 'Dita insieme: con A ogni dito fa avanzare di un passo; con B le dita appoggiate quasi insieme valgono uno. «Entro» regola quanto vicine devono essere.',
 'Dinamica: la forza la danno le dita oppure il file.',
 'Alla fine: la sequenza si ferma o ricomincia.',
 'Un passo vuoto è una pausa: il tocco avanza senza suonare.']],
['Ascoltare',[
 '«▶ Ascolta» suona il brano da solo, con i suoi tempi. Appena suoni tu, si ferma e continui a mano da lì.',
 'Tocca una nota nel disegno per sentire solo quella; tocca il resto della colonna per sentire l\'accordo. Tieni premuto per farla durare.',
 'Il tocco sposta anche il punto da cui si riparte.',
 'Velocità: cambia l\'andamento dell\'ascolto, anche mentre suona. Tocca il valore per tornare al 100%. Il file salvato non cambia.']],
['Zoom e tastiera',[
 'Allarga o stringi due dita sulle note, oppure usa − e +. Con il mouse gira la rotella sulle note: lo zoom parte da dove punti. Sulla riga dei numeri la rotella scorre.',
 'La tastiera di pianoforte mostra le note del passo di adesso, anche in pausa. Tocca uno o più tasti per sentirli: si accendono anche nei passi. In Suona la sequenza non cambia.']],
['Rotella jog e shuttle',[
 'È la stessa di ARNOCUT e serve a muoversi nella sequenza sentendo i passi. Il pulsante accanto passa da JOG a SHUTTLE.',
 'Jog: ogni tacca è un passo. Se la lanci, prosegue e rallenta da sola.',
 'Shuttle: spostala dal centro e tienila. Più la sposti, più va veloce, avanti o indietro, da un quarto a 16 volte. Se la lasci, si ferma.',
 '«◀ passo» e «passo ▶» spostano di uno; tenendoli premuti continuano.',
 'Sul computer puoi usare anche la rotella del mouse con il puntatore sopra.',
 'In Modifica, il passo su cui ti fermi viene scelto con tutte le sue note.']],
['Modificare dalla tastiera',[
 'In Modifica, con «Scrivi dai tasti» acceso, premi uno o più tasti: insieme diventano l\'accordo del passo scelto. Vale per il pianoforte sullo schermo e per la tastiera MIDI collegata.',
 'Se hai scelto una sola nota di un accordo, il tasto cambia solo quella.',
 'Con «Più note» acceso ogni tasto si aggiunge all\'accordo; se la nota c\'è già, la toglie. Così costruisci un accordo anche con un dito o con il mouse.',
 'Le note cambiate tengono durata e forza; quelle aggiunte prendono la durata del passo e la forza del tasto.',
 'Con «Scrivi dai tasti» spento i tasti si sentono e basta.']],
['Modificare le note',[
 'Scegli «Modifica». Tocca una nota, o la sua sigla nel riquadro sotto, per sceglierla. Tocca la colonna per scegliere l\'accordo.',
 'Trascina una nota su o giù per cambiarne l\'altezza: scatta di semitono in semitono, il nome appare accanto e la senti. Se parti dalla colonna, fuori dalle note, sposti tutto l\'accordo; con «Più note» acceso, tutte le note scelte.',
 '«Più note» aggiunge ogni tocco alla scelta. «Tutte» sceglie le note della traccia e del canale che vedi.',
 'Altezza: −8ª, −1, +1 e +8ª spostano di un\'ottava o di un semitono, il menu mette una nota precisa.',
 'Durata e Forza valgono per l\'ascolto e per il file salvato. La durata non sposta le note che seguono.',
 '«Cancella», o il tasto ⌫ sul computer, toglie le note scelte. Con «Lascia vuoto» il passo resta come pausa e «Rimetti» fa tornare le note. Con «Togli il passo» sparisce anche il passo; il tempo delle altre note non cambia.',
 '«＋ Passo prima» e «＋ Passo dopo» aggiungono un passo vuoto accanto a quello scelto: riempilo premendo i tasti, con «＋ Nota» o dal menu dell\'altezza. Il passo nuovo sta a metà del tempo fra i due vicini e il resto non si muove; solo se lì non c\'è più tempo le note seguenti scorrono un poco in avanti.',
 '«＋ Nota» aggiunge una nota al passo scelto: premi uno o più tasti sulla tastiera o sul pianoforte, oppure toccala nell\'elenco. Premi di nuovo il pulsante per lasciar stare.',
 '«↶ Annulla» e «↷ Ripeti» vanno avanti e indietro tra le modifiche, fino a 1000. Il numero dice quante ce ne sono; la vista torna sul passo cambiato.']],
['Salvare',[
 '«Salva…» crea un nuovo file MIDI con tutte le tracce, i tempi e le modifiche. Il file di partenza non cambia.',
 'Quando esci da Modifica, ARNOSEQ chiede se vuoi salvare. «Tieni senza salvare» lascia le modifiche nella sequenza, così puoi provarle e salvarle dopo.',
 'Su iPhone, nel riquadro che si apre, scegli «Salva su File».',
 'Il pallino arancione accanto al nome indica modifiche non ancora salvate in un file. ARNOSEQ le ricorda comunque alla riapertura.',
 'I passi vuoti tornano riaprendo il file in ARNOSEQ. Gli altri programmi li vedono come pause.']],
['Tastiera MIDI e DAW',[
 'Dove il browser dà accesso al MIDI, per esempio Chrome sul Mac, premi «Collega tastiera o DAW via MIDI».',
 'Scegli la tastiera, il suo canale e la porta di uscita. «Suona su» decide se usare il generatore, il MIDI o entrambi.',
 '«Play della DAW»: con «Da capo», quando la DAW parte la sequenza torna al passo 1. La DAW deve inviare il MIDI clock sulla porta scelta in «Tastiera».',
 'Safari su iPhone non dà accesso al MIDI: lì si suona e si modifica dal pianoforte sullo schermo.']],
['Installare e aggiornare',[
 'Su iPhone, in Safari: Condividi, poi «Aggiungi alla schermata Home». Funziona anche senza internet.',
 'Per aggiornare, chiudi l\'app e riaprila con internet attivo. Un pallino sul «?» segnala le novità.']]],
novita:[
['0.12',['«＋ Nota» ti fa decidere quale nota aggiungere: premi uno o più tasti, oppure sceglila dall\'elenco.']],
['0.11',['Collegata al MIDI, al Play della DAW la sequenza torna da capo. Puoi spegnerlo in «Play della DAW».']],
['0.10',['Cancellando puoi lasciare il passo vuoto oppure togliere anche il passo.','Inserisci un passo prima o dopo quello scelto, o una nota in più nell\'accordo.']],
['0.9',['In Modifica trascini le note su e giù con il dito o il mouse: scattano di semitono in semitono.','Uscendo da Modifica ARNOSEQ chiede se vuoi salvare.']],
['0.8',['I tasti che premi si accendono nei passi, sul pianoforte e nei riquadri delle note.','In Modifica cambi note e accordi dal pianoforte sullo schermo o da una tastiera MIDI.','Annulla e Ripeti fino a 1000 livelli, con pulsanti grandi che contano le modifiche.']],
['0.7.1',['Su schermo grande la tastiera di pianoforte tiene le proporzioni vere e aggiunge ottave; rotella e comandi hanno misure fisse.']],
['0.7',['Zoom orizzontale delle note: due dita, rotella del mouse o pulsanti − e +.','Tastiera di pianoforte che mostra la nota o l\'accordo del passo, anche in pausa.','Velocità dell\'ascolto automatico, dal 25% al 200%.']],
['0.5',['Rotella jog e shuttle come in ARNOCUT, per muoversi nella sequenza.']],
['0.4',['Modifica delle note: altezza, durata e forza.','Cancellazione di una o più note, con il passo che resta vuoto.','Tocca o tieni premuta una nota per sentirla, o la colonna per l\'accordo.','Salvataggio dell\'intera sequenza in un nuovo file MIDI.','Questo aiuto, che cambia a ogni versione.']],
['0.3',['Ascolto automatico, con cambio di canale e traccia mentre suona.','Uscita su generatore, MIDI o entrambi.','Il canale 10 suona come batteria.']],
['0.2',['Scelta del canale della sequenza e del canale della tastiera.']],
['0.1',['Prima versione: si suona con le dita su una sequenza MIDI.']]]},
en:{
guida:[
['What it does',['You give the rhythm, the MIDI file gives the notes: each tap plays the next step of the sequence.','A step is a single note, a chord or an empty space.']],
['Opening a sequence',['“Open…” loads a .mid file. The file stays on your device.','The Track and Channel menus choose which notes to play. You can change them while listening too.']],
['Playing',['The first tap on the large area turns the sound on, the next ones play. The higher you tap, the louder the note.','Fingers together: with A each finger moves on one step; with B fingers placed almost together count as one. “Within” sets how close they must be.','Dynamics: loudness comes from your fingers or from the file.','At the end: the sequence stops or starts again.','An empty step is a rest: the tap moves on without a sound.']],
['Listening',['“▶ Listen” plays the piece by itself, in its own time. As soon as you play, it stops and you carry on by hand.','Tap a note in the drawing to hear just that one; tap the rest of the column to hear the chord. Hold to make it last.','The tap also moves the point you start from.','Speed changes the pace of listening, even while playing. Tap the value to go back to 100%. The saved file does not change.']],
['Zoom and keyboard',['Spread or pinch two fingers on the notes, or use − and +. With a mouse, turn the wheel over the notes: the zoom starts from where you point. Over the row of numbers the wheel scrolls.','The piano keyboard shows the notes of the current step, also when paused. Tap one or more keys to hear them: they light up in the steps too. In Play the sequence does not change.']],
['Jog and shuttle wheel',['The same as in ARNOCUT: it moves through the sequence while you hear the steps. The button next to it switches between JOG and SHUTTLE.','Jog: each notch is one step. Flick it and it keeps going, slowing down by itself.','Shuttle: drag it away from the centre and hold. The further you drag, the faster it goes, back or forth, from a quarter to 16 times. Let go and it stops.','“◀ step” and “step ▶” move by one; hold them to keep going.','On a computer you can also use the mouse wheel with the pointer over it.','In Edit, the step you stop on is selected with all its notes.']],
['Editing from the keyboard',['In Edit, with “Write from keys” on, press one or more keys: together they become the chord of the selected step. It works with the on-screen piano and a connected MIDI keyboard.','If you selected just one note of a chord, the key changes only that one.','With “Multi” on each key is added to the chord; if the note is already there, it is removed. So you can build a chord with one finger or the mouse.','Changed notes keep their length and velocity; added ones take the length of the step and the velocity of the key.','With “Write from keys” off, keys only sound.']],
['Editing notes',['Choose “Edit”. Tap a note, or its name in the panel below, to select it. Tap the column to select the chord.','Drag a note up or down to change its pitch: it snaps to semitones, its name appears next to it and you hear it. Start from the column, away from the notes, to move the whole chord; with “Multi” on, all the selected notes.','“Multi” adds each tap to the selection. “All” selects the notes of the track and channel you see.','Pitch: −Oct, −1, +1 and +Oct move by an octave or a semitone, the menu sets an exact note.','Length and Velocity affect listening and the saved file. Length does not move the notes that follow.','“Delete”, or the ⌫ key on a computer, removes the selected notes. With “Leave empty” the step stays as a rest and “Restore” brings the notes back. With “Remove step” the step goes too; the timing of the other notes does not change.','“＋ Step before” and “＋ Step after” add an empty step next to the selected one: fill it by pressing keys, with “＋ Note” or from the pitch menu. The new step sits halfway in time between its neighbours and the rest does not move; only if there is no time left there, the following notes move forward a little.','“＋ Note” adds a note to the selected step: press one or more keys on the keyboard or the piano, or tap it in the list. Press the button again to cancel.','“↶ Undo” and “↷ Redo” step through your changes, up to 1000. The number tells how many there are; the view goes back to the changed step.']],
['Saving',['“Save…” creates a new MIDI file with every track, the tempo and your changes. The original file is not touched.','When you leave Edit, ARNOSEQ asks whether to save. “Keep without saving” leaves the changes in the sequence, so you can try them and save later.','On iPhone, choose “Save to Files” in the sheet that opens.','The orange dot next to the name means changes not yet saved to a file. ARNOSEQ still remembers them when you reopen it.','Empty steps come back when you reopen the file in ARNOSEQ. Other programs see them as rests.']],
['MIDI keyboard and DAW',['Where the browser gives MIDI access, such as Chrome on a Mac, press “Connect a keyboard or DAW over MIDI”.','Choose the keyboard, its channel and the output port. “Play on” picks the built-in sound, MIDI or both.','“DAW Play”: with “Restart”, the sequence goes back to step 1 when the DAW starts. The DAW must send MIDI clock on the port chosen in “Keyboard”.','Safari on iPhone has no MIDI access: there you play and edit from the on-screen piano.']],
['Installing and updating',['On iPhone, in Safari: Share, then “Add to Home Screen”. It works without internet too.','To update, close the app and reopen it while online. A dot on “?” marks what\'s new.']]],
novita:[
['0.12',['“＋ Note” lets you decide which note to add: press one or more keys, or pick it from the list.']],
['0.11',['When connected to MIDI, the sequence goes back to the beginning when the DAW starts playing. You can turn it off in “DAW Play”.']],
['0.10',['When deleting you can leave the step empty or remove the step too.','Insert a step before or after the selected one, or one more note in the chord.']],
['0.9',['In Edit you drag notes up and down with your finger or the mouse: they snap to semitones.','When you leave Edit, ARNOSEQ asks whether to save.']],
['0.8',['The keys you press light up in the steps, on the piano and in the note boxes.','In Edit you change notes and chords from the on-screen piano or a MIDI keyboard.','Undo and Redo up to 1000 levels, with large buttons that count your changes.']],
['0.7.1',['On a large screen the piano keyboard keeps real proportions and adds octaves; the wheel and controls have a fixed size.']],
['0.7',['Horizontal zoom of the notes: two fingers, mouse wheel or the − and + buttons.','Piano keyboard showing the note or chord of the step, also when paused.','Speed of the automatic playback, from 25% to 200%.']],
['0.5',['Jog and shuttle wheel as in ARNOCUT, to move through the sequence.']],
['0.4',['Note editing: pitch, length and velocity.','Delete one or more notes, leaving the step empty.','Tap or hold a note to hear it, or the column for the chord.','Save the whole sequence to a new MIDI file.','This help, updated with every version.']],
['0.3',['Automatic playback, with channel and track changes while playing.','Output to the built-in sound, MIDI or both.','Channel 10 plays as drums.']],
['0.2',['Choice of sequence channel and keyboard channel.']],
['0.1',['First version: play a MIDI sequence with your fingers.']]]}};
