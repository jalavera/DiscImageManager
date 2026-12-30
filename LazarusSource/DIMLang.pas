unit DIMLang;

{
Translation of the user interface. English is built in; Catalan is in the
table below (English text -> Catalan text).

_T translates a string: an exact match first, then (for messages built from
several pieces) any known pieces inside it. TranslateComponent translates the
Caption and Hint of a component and of everything it owns or contains, and
switching back to English uses the same table the other way round, so nothing
else needs to be kept.
}

{$mode objfpc}{$H+}

interface

uses
 Classes, SysUtils{$IFNDEF DIMCONSOLE}, Forms, Controls, ComCtrls, TypInfo{$ENDIF};

var
 //Current language: 'en' or 'ca'
 Language: String='en';

function _T(const s: String): String;
function IsKnownLanguage(const lang: String): Boolean;
{$IFNDEF DIMCONSOLE}
procedure TranslateComponent(C: TComponent);
procedure TranslateAllForms;
{$ENDIF}

implementation

const
 Pairs: array[0..679,0..1] of String = (
  ('Compact...','Compacta...'),
  ('Stop','Atura'),
  ('The image needs ISO 9660 or UDF','La imatge necessita ISO 9660 o UDF'),
  ('Save the CD/DVD/Blu-ray image','Desa la imatge de CD/DVD/Blu-ray'),
  ('Volume name','Nom del volum'),
  ('long names for Windows','noms llargs per al Windows'),
  ('names, links and permissions for Linux and macOS','noms, enllaços i permisos per al Linux i el macOS'),
  ('How','Com'),
  ('A new image, with everything in it','Una imatge nova, amb tot'),
  ('A new session added to this one (the earlier ones stay on it)','Una sessió nova afegida a aquesta (les anteriors s''hi queden)'),
  ('only when saved over the same image','només si es desa sobre la mateixa imatge'),
  ('Save','Desa'),
  ('Writing the image','S''està escrivint la imatge'),
  ('Looking for hidden data','S''estan cercant dades amagades'),
  ('No disc, or it cannot be read','No hi ha cap disc, o no es pot llegir'),
  ('track','pista'),
  ('tracks','pistes'),
  ('session','sessió'),
  ('sessions','sessions'),
  ('Protected against copying (%s): DIM does not decrypt it, so the protected parts cannot be read.','Protegit contra còpia (%s): el DIM no el desxifra, de manera que les parts protegides no es poden llegir.'),
  ('Only CDs can be read as BIN/CUE: it will be an ISO','Només els CD es poden llegir com a BIN/CUE: serà una ISO'),
  ('The disc has been read. 1 sector could not be read: it is listed in %s, and DIM shows which file it is in. Reading again later goes on from there.','S''ha llegit el disc. Un sector no s''ha pogut llegir: és a la llista de %s, i el DIM mostra en quin arxiu és. Si es torna a llegir més endavant, es continua des d''allà.'),
  ('The disc has been read. %d sectors could not be read: they are listed in %s, and DIM shows which files they are in. Reading again later goes on from there.','S''ha llegit el disc. %d sectors no s''han pogut llegir: són a la llista de %s, i el DIM mostra en quins arxius són. Si es torna a llegir més endavant, es continua des d''allà.'),
  ('The disc has been read with no errors.','S''ha llegit el disc sense cap error.'),
  ('Reading','S''està llegint'),
  ('Reading what was skipped','S''està llegint el que s''ha saltat'),
  ('Reading sector by sector where there were errors','S''està llegint sector per sector on hi havia errors'),
  ('Trying again, slowly','S''està tornant a provar, a poc a poc'),
  ('Done','Fet'),
  ('Sector %d of %d','Sector %d de %d'),
  ('Read: %d','Llegits: %d'),
  ('Unreadable: %d','Il·legibles: %d'),
  ('Corrected with ECC: %d','Corregits amb l''ECC: %d'),
  ('Read a CD, DVD or Blu-ray disc','Llegeix un disc CD, DVD o Blu-ray'),
  ('Drive','Unitat'),
  ('the data; CD, DVD and Blu-ray','les dades; CD, DVD i Blu-ray'),
  ('raw CD sectors, audio tracks too','sectors de CD en cru, també les pistes d''àudio'),
  ('Tries of a bad sector','Intents de cada sector dolent'),
  ('After an error, skip ahead and come back later (as ddrescue)','Després d''un error, salta endavant i hi torna més tard (com el ddrescue)'),
  ('Try the bad sectors again at low speed','Torna a provar els sectors dolents a velocitat baixa'),
  ('Correct raw CD sectors with their ECC','Corregeix els sectors de CD en cru amb el seu ECC'),
  ('No CD, DVD or Blu-ray drive has been found.','No s''ha trobat cap unitat de CD, DVD o Blu-ray.'),
  ('Stopped: it can be resumed later','Aturat: es pot reprendre més endavant'),
  ('Nothing to read on this disc','En aquest disc no hi ha res per llegir'),
  ('No disc','No hi ha cap disc'),
  ('The disc cannot be read','El disc no es pot llegir'),
  ('Cancelled','Cancel·lat'),
  ('Could not replace the image','No s''ha pogut substituir la imatge'),
  ('[Earlier sessions]','[Sessions anteriors]'),
  ('Session','Sessió'),
  ('[Deleted]','[Esborrats]'),
  ('[Unallocated data]','[Dades sense arxiu]'),
  ('Data of no file','Dades sense arxiu'),
  ('[Audio tracks]','[Pistes d''àudio]'),
  ('Audio track','Pista d''àudio'),
  ('Damaged: %d sectors','Danyat: %d sectors'),
  ('Read a CD, DVD or Blu-ray disc...','Llegeix un disc CD, DVD o Blu-ray...'),
  ('Look for hidden and deleted data','Cerca dades amagades i esborrades'),
  ('Nothing hidden has been found.','No s''ha trobat res amagat.'),
  ('%d things have been found: they are in the folders in brackets at the end of the root.','S''han trobat %d coses: són a les carpetes entre claudàtors al final de l''arrel.'),
  ('CD/DVD/Blu-ray image','Imatge de CD/DVD/Blu-ray'),
  ('CD image with raw sectors','Imatge de CD amb sectors en cru'),
  ('Compact the tape','Compacta la cinta'),
  ('Take out blocks that belong to no file','Treu els blocs que no són de cap arxiu'),
  ('Take out bursts of noise (under a tenth of a second)','Treu el soroll (polsos solts de menys d''una dècima de segon)'),
  ('Take out everything that is not understood (other loaders too!)','Treu tot el que no s''entén (també els altres carregadors!)'),
  ('Pauses one after the other become one, at most (seconds):','Les pauses seguides esdevenen una de sola, com a màxim (segons):'),
  ('Compact','Compacta'),
  ('%d block(s) taken out or shortened: the tape goes from %s s to %s s.','S''han tret o escurçat %d blocs: la cinta passa de %s s a %s s.'),
  ('There was nothing to take out.','No hi havia res per treure.'),
  ('Tape blocks and pulses...','Blocs i polsos de la cinta...'),
  ('(folders only fit on a 1581; a tape only holds PRG and SEQ files)','(les carpetes només caben en un 1581; una cinta només admet arxius PRG i SEQ)'),
  ('Unknown (kept as it is)','Desconegut (es conserva tal com és)'),
  ('Pause','Pausa'),
  ('Header: BASIC program','Capçalera: programa BASIC'),
  ('Header: program','Capçalera: programa'),
  ('Header: SEQ file','Capçalera: arxiu SEQ'),
  ('End of tape','Fi de cinta'),
  ('Header','Capçalera'),
  ('Data (SEQ file)','Dades (arxiu SEQ)'),
  ('Header: number array','Capçalera: matriu numèrica'),
  ('Header: character array','Capçalera: matriu de caràcters'),
  ('Header: bytes','Capçalera: bytes'),
  ('Other block (kept as it is)','Un altre bloc (es conserva tal com és)'),
  ('block','bloc'),
  ('Data','Dades'),
  ('Turbo Tape: header','Turbo Tape: capçalera'),
  ('Turbo Tape: data','Turbo Tape: dades'),
  ('Tape blocks','Blocs de la cinta'),
  ('Down','Avall'),
  ('Up','Amunt'),
  ('Insert pulses from a TAP...','Insereix polsos d''un TAP...'),
  ('Insert a block of data...','Insereix un bloc de dades...'),
  ('Extract the pulses (TAP)...','Extreu els polsos (TAP)...'),
  ('Extract the data...','Extreu les dades...'),
  ('Zoom','Zoom'),
  ('Where (s)','On (s)'),
  ('Block','Bloc'),
  ('File','Arxiu'),
  ('Bytes','Bytes'),
  ('Addresses','Adreces'),
  ('State','Estat'),
  ('Pulses','Polsos'),
  ('Good','Correcte'),
  ('Errors','Errors'),
  ('one copy','una còpia'),
  ('two copies','dues còpies'),
  ('no file','sense arxiu'),
  ('TAP version','TAP versió'),
  ('blocks','blocs'),
  ('files','arxius'),
  ('blocks with errors or on their own','blocs amb errors o solts'),
  ('Choose a block to see its pulses','Trieu un bloc per veure''n els polsos'),
  ('Pulses %d to %d of %d','Polsos %d a %d de %d'),
  ('red: longer than the graph (pauses)','vermell: més llargs que la gràfica (pauses)'),
  ('This block has no data that could be read: extract its pulses instead.','Aquest bloc no té dades que s''hagin pogut llegir: extraieu-ne els polsos.'),
  ('Binary file','Fitxer binari'),
  ('All files','Tots els fitxers'),
  ('A block can hold 64 KB at most.','Un bloc pot contenir 64 KB com a màxim.'),
  ('The block is recorded as the ROM does, before the one chosen. Is it a header (192 bytes) or data?','El bloc es grava com ho fa la ROM, davant del bloc triat. És una capçalera (192 bytes) o dades?'),
  ('That is not a TAP file.','Aquest fitxer no és un TAP.'),
  ('Delete this block?','Voleu esborrar aquest bloc?'),
  ('Rebuild the boot sector','Reconstrueix el sector d''arrencada'),
  ('A DOS FAT for a floppy of this size has been found','S''ha trobat una FAT de DOS per a un disquet d''aquesta mida'),
  ('A new boot sector, without a system, can be put on the disc so that its files can be read again.','Es pot posar al disc un sector d''arrencada nou, sense sistema, perquè se''n puguin tornar a llegir els arxius.'),
  ('The disc has no boot sector at all, so everything moves on by one sector.','El disc no té cap sector d''arrencada, així que tot el contingut es desplaça un sector.'),
  ('If the disc booted by itself (a game, a copy protection) or had a virus in its boot sector, it will no longer boot that way. The original file is not changed: save the result with another name.','Si el disc arrencava sol (un joc, una protecció anticòpia) o tenia un virus al sector d''arrencada, ja no arrencarà d''aquesta manera. El fitxer original no es modifica: deseu el resultat amb un altre nom.'),
  ('Rebuild the boot sector?','Voleu reconstruir el sector d''arrencada?'),
  ('The files could not be read, even with a new boot sector.','No s''han pogut llegir els arxius, ni tan sols amb un sector d''arrencada nou.'),
  ('The disc image file is damaged or ends early: only the part that could be read is shown, and the rest of the disc is left empty.','El fitxer de la imatge està malmès o s''acaba abans d''hora: només es mostra la part que s''ha pogut llegir, i la resta del disc queda buida.'),
  ('Unrecognised disc','Disc no reconegut'),
  ('Close','Tanca'),
  ('Save as .img','Desa com a .img'),
  ('Save as .imd','Desa com a .imd'),
  ('Save as .cfi','Desa com a .cfi'),
  ('The filing system on this disc has not been recognised. It may be a disc that boots its own system (many games do), a copy protected disc or a damaged one. Its tracks and sectors are shown below, and it can be saved in another format.','No s''ha reconegut el sistema de fitxers d''aquest disc. Pot ser un disc que arrenca amb un sistema propi (com fan molts jocs), un disc amb protecció anticòpia o un disc malmès. A sota se''n mostren les pistes i els sectors, i es pot desar en un altre format.'),
  ('Comment','Comentari'),
  ('Cylinder','Cilindre'),
  ('side','cara'),
  ('sector(s)','sector(s)'),
  ('empty or unformatted','buida o sense formatar'),
  ('Sector','Sector'),
  ('sector','sector'),
  ('bytes','bytes'),
  ('deleted','esborrat'),
  ('data error','error de dades'),
  ('not read','no llegit'),
  ('not in the raw image','fora de la imatge en brut'),
  ('Offset in the raw image','Posició a la imatge en brut'),
  ('Not in the raw image (only kept when saved as .imd)','No és a la imatge en brut (només es conserva si es desa com a .imd)'),
  ('(no data)','(sense dades)'),
  ('Saved','Desat'),
  (' cylinders, ',' cilindres, '),
  (' side(s), ',' cara/cares, '),
  (' sectors',' sectors'),
  (' unusual)',' poc habituals)'),
  ('Compressed floppy image','Imatge de disquet comprimida'),
  ('Teledisk (.td0) images can not be written. Save as ImageDisk (.imd) instead.','Les imatges Teledisk (.td0) no es poden desar. Desa-la com a ImageDisk (.imd).'),
  ('This image can not be saved in that format (only floppy discs).','Aquesta imatge no es pot desar en aquest format (només disquets).'),
  ('another load address','una altra adreça de càrrega'),
  ('Closed','Tancat'),
  ('VIC-20 unexpanded','VIC-20 sense expansió'),
  ('or more','o més'),
  ('Other address...','Una altra adreça...'),
  ('Load address of the program (where it goes in memory):','Adreça de càrrega del programa (on va a parar a la memòria):'),
  ('unexpanded','sense expansió'),
  ('A BASIC program is moved and still works.','Un programa BASIC es reubica i continua funcionant.'),
  ('Machine code only works at the address it was made for.','El codi màquina només funciona a l''adreça per a la qual es va fer.'),
  ('Load address','Adreça de càrrega'),
  ('New load address (e.g. $A000):','Adreça de càrrega nova (p. ex. $A000):'),
  ('This program has machine code in it, which will only work at the address it was made for. Change the load address anyway?','Aquest programa conté codi màquina, que només funciona a l''adreça per a la qual es va fer. Vols canviar l''adreça de càrrega igualment?'),
  ('Change','Canvia'),
  ('Could not change the load address','No s''ha pogut canviar l''adreça de càrrega'),
  ('Tape recording','Enregistrament de cinta'),
  ('Tape image','Imatge de cinta'),
  ('Could not save','No s''ha pogut desar'),
  ('file(s) could not be copied to the new image','fitxer(s) no s''han pogut copiar a la imatge nova'),
  ('(folders only fit on a 1581; a tape only holds PRG files)','(les carpetes només caben en un 1581; una cinta només admet fitxers PRG)'),
  ('  Application Styling','  Aparença de l''aplicació'),
  ('  Columns','  Columnes'),
  ('  DFS Validation','  Validació DFS'),
  ('  DOS Plus/DOS','  DOS Plus/DOS'),
  ('  Disc Filing System','  Disc Filing System'),
  ('  Image Size','  Mida de la imatge'),
  ('  Miscellaneous','  Altres'),
  ('  Options','  Opcions'),
  ('  Side 0 Details','  Detalls de la cara 0'),
  ('  Side 2 Details','  Detalls de la cara 2'),
  ('  Side Details','  Detalls de la cara'),
  ('  System','  Sistema'),
  ('  Track Order (ADFS L and Acorn FS)','  Ordre de les pistes (ADFS L i Acorn FS)'),
  ('  Tracks','  Pistes'),
  (' DOS partitions. Which one do you want to work with?',' particions DOS. Amb quina vols treballar?'),
  (' can open.',' pugui obrir.'),
  (' file(s) or folder(s) whose names start with a dot:',' fitxer(s) o carpeta(es) amb noms que comencen per un punt:'),
  (' files?',' fitxers?'),
  ('" - error unknown','" - error desconegut'),
  ('" - image full','" - la imatge és plena'),
  ('" - map full','" - el mapa és ple'),
  ('" - nothing to write','" - no hi ha res per escriure'),
  ('" - unknown error','" - error desconegut'),
  ('" already exists','" ja existeix'),
  ('" already exists in directory','" ja existeix al directori'),
  ('" already exists in image','" ja existeix a la imatge'),
  ('" already exists in the directory "','" ja existeix al directori "'),
  ('" has not been recognised as a valid disc image that ','" no s''ha reconegut com una imatge de disc vàlida que '),
  ('" is not a directory','" no és un directori'),
  ('" to the same directory','" al mateix directori'),
  ('" when adding "','" en afegir "'),
  ('". Overwrite?','". El vols sobreescriure?'),
  ('&About...','&Quant a...'),
  ('&Add File(s)...','&Afegeix fitxer(s)...'),
  ('&Add Partition...','&Afegeix una partició...'),
  ('&Change Interleave...','&Canvia l''entrellaçat...'),
  ('&Close Image','&Tanca la imatge'),
  ('&Delete ','&Esborra '),
  ('&Delete File','&Esborra el fitxer'),
  ('&Delete File(s)','&Esborra fitxer(s)'),
  ('&Delete Partition','&Esborra la partició'),
  ('&Edit Password File...','&Edita el fitxer de contrasenyes...'),
  ('&Extract ','&Extreu '),
  ('&Extract File','&Extreu el fitxer'),
  ('&Extract File(s)...','&Extreu fitxer(s)...'),
  ('&File Details','&Detalls del fitxer'),
  ('&Files','&Fitxers'),
  ('&Image','&Imatge'),
  ('&Image Details','&Detalls de la imatge'),
  ('&Image Details...','&Detalls de la imatge...'),
  ('&Multi CSV Output...','Sortida CSV &múltiple...'),
  ('&New Directory','&Directori nou'),
  ('&New Image...','Imatge &nova...'),
  ('&Open File Viewer','&Obre el visor de fitxers'),
  ('&Open Image...','&Obre una imatge...'),
  ('&Partition','&Partició'),
  ('&Preferences','&Preferències'),
  ('&Refresh Image','&Refresca la imatge'),
  ('&Rename ','&Canvia el nom '),
  ('&Rename File','&Canvia el nom del fitxer'),
  ('&Repair Broken ADFS Directories...','&Repara directoris ADFS trencats...'),
  ('&Save ','&Desa '),
  ('&Save Image...','&Desa la imatge...'),
  ('&Save Partition As...','&Desa la partició com a...'),
  ('&Tool Bars','&Barres d''eines'),
  ('&Tools','&Eines'),
  ('&View File Contents...','&Mostra el contingut del fitxer...'),
  ('Abort','Avorta'),
  ('About','Quant a'),
  ('About Disc Image Manager','Quant al Disc Image Manager'),
  ('Acorn FS User Account Editor','Editor de comptes d''usuari d''Acorn FS'),
  ('Add','Afegeix'),
  ('Add &Password File','Afegeix un fitxer de &contrasenyes'),
  ('Add File(s)','Afegeix fitxer(s)'),
  ('Add Implied Attributes (DFS/CFS/RFS)','Afegeix els atributs implícits (DFS/CFS/RFS)'),
  ('Add Partition','Afegeix una partició'),
  ('Add Password File','Afegeix un fitxer de contrasenyes'),
  ('Add a file, or import an image, to image','Afegeix un fitxer, o importa una imatge, a la imatge'),
  ('Add a new or existing side','Afegeix una cara nova o existent'),
  ('Add a new partition','Afegeix una partició nova'),
  ('Adding ','Afegint '),
  ('Address','Adreça'),
  ('Allow blank filenames','Permet noms de fitxer en blanc'),
  ('Allow files goes over disc edge','Permet fitxers que passin de la vora del disc'),
  ('Allow zero sectors','Permet zero sectors'),
  ('Append filetypes on export','Afegeix el tipus de fitxer en exportar'),
  ('Archive','Arxiu'),
  ('Attributes','Atributs'),
  ('Attributes - Miscallaenous','Atributs - altres'),
  ('Attributes - Other Access','Atributs - altres accessos'),
  ('Attributes - Owner Access','Atributs - accés del propietari'),
  ('Attributes - Public Access','Atributs - accés públic'),
  ('Automatic (recommended)','Automàtic (recomanat)'),
  ('BBC BASIC File','Fitxer BBC BASIC'),
  ('Big','Gran'),
  ('Boot Option','Opció d''arrencada'),
  ('CRC32','CRC32'),
  ('CSV Preferences','Preferències de CSV'),
  ('Cancel','Cancel·la'),
  ('Cannot add to multiple selection','No es pot afegir a una selecció múltiple'),
  ('Cannot create a directory on this platform','En aquest sistema no es poden crear directoris'),
  ('Cannot find directory "','No es troba el directori "'),
  ('Cannot find parent when adding directory "','No es troba el pare en afegir el directori "'),
  ('Cannot move "','No es pot moure "'),
  ('Cannot rename file/directory - "','No es pot canviar el nom del fitxer/directori - "'),
  ('Catalogue full when adding "','Catàleg ple en afegir "'),
  ('Catalogue full when writing "','Catàleg ple en escriure "'),
  ('Change Interleave','Canvia l''entrellaçat'),
  ('Change Interleave Method','Canvia el mètode d''entrellaçat'),
  ('Click to copy to clipboard','Fes clic per copiar al porta-retalls'),
  ('Click to edit','Fes clic per editar'),
  ('Close Image File','Tanca el fitxer d''imatge'),
  ('Compress UEF images','Comprimeix les imatges UEF'),
  ('Confirmation','Confirmació'),
  ('Convert','Converteix'),
  ('Could not add directory - image full','No s''ha pogut afegir el directori: la imatge és plena'),
  ('Could not add file "','No s''ha pogut afegir el fitxer "'),
  ('Could not create directory "','No s''ha pogut crear el directori "'),
  ('Could not download file "','No s''ha pogut extreure el fitxer "'),
  ('Could not extend parent directory - image full','No s''ha pogut ampliar el directori pare: la imatge és plena'),
  ('Could not extend parent directory - no free fragments','No s''ha pogut ampliar el directori pare: no hi ha fragments lliures'),
  ('Could not extend parent directory when adding "','No s''ha pogut ampliar el directori pare en afegir "'),
  ('Could not extend parent directory when writing "','No s''ha pogut ampliar el directori pare en escriure "'),
  ('Could not find source file "','No es troba el fitxer d''origen "'),
  ('Could not load "','No s''ha pogut carregar "'),
  ('Could not locate directory "','No es troba el directori "'),
  ('Could not write directory "','No s''ha pogut escriure el directori "'),
  ('Could not write file "','No s''ha pogut escriure el fitxer "'),
  ('Create','Crea'),
  ('Create *.dsc files with new ADFS HDD','Crea fitxers *.dsc amb els discs durs ADFS nous'),
  ('Create *.inf files on download','Crea fitxers *.inf en extreure'),
  ('Create ADFS Hard Drive','Crea un disc dur ADFS'),
  ('Create Amiga Hard Drive','Crea un disc dur Amiga'),
  ('Create Blank Image','Crea una imatge en blanc'),
  ('Create DOS Hard Drive','Crea un disc dur DOS'),
  ('Create password file','Crea el fitxer de contrasenyes'),
  ('Current Interleave Method','Mètode d''entrellaçat actual'),
  ('Delete','Esborra'),
  ('Delete ','Esborra '),
  ('Delete File(s)','Esborra fitxer(s)'),
  ('Delete Partition','Esborra la partició'),
  ('Deleted','Esborrat'),
  ('Deleting ','Esborrant '),
  ('Destination directory does not exist','El directori de destinació no existeix'),
  ('Destination directory does not exist when writing "','El directori de destinació no existeix en escriure "'),
  ('Directory','Directori'),
  ('Directory "','Directori "'),
  ('Directory Title','Títol del directori'),
  ('Directory Type','Tipus de directori'),
  ('Directory:','Directori:'),
  ('Disc (volume) name, up to 11 characters:','Nom del disc (volum), fins a 11 caràcters:'),
  ('Disc Image Details','Detalls de la imatge de disc'),
  ('Disc Name','Nom del disc'),
  ('Disc Size','Mida del disc'),
  ('Disc Title(s)','Títol(s) del disc'),
  ('Do you want to delete them? Nothing is written to the image ','Els vols esborrar? No s''escriu res a la imatge '),
  ('Double Sided','Doble cara'),
  ('Download File(s)','Extreu fitxer(s)'),
  ('Duplicate &File','Duplica el &fitxer'),
  ('Duplicate File','Duplica el fitxer'),
  ('Edit Password File','Edita el fitxer de contrasenyes'),
  ('Error','Error'),
  ('Error Log','Registre d''errors'),
  ('Error when adding file "','Error en afegir el fitxer "'),
  ('Execute','Execució'),
  ('Execution Address','Adreça d''execució'),
  ('Extracting ','Extraient '),
  ('FAT Type','Tipus de FAT'),
  ('Failed to add a side to the current image.','No s''ha pogut afegir una cara a la imatge actual.'),
  ('Failed to add a side/partition to the current image.','No s''ha pogut afegir una cara/partició a la imatge actual.'),
  ('Failed to create ','No s''ha pogut crear '),
  ('Failed to create Passwords file','No s''ha pogut crear el fitxer de contrasenyes'),
  ('Failed to create a password file','No s''ha pogut crear un fitxer de contrasenyes'),
  ('Failed to create image','No s''ha pogut crear la imatge'),
  ('Failed to defrag','No s''ha pogut desfragmentar'),
  ('Failed to open file stream "','No s''ha pogut obrir el fitxer "'),
  ('Failed to read ','No s''ha pogut llegir '),
  ('Failed to read file "','No s''ha pogut llegir el fitxer "'),
  ('Failed to read inf file "','No s''ha pogut llegir el fitxer inf "'),
  ('Failed to rename file/directory','No s''ha pogut canviar el nom del fitxer/directori'),
  ('Failed to write file stream "','No s''ha pogut escriure el fitxer "'),
  ('Failed when ','Error en '),
  ('Failed when creating directory ','Error en crear el directori '),
  ('File "','Fitxer "'),
  ('File &Viewer','&Visor de fitxers'),
  ('File Details','Detalls del fitxer'),
  ('File Search','Cerca de fitxers'),
  ('File/directory does not exist','El fitxer/directori no existeix'),
  ('Filename','Nom del fitxer'),
  ('Filename:','Nom del fitxer:'),
  ('Files','Fitxers'),
  ('Filetype','Tipus de fitxer'),
  ('Filetype:','Tipus de fitxer:'),
  ('Font Size:','Mida de la lletra:'),
  ('Format','Format'),
  ('Formatting...','Formatant...'),
  ('Free','Lliure'),
  ('Free Space','Espai lliure'),
  ('Free Space Map','Mapa d''espai lliure'),
  ('Hard Disc Capacity:','Capacitat del disc dur:'),
  ('Hex Dump','Bolcat hexadecimal'),
  ('Hidden','Ocult'),
  ('ISO Specific Attributes','Atributs específics d''ISO'),
  ('Ignore','Ignora'),
  ('Image','Imatge'),
  ('Image Contents','Contingut de la imatge'),
  ('Image Format','Format de la imatge'),
  ('Image Report','Informe de la imatge'),
  ('Image Viewer','Visor d''imatges'),
  ('Import','Importa'),
  ('Include Directories','Inclou els directoris'),
  ('Include Filename','Inclou el nom del fitxer'),
  ('Include Image Report','Inclou l''informe de la imatge'),
  ('Information','Informació'),
  ('Initialising...','Inicialitzant...'),
  ('Interleave','Entrellaçat'),
  ('Interleave Type','Tipus d''entrellaçat'),
  ('Interleaved (0,80,1,81,2,82,...)','Entrellaçat (0,80,1,81,2,82,...)'),
  ('Invalid Partition Selected','Partició seleccionada no vàlida'),
  ('Invalid partition selected','Partició seleccionada no vàlida'),
  ('Jump To:','Salta a:'),
  ('Keep','Conserva'),
  ('Keep DOS image extension on save','Conserva l''extensió de la imatge DOS en desar'),
  ('Legend','Llegenda'),
  ('Length','Mida'),
  ('Load Address','Adreça de càrrega'),
  ('Location','Ubicació'),
  ('Locked','Bloquejat'),
  ('Map Type','Tipus de mapa'),
  ('Move Down A Line','Baixa una línia'),
  ('Move Down A Page','Baixa una pàgina'),
  ('Move To Bottom','Ves al final'),
  ('Move To Top','Ves al principi'),
  ('Move Up A Line','Puja una línia'),
  ('Move Up A Page','Puja una pàgina'),
  ('Moving ','Movent '),
  ('Multi CSV Output','Sortida CSV múltiple'),
  ('Multiplexed (0,2,4,...1,3,5,...)','Multiplexat (0,2,4,...1,3,5,...)'),
  ('Native OS','Del sistema'),
  ('New','Nou'),
  ('New Directory','Directori nou'),
  ('New Image','Imatge nova'),
  ('New Interleave Method','Mètode d''entrellaçat nou'),
  ('No','No'),
  ('No Tile','Sense mosaic'),
  ('No destination directory selected','No s''ha seleccionat cap directori de destinació'),
  ('No free space to perform a defrag','No hi ha prou espai lliure per desfragmentar'),
  ('No long filenames on DOS images','Sense noms llargs a les imatges DOS'),
  ('No objects in catalogue','No hi ha objectes al catàleg'),
  ('No, just add','No, només afegeix'),
  ('Not possible on this system','No és possible en aquest sistema'),
  ('Number of results found: ','Resultats trobats: '),
  ('Number of results found: 0','Resultats trobats: 0'),
  ('OK','D''acord'),
  ('Old','Antic'),
  ('Open','Obre'),
  ('Open &File Search','Obre la &cerca de fitxers'),
  ('Open DOS partitions on ADFS','Obre les particions DOS dins d''ADFS'),
  ('Open Existing Image','Obre una imatge existent'),
  ('Open File Search Window','Obre la finestra de cerca de fitxers'),
  ('Parent','Pare'),
  ('Partition','Partició'),
  ('Partition ','Partició '),
  ('Partition Size','Mida de la partició'),
  ('Password','Contrasenya'),
  ('Perform a &Defrag (Compact)','Fes una &desfragmentació (compacta)'),
  ('Perform a Defrag (Compact)','Fes una desfragmentació (compacta)'),
  ('Please wait, working...','Espera, s''està treballant...'),
  ('Preferences','Preferències'),
  ('Preparing ','Preparant '),
  ('Preparing report','Preparant l''informe'),
  ('Preparing report...','Preparant l''informe...'),
  ('Preparing to defrag','Preparant la desfragmentació'),
  ('Private','Privat'),
  ('RISC OS 5 graphics designed by Richard Hallas','Gràfics de RISC OS 5 dissenyats per Richard Hallas'),
  ('RISC OS Filetypes','Tipus de fitxer de RISC OS'),
  ('Read','Lectura'),
  ('Read Only','Només lectura'),
  ('Reading ','Llegint '),
  ('Reading in the newly created image','Llegint la imatge nova'),
  ('Refresh Image (read it again, keeping any changes)','Refresca la imatge (la torna a llegir, sense perdre els canvis)'),
  ('Rename File','Canvia el nom del fitxer'),
  ('Renaming unsupported in this format','Aquest format no permet canviar noms'),
  ('Repair ADFS Broken Directories','Repara directoris ADFS trencats'),
  ('Save &Details As CSV...','Desa els &detalls com a CSV...'),
  ('Save File Details as CSV','Desa els detalls dels fitxers com a CSV'),
  ('Save Image As','Desa la imatge com a'),
  ('Save Partition As','Desa la partició com a'),
  ('Save as Text File','Desa com a fitxer de text'),
  ('Save as text file','Desa com a fitxer de text'),
  ('Scan sub-directories on open','Llegeix els subdirectoris en obrir'),
  ('Search','Cerca'),
  ('Select DOS Partition','Selecciona la partició DOS'),
  ('Select DOS Partition...','Selecciona la partició DOS...'),
  ('Select which files to import','Selecciona quins fitxers vols importar'),
  ('Sequential (0,1,2,...80,81,82,...)','Seqüencial (0,1,2,...80,81,82,...)'),
  ('Show File Viewer','Mostra el visor de fitxers'),
  ('Show Image &Report...','Mostra l''&informe de la imatge...'),
  ('Show Image Report','Mostra l''informe de la imatge'),
  ('Single Sided','Una cara'),
  ('Sprite Viewer','Visor de sprites'),
  ('System','Sistema'),
  ('Text File','Fitxer de text'),
  ('The current open image is not suitable for this archive. ','La imatge oberta no és adequada per a aquest arxiu. '),
  ('The file has been detected as an image.Would you like to import the contents or add to the open image?','S''ha detectat que el fitxer és una imatge. Vols importar-ne el contingut o afegir-lo a la imatge oberta?'),
  ('These are normally created by macOS (for example, when the ','Normalment els crea el macOS (per exemple, quan la '),
  ('They only take up space on the disc.','Només ocupen espai al disc.'),
  ('This has been detected as a Spark archive. ','S''ha detectat que és un arxiu Spark. '),
  ('This image contains ','Aquesta imatge conté '),
  ('This image does not have a partition table.','Aquesta imatge no té taula de particions.'),
  ('This image has only one DOS partition:','Aquesta imatge només té una partició DOS:'),
  ('TimeStamp','Data i hora'),
  ('Timestamp','Data i hora'),
  ('Title','Títol'),
  ('Tools','Eines'),
  ('Unformatted','Sense formatar'),
  ('Username','Usuari'),
  ('Version ','Versió '),
  ('Vie&w','&Visualitza'),
  ('View/Edit Image Details','Mostra/edita els detalls de la imatge'),
  ('Would you like to continue regardless?','Vols continuar igualment?'),
  ('Would you like to continue?','Vols continuar?'),
  ('Would you like to uncompress and add the contents?','Vols descomprimir-lo i afegir-ne el contingut?'),
  ('Write','Escriptura'),
  ('Write debugging information (slow)','Escriu informació de depuració (lent)'),
  ('XOR key:','Clau XOR:'),
  ('Yes','Sí'),
  ('You have unsaved changes. Do you wish to continue?','Tens canvis sense desar. Vols continuar?'),
  ('file until you save it.','fins que la desis.'),
  ('image is mounted in the Finder) and are not needed by DOS. ','imatge es munta al Finder) i el DOS no els necessita. '),
  ('with additions by Greg Cook and Phil Pemberton','amb aportacions de Greg Cook i Phil Pemberton'),
  ('written by Gerald J Holdsworth','escrit per Gerald J Holdsworth'),
  ('  ADFS Partition Details','  Detalls de la partició ADFS'),
  ('  Acorn FS Partition Details','  Detalls de la partició Acorn FS'),
  ('  DOS Partition Details','  Detalls de la partició DOS'),
  (' of ',' de '),
  ('&Delete Application','&Esborra l''aplicació'),
  ('&Delete Directory','&Esborra el directori'),
  ('&Delete File ','&Esborra el fitxer'),
  ('&Delete Files','&Esborra els fitxers'),
  ('&Delete Side','&Esborra la cara'),
  ('&Extract Application...','&Extreu l''aplicació...'),
  ('&Extract Directory...','&Extreu el directori...'),
  ('&Extract File ...','&Extreu el fitxer...'),
  ('&Extract Files...','&Extreu els fitxers...'),
  ('&Rename Application','&Canvia el nom de l''aplicació'),
  ('&Rename Directory','&Canvia el nom del directori'),
  ('&Rename File ','&Canvia el nom del fitxer'),
  ('&Rename Files','&Canvia el nom dels fitxers'),
  ('&Save Side As...','&Desa la cara com a...'),
  ('Application','Aplicació'),
  ('Delete Application','Esborra l''aplicació'),
  ('Delete Directory','Esborra el directori'),
  ('Delete File ','Esborra el fitxer'),
  ('Delete Files','Esborra els fitxers'),
  ('Delete Side','Esborra la cara'),
  ('Extract Application','Extreu l''aplicació'),
  ('Extract Directory','Extreu el directori'),
  ('Extract File ','Extreu el fitxer'),
  ('Extract Files','Extreu els fitxers'),
  ('Rename Application','Canvia el nom de l''aplicació'),
  ('Rename Directory','Canvia el nom del directori'),
  ('Rename File ','Canvia el nom del fitxer'),
  ('Rename Files','Canvia el nom dels fitxers'),
  ('&Sort Files','&Ordena els fitxers'),
  ('Sort Files','Ordena els fitxers'),
  ('By name (A to Z)','Per nom (de la A a la Z)'),
  ('By name (Z to A)','Per nom (de la Z a la A)'),
  ('By date (oldest first)','Per data (els més antics primer)'),
  ('By date (newest first)','Per data (els més nous primer)'),
  ('By size (smallest first)','Per mida (els més petits primer)'),
  ('By size (largest first)','Per mida (els més grans primer)'),
  ('Sort When Defragging','Ordena en desfragmentar'),
  ('Do not sort','No ordenis'),
  ('Sorting files','Ordenant els fitxers'),
  ('Nothing to sort: the files are already in that order','No cal ordenar: els fitxers ja estan en aquest ordre'),
  ('Name','Nom'),
  ('Attr.','Atrib.'),
  ('Size','Mida'),
  ('Modified','Modificat'),
  ('Change &Attributes...','Canvia els &atributs...'),
  ('Change Attributes','Canvia els atributs'),
  ('Read only','Només lectura'),
  ('Also change everything inside the selected folders','Canvia també tot el que hi ha dins de les carpetes seleccionades'),
  ('The attributes of system files can not be changed, so that the disc still boots','Els atributs dels fitxers de sistema no es poden canviar, perquè el disc continuï arrencant'),
  ('System files (shown in red) are left as they are.','Els fitxers de sistema (en vermell) es deixen com estan.'),
  ('root','arrel'),
  ('Expand all from here','Desplega-ho tot des d''aquí'),
  ('Collapse all from here','Plega-ho tot des d''aquí'),
  ('Expand everything','Desplega-ho tot'),
  ('Collapse everything','Plega-ho tot'),
  ('Some long filenames had a path in them, so the short names are used instead. Save the image to keep the repair.','Alguns noms llargs contenien un camí, així que s''utilitzen els noms curts. Desa la imatge per conservar la reparació.'),
  ('Created','Creat'),
  ('By date created (oldest first)','Per data de creació (els més antics primer)'),
  ('By date created (newest first)','Per data de creació (els més nous primer)'),
  ('Change date modified','Canvia la data de modificació'),
  ('Change date created','Canvia la data de creació'),
  ('The date must be written as dd/mm/yyyy hh:mm','La data s''ha d''escriure com dd/mm/aaaa hh:mm'),
  ('Version 1.6 (FAT/DOS edition) by JIMSOFT and Claude','Versió 1.6 (edició FAT/DOS) per JIMSOFT i Claude'),
  ('(system file)','(arxiu de sistema)'),
  ('System files, which the disc needs to start, can not be renamed, deleted or moved.','Els fitxers de sistema, que el disc necessita per arrencar, no es poden reanomenar, esborrar ni moure.'),
  ('Resize / Change FAT...','Canvia la mida / el tipus de FAT...'),
  ('Resize / Change FAT','Canvia la mida / el tipus de FAT'),
  ('Keep a .bak copy when opening','Desa una còpia .bak en obrir'),
  ('Now:','Ara:'),
  ('used:','ocupat:'),
  ('New size:','Mida nova:'),
  ('MS-DOS 3 can only use FAT12 or FAT16 volumes of up to 32 MB.','El MS-DOS 3 només pot fer servir volums FAT12 o FAT16 de fins a 32 MB.'),
  ('Changing to or from FAT32 makes the disc unbootable, until SYS is run.','Canviar a FAT32 o des de FAT32 fa que el disc no arrenqui fins que s''executi SYS.'),
  ('The files are copied across, in the order chosen in Sort When Defragging.','Els fitxers es copien en l''ordre triat a «Ordena en desfragmentar».'),
  ('This is a partition of a hard disc image: the partition table is updated, and if the disc image has to grow, its size in 86Box has to be changed too.','És una partició d''una imatge de disc dur: s''actualitza la taula de particions i, si la imatge ha de créixer, també cal canviar-ne la mida a 86Box.'),
  ('That size is not valid','Aquesta mida no és vàlida'),
  ('The files do not fit in that size','Els fitxers no hi caben, amb aquesta mida'),
  ('The files could not all be copied, so nothing has been changed','No s''han pogut copiar tots els fitxers, així que no s''ha canviat res'),
  ('The disc image is now','La imatge de disc ara fa'),
  ('bytes. If it is used in an emulator, its size there has to be changed too.','bytes. Si es fa servir en un emulador, també cal canviar-hi la mida.'),
  ('Preparing','Preparant'),
  ('This is not a DOS image','No és una imatge DOS'),
  ('This image is too big to be changed','Aquesta imatge és massa gran per canviar-la'),
  ('This type of DOS image can not be changed','Aquest tipus d''imatge DOS no es pot canviar'),
  ('FAT32 needs at least 33 MB','FAT32 necessita com a mínim 33 MB'),
  ('Only primary partitions can be changed','Només es poden canviar les particions primàries'),
  ('The partition was not found in the partition table','No s''ha trobat la partició a la taula de particions'),
  ('There is another partition after this one, so it can not be made that big','Hi ha una altra partició després d''aquesta, així que no pot ser tan gran'),
  ('FAT12 can not be used for that size (it has to be smaller)','No es pot fer servir FAT12 amb aquesta mida (ha de ser més petita)'),
  ('FAT16 can not be used for that size (it has to be between about 2 MB and 2 GB)','No es pot fer servir FAT16 amb aquesta mida (ha de ser d''entre uns 2 MB i 2 GB)'),
  ('The disc will not start: its boot code is for DOS 3, which can not use a volume over 32 MB','El disc no arrencarà: el seu codi d''arrencada és per a DOS 3, que no pot fer servir volums de més de 32 MB'),
  ('The disc will not start (changing to or from FAT32 needs new boot code: use SYS from DOS)','El disc no arrencarà (canviar a FAT32 o des de FAT32 necessita codi d''arrencada nou: feu servir SYS des del DOS)'),
  ('DOS 3 can only use partitions up to 32 MB','El DOS 3 només pot fer servir particions de fins a 32 MB'),
  ('The new volume could not be read','No s''ha pogut llegir el volum nou'),
  ('Save Side As','Desa la cara com a'),
  ('File system','Sistema de fitxers'),
  ('OFS, international','OFS, internacional'),
  ('FFS, international','FFS, internacional'),
  ('OFS, directory cache','OFS, memòria cau de directoris'),
  ('FFS, directory cache','FFS, memòria cau de directoris'),
  ('OFS, long names','OFS, noms llargs'),
  ('FFS, long names','FFS, noms llargs'),
  ('Select Partition','Selecciona la partició'),
  ('Select Partition...','Selecciona la partició...'),
  (' partitions. Which one do you want to work with?',' particions. Amb quina vols treballar?'),
  ('This image has only one partition:','Aquesta imatge només té una partició:'),
  ('Only a 1541 disc (D64) can be saved as a G64','Només un disc de 1541 (D64) es pot desar com a G64'),
  ('Play the tape (through the sound output)','Reprodueix la cinta (per la sortida de so)'),
  ('Stop playing the tape','Atura la reproducció de la cinta'),
  ('Play the tape','Reprodueix la cinta'),
  ('Play','Reprodueix'),
  ('The sound could not be played','No s''ha pogut reproduir el so'),
  ('There is no program to play sound on this computer','En aquest ordinador no hi ha cap programa per reproduir so'),
  ('%d recordings have been combined: %d damaged blocks have been taken from the other recordings, %d are still damaged.','S''han combinat %d enregistraments: s''han agafat %d blocs malmesos dels altres enregistraments, i %d continuen malmesos.'),
  ('%d recordings: the one with the fewest blocks that could not be read has been kept (%s, %d).','%d enregistraments: s''ha conservat el que té menys blocs que no s''han pogut llegir (%s, %d).'),
  ('Move up in the directory','Puja al directori'),
  ('Move down in the directory','Baixa al directori'),
  ('Insert a separator line','Insereix una línia separadora'),
  ('Edit the name with PETSCII characters...','Edita el nom amb caràcters PETSCII...'),
  ('Edit the name with PETSCII characters','Edita el nom amb caràcters PETSCII'),
  ('Validate the disc...','Valida el disc...'),
  ('Validate the disc','Valida el disc'),
  ('Commodore names in lower case (shifted set)','Noms de Commodore en minúscules (joc de caràcters alternatiu)'),
  ('Show the listing in the order of the disc (not sorted by a column) to arrange it','Per ordenar el directori, mostra la llista en l''ordre del disc (no ordenada per cap columna)'),
  ('The directory is full','El directori és ple'),
  ('Repair the BAM','Repara la BAM'),
  ('Click the characters, or type: the letters and figures go in as they are.','Clica els caràcters o escriu: les lletres i les xifres hi van tal com són.'),
  ('Delete the last one','Esborra el darrer'),
  ('Clear','Buida'),
  ('%s uses the system sector %d/%d','%s fa servir el sector de sistema %d/%d'),
  ('%s and %s share the sector %d/%d','%s i %s comparteixen el sector %d/%d'),
  ('%s was never closed (a "splat" file): kept as it is','%s no es va tancar mai (un fitxer «splat»): es deixa tal com és'),
  ('%s: its chain of sectors is broken','%s: la cadena de sectors està trencada'),
  ('%s: its side sectors are broken','%s: els sectors laterals estan trencats'),
  ('%s: the directory says %d blocks, it uses %d','%s: el directori diu %d blocs i en fa servir %d'),
  ('%d blocks are marked as used in the BAM but no file uses them','%d blocs consten com a ocupats a la BAM però cap fitxer no els fa servir'),
  ('%d blocks that files use are marked as free in the BAM','%d blocs que fan servir fitxers consten com a lliures a la BAM'),
  ('The BAM and the block counts have been written again','S''han tornat a escriure la BAM i els comptes de blocs'),
  ('The disc is correct: the BAM matches the files','El disc és correcte: la BAM coincideix amb els fitxers'),
  ('%d tracks have a wrong count of free blocks in the BAM','%d pistes tenen malament el compte de blocs lliures a la BAM'),
  ('Read a tape from a sound recording (WAV, FLAC)...','Llegeix una cinta d''un enregistrament de so (WAV, FLAC)...'),
  ('Save the tape as sound (WAV, FLAC)...','Desa la cinta com a so (WAV, FLAC)...'),
  ('Read a tape from a sound recording','Llegeix una cinta d''un enregistrament de so'),
  ('Save the tape as sound','Desa la cinta com a so'),
  ('Save the tape','Desa la cinta'),
  ('Machine','Màquina'),
  ('Video','Vídeo'),
  ('Samples per second','Mostres per segon'),
  ('FLAC sound','So FLAC'),
  ('WAV sound','So WAV'),
  ('Sound','So'),
  ('Tape','Cinta'),
  ('Keep the sound that is not a standard block (turbo loaders)','Conserva el so que no és un bloc estàndard (carregadors turbo)'),
  ('This image cannot be made into sound','Aquesta imatge no es pot convertir en so'),
  ('The tape could not be prepared','No s''ha pogut preparar la cinta'),
  ('There are no PRG or SEQ files to put on a tape','No hi ha cap fitxer PRG ni SEQ per posar en una cinta'),
  ('The tape has no sound','La cinta no té so'),
  ('The sound file could not be written','No s''ha pogut escriure el fitxer de so'),
  ('The recording could not be read','No s''ha pogut llegir l''enregistrament'),
  ('No tape signal has been found in the recording','No s''ha trobat cap senyal de cinta a l''enregistrament'),
  ('%d pulses have been read from %.0f seconds of sound.','S''han llegit %d polsos de %.0f segons de so.'),
  ('%d blocks have been read from %.0f seconds of sound.','S''han llegit %d blocs de %.0f segons de so.'),
  ('%d of them have a wrong checksum: those parts of the recording are damaged.','%d tenen la suma de verificació incorrecta: aquelles parts de l''enregistrament estan malmeses.'),
  ('%d stretches of other sound have been kept as they are.','S''han conservat tal com eren %d trossos d''un altre so.'),
  ('Open the tape that has been made?','Vols obrir la cinta que s''ha fet?'),
  ('The tape has been saved as sound.','La cinta s''ha desat com a so.')
 );

