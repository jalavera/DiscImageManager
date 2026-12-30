# Disc Image Manager (fork de JIMSOFT)

Aquest és un fork de [Disc Image Manager](https://github.com/geraldholdsworth/DiscImageManager), de Gerald Holdsworth. Disc Image Manager obre imatges de discs d'ordinadors antics, en llegeix el catàleg i permet extreure'n arxius. També hi pot afegir, esborrar i reanomenar arxius i directoris.

En aquest fork s'hi han afegit canvis propis, pensats sobretot per treballar amb disquets i discs durs de PC (Amstrad PC1512, 86Box, HxC) i amb imatges i cintes de Commodore (VIC-20, C64, C16/Plus4), Spectrum i Amstrad (CPC, PCW), i amb CD, DVD i Blu-ray. Els canvis s'han fet amb l'ajuda de Claude (Anthropic). Com que el projecte original no accepta canvis fets amb IA, es mantenen només en aquest fork.

- **Versió:** 1.6.*número de compilació* (per exemple, 1.6.74), per distingir-la de l'original. La finestra "Quant a" conserva el crèdit de l'autor original i hi afegeix "JIMSOFT i Claude".
- **Descàrregues:** a l'apartat [Releases](../../releases). Cada versió s'anomena `build-N`.
- **Linux:** a cada release hi ha un paquet `.deb` per a Ubuntu, Linux Mint, Debian i semblants (`sudo apt install ./discimagemanager_1.6.N_amd64.deb`, que afegeix el programa al menú d'aplicacions) i un `.tar.gz` amb el programa sol. Funciona a Ubuntu 22.04, Debian 12, Mint 21 i posteriors. Per fer sonar les cintes cal `paplay` (pulseaudio-utils) o `aplay` (alsa-utils).
- **Línia d'ordres (DIMConsole):** a cada release també hi ha `DIMConsole` (al zip de Windows, en un zip a part per a macOS, i al `.deb` com a `dimconsole`). Converteix imatges sense obrir la finestra, amb les mateixes conversions que «Desa la imatge com a»:
  ```
  DIMConsole convert joc.tap joc.t64
  DIMConsole convert joc.tap joc.d64
  DIMConsole convert joc.d64 joc.tap --machine vic20 --ntsc
  DIMConsole convert gravacio.flac joc.d64 --machine vic20
  DIMConsole convert joc.tzx joc.flac.xz
  DIMConsole list joc.t64
  DIMConsole help
  ```
  Commodore (.d64, .d71, .d81, .t64, .tap, .g64), Spectrum/Amstrad (.dsk, .tap, .tzx, .cdt), Dragon (.vdk, .dsk), disquets a ImageDisk/CFI, i cintes cap a so (.wav, .flac, .wav.xz, .flac.xz) i a l'inrevés. Una conversió impossible es rebutja amb codi de sortida 1. Sense paràmetres, continua sent l'intèrpret d'ordres de sempre.

## Canvis propis d'aquest fork

### General
- **Interfície en català i en anglès**, amb un menú per triar l'idioma.
- **Compilació automàtica** amb GitHub Actions per a Windows 64 bits, Windows 32 bits, macOS Intel, macOS Apple Silicon i Linux (x86_64 i ARM de 64 bits). Cada compilació de `main` publica una release. La release no espera les màquines de macOS: si el GitHub no en troba cap a temps, es publica igualment amb les versions de Windows (les de macOS es poden compilar al Mac amb un script).
- **Proves automàtiques** (flux de treball "Test images"): imatges FAT, Commodore (també carregades amb l'emulador VICE), Amiga (comprovades amb amitools), MSX (amb mtools), Dragon (comparades amb un disc fet pel mateix DragonDOS), contenidors de disquet i cintes. Es fan a Linux i a Windows 32 bits.
- **Desa com a:** l'extensió que es proposa al nom segueix el tipus d'imatge triat.
- **Arrossegar arxius** de la llista cap al Finder o l'Explorador.
- **Confirmació** abans de sobreescriure un arxiu que ja hi és.
- **Còpia de seguretat (.bak)** de la imatge en obrir-la (opcional).

### MS-DOS (FAT12, FAT16, FAT32)
- Totes les imatges DOS s'obren i es desen com a **.img** (en brut). Ja no es fan servir les extensions .fat12 i .fat16.
- **Imatges de disc dur amb particions (MBR)**, com les de 86Box: es pot triar amb quina partició DOS es treballa.
- **Desfragmentació**, que es pot fer ordenant els arxius de diverses maneres, i **ordenació** dels arxius als directoris.
- **Redimensionar o canviar la FAT** de 160 KB a 1024 MB, tant per fer créixer com per reduir. Els disquets d'arrencada continuen arrencant: IO.SYS i MSDOS.SYS (o IBMBIO.COM i IBMDOS.COM) queden els primers i contigus, com necessita MS-DOS 3.20. S'ha comprovat amb MS-DOS 3.20 (Amstrad PC1512), 4.0 i 5.0.
- **Canviar atributs i dates** (de modificació i de creació), també de tot el que hi ha dins de les carpetes triades. Els fitxers de sistema, en vermell, no es toquen.
- **Treure les metadades de macOS** que hi deixa el Finder (`.DS_Store`, `._*`, `.fseventsd`…).
- **Correccions:**
  - la segona còpia de la FAT s'escrivia a zero en FAT16 i FAT32, i el DOS hi trobava errors després de desfragmentar;
  - l'entrada `..` dels directoris rebia el clúster d'inici en un lloc equivocat;
  - l'etiqueta de volum;
  - s'accepten FAT on la segona entrada no està posada (com fan alguns FORMAT).

### Imatges de disquet: ImageDisk, Teledisk i CFI
- **ImageDisk (.imd):** lectura i escriptura.
- **Teledisk (.td0):** lectura, també amb compressió avançada. No se'n pot desar: el format d'escriptura no està documentat.
- **CFI (FDCOPY):** lectura i escriptura.
- Comprovat amb libdsk i amb centenars de .td0 reals, entre els quals hi ha:
  - **discs amb protecció anticòpia**: els sectors estranys es guarden a part i es conserven en desar com a .imd;
  - **discs malmesos o incomplets**: se n'aprofita la part que es pot llegir, i DIM avisa;
  - **jocs que arrenquen sols**, sense sistema de fitxers.
- **Finestra per a discs sense sistema de fitxers reconegut.** Mostra les pistes i els sectors, amb les marques d'esborrat, d'error de dades i de no llegit, i el contingut de cada sector en hexadecimal. Permet desar el disc com a .img, .imd o .cfi. També funciona amb imatges .img de les mides habituals de disquet.
- **Reconstrucció del sector d'arrencada.** Si un disquet té la FAT i el directori sencers però el sector d'arrencada està malmès o substituït (per un carregador propi, una protecció o un virus), DIM pot posar-hi un sector d'arrencada nou a partir del byte de mitjà de la FAT, i el disc torna a mostrar els arxius. Si s'arrenca amb aquest disc, diu "Disc sense sistema".

### Commodore: discs (.d64, .g64, .d71, .d81)
- **Escriptura segura:** afegir, reemplaçar, esborrar, reanomenar i extreure arxius. El BAM i el directori es mantenen correctes, i les imatges continuen funcionant amb VICE (XVIC, X64…) i altres emuladors.
- **Carpetes a les imatges .d81**, com a particions del 1581.
- **Desar com a** .d64, .d71, .d81, .t64 o .prg solts.
- **Imatges .g64** (els bits GCR de cada pista del 1541, com les fa VICE): s'obren com un .d64, i els sectors que no es poden llegir es marquen amb el codi d'error del .d64. En desar-la com a .g64, les pistes es conserven tal com eren (i, per tant, les proteccions anticòpia) i només es tornen a escriure els sectors que han canviat. Un .d64 també es pot desar com a .g64 nou.
- **Noms amb gràfics PETSCII:** DIM dibuixa ell mateix els caràcters gràfics als noms (com VICE o DirMaster), sense dependre de cap font. **Visualitza → Noms de Commodore en minúscules** mostra els noms amb el joc de caràcters alternatiu (minúscules i majúscules).
- **Eines → Edita el nom amb caràcters PETSCII:** un teclat amb tots els caràcters PETSCII per posar noms d'arxiu i de disc amb gràfics.
- **Ordre del directori:** pujar i baixar arxius (Ctrl+Maj+Amunt/Avall) i **inserir línies separadores** (entrades DEL de zero blocs, com les dels menús de DirMaster). La desfragmentació les conserva.
- **Eines → Valida el disc:** segueix les cadenes de tots els arxius (també REL, GEOS i particions del 1581) i avisa de sectors compartits, cadenes trencades, nombres de blocs equivocats i blocs perduts o ocupats al BAM. **Repara la BAM** la torna a fer a partir dels arxius, com el `VALIDATE` de la unitat de disc.
- **Lectura més tolerant:** s'obren discs amb el directori o el BAM una mica fora del normal, que VICE i DirMaster també obren.
- **Cerca:** els noms amb gràfics també es mostren i es troben a la finestra de cerca.
- **Memòria dels .prg:** a la columna d'atributs es veu per a quina màquina és cada programa:

  | Etiqueta | Màquina | Adreça de càrrega |
  |---|---|---|
  | V0 | VIC-20 sense ampliar, C16, Plus/4 | $1001 |
  | V3 | VIC-20 +3K | $0401 |
  | V8 | VIC-20 +8K o més | $1201 |
  | 64 | C64 | $0801 |
  | 128 | C128 | $1C01 |
  | $ | qualsevol altra | |

  Passant el ratolí per sobre de l'etiqueta se'n veu la llegenda. Es pot canviar: en els programes BASIC, les línies es tornen a enllaçar. Si el programa és codi màquina o BASIC amb SYS, DIM avisa.

### Commodore: cintes (.t64 i .tap)
- **.t64:** obrir, afegir, reemplaçar, esborrar, reanomenar i desar.
- **.tap (enregistraments de cinta):** gestió completa.
  - Arxius **PRG i SEQ**: afegir, reemplaçar, reanomenar, esborrar i extreure.
  - Màquines: **C64, VIC-20 i C16/Plus4**, en PAL i NTSC. **Turbo Tape 64**: lectura i escriptura.
  - Cintes noves, i conversió de .tap a .d64/.t64 i al revés, arxius SEQ inclosos.
  - Els arxius que no es canvien conserven exactament els polsos originals. Tot el que DIM no entén (altres carregadors, soroll, pauses) es conserva tal com és.
  - Llegeix cintes amb la velocitat irregular i soroll. Si la primera còpia d'un bloc està malmesa, en fa servir la segona.
  - Les cintes que fa DIM s'han comprovat amb VICE i les ROM reals, sense acceleració de càrrega, al C64, al VIC-20 i al Plus/4, en PAL i NTSC.
- **Eines → Blocs i polsos de la cinta:**
  - llista de blocs: capçalera, dades, dades SEQ, Turbo Tape, pausa o desconegut, amb la posició en segons i l'estat (correcte o amb errors, una o dues còpies, sense arxiu);
  - **gràfica dels polsos**, amb zoom, les tres llargades de la ROM i un histograma;
  - extreure les dades d'un bloc (.bin) o els seus polsos (.tap), inserir un bloc de dades o de capçalera o els polsos d'un altre .tap, i esborrar o moure blocs;
  - **Compacta:** treu els blocs que no són de cap arxiu i el soroll, ajunta les pauses seguides i les escurça. Si es vol, també treu tot el que no s'entén.

### Llistats de BASIC
- El visualitzador d'arxius mostra els programes BASIC com a llistat (destokenitzats), amb colors, de:
  - **Commodore BASIC** 2.0 (C64, VIC-20), 3.5 (C16, Plus/4) i 7.0 (C128). Els codis de control dins de les cometes es mostren com els escriu petcat: `{clr}`, `{red}`...
  - **Sinclair BASIC** (Spectrum 48K i 128K), amb els espais com els posa el mateix Spectrum.
  - **Locomotive BASIC** (Amstrad CPC 464, 664 i 6128).
  - **MSX BASIC** (MSX-DOS i cintes).
  - **GW-BASIC**: els programes desats en format tokenitzat als discs DOS, com els del PC1512.
  - **Dragon BASIC** amb DragonDOS, i **Color BASIC** de la CoCo.
  - El **BBC BASIC**, que ja hi era.
- El dialecte es tria segons la imatge d'on ve l'arxiu, i es pot canviar a la llista de la pestanya.
- El botó «Desa com a text...» de la pestanya desa el llistat com a **arxiu de text** (UTF-8).
- Commodore: en desar, el format es tria a la llista de tipus d'arxiu del diàleg:
  - **Text tal com es veu**, amb el joc de caràcters de la pantalla.
  - **petcat (VICE)**: idèntic al que escriu `petcat`, i `petcat -w` en torna a fer el mateix programa.
  - **tok64** (només BASIC 2.0, el del C64) i **BasText**, amb les capçaleres `start tok64` / `stop tok64` i els noms de codis de cada programa.
  - **BasText -u**: el mode de majúscules i gràfics del BasText (cal tornar-lo a llegir amb `bastext -u`).
  - Aquests formats no depenen de la casella de minúscules: cadascun fa servir la seva convenció fixa, perquè el programa que el llegeix en pugui refer els mateixos bytes.
- Commodore: la casella **«Minúscules (joc alternatiu)»** mostra el llistat amb el joc de minúscules i majúscules, i el text desat surt igual. Ja ve marcada si el programa canvia ell mateix a aquest joc (`{swlc}` o `CHR$(14)`) o si l'heu triat al menú Visualitza. Els altres sistemes fan servir ASCII, que ja té minúscules, i no la necessiten.
- Comprovat amb petcat (VICE), listbasic (Fuse) i PC-BASIC, que han de donar el mateix llistat.

### Commodore Amiga (.adf, .hdf)
- **Escriptura refeta de cap a peu.** La d'abans espatllava els arxius dels discs FFS i deixava el mapa de blocs lliures malament. Ara totes les operacions (afegir, reemplaçar, esborrar, reanomenar, moure, crear directoris, canviar atributs i dates, i el nom del disc) mantenen el que AmigaDOS necessita: la suma de verificació de cada bloc, les cadenes de la taula de dispersió, el mapa de blocs lliures, la memòria cau dels directoris i les dates de modificació.
- **Tots els sistemes de fitxers d'AmigaDOS**, de DOS\0 a DOS\7: OFS i FFS, amb noms internacionals, amb memòria cau de directoris i amb noms llargs (fins a 107 caràcters).
- Els noms amb accents (Latin-1 a l'Amiga) es veuen i es desen bé.
- **Discs durs amb RDB** (Rigid Disk Block), com els de WinUAE i FS-UAE: es tria la partició amb **Partició → Selecciona la partició**, com amb les particions de DOS. També s'obren les particions soles (.hdf sense RDB).
- **Imatges noves:** en crear-ne una, es tria el sistema de fitxers.
- Tot s'ha comprovat amb amitools (`xdftool fsck`, que també revisa la memòria cau dels directoris), en els dos sentits: imatges fetes per amitools i canviades per DIM, i al revés.

### MSX: discs (.dsk) i cintes (.cas)
- **Discs MSX-DOS** (MSX-DOS 1 i 2) de 720 KB (2DD) i 360 KB (1DD), també els de 8 sectors per pista. Es poden fer totes les operacions d'arxius dels discs DOS, subdirectoris inclosos.
- Els discs sense BPB al sector d'arrencada (n'hi ha força de l'MSX-DOS 1) es reconeixen pel byte de mitjà de la FAT, com fa el mateix MSX. En desar-los, el BPB s'hi afegeix.
- Es desen com a **.dsk**, i se'n poden fer de nous (720 KB i 360 KB), que l'MSX llegeix però no intenta arrencar.
- **Cintes .cas:** llistar, extreure, afegir, esborrar i reanomenar arxius, i cintes noves.
  - Arxius BASIC (CSAVE), ASCII (SAVE) i binaris (BSAVE). Els blocs dels carregadors propis es conserven tal com són.
  - Els arxius surten tal com els té un disc MSX (BASIC amb $FF davant, binaris amb $FE i les adreces), de manera que es poden passar de la cinta al disc directament i s'hi poden carregar amb LOAD i BLOAD.
- Comprovat amb mtools i amb un lector de cintes .cas fet a part.

### Dragon 32/64: discs (.vdk, .dsk) i cintes (.cas)
- **Discs DragonDOS** de 40 i 80 pistes, d'una cara i de dues: llistar, extreure, afegir, reemplaçar, esborrar, reanomenar i protegir arxius (atribut L), i discs nous.
- Imatges **VDK** (amb capçalera) i **.dsk** de sectors en cru. En desar-les, es pot passar d'un tipus a l'altre.
- Els sectors i les entrades del directori es reparteixen com ho fa la ROM del DragonDOS 1.0, i la còpia del directori de la pista 16 es manté al dia. Un disc nou amb els mateixos arxius surt **idèntic, byte per byte**, al que fa el DragonDOS 1.0 (comprovat amb un disc fet amb MAME).
- Dels arxius BASIC i binaris se'n mostren el tipus i les adreces de càrrega i d'execució (de la capçalera de 9 bytes del DragonDOS).
- **Cintes .cas** (Dragon i CoCo): llistar, extreure, afegir, esborrar i reanomenar arxius, i cintes noves. Els programes BASIC i de codi màquina surten amb la capçalera del DragonDOS, de manera que es poden copiar directament de la cinta a un disc.

### Spectrum +3, Amstrad CPC i PCW: discs (.dsk)
- **Lectura i escriptura** de .dsk i .dsk estès: afegir, reemplaçar, reanomenar, esborrar i extreure arxius, canviar els atributs (només lectura, sistema, arxivat) i crear discs nous.
- Formats: **Amstrad CPC Data i System**, **Spectrum +3** i **Amstrad PCW** de 180 KB i 720 KB. El format es reconeix pels sectors i pel bloc d'especificació del sector 0, amb blocs d'1 KB i de 2 KB i apuntadors de 8 o 16 bits.
- Arxius de tots els **números d'usuari** (es mostren com a `NOM.EXT[3]`).
- Capçaleres **+3DOS** i **AMSDOS**: DIM en mostra el tipus (programa BASIC, bytes, binari...), l'adreça de càrrega i d'execució i la llargada real; en extreure un arxiu, en treu la capçalera. En afegir-ne un, n'hi posa una si se'n demana.
- Els discs que fa DIM s'han comprovat amb cpmtools (`fsck.cpm`, `cpmls` i `cpmcp`), en els dos sentits.

### Spectrum i Amstrad CPC: cintes (.tap, .tzx i .cdt)
- **.tap i .tzx de Spectrum** i **.cdt d'Amstrad CPC**: afegir, reemplaçar, reanomenar, esborrar i extreure arxius, i cintes noves.
  - Spectrum: programes BASIC, matrius, bytes i blocs sense capçalera, amb l'adreça i la línia d'autoarrencada.
  - CPC: els arxius en blocs de 2 KB, amb la capçalera i el CRC de cada segment.
  - Els blocs TZX que DIM no fa servir (text, grups, bucles...) es conserven tal com són.
  - Les cintes de Spectrum que fa DIM s'han comprovat amb Fuse i la ROM real, sense acceleració de càrrega.
- **Conversió** entre discs i cintes: d'una cinta de Spectrum a un disc +3 i al revés, i d'una cinta de CPC a un disc CPC, amb les capçaleres.
- **Eines → Blocs i polsos de la cinta**, com a Commodore: llista de blocs, gràfica dels polsos amb les llargades de la ROM, extreure i inserir blocs, moure'ls i compactar la cinta.

### Cintes com a so (.wav i .flac)
- **Eines → Desa la cinta com a so**: una cinta de Commodore (.tap, o un disc o un .t64, que primer es passa a cinta per al C64, el VIC-20 o el C16/Plus/4, en PAL o NTSC), de Spectrum (.tap, .tzx) o d'Amstrad CPC (.cdt) es desa com a enregistrament WAV o FLAC, tal qual o comprimit amb xz (`.wav.xz`, `.flac.xz`), a 22.050, 44.100, 48.000 o 96.000 mostres per segon. Comprimit amb xz, un enregistrament de cinta ocupa una desena part i no es perd res.
  - Es generen tots els blocs TZX que fan so: estàndard, turbo, to pur, seqüències de polsos, dades pures, enregistrament directe, CSW, dades generalitzades, pauses i bucles.
- **Eines → Llegeix una cinta d'un enregistrament de so**: un WAV (PCM de 8, 16, 24 o 32 bits, o de coma flotant, en mono o estèreo) o un FLAC, també comprimits amb xz (`.wav.xz`, `.flac.xz`), es converteix en cinta:
  - **Commodore** (C64, VIC-20, C16/Plus/4): cada ona es desa tal com és en un .tap, i així també es conserven els carregadors turbo; DIM hi troba després els arxius. Si l'enregistrament té la polaritat invertida, ho detecta sol.
  - **Spectrum** (.tzx) i **Amstrad CPC** (.cdt): els blocs amb to pilot, sincronia i dades es llegeixen com a blocs estàndard o turbo, amb les durades mesurades, i se'n comproven la suma de verificació (Spectrum) o el CRC de cada segment (CPC). El so que no és un bloc estàndard es pot conservar tal com és (com a seqüències de polsos), perquè no es perdi cap carregador especial.
  - La lectura s'adapta al volum de l'enregistrament i aguanta soroll, filtres, polaritat invertida i diferències de velocitat d'un 4 %.
- **MSX i Dragon/CoCo (.cas):** les cintes es desen com a so i es llegeixen d'enregistraments. A l'MSX, a 1.200 baud (en llegir, també a 2.400); al Dragon i a la CoCo, amb la suma de verificació de cada bloc.
- **Acorn BBC Micro i Electron (.uef):** les cintes es desen com a so i es llegeixen d'un enregistrament (1.200 baud, amb el CRC de cada bloc), també els .uef comprimits. (Correcció: abans tots els .uef s'obrien buits.)
- **Diversos enregistraments de la mateixa cinta:** si se'n trien uns quants alhora, DIM els combina. A Spectrum i CPC agafa de cada enregistrament els blocs que estan bé; a Commodore i Acorn es queda amb l'enregistrament que té menys errors.
- **Eines → Reprodueix la cinta:** fa sonar la cinta per la sortida de so, per carregar-la en una màquina real o en un emulador que llegeixi del micròfon. Una finestra mostra l'ona que sona en aquell moment i una barra de temps per saltar a qualsevol punt de la cinta, amb els botons Pausa i Atura.
- El FLAC el llegeix i l'escriu DIM mateix (sense cap biblioteca externa): tots els tipus de FLAC, amb qualsevol nombre de bits i de canals.
- L'xz també el llegeix i l'escriu DIM mateix: llegeix els arxius de l'`xz` (qualsevol nivell) i n'escriu de compatibles, a la màxima compressió que sap fer (molt a prop de `xz -9e`).
- No cal ffmpeg ni cap altre programa.

### CD, DVD i Blu-ray (.iso, .bin/.cue)
- **Imatges de qualsevol mida** (CD, DVD, Blu-ray, Ultra HD Blu-ray): no es carreguen a la memòria, es llegeixen de l'arxiu a mesura que cal.
- **Sistemes d'arxius:** ISO 9660 (arxius de més de 4 GB inclosos), Joliet, Rock Ridge (noms, enllaços i permisos), El Torito (arrencada) i UDF de la 1.02 a la 2.60 (amb les particions de metadades del Blu-ray, les virtuals dels CD-R i les de reserva dels regravables).
- **.bin/.cue:** sectors en cru de 2352 bytes, diverses pistes i sessions i pistes d'àudio, que s'extreuen com a WAV i s'hi poden afegir des de WAV. Els sectors amb errors es corregeixen amb el seu ECC.
- **Gestió d'arxius:** afegir (arxius de qualsevol mida), extreure, reanomenar, esborrar, crear directoris i canviar el nom del volum.
- **En desar**, es pot triar:
  - **una imatge nova**, amb els sistemes d'arxius que es vulguin (ISO 9660, Joliet, Rock Ridge, UDF 1.02, 2.01, 2.50 o 2.60), en .iso o en .bin/.cue. Si la imatge arrenca, l'arrencada El Torito es conserva;
  - **una sessió nova** afegida a la mateixa imatge: els arxius que no han canviat no es tornen a escriure, i les sessions anteriors s'hi queden, com en un CD multisessió o un DVD+RW.
- **Eines → Cerca dades amagades i esborrades:** busca a tots els sectors que no són de cap arxiu:
  - les **sessions anteriors** (també les d'imatges fetes amb xorriso o growisofs), amb els arxius que la darrera sessió amaga;
  - els **arxius esborrats** en UDF (DVD±RW, BD-RE) que encara hi són;
  - les **dades sense arxiu**.
  
  El que es troba apareix en carpetes entre claudàtors al final de l'arrel i s'hi pot extreure.
- **Eines → Llegeix un disc CD, DVD o Blu-ray:** fa una imatge .iso (CD, DVD i Blu-ray) o .bin/.cue (CD, amb les pistes d'àudio i les sessions). Funciona al Mac, al Windows i al Linux.
  - **Errors de lectura:** primer es llegeix tot el que es pot, saltant endavant després de cada error. Després es torna a les zones saltades, es llegeix sector per sector on hi havia errors. Només si es marca l'opció, al final es tornen a provar els sectors dolents a velocitat baixa: per defecte no es fa, perquè en un CD-R amb forats a la capa de pintura no serveix de res i triga molt. Els sectors en cru dels CD es comproven amb l'EDC i es corregeixen amb l'ECC.
  - L'estat de cada sector es desa en un arxiu `.map` (el format del ddrescue). Una lectura aturada es pot reprendre, i el DIM marca quins arxius tenen sectors que no s'han pogut llegir.
  - Els discs protegits contra còpia (CSS dels DVD, AACS dels Blu-ray) no es desxifren.
- S'ha comprovat amb xorriso, isoinfo, udfinfo, 7-Zip i bchunk. La lectura d'unitats s'ha provat amb una unitat simulada; amb unitats reals encara no.

## Formats (del programa original)
- Acorn DFS (formats Acorn i Watford): lectura i escriptura
- Acorn ADFS, disquets S, M, L, D, E, E+, F, F+ i discs durs: lectura i escriptura
- Acorn Cassette Filing System (CFS): lectura i escriptura
- Acorn ROM Filing System (RFS): lectura i escriptura
- !SparkFS (format ZIP): lectura i escriptura
- !PackDir: només lectura
- Acorn File Server nivells 2 i 3, incloses les híbrides amb ADFS: lectura i escriptura
- DOS Plus (BBC Master 512): lectura i escriptura
- MS-DOS FAT12, FAT16 i FAT32, amb noms llargs: lectura i escriptura
- Commodore 1541 (no de 40 pistes), 1571 i 1581: lectura i escriptura
- Commodore AmigaDOS, disquets i discs durs, OFS i FFS: lectura i escriptura (en aquest fork, tots els sistemes de fitxers d'AmigaDOS i els discs durs amb RDB: vegeu més amunt)
- Sinclair Spectrum +3 i Amstrad: només lectura (en aquest fork, lectura i escriptura: vegeu més amunt)
- ISO 9660 i Joliet: només lectura (en aquest fork, CD, DVD i Blu-ray amb lectura i escriptura: vegeu més amunt)

## Instruccions
Al directori Documentation hi ha [les instruccions completes de l'original](Documentation/Disc%20Image%20Manager%20User%20Guide.pdf), en PDF i en anglès. No inclouen els canvis d'aquest fork, que són els que es descriuen més amunt.

Per a les imatges HFE, es recomana fer servir [HxC Floppy Emulator](https://sourceforge.net/projects/hxcfloppyemu/) per exportar-les a un format que Disc Image Manager entengui.

## Nota per a macOS
Si macOS diu que *"Disc Image Manager" està malmès i no es pot obrir*, extraieu l'aplicació del DMG o del ZIP i, al Terminal, escriviu:

```
cd camí/a/l/aplicació
xattr -cr "Disc Image Manager.app"
```

## Compilar
El programa està escrit amb [Lazarus](https://www.lazarus-ide.org) (Free Pascal). Per compilar-lo:

```
cd LazarusSource
lazbuild DiscImageManager.lpi
```

Els fluxos de treball de `.github/workflows` mostren com es compila cada versió (`build.yml`) i com es fan les proves (`test-images.yml`).

## Crèdits
- **Disc Image Manager:** Gerald Holdsworth. [Fil del projecte a Stardot](https://stardot.org.uk/forums/viewtopic.php?f=12&t=21252), [English Amiga Board](http://eab.abime.net/index.php). Si voleu donar-li suport: https://ko-fi.com/geraldholdsworth
- **Canvis d'aquest fork:** JIMSOFT i Claude (Anthropic).
- La versió 2 de l'original es diu [Virtual Image Manager](https://github.com/geraldholdsworth/VirtualImageManager). L'autor també té [UEF Reader](https://github.com/geraldholdsworth/UEFReader), una eina de proves per a fitxers UEF.

## Llicència
La mateixa que el projecte original: vegeu [LICENSE](LICENSE).
