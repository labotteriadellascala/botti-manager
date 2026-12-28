# CLAUDE.md — Botti Manager (gestionale)

Istruzioni di progetto per Claude Code. **Leggile a inizio di ogni sessione.**
Titolare: Andrea Canovi — Steel Head / La Botteria della Scala, P.IVA 04775640230.
Lo usano ogni giorno **Andrea** (dirige, non scrive codice — spesso da mobile) e **Giulia** (commerciale: preventivi, contenuti, contatti).
**Tutto — testi UI, commenti, comunicazioni — va scritto in italiano.**

---

## 0. La cosa più importante di tutte

Questo è un **gestionale in produzione, usato tutti i giorni, con dentro dati fiscali e contabili veri.** Non è un sito vetrina. Un errore qui non è una foto storta: è una fattura sbagliata, un ordine perso, una timbratura falsata, o Giulia che si ritrova il lavoro sovrascritto.

> **Regole d'oro (non negoziabili):**
> 1. **Mai `git push` senza l'OK esplicito di Andrea.** Prima mostra il diff, spiega cosa cambia e cosa potrebbe rompersi, aspetta conferma.
> 2. **Una decisione alla volta.** Scomponi le richieste complesse, conferma la direzione prima di implementare.
> 3. **Bastian contrario per contratto:** solleva obiezioni e tradeoff PRIMA di eseguire, con ragionamento concreto. Andrea decide in fretta se le opzioni sono chiare.
> 4. **Niente default silenziosi.** Se prendi una decisione di design al posto suo, diglielo. Se un valore è ambiguo, chiedi.
> 5. **Mobile-first (premessa fissa).** Il gestionale si usa **soprattutto da telefono** (Andrea spesso da mobile, Giulia in giro). Ogni schermata/modulo/modifica va **progettata e verificata a larghezza telefono** (≈360-390px), non adattata a posteriori: niente overflow orizzontale della pagina; tabelle larghe che scrollano o diventano card; pulsanti toccabili e ben distanziati (`flex-wrap`); overlay/editor a tutta pagina e scrollabili con azioni raggiungibili col pollice; `inputmode`/`type` giusti per la tastiera mobile; font leggibili senza zoom. Attenzione a `backdrop-filter` su mobile (vedi §7).

---

## 1. Deploy, versione, concorrenza con Giulia