var
 ToCa, ToEn: TStringList;     //Exact matches
 Pieces    : array of Integer;//Entries used for pieces of messages, longest first

procedure BuildTables;
var
 i, j, k: Integer;
begin
 if ToCa<>nil then exit;
 ToCa:=TStringList.Create;
 ToCa.CaseSensitive:=True;
 ToCa.Sorted:=True;
 ToCa.Duplicates:=dupIgnore;
 ToEn:=TStringList.Create;
 ToEn.CaseSensitive:=True;
 ToEn.Sorted:=True;
 ToEn.Duplicates:=dupIgnore;
 for i:=Low(Pairs) to High(Pairs) do
 begin
  ToCa.AddObject(Pairs[i,0],TObject(PtrInt(i)));
  ToEn.AddObject(Pairs[i,1],TObject(PtrInt(i)));
 end;
 //Pieces: anything starting or ending with a space or a quote, or that has a
 //quote in it, longest first
 SetLength(Pieces,0);
 for i:=Low(Pairs) to High(Pairs) do
  if(Length(Pairs[i,0])>=6)
  and((Pairs[i,0][1] in [' ','"'])or(Pairs[i,0][Length(Pairs[i,0])] in [' ','"'])
   or(Pos('"',Pairs[i,0])>0))then
  begin
   k:=Length(Pieces);
   SetLength(Pieces,k+1);
   j:=k;
   while(j>0)and(Length(Pairs[Pieces[j-1],0])<Length(Pairs[i,0]))do
   begin
    Pieces[j]:=Pieces[j-1];
    dec(j);
   end;
   Pieces[j]:=i;
  end;
end;

function IsKnownLanguage(const lang: String): Boolean;
begin
 Result:=(lang='en')or(lang='ca');
end;

//Exact match only, in whichever direction the current language needs
function Exact(const s: String;var r: String): Boolean;
var
 i: Integer;
begin
 BuildTables;
 Result:=False;
 if Language='ca' then
 begin
  if ToCa.Find(s,i) then
  begin
   r:=Pairs[PtrInt(ToCa.Objects[i]),1];
   Result:=True;
  end;
 end
 else
  if ToEn.Find(s,i) then
  begin
   r:=Pairs[PtrInt(ToEn.Objects[i]),0];
   Result:=True;
  end;
end;

function _T(const s: String): String;
var
 i: Integer;
begin
 Result:=s;
 if(Language<>'ca')or(s='')then exit;
 if Exact(s,Result) then exit;
 //Not a whole match: translate any known pieces of it
 for i:=0 to Length(Pieces)-1 do
  if Pos(Pairs[Pieces[i],0],Result)>0 then
   Result:=StringReplace(Result,Pairs[Pieces[i],0],Pairs[Pieces[i],1],[rfReplaceAll]);
end;

{$IFNDEF DIMCONSOLE}
procedure TranslateProp(C: TObject;const prop: String);
var
 v, r: String;