- Repo: `labotteriadellascala/botti-manager` (**privato**), branch `main`.
- Online su **https://gestionale.labotteriadellascala.it** (GitHub Pages, deploy automatico a ogni push).
- **`git pull` a inizio sessione:** Andrea a volte modifica ancora dal web di GitHub, quindi la copia locale può essere vecchia. Lavorare su sorgente stale è la causa n.1 di regressioni.
- **Giulia lavora sul gestionale in contemporanea.** Dopo ogni deploy, Giulia deve fare **hard refresh (Ctrl+Shift+R)**, altrimenti vede la versione vecchia. Ricordalo ad Andrea quando pubblicate.
- **Operazioni distruttive/bulk** (es. reset giacenze magazzino): vanno fatte quando **Giulia NON sta editando**, per non collidere.
- **Stringa versione + `version.json` + `APP_VERSION`: TRE punti da tenere SEMPRE allineati** a ogni deploy (introdotti in v2.27 per l'avviso "nuova versione", vedi §10):
  1. La **stringa versione** in cima alla sidebar, riga tipo `v2.27 — 08/08/2026 · [changelog]` (attualmente riga ~548): nuovo numero, data e una riga di changelog.
  2. La costante **`window.APP_VERSION`** nel codice (vicino al collegamento Supabase): stesso numero, senza la `v` (es. `'2.27'`).
  3. Il file **`version.json`** nella radice del repo: `{"version":"2.27"}`, stesso numero.
  Se i tre non coincidono, l'avviso di aggiornamento non funziona (o parte a sproposito). **Un solo bump di versione = un solo commit per sessione.**

---

## 2. Architettura

**Un unico file `index.html`** (~9.800 righe), CSS e JS inline, nessun build step, nessun framework. Unica dipendenza esterna: **Supabase JS v2** via CDN (jsdelivr). **SheetJS (`xlsx@0.18.5`)** caricato lazy solo per l'export Excel.

- Navigazione: funzione **`nav('<modulo>', this)`** che cambia vista. Ogni modulo ha una funzione `render<Nome>()`.
- Lo stato globale gira su **`window.*`** (usato ~235 volte). **I `const` tra blocchi `<script>` diversi NON sono affidabili** (6 blocchi separati): per condividere stato usa `window.*` o helper locali, mai riferimenti a `const` di un altro blocco.

---

## 3. I moduli (voci di menu)

`dashboard` · `ordini` · `ordini-evento` · `contatti` · `lead` (marketing) · `nuovo-ordine` · `produzione` · `pianificazione` (planner settimanale) · `materiali` · `prodotti` · `accessori-listino` · `impostazioni` · `calcolo-prezzi` · `promemoria` · `finanze` (prima nota) · `mastrini`.
Più: **timbrature** (chiosco con **PIN**, `renderPinGate`) e **fatturazione** (FatturaPA).

Promemoria (v2.26): lista multi-riga per ordine salvata in campo **JSONB `dati`**; "Fatto" è **non distruttivo** (flag + timestamp, resta barrato nello storico), "Riapri" lo riattiva. La vista centrale e il badge contano solo gli attivi.

---

## 4. Supabase (accesso ai dati)

- Progetto: `wdlfzdjzynlnkqjhectg.supabase.co`. Nel file c'è la **anon key** (`SUPABASE_KEY`): è **pubblica per progetto, va bene così**. La sicurezza è nelle **RLS + RPC security-definer**. **Mai** incollare la `service_role` key nel client; **mai** aprire permessi di scrittura diretta sulle tabelle.
- **Pattern di accesso corretto:** anon key + **RPC strette** (security-definer). Le scritture sensibili passano da RPC, non da `insert/update` diretti su tabella aperta.
- **Claude NON può toccare Supabase direttamente.** Quando serve una modifica al DB: **fornisci lo SQL**, e **Andrea lo esegue a mano** nello SQL Editor di Supabase.

Trappole Supabase imparate a caro prezzo:
- **Query separate per tabella, MAI union.** Lo SQL Editor tronca a 100 righe di default e una union ordinata alfabeticamente **scarta in silenzio le tabelle in fondo**. Una query per tabella.
- **`CREATE OR REPLACE FUNCTION` con parametri diversi NON sostituisce: crea un overload.** Prima fai **`DROP FUNCTION` con la firma esatta**, poi ricrea.
- ⚠️ **NON eseguire mai lo SQL della RPC `inserisci_lead_da_sito`.** L'implementazione in produzione è più sofisticata di qualsiasi bozza (rate limiting, dedup, classificazione UTM). Lasciarla stare.

### Modifiche che toccano SIA il codice SIA il database (compatibilità all'indietro)

Quando pubblichi, **il browser di Giulia NON si ricarica**: continua a girare la versione vecchia finché lei non fa hard refresh, e non sa nemmeno che esiste un aggiornamento. Se in quella finestra lei salva un ordine, parte la logica **vecchia** (es. `insert` secco nella tabella `ordini`, senza guardia). Perciò, quando una modifica richiede sia codice sia Supabase:

- **Cambia il database in modo compatibile all'indietro (expand/contract).** Aggiungi colonne **facoltative** (nullable, con default). **NON** rinominare/eliminare colonne e **NON** aggiungere vincoli `NOT NULL` nello stesso passaggio in cui esce il client nuovo: il client vecchio manderebbe la forma vecchia e il salvataggio fallirebbe o scriverebbe dati incompleti.
- **Ordine di rilascio:** prima la modifica DB (compatibile), poi il codice. Le rimozioni/rinomini ("contract") si fanno **in una sessione successiva**, quando tutti i client sono aggiornati.
- **Prima di pubblicare una modifica alla logica ordini/salvataggio, avvisa Giulia** (vive in un'altra città): "salva l'ordine aperto, non aprirne di nuovi per 5 minuti, poi Ctrl+Shift+R".
- Vale anche per le operazioni distruttive/bulk: farle quando Giulia non sta editando (vedi §1).

---

## 5. Concorrenza — locking ottimistico (NON romperlo)

Andrea e Giulia possono modificare lo stesso record insieme. La protezione:
- Ogni record tiene un **`updated_at`**; in memoria è **`o._updatedAt`**.
- Al salvataggio, la query ha **`.eq('updated_at', o._updatedAt)`**: se nel frattempo l'altra persona ha salvato, `updated_at` è cambiato e l'update **non passa** ("blocco netto"), invece di sovrascrivere alla cieca.
- Dopo un salvataggio riuscito, si **rimemorizza il nuovo `updated_at`**.
- In caso di conflitto: si **ricarica la verità dal cloud** e si avvisa l'utente di rifare la modifica.

**Ordini evento (v3.65):** la tabella `ordini_evento` non ha `updated_at`, quindi il segnale di modifica è **`dati._rev`** (l'update passa solo con `.eq('dati->>_rev', o._rev)`, o `.is(...,null)` per le righe vecchie). Si salva **un ordine alla volta** (`saveOrdiniEvento(lista, ordine)` / `salvaOeSingolo`), mai la lista intera. Chi apre un ordine lo «prende in mano» con **`dati._aperto`** (rinnovato ogni minuto, scade dopo 3): gli altri lo vedono in sola lettura, non possono eliminarlo né convertirlo. Le scritture di altri su un ordine in mano (preventivo agganciato, promemoria) vengono unite ai campi del form, non scartate.

**Regole:** non sostituire questo schema con "last-write-wins". Ogni nuova scrittura su record condivisi deve **rispettare `updated_at`**. Preferisci sempre **operazioni non distruttive** (flag + storico) alla cancellazione (come già fatto per promemoria, stati ordine, ricalcolo giacenze).

---

## 6. Fisco e legale (massima cautela — non decidere da solo)

Il modulo fatture genera **FatturaPA** (XML) che Andrea **carica su Aruba**; è Aruba a inviarla allo **SDI**. Qui gli errori costano.
- **Numerazione UNICA con Aruba (v3.67).** Il commercialista ha **bocciato la serie separata `/BM`**: mai reintrodurla. Prima di generare, il gestionale chiede l'ultimo numero emesso su Aruba (scritto com'è, es. `12/FPR`) e propone il successivo; `botti_fatture` registra solo ciò che è stato generato (`numero_completo` = numero Aruba). Una fattura generata ma non caricata si segna `stato='annullata'` («✕ non caricata»), non si cancella.
- **Pagamenti fatturati a mano su Aruba**: `dati.fattureAruba = [{key:'<id>#p<indice>', numero, importo, il}]` sull'ordine (fuori da `pagamenti`, così il salvataggio del form non lo tocca): bloccano la doppia fatturazione e contano nel «già fatturato».
- **`TD01` sempre, anche per gli acconti** (deciso da Andrea, chiarito). Da confermare col commercialista: **scorporo 22% dal lordo**. `formatoTrasmissione`: logica fiscale delicata.
- Prima della fattura si controllano le cifre di controllo di **codice fiscale e P.IVA** (`fattCfValido`, `fattPivaValida`). Ancora da fare: gestione dello scarto SDI.
- **Pagamenti ↔ Registro**: un pagamento con `finId` è collegato a una riga del Registro Finanziario (`m.ordineId`). I pagamenti non vanno mai tolti né riordinati da codice automatico: la chiave fattura `<id>#p<indice>` dipende dall'indice.
- **Fatture in blocco dal Registro (v3.85, `finFatturaSelezionati`)**: righe selezionate collegate a un ordine → una fattura per pagamento, con gli stessi `fattControlla`/`generaXmlFattura` della fattura singola (le fatture già previste nel blocco contano nel controllo del prezzo ordine). Numeri consecutivi dall'ultimo Aruba, in ordine di data del pagamento; i numeri «liberi» non vengono usati. Dalla v3.86 un pagamento con `finId` senza metodo vale BONIFICO (`fattMetodoPag`, anche nella fattura singola); un metodo scritto non si tocca, CONTANTI su riga di banca viene solo segnalato. Alla prima fattura che fallisce si ferma (niente buchi). Dopo il caricamento Andrea deve correggere il progressivo su Aruba all'ultimo numero.
- **Fattura della caparra dall'ordine evento (v3.89, `fattOeCaparra`)**: senza convertire. In `botti_fatture` la riga ha `ordine_id` NULL e `pagamento_key='oe:<id evento>#p0'`; «già fatta su Aruba» sta in `dati.fattureAruba` dell'ordine evento. Alla conversione l'ordine prende `dati.oeId` e il pagamento `oeCaparra:true`: `fattPerOrdine` e `fattArubaDi` riportano quelle fatture sull'ordine, così la caparra non si fattura due volte. Leggere le fatture di un ordine SEMPRE con queste due funzioni. Un ordine evento con caparra fatturata non si elimina.
- **Scadenze di fine mese (v3.88, scheda «Scadenze» del Registro)**: check-list in impostazioni `fin_scadenze` = {inizio, voci:[{id,testo,entro}], fatti:{'AAAA-MM':{idVoce:{da,il}}}}; entro 0 = fine mese, N = giorno N del mese dopo. Ogni modifica rilegge dal cloud e applica solo quel cambio (`scadSalva`, in coda). Avviso in cima al Registro dal 25 al 15 o se qualcosa è scaduto.
- **Payout SumUp/Stripe → più ordini (v3.87, `finCollegaMulti`)**: una riga del Registro può avere `m.ordini=[{id,rif,importo}]` (al posto di `m.ordineId`). Scelte di Andrea (23/12/2026): i pagamenti negli ordini si segnano **POS** (fattura MP08); la differenza ordini − payout diventa una riga Uscita «Commissioni» IVA 0% da verificare (`commDi`/`commId`). La riga del payout passa al **lordo degli ordini** e `lordoBanca` tiene l'importo arrivato in banca (usato da `_finDupKey`), così cassa = banca e competenza = ricavo pieno − commissioni. Le fatture in blocco fanno una fattura per ordine collegato.
- **Payout mai collegati al netto (v3.91)**: una riga SumUp/Stripe (`FIN_PAYOUT_RE`) si collega SOLO da «🔗 Ordini del payout» (`finCollegaMulti`, anche per un ordine solo); «Abbina ordini» e il collegamento singolo la rifiutano. Una riga così con `m.ordineId` (vecchio collegamento) ha scritto il NETTO nell'ordine: `_finNetto` blocca le fatture e «🔧 Correggi al lordo» (`correggiVersamentoLordo`) riporta il pagamento al lordo senza spostarlo.
- **Import CSV con virgolette (v3.92)**: `splitLine` rispetta le virgolette (prima "+490,23" in un file separato da virgole diventava 490 e 23: importi, tipo e descrizione sbagliati). `_impSbagliate` riconosce le righe entrate male dallo STESSO file (riletto con `_splitVecchio`) e `finDoImport` le sostituisce; quelle verificate o collegate a un ordine le elenca soltanto. Con virgole non protette l'import si ferma.
- **CAP e provincia in fattura (v3.93)**: `fattControlla` blocca CAP diverso da 5 cifre (caso vero: 6135 per 06135, file rifiutato da Aruba) e provincia diversa dalla sigla di 2 lettere. Vale per fattura singola, in blocco e caparre evento.
- **Dati per l'analisi (v3.94)**: Registro → Resoconto → «⬇ Dati per l'analisi» (`finEsportaAnalisi`) scarica `botti_analisi_<data>.json`: movimenti completi, mastrini, ordini, prodotti, ore, costificazioni, fatture, lead e preventivi; `_anaPulisci` toglie i recapiti dei clienti. Dalla v4.01 anche il Backup generale contiene il Registro.
- **Backup completo (v4.01)**: `_bkPrepara` rilegge dal cloud tutte le `BK_TABELLE` (a pagine di 1000) + `impostazioni`, tranne `BK_SEGRETI` (packlink, fin_pin, magToken); le `fin_*` solo se l'utente è Andrea. Lettura fallita o vuota = file `_INCOMPLETO`, mai segnato come fatto. `bkAuto`: una volta al giorno, da PC (Chrome/Edge, File System Access, cartella in IndexedDB `botti_backup`), scrive `botti_backup_giorno_GG.json` e `botti_backup_mese_AAAA-MM.json`; si ferma se i dati calano di oltre il 20%. `finRipristina` (Registro → Resoconto) ripristina SOLO le `fin_*`, dopo aver scaricato la copia attuale. Una tabella o impostazione nuova va aggiunta a `BK_TABELLE`.
- **Allegati, ripristino e salvataggi mirati (v4.02)**: `bkAuto` (all'apertura e ogni ora, una sola volta al giorno se tutto ok) copia anche i file dello Storage in `allegati/` dentro la cartella scelta (`_bkRefs` raccoglie ogni oggetto con `path` nelle tabelle; `_bkLocale` accorcia i nomi; mai cancellati). `ripApri`/`ripEsegui` (Impostazioni → Backup) confrontano un file v3 col cloud e rimettono SOLO le voci spuntate, con id originali e senza cancellare niente; i file v2 (prima della 4.01) sono rifiutati. `bkRimettiAllegati` ricarica online i file mancanti. `deleteOrdine` non cancella più gli allegati dallo Storage. Prodotti, accessori e contatti: `_syncLista` confronta con `_listaFoto` e scrive solo le differenze (prima si svuotava la tabella e la si riscriveva).
- **Autofatture estere (v3.95)**: Registro → scheda «Autofatture» (`renderAutofatture`, `afLeggi`, `afControlla`, `afXml`; dati in `impostazioni` id `fin_autofatture` = {fornitori, fatte, seq}). PDF letto nel browser (pdf.js da jsdelivr, caricato solo al bisogno) → campi da controllare → XML TD17/TD18/TD19 da caricare a mano su Aruba. Regole dalla Guida AdE v1.9: cedente = fornitore estero, `SoggettoEmittente` CC, data = ricezione se UE / data fattura se extra-UE, fattura estera in `DatiFattureCollegate`, numerazione DEDICATA (non la serie FPR; la decide Andrea col commercialista). N4 per le commissioni di pagamento. File `IT04775640230_Z….xml` (le vendite iniziano con 0: nessuna sovrapposizione). Il trattino di SumUp nel PDF è U+E088. `AF_NOTI` (v3.96) = fornitori riconosciuti prima di essere salvati: Meta (IE9692928F), TD17 22%, imponibile = «Pagamento effettuato» compresi i «Supplementi locali»; una autofattura per ogni fattura FBADS. Amazon (v3.97, `_afAmazon`, `_afZip`): accetta lo ZIP di «Scarica i documenti degli ordini»; venditore letto dal blocco «Venduto da» (MAI dal testo in piccolo, che contiene la P.IVA lussemburghese); P.IVA italiana con IVA = nessuna autofattura; 0% art. 138 spedita da altro paese UE = TD18; P.IVA italiana + «Inversione contabile» e sede estera = TD19 (v3.98; serve l'identificativo ESTERO del venditore, non presente in fattura: campo vuoto, file bloccato); ogni altro caso finisce in «Da controllare» senza creare file. v4.00: lista «Documenti da scaricare» per mese (`AF_DOC`, spunte in `fin_autofatture.doc`): conta gli addebiti dal Registro, si spunta da sola con l'autofattura (Stripe, SumUp, Anthropic) o caricando l'estratto PayPal, avviso in cima al Registro solo per i mesi chiusi. v3.99: Packlink (AUCTANE S.L.U; «Fattura mensile» attiva, n. ES26MFC…, più abbonamento ed extra) e Anthropic TD17 22%; Stripe (Stripe Payments Europe, IE3206488LH) TD17 con IVA lasciata vuota apposta (22% o N4: decide il commercialista); estratto conto PayPal e «Receipt» finiscono in «Da controllare»; «Ricevuta il» proposta = data fattura; `afCreaTutte` crea in blocco solo quelle senza avvisi e non scadute, in un unico salvataggio. Lo scarico in blocco di Amazon dà spesso «non disponibile» anche quando la fattura esiste. `nazione` = paese della sede, può differire dal paese della P.IVA. Nei moduli non ridisegnare tutto a ogni `onchange`: si perde il clic sul pulsante.
- **Botti speciali (v4.04)**: Prodotti → scheda «Botti speciali» (`renderSpeciali`, ricerca pura `_specCerca`). Le misure stanno nell'articolo, `p.speciale = {forma MET/INT/ANG, base, h, l, p in cm, note, cartella}`: nessuna tabella nuova, quindi backup e salvataggio mirato valgono già. Rientrano gli articoli della famiglia SPECIALI tranne il segnaposto `SPECIALE DA SVILUPPARE`; chi non ha misure è segnalato, mai riempito di nascosto (`_specDalNome` propone soltanto). `specLeggiExcel` importa il vecchio Excel incollato, con anteprima. Dalla v4.05 `p.speciale.img = {path,dim,ts}` (Storage `allegati`, cartella `speciali/`, inclusa nel backup allegati): file singolo, Ctrl+V o «Immagini in blocco» abbinate dal numero nel nome del file; il file vecchio non si cancella mai.
- **Arrotondamenti nelle timbrature**: da validare col commercialista prima di applicarli.
- **Principio sentinella IVA (esplicito > silenzioso):** non auto-compilare mai valori che rendano "revisionato" indistinguibile da "dimenticato" (IVA sulle righe di banca, quantità materiali, default distinta base). Se un valore va rivisto da un umano, lascialo vuoto/segnalato, non riempirlo di nascosto.
- **Qualsiasi cosa tocchi fisco/legale va segnalata ad Andrea proattivamente**, non decisa di iniziativa.

---

## 7. Trappole tecniche ricorrenti (in questo file)

- **Collisioni di classi CSS**: file singolo enorme → nomi di classe generici causano bug visivi subdoli (già successo: `.bar` in conflitto, rinominato `.cmp-line`). Usa nomi specifici e cerca prima se un nome esiste già.
- **`backdrop-filter` intrappola lo stacking context su mobile** (già causato il drawer del menu bloccato). Usalo con estrema cautela; è presente in un punto.
- **`const` cross-block inaffidabili** → `window.*` o helper locali (vedi §2).
- **Mismatch `async`/`sync`**: categoria di bug ricorrente in questa architettura a file singolo. Attenzione alle funzioni che a volte sono await-ate e a volte no.

---

## 8. Metodo di lavoro

- Prima di consegnare/committare: **`node --check` su tutti i blocchi `<script>` inline** (sono ~6) + **mini unit test mock** mirati sulla modifica. È lo standard di qualità di questo progetto.
- Modifiche chirurgiche: cerca il punto giusto e cambia **solo quello**, non riscrivere interi moduli.
- Un commit per sessione, messaggio chiaro in italiano, e **aggiorna la stringa versione** (§1).
- Non introdurre build step o framework: deve restare un singolo file statico servito da GitHub Pages.

---

## 9. Cosa NON è in questo repo

- Il **sito vetrina** è un altro repo (`sito`, `www.labotteriadellascala.it`). Non c'entra.
- **Supabase, Meta, GA4**: servizi esterni, non file di questo repo.

---

## 10. Avviso "nuova versione disponibile" (v2.27)

Quando si pubblica una versione nuova, chi sta già usando il gestionale (soprattutto Giulia, da un'altra città) non se ne accorge: il browser continua a girare la versione vecchia finché non ricarica a mano. Per questo, dalla v2.27 c'è un avviso in-app.

- **Come funziona:** un blocco `<script>` isolato in fondo a `index.html` confronta `window.APP_VERSION` con la versione pubblicata in `version.json` (fetch `no-store` + cache-busting). Il controllo parte poco dopo l'avvio, al focus/ritorno sulla finestra, e ogni 5 minuti (con anti-rimbalzo di 60s).
- **Se online c'è una versione PIÙ ALTA** (confronto numerico per campi: `2.10 > 2.9`), compare una **fascetta discreta** in basso (`.bm-upd-*`) con pulsante **"Ricarica"**. Richiudibile, riappare al focus.
- **Non ricarica MAI da sola.** La ricarica la decide l'utente col pulsante — altrimenti si cancellerebbe un ordine in compilazione non salvato.
- **Confronto solo "più alta", non "diversa":** così un eventuale rollback a una versione più bassa non mostra l'avviso a chi ha già la più nuova.
- **Regola operativa:** a ogni deploy allinea i **tre punti** della versione (§1). Se dimentichi `version.json`, l'avviso non parte.
- **Limite noto:** il client già aperto prima di questo deploy non ha il controllo, quindi non vedrà la fascetta per il deploy che *introduce* la funzione. Funziona **dal deploy successivo in poi**.

---

## Reference rapida

**Tabelle:** `ordini`, `ordini_evento`, `prodotti`, `materiali`, `accessori`, `contatti`, `lead_marketing`, `dipendenti`, `timbrature`, `botti_fatture`, `allegati`, `impostazioni`, `dashboard_tv`, `tv_attivita`.

**RPC usate nel gestionale:** `apri_prodotto`, `chiudi_prodotto`, `annulla_apertura_prodotto`, `stato_prodotto`, `chiudi_ordine`, `timbra` (e, lato magazzino, `rileva_giacenza` / `aggiungi_giacenza`).

---

*Se una richiesta di Andrea contrasta con queste istruzioni, vince Andrea — ma faglielo notare prima di procedere. E su fisco, Supabase in produzione e operazioni distruttive: nel dubbio, fermati e chiedi.*