begin
 if not IsPublishedProp(C,prop) then exit;
 if not(PropType(C,prop) in [tkSString,tkLString,tkAString,tkUString,tkWString])then exit;
 v:=GetStrProp(C,prop);
 r:=v;
 if(v<>'')and(Exact(v,r))and(r<>v)then SetStrProp(C,prop,r);
end;

procedure TranslateComponent(C: TComponent);
var
 i: Integer;
 r: String;
begin
 if C=nil then exit;
 TranslateProp(C,'Caption');
 TranslateProp(C,'Hint');
 //Status bar panels
 if C is TStatusBar then
  for i:=0 to TStatusBar(C).Panels.Count-1 do
  begin
   r:=TStatusBar(C).Panels[i].Text;
   if Exact(TStatusBar(C).Panels[i].Text,r) then TStatusBar(C).Panels[i].Text:=r;
  end;
 //Everything it owns
 for i:=0 to C.ComponentCount-1 do TranslateComponent(C.Components[i]);
 //And everything inside it that it does not own
 if C is TWinControl then
  for i:=0 to TWinControl(C).ControlCount-1 do
   if TWinControl(C).Controls[i].Owner<>C then
    TranslateComponent(TWinControl(C).Controls[i]);
end;

procedure TranslateAllForms;
var
 i: Integer;
begin
 for i:=0 to Screen.FormCount-1 do TranslateComponent(Screen.Forms[i]);
end;
{$ENDIF}

finalization
 ToCa.Free;
 ToEn.Free;
end.
