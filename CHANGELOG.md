# Journal des versions

Ce que chaque version a changé, de la plus récente à la plus ancienne.

Deux choses à savoir pour lire ce fichier honnêtement :

- **Toutes les livraisons portent la date du 3 décembre 2026 dans git.** Le
  dépôt a été publié d'un coup ; les numéros se suivent dans l'ordre réel du
  travail, mais les dates de commit ne mesurent rien.
- **Seules quelques versions ont une release GitHub** : 0.11.0, 0.11.1, 0.14.2,
  0.14.3, 0.14.4, 0.14.5, 0.14.6, 0.14.7, 0.14.8, 0.15.0, 0.15.1, 0.15.2, 0.15.3, 0.15.4, 0.15.5, 0.15.6 et 0.15.7. Les autres n'ont existé que dans le dépôt. Elles sont marquées
  « non publiée ».

Le numéro de build est celui de `CFBundleVersion` : c'est lui que le moteur de
mise à jour compare, pas le numéro de version.

---

## 0.15.7 — build 37 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.15.7)

### Sélections multiples et dossiers

- **Sélection mélangée** : le premier fichier décidait pour tous, et les
  autres échouaient. Le type le plus fréquent décide maintenant ; les autres
  fichiers sont laissés de côté, et la roue le dit.
- **Dossier ordinaire** : la roue proposait JPG, PNG… et tout échouait. Elle
  s'ouvre maintenant sur les fichiers du dossier, sans les sous-dossiers. ZIP
  et les autres actions prennent le dossier lui-même. Si les originaux vont à
  la Corbeille, ce sont les fichiers convertis qui y vont, pas le dossier.
- **Plusieurs dossiers de séquence** : tous sont traités, plus seulement le
  premier.

### Corrections

- La roue pouvait rester fermée pendant tout un glisser : macOS annonce le
  glisser avant d'y mettre les fichiers, et Myosotis ne regardait qu'une fois.
- Plus de taille fausse annoncée pour un dossier ; le plafond de « < 25 Mo »
  compte toutes les vidéos de la sélection.

---

## 0.15.6 — build 36 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.15.6)

### La roue fait écran

Quand la roue s'ouvre, le fichier glissé ne traverse plus vers ce qu'il y a
derrière. Avant, la roue était transparente aux glissers : survoler un dossier
ou la barre latérale de Finder à travers elle pouvait l'ouvrir, et changer de
dossier sans le vouloir. La roue prend maintenant le glisser pour elle et le
refuse ; quand elle se ferme, Finder le récupère.

### ffmpeg : seulement les pétales qu'il sait faire

Myosotis demande à ffmpeg la liste de ses encodeurs. WEBP, AV1, WEBM, MP3 et
Opus n'apparaissent que si l'encodeur est là. Le ffmpeg de Homebrew n'a plus
libwebp : la pétale WEBP proposait une conversion qui échouait.

### Corrections

- « Débruitage léger » échouait toujours : la valeur passée à ffmpeg était
  hors limites. Les trois niveaux utilisent maintenant un réglage valide.
- GIF : les options ne débordent plus de leur case. Le GIF passe par la
  palette ffmpeg quand ffmpeg est là, sinon par macOS.

---

## 0.15.5 — build 35 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.15.5)

### ⇧-clic : la roue ne s'ouvre plus pendant une sélection

Pour sélectionner plusieurs fichiers dans Finder, on clique sur l'un, puis
⇧-clic sur un autre plus loin. Si la souris bougeait d'un pixel pendant le
clic, macOS l'annonçait comme un glisser, Myosotis voyait « ⇧ + glisser » et
ouvrait la roue. Avec, en prime, les fichiers du glisser *précédent*, encore
dans le presse-papiers de glisser.

Deux règles maintenant :

- la roue ne s'ouvre que si un vrai glisser de fichiers a commencé pendant
  ce clic-là ;
- si ⇧ ou ⌃ était déjà enfoncé au moment du clic, la souris doit avoir fait
  une vingtaine de points avant que la roue s'ouvre.

Le geste habituel, glisser puis appuyer sur ⇧, ne change pas.

---

## 0.15.4 — build 34 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.15.4)

### L'étagère

- **Glisser vers une app.** Un fichier glissé de l'étagère vers Codex,
  ChatGPT, Slack, Mail ou un navigateur ne s'attachait pas. L'étagère ne
  proposait que de *déplacer* le fichier, et ces apps n'acceptent qu'une
  copie. Vers Finder, rien ne change : le réglage décide (déplacer par
  défaut). Vers toute autre app, c'est une copie, et le fichier reste sur
  l'étagère.
- **AirDrop.** Un bouton en bas du tiroir envoie tous les fichiers de
  l'étagère par AirDrop. Ils restent sur l'étagère.
- **« Vider »**, plus court, avec une icône de balai (UIcons by Flaticon).

---

## 0.15.3 — build 33 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.15.3)

### Document → PDF : la suite de la 0.15.2

- **Titres Word.** Chaque paragraphe reprend maintenant son propre style,
  avec ce dont il hérite : un « Titre 1 » garde sa taille, sa graisse, sa
  couleur et sa police de titre au lieu de sortir en Times 12.
- **En-têtes et pieds de page Word**, avec les numéros de page (« Page 2
  sur 5 »). Le texte seulement, aligné comme dans Word ; pas les images ni
  les formes.
- **Orientation.** Une page Word en paysage reste en paysage. La taille, elle,
  reste celle choisie dans la roue (A4, Letter, A5).
- **Markdown.** Un .md était lu comme du texte brut : les `#` et les `**`
  finissaient dans le PDF. Titres, gras, italique, listes, citations, code,
  liens et tableaux simples sont maintenant mis en forme. Le Markdown vers
  DOCX, RTF ou HTML en profite aussi.
- **OpenDocument.** Vérifié : macOS lit bien les styles d'un .odt. Seul un
  paragraphe sans style perdait le style par défaut du document ; il le
  reprend.

Toujours pas un moteur Word : images flottantes, colonnes, notes de bas de
page et en-têtes différents pour pages paires et impaires ne sont pas repris.

---

## 0.15.2 — build 32 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.15.2)

### Un Word en PDF perdait sa mise en page

Une lettre Word devenait un PDF en Times 12, paragraphes collés, marges
fixes. Le lecteur .docx de macOS ne garde que ce qui est écrit sur le texte
lui-même ; tout ce qui vient des styles (police, taille, espace après chaque
paragraphe, interligne du style Normal) disparaissait. La plupart des
documents Word sont écrits ainsi.

Myosotis lit maintenant les valeurs par défaut du document, le style Normal,
les polices du thème et les marges de la page, et les remet là où le texte ne
dit rien. Ce qu'un paragraphe précise lui-même (alignement, espacement) est
gardé.

Calibri, Cambria et les autres polices Office sont rangées dans Word, hors de
portée des autres apps : quand Word est installé, Myosotis les emprunte le
temps de la conversion. Sans Word, une police sans empattement remplace
Calibri, plutôt que Times.

Ce n'est pas un moteur de mise en page Word : en-têtes, pieds de page, styles
de titres et tableaux complexes restent tels que macOS les lit.

---

## 0.15.1 — build 31 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.15.1)

### Une photo en PDF pesait des dizaines de fois son poids

Une photo HEIF d'iPhone de 2 Mo devenait un **PDF de 25 Mo**. Image → PDF
dessinait l'image décodée dans la page, et CoreGraphics range alors chaque
pixel sans perte. Le JPEG passait par le même chemin et grossissait autant.

Un PDF ne peut pas contenir de HEIF : un peu de croissance est inévitable,
le HEIF comprimant environ deux fois mieux que le JPEG. Mais quarante fois,
non. La photo est maintenant mise en **JPEG qualité 0,9** avant d'entrer dans
la page ; CoreGraphics l'écrit telle quelle (DCTDecode), profil couleur
compris — une photo Display P3 reste P3. Mesuré sur une image de
4032 × 4032 : 15,2 Mo avant, 1,6 Mo après.

Un piège en route : ImageIO décode une photo HEIF **avec un canal alpha**
qu'elle n'utilise pas. Juger la transparence sur l'image décodée aurait
laissé tous les HEIF sans perte — c'est-à-dire le cas même qu'il fallait
corriger. La transparence est donc demandée au fichier, et une image qui en a
vraiment une (un logo détouré) reste sans perte. Les deux cas sont dans
l'autotest, comparés au PDF sans perte d'avant.

---

## 0.15.0 — build 30 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.15.0)

### L'étagère sort du menu

Jusqu'ici, l'étagère se trouvait au fond du menu de la barre, deux clics
loin du geste qu'elle sert à couper en deux. Elle a maintenant sa place à
l'écran.

- **Une languette au bord** — droite par défaut, gauche ou masquée dans le
  menu. Elle porte le nombre de fichiers. Vide, ce n'est qu'un trait.
- **Un tiroir qui sort de la languette** au survol, et rentre quand la souris
  s'en va. Ouvert depuis le menu, il reste jusqu'à sa croix. Plus de fenêtre à
  barre de titre : verre sombre, coins de 24 pt, la matière de DevIsland pour
  que les deux outils se ressemblent ; la surbrillance, elle, prend la couleur
  d'accent du système.
- **« Tout glisser »** sort tous les fichiers d'un seul geste.
- **Pendant un glisser, la languette grandit** et accepte le fichier.
- **Secouer le fichier** fait venir une bulle « Ranger » sous le curseur, pour
  ne pas avoir à traverser l'écran. Trois allers-retours rapides ; un glisser
  lent qui hésite, un tremblement de quelques pixels ou un trajet droit n'en
  sont pas (autotest). Active par défaut, réglable dans le menu.

Trois pièges rencontrés en route :

- **La languette vide tremblait.** Elle grandit sous la souris, et pendant
  l'animation AppKit envoie sortie, entrée, sortie… La position réelle du
  pointeur est désormais redemandée avant de changer de taille.
- **Un dépôt sur un fichier déjà rangé ne disait rien** et passait pour un
  échec. La bulle dit maintenant « Déjà là ».
- **Le chiffre de la pastille montait d'un point** : l'interligne de la police
  n'était pas compté. Le centrage est mesuré sur les pixels dans l'autotest.

### Une ombre sous la rosace

La roue se détachait mal d'une fenêtre claire. Elle porte maintenant un halo
sombre sans décalage, comme l'île de DevIsland, et l'ombre du cœur déborde sur
le pied des pétales.

Une ombre par pétale a été essayée et abandonnée : 16 ms par image en 1×, donc
une roue qui saccade sur Retina. Deux calques bornés suffisent, ~2,5 ms. Le
flou des ombres CoreGraphics se compte en pixels d'écran : il est ramené en
points, sinon il sortait deux fois plus serré sur un Mac Retina qu'à l'essai.
Les couloirs entre les pétales prennent l'ombre mais jamais la peinture d'une
pétale, ce que l'autotest vérifie.

### Une roue plus rapide

- Ouverture : 0,46 s → **0,28 s**. Changement d'anneau : 0,26 → 0,18 s.
- Les réglages d'une pétale (les qualités d'un JPEG…) arrivent après
  **0,1 s** au lieu de 0,35 s, et se déploient en 0,07 s.

---

## 0.14.8 — build 29 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.14.8)

### Les images sortaient en double sur un écran Retina

Depuis 0.14.5, convertir une page web ou un SVG en image donnait **le double de
la taille demandée** sur un Mac Retina. « 1024 px » rendait 2048 px. La pétale
annonçait une taille qu'elle ne tenait pas, et le résultat dépendait de l'écran
de la machine qui convertissait.

La cause : `snapshotWidth`, dans WebKit, est en **points**, pas en pixels.
L'image qui revient est donc multipliée par l'échelle de l'écran. Mesuré avec
une sonde : `snapshotWidth = 100` rend 200 × 100 pixels sur un écran 2×, et
100 × 50 sur un 1×.

La capture est maintenant redessinée à la taille exacte. On descend presque
toujours — une capture 2× vers la taille demandée — donc aucun détail n'est
inventé : l'échantillonnage a plus de pixels que la sortie.

**Pourquoi ça a tenu trois versions.** Le runner de la CI est en 1×. Les neuf
vérifications concernées passaient là et échouaient sur un Mac normal. C'est le
même piège que l'encodeur AVIF absent du runner : un test qui ne tourne que
dans un seul environnement ne mesure que cet environnement. L'autotest annonce
désormais **l'échelle de l'écran** dans son en-tête, parce qu'un bilan vert ne
veut rien dire sans elle.

Et `tools/make-film.swift` contournait déjà exactement ce piège, commentaire
compris, depuis le début. La leçon était écrite dans le dépôt et n'avait pas
servi deux fichiers plus loin.

### Ouvrir au démarrage

Myosotis n'a pas d'icône dans le Dock et n'est pas dans ⌘Tab : quittée, il n'y
avait plus rien à cliquer. Le menu a maintenant une case **« Ouvrir au
démarrage »**. Un outil de barre de menus ne devrait pas avoir à être lancé.

Trois choses qui ne vont pas de soi :

- **L'état n'est pas gardé par l'app.** Il est redemandé à macOS chaque fois
  que le menu s'ouvre. N'importe qui peut décocher Myosotis dans Réglages
  Système → Général → Ouverture, app fermée ; une case qui se souviendrait de
  sa propre réponse mentirait à partir de là.
- **Trois états, pas deux.** Coché, décoché, et un tiret quand macOS a
  enregistré l'app et attend votre autorisation. Dans ce cas, cliquer ouvre le
  panneau où elle se donne.
- **L'app doit être dans `/Applications`.** macOS retient l'élément
  d'ouverture par son chemin : une app sur un disque externe s'enregistre très
  bien puis ne s'ouvre pas au démarrage, le disque n'étant pas monté à cet
  instant. L'app le dit maintenant au lieu de rater en silence.

Et pour la relancer à la main, quand elle est fermée : **⌘espace → « Myosotis »
→ ⏎**. L'absence d'icône dans le Dock ne la retire ni de Spotlight ni du
Launchpad.

### Vérifications

10 de plus. 8 pour l'ouverture au démarrage, dont la première est que
l'autotest **n'enregistre aucun élément d'ouverture** sur la machine de celui
qui le lance. 2 pour le JPG : la taille demandée est tenue, et sa moitié
transparente est bien blanche — le README l'annonçait sans que rien ne le
vérifie.

**576 ok, 0 échec, 109 ignoré**, sur un écran 2×. C'était 557 ok et 9 échecs.

---

## 0.14.7 — build 28 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.14.7)

### Le journal de mise à jour se lit enfin

La boîte « Installer la version … ? » montrait le journal des versions, mais
mal :

- **Elle s'ouvrait au milieu du texte**, pas en haut.
- **Le défilement saccadait.** Le dialogue était lancé d'une façon qui gelait
  une partie de l'app tant qu'il restait ouvert.
- **Les phrases étaient coupées** en plein milieu, aux retours à la ligne du
  fichier.

C'est maintenant une simple zone de texte : ouverte en haut, phrases entières,
défilement fluide. Testé à la main sur la vraie fenêtre.

Ce correctif se voit à la mise à jour **suivante** : c'est l'app déjà
installée qui affiche cette boîte.

---

## 0.14.6 — build 27 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.14.6)

### Lire un texte à voix haute

Le chemin inverse de la transcription. Un document ou un PDF, dans l'anneau
outils, pétale **Lire à voix haute** → un `.m4a` à côté.

- **La langue du texte est détectée**, la voix suit. `français` et `english` en
  réglages pour forcer.
- **La meilleure voix installée** est choisie : premium, puis améliorée. Quand
  il n'y a qu'une voix basique, la carte de résultat le dit.
- **Tout reste sur le Mac.** Ce sont les voix de macOS, rien n'est envoyé.

### CSV ↔ JSON

Les `.csv`, `.tsv` et `.json` ont leur propre anneau : **JSON** indenté ou
compact, **CSV**, **CSV pour Excel** (points-virgules, accents gardés), **TSV**.

- **L'ordre des colonnes est gardé**, dans les deux sens.
- **Un code postal comme `045` reste du texte.** Seul devient nombre ce qui ne
  perd rien à l'être.
- **Un CSV sorti d'un Excel français** (Windows-1252, points-virgules) est lu
  correctement.
- **Un JSON cassé dit où** : ligne et colonne.

### Data URI

Une image ou un SVG, dans l'anneau outils : **Data URI** met
`data:image/…;base64,…` dans le presse-papiers. En réglages, la même chose
prête à coller en CSS ou en HTML.

### Vérifié

Auto-test : 560 ok, 0 échec. Nouveaux contrôles : analyse CSV (guillemets,
retours à la ligne, CRLF, séparateur deviné), aller-retour CSV → JSON → CSV,
JSON invalide refusé (dont 5 000 niveaux d'imbrication, sans planter), Excel,
Windows-1252, data URI décodée et comparée au fichier, lecture réelle d'un
`.txt`, `.rtf`, `.docx` et d'un PDF avec durée mesurée.

---

## 0.14.5 — build 26 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.14.5)

### Les pages web, rendues par WebKit

Un `.html` devient un genre à part, avec ses propres pétales. Il était traité
comme un document, donc lu par le système de texte d'AppKit — qui respecte les
polices et les couleurs mais **aplatit la mise en page** et n'exécute aucun
script. Une page passe maintenant par une `WKWebView` hors écran, et ce qui en
sort est ce qu'un navigateur montre.

- **PDF A4, Letter, A5** — paginé par la machinerie d'impression, `@media print`
  respecté.
- **PDF page entière** — une seule page, à la forme du contenu.
- **PNG et JPG**, la page entière, capturée à 2×.
- **Bureau 1440 · Tablette 820 · Téléphone 390** — la même page aux largeurs
  qu'on vérifie vraiment.
- **TXT, DOCX, RTF** restent disponibles : ce que la page *dit*, par le système
  de texte.

**Rien n'est téléchargé.** Une règle de contenu bloque tous les schémas sauf
`file:` et `data:` : convertir une page ne peut pas la faire appeler dehors.
Vérifié à la main avec un serveur local — sans la règle la page prend la feuille
distante, avec la règle non. *Ce blocage n'a pas encore de test automatique.*

17 vérifications nouvelles, dont deux qui échantillonnent la couleur d'un pixel
pour prouver que la grille CSS a bien été mise en page, et une qui prouve que le
script de la page a tourné. **441 ok, 0 échec, 87 ignoré.**

### Le SVG, par le même moteur

Le SVG était listé comme pas faisable : ImageIO ne le lit ni ne l'écrit. La
raison était juste, la conclusion fausse — WebKit dessine du SVG, et il est déjà
dans l'app. Ce qui manquait était d'admettre qu'un SVG n'a pas de taille et
qu'il faut la demander.

Il a son propre anneau : PNG, JPG, HEIC, TIFF à 2×, 1024, 2048 ou 512 px ; les
tailles d'icône 1024 à 128 ; Retina 3× et taille d'origine. Et un **PDF qui
reste vectoriel**. Les trois tailles d'un même dessin ne s'écrasent pas, le nom
porte la largeur.

Au passage, un bug de rangement : pour le système un `.svg` est une
`public.image`, donc il tombait dans l'anneau image, où ImageIO n'en lisait pas
un seul.

17 vérifications de plus, dont un pixel échantillonné pour prouver que le dessin
est dessiné, l'alpha à 0 là où il n'y a rien, et un PDF fouillé à l'octet pour
vérifier qu'il ne contient aucune image pixellisée. **458 ok, 0 échec, 87
ignoré.**

### Des formats de papier qui disent ce qu'ils sont

Les pétales PDF proposaient « Letter », « A5 » et, pour les images, « pixels ».
Trois mots justes et opaques. Chaque option porte maintenant une deuxième ligne
qui l'explique :

- **Lettre** · *format US* — le papier américain, un peu plus large et moins
  haut que l'A4.
- **A5** · *demi-A4* — une feuille A4 pliée en deux.
- **Image** · *telle quelle* — pas de feuille : la page fait la taille de
  l'image, sans marge. C'était « pixels ».

Les cases d'option sont étroites — 54 pt dans l'anneau image. Une vérification
nouvelle mesure le texte de chaque option de chaque anneau contre sa case : le
dessin coupe au milieu ce qui déborde, et « Taille…gine » n'est pas un libellé.
Elle a refusé « sans marge », trop large d'un point. **459 ok, 0 échec, 87
ignoré.**

### La mise à jour dit ce qu'elle apporte

Quand une version est disponible, la boîte « Installer la version … ? » montre
le journal de chaque version entre celle installée et la nouvelle, la plus
récente d'abord. Sauter de 0.14.1 à 0.14.5, c'est lire 0.14.5, 0.14.4, 0.14.3 et
0.14.2. Le texte vient de ce fichier, lu au tag de la release : les versions
jamais publiées y sont aussi, alors qu'une release GitHub n'existe que pour
quelques-unes. Si GitHub ne répond pas, la mise à jour est proposée sans notes.

`tools/release.sh` refuse maintenant de publier une version qui n'a pas sa
section ici. Cinq vérifications de plus. **464 ok, 0 échec, 87 ignoré.**

### Alléger un PDF sans perdre le texte

La seule pétale qui allégeait un PDF le transformait en images : efficace sur
des scans, désastreux sur un PDF de texte — le texte n'était plus sélectionnable,
et le fichier pouvait **grossir**. Rien ne le vérifiait.

- **Alléger** (nouvelle, en premier dans l'anneau outils d'un PDF) : seules les
  images du document sont réencodées en JPEG, à 150 dpi — 200 ou 100 en
  option. Le texte, les liens et le sommaire restent tels quels. Mesuré sur un
  PDF texte + photo : **4,1 Mo → 281 ko**, texte toujours trouvable.
- **Compresser** garde l'ancien procédé, et le dit : *scans · 150 dpi*.
- **Jamais plus lourd.** Pour ces deux pétales, un résultat qui ne pèse pas
  moins que l'original est effacé, la carte dit « pas plus léger que
  l'original, rien d'écrit », et l'original n'est pas mis à la corbeille.

Le chemin pris d'abord, les options d'écriture de PDFKit (macOS 13.4), a été
mesuré et abandonné : sur un PDF existant elles ne changent rien, 4,1 Mo en
entrée, 4,1 Mo en sortie. Le filtre Quartz est celui d'Aperçu, passé par une
option d'écriture que PDFKit respecte sans la documenter. Si un macOS cessait
de la respecter, l'autotest le verrait : il pèse le résultat.

Les PDF de test portent maintenant une page photo non compressée, comme un
scan : un PDF de texte seul n'a rien à alléger. **473 ok, 0 échec, 87 ignoré.**

### Ce qu'on peut vérifier sans me croire sur parole

Rien ne change dans l'app elle-même. Aucun de ces trois points ne remplace une
notarisation par Apple, qui reste le seul vrai palier.

- **Des vérifications publiques.** Il n'y avait aucune intégration continue —
  l'audit l'avait relevé. Un workflow GitHub compile, lance l'autotest, vérifie
  les chaînes traduites et passe la page d'animation à `node --check`, sur un
  runner Apple Silicon, à chaque poussée. « 423 vérifications, 0 échec »
  demandait jusqu'ici qu'on le croie sur parole ; c'est maintenant constatable.
  *La CI ne construit pas les releases : le certificat qu'exige le moteur de
  mise à jour n'existe pas sur un runner, donc une app construite là ne
  s'installerait chez personne.*
- **Une empreinte par release.** `tools/release.sh` calcule le SHA-256 du zip et
  ajoute aux notes de quoi vérifier soi-même : l'empreinte, la commande
  `shasum`, et la commande `codesign -R=` avec l'exigence exacte que l'app
  s'applique à elle-même avant d'installer une mise à jour. Avec ce que ça ne
  prouve pas : un certificat auto-signé que personne ne peut révoquer dit que
  deux fichiers viennent de la même clé, pas qu'on peut faire confiance à cette
  clé.
- **Hardened runtime** (`codesign --options runtime`). Le but n'est pas
  Gatekeeper, qui s'en moque sans notarisation, mais la **validation des
  bibliothèques** : une autre app ne peut plus faire charger son code dans ce
  processus. C'est la porte qui compte pour une app qui porte l'autorisation
  d'Accessibilité.

Vérifié : drapeau `0x10000(runtime)` présent, l'exigence du moteur de mise à
jour toujours satisfaite, l'app se lance et ouvre sa fenêtre d'aide — donc la
WKWebView se crée sans heurter la validation — et aucun plantage.

---

## 0.14.4 — build 25 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.14.4)

Correction des dix constats de l'[audit de sécurité et de qualité](#laudit-du-3-décembre-2026)
mené sur la 0.14.3. Aucune faille critique n'avait été trouvée ; deux vrais
bugs l'avaient été.

**Les deux vrais bugs**

- **Dossiers surveillés : la recette d'un dossier pouvait s'appliquer à un
  autre.** La file d'attente était commune à tous les dossiers, mais la recette
  passée au moment de la vider était celle du dossier qui venait de se
  déclencher. Un fichier arrivant dans B pendant que A se vidait sortait
  converti avec la recette de A, rangé dans A/Converti. La recette voyage
  maintenant avec le fichier.
- **« Originaux → Corbeille » jetait le mauvais fichier.** Le réglage agissait
  sur ce qui avait été glissé, pas sur ce qui avait été consommé. Une image
  d'une séquence de 200 : les 200 encodées, une seule à la corbeille, un trou
  dans la prise. Un dossier glissé : tout le dossier partait, fichiers jamais
  touchés compris. Le résultat d'une conversion déclare désormais ce qu'elle a
  réellement mangé.

**Durcissement**

- **Extraction plafonnée.** `ditto` et `tar` remplissaient le disque sans rien
  demander — une archive de 42 ko peut en produire des pétaoctets. La
  destination est pesée pendant l'extraction et l'outil arrêté au-delà de
  200 fois la taille de l'archive, jamais en dessous de 2 Go.
- **Les liens symboliques qui sortent du dossier déballé sont retirés.** Un lien
  nommé `notes` visant `~/.ssh` n'a rien à faire dans une archive.
- **ffmpeg n'est plus pris dans un dossier ouvert en écriture à tout le
  monde**, `/usr/local/bin` compris : il hériterait de l'autorisation
  Accessibilité de l'app. Homebrew et MacPorts installent sans cette
  permission, donc rien de normal n'est perdu.
- **ffmpeg tourne avec `-protocol_whitelist file,crypto,data`.** Un fichier
  d'entrée truqué ne lui fera pas ouvrir le réseau.
- **`./` devant chaque nom passé à `zip`.** Un fichier nommé `-T.txt` est un nom
  de fichier légal, et `zip` le lisait comme une option.

**Robustesse**

- **Le script de mise à jour reçoit ses chemins en arguments** au lieu d'être
  recousu par interpolation : un chemin contenant `"`, `$` ou `` ` `` ne casse
  plus rien. Et il **remet l'app en place si l'échange échoue** — avant,
  l'utilisateur pouvait se retrouver sans app du tout.
- **Une recette « séquence » ne peut plus surveiller un dossier.** Chaque image
  qui arrivait relançait la détection de toute la prise, donc N encodages
  partiels pour N images.
- **Les chemins sont comparés liens résolus.** Un dossier derrière un lien
  symbolique (`/tmp`, un disque externe, un dossier Dropbox) était surveillé et
  ne se déclenchait jamais, sans la moindre erreur.
- **L'historique « déjà traité » est une liste ordonnée.** Un `Set` n'a pas de
  début : le plafond gardait 2 000 entrées arbitraires là où le commentaire
  promettait les plus récentes.
- **Un `%` dans le nom d'une séquence** est doublé avant d'aller à ffmpeg.

**Tests** — 29 vérifications nouvelles, une par constat ou peu s'en faut :
**423 ok, 0 échec, 87 ignoré**.

Ce qui n'est **pas** couvert, et pourquoi :

- Le premier bug n'a pas de test. Il est corrigé en rendant la faute impossible
  à écrire — la fonction ne prend plus de recette en paramètre — et il ne reste
  rien à vérifier que le type n'impose déjà.
- Le plafond anti-bombe n'est testé que sur son arithmétique et sur les liens
  qui s'échappent. Fabriquer une vraie archive de 2 Go dans l'autotest coûtait
  plus qu'il ne rapportait.
- Le refus d'une recette « séquence » sur un dossier surveillé se trouve dans du
  code que l'autotest n'atteint pas.
- Les seuils — 200 fois, 2 Go, 2 000 entrées — sont un choix, pas une mesure.

---

## 0.14.3 — build 24 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.14.3)

**Rien ne change dans la conversion.** Cette version est cosmétique.

- **Refonte du motion design.** La bande se lisait comme une bande générée. Un
  ressort amorti intégré à la main remplace les courbes de Bézier : chaque
  pétale a sa raideur et part 34 ms après la précédente, aucune n'atterrit sur
  la même image. La fermeture passe à 0,20 s contre 0,64 s à l'ouverture. Le
  bruit de la main somme trois octaves aux fréquences incommensurables au lieu
  de deux sinusoïdes qui bouclaient en une seconde. Chaque scène a ses propres
  mesures. Un vrai pointeur macOS, du grain, une vignette, SF Pro.
- **Un défaut réel attrapé au passage** : au dernier instant d'une scène,
  l'animation restait sur l'image précédente quand on la mettait en pause.
- **`tools/make-film.swift`** : grave la page en `.mp4` sans ffmpeg. La page est
  chargée dans une WKWebView hors écran et on lui demande une image à l'instant
  t, donc deux gravures donnent le même fichier à l'octet près.
- **Le film sort en *faststart*** : la table des images est écrite devant les
  données et non derrière, sans quoi un lecteur web doit télécharger le fichier
  entier avant la première image — et la plupart des forums renoncent et
  affichent une pièce jointe.
- Le débit du film est un argument, pour tenir sous le plafond d'un forum.

---

## 0.14.2 — build 23 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.14.2)

Motion design, trois défauts corrigés.

- **Les emoji disparaissent.** Ils changent de dessin d'une machine à l'autre.
  Les icônes sont dessinées : une feuille au coin replié, et dedans ce que le
  fichier contient.
- **La roue s'ouvre sur le fichier.** Avant, le fichier se faisait porter au
  milieu du cadre avant que la roue s'ouvre — ce n'est pas ce que fait l'app.
- **Le curseur balaie au lieu de sauter.** La pétale allumée est déduite de la
  position du curseur par le même test d'angle que `WheelView`, et le curseur
  balaie l'arc à rayon constant. Il dérive de deux pixels et dépasse légèrement
  sa cible avant d'y revenir.
- Les verres reprennent les valeurs exactes de `Theme.swift`.

Avec, les notes de version et le brouillon d'annonce pour le forum.

---

## 0.14.1 — build 22 · non publiée

- **Le motion design se passe dans un vrai dossier.** La mise en scène
  précédente montrait une roue en l'air à côté d'une carte de fichier : elle ne
  disait pas ce que fait l'app. Maintenant il y a une fenêtre de dossier, on y
  prend un fichier, la roue s'ouvre là, le résultat apparaît à côté de
  l'original qui reste.
- **L'habillage perd son beige**, qui tirait vers une identité qui n'est pas la
  sienne. Seuls les verres de la roue gardent les teintes du vitrail.

---

## 0.14.0 — build 21 · non publiée

- **L'animation entre dans la fenêtre d'aide.** Même fichier que celui qu'on
  enregistre pour les réseaux : `build.sh` le copie dans le bundle, un WKWebView
  l'affiche, pas de seconde version à tenir à jour. En mode embarqué la page
  enlève son propre cadre et garde ses cinq boutons de scène.
- **Clôture de l'enquête sur l'aperçu « fichier copié »** : modifier n'importe
  quel fichier du dossier de captures le déclenche, la même opération ailleurs
  ne déclenche rien. C'est le dossier qui est surveillé, pas l'action. Rien à
  changer dans le code de Myosotis.

---

## 0.13.3 — build 20 · non publiée

- **L'étagère s'aligne.** Les lignes tombaient au fond d'une fenêtre vide
  (`isFlipped` manquant) ; les croix suivaient la fin de chaque nom au lieu de
  faire une colonne. Le nom seul se tronque, par le milieu, l'extension étant la
  dernière chose à couper.
- Le pied de page sort de la zone défilante, les lignes s'éclairent au survol,
  la taille est affichée, un double-clic révèle le fichier.
- **L'aperçu « fichier copié » n'était pas nous** : la corrélation était vraie
  mais à l'envers. Une capture d'écran était prise à chaque usage de l'app, pour
  en montrer le résultat.

---

## 0.13.2 — build 19 · non publiée

- **La fenêtre « Comment ça marche » s'ouvrait vide.** La vue de texte est
  montée selon la recette complète — cadre de départ réel, hauteur libre,
  largeur épinglée, conteneur qui suit la largeur — en TextKit 1 explicitement,
  parce que TextKit 2 laisse `layoutManager` à nil et rend la hauteur
  immesurable. Le fond est peint au lieu d'être hérité.
  *La cause exacte n'a jamais été reproduite hors de l'app ; ce qui est corrigé
  tient quelle qu'elle soit.*
- **`tools/motion/myosotis.html`** : cinq scènes de cinq secondes, en boucle. La
  roue n'y est pas redessinée à l'œil — rayons, plomb, verres et couloir à
  distance constante viennent de `WheelView.swift`.

---

## 0.13.1 — build 18 · non publiée

- **Convertir une voix en M4A échouait.** Pas « sortait moche » : échouait. AAC
  refuse un débit trop haut pour la source ; à 22 050 Hz mono le plafond est
  64 kbps, et la pétale en demandait 256. Le débit est désormais demandé à
  l'encodeur lui-même plutôt que lu dans une table maison. Même calcul dans
  l'estimateur de taille, qui annonçait 64 ko pour un fichier de 18.
- *Pourquoi les tests ne l'avaient pas vu : la fixture audio était en 44 100 Hz
  stéréo, où le même chemin marchait.* Une fixture voix en 22 050 Hz mono a été
  ajoutée.

---

## 0.13.0 — build 17 · non publiée

Les trois choses qui manquaient pour que quelqu'un d'autre puisse s'en servir.

- **Licence MIT** (Jules Becker — Human Love Digital). Un dépôt public sans
  licence, c'est tous droits réservés : personne ne pouvait légalement s'en
  servir.
- **Le README explique l'installation sans notarisation.** L'app est signée
  localement, donc Gatekeeper la bloque au premier lancement.
- **La fenêtre « Comment ça marche »**, une fois au premier lancement,
  rouvrable depuis le menu. L'app n'a ni icône du Dock ni fenêtre principale :
  tout part d'un geste que personne ne peut deviner.
- **L'étagère dit ce qu'elle fait.** Elle tranchait seule entre copier et
  déplacer selon le disque d'arrivée. C'est maintenant un réglage, qui déplace
  par défaut — et la ligne disparaît après un déplacement, au lieu de pointer
  vers un fichier parti.
- Un détecteur de clés dupliquées dans `check-strings.sh` : une clé en double
  dans un dictionnaire Swift littéral ne casse pas la compilation, elle tue
  l'app au démarrage.

---

## 0.12.0 — build 16 · non publiée

- **Nouveau nom : Myosotis.** Plus aucune référence à l'app d'origine ni à son
  éditeur, ni dans le code ni dans le README. L'identifiant devient
  `dev.local.myosotis`.
  **Conséquence à ne pas manquer :** la version installée refuse celle-ci,
  puisque le moteur de mise à jour épingle l'ancien identifiant. Installation à
  la main une fois, et autorisation Accessibilité à redonner.
- **Une icône**, depuis le dessin fourni — retravaillée pour rester lisible à
  32, 64 et 16 px, où le dessin est remplacé par sa silhouette.
- **Le cœur de la roue ne recouvre plus le contour des pétales.** Il repose en
  retrait d'une demi-largeur de canal.
- La qualité s'écrit en pourcentage plutôt qu'en « q 95 ».
- Un test qui mesure le presse-papier autour d'une vraie conversion : convertir
  ne l'écrit pas.

---

## 0.11.1 — build 15 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.11.1) *(sous le nom Rosace)*

- **La mise à jour se prépare sur le même volume que l'app.** Le staging se
  faisait dans le dossier temporaire, presque toujours sur un autre volume : le
  `mv` final n'y était pas un renommage mais une copie, et une copie qui perd un
  attribut étendu casse la signature du bundle qu'on s'apprête à installer. La
  signature est revérifiée sur la copie qui sera réellement installée.

---

## 0.11.0 — build 14 · [release GitHub](https://github.com/jmedevbeck/myosotis-mac/releases/tag/v0.11.0) *(sous le nom Rosace)*

- **Moteur de mise à jour** sur les releases GitHub. Vérification au lancement
  puis au plus toutes les six heures, une ligne dans le menu, jamais de fenêtre
  qui surgit. **Une version n'est installée que si `codesign` confirme qu'elle
  porte le certificat de ce projet** — exigence écrite en dur, pour qu'une app
  déjà remplacée ne puisse pas se porter garante de sa remplaçante.
- **La ligne ffmpeg devient cliquable quand il manque** : elle explique ce qu'il
  débloque, copie la commande d'installation et ouvre le Terminal. L'app ne
  lance pas l'installation elle-même.
- **Aperçus dans le menu Apparence** : une rosette dans la palette du thème,
  trois tuiles pour le style d'angles.

---

## 0.10.2 — build 13 · non publiée

Première version du dépôt : le portage macOS. Glisser un fichier, tenir une
touche, une roue s'ouvre sous le curseur, relâcher sur une pétale.

Images, RAW, vidéo, audio, séquences EXR/DPX, documents, PDF, archives,
transcription hors ligne, un second anneau de réglages, la taille du résultat
annoncée avant de relâcher, un cœur qui répète la dernière action, navigation au
clavier lue comme des directions à l'écran, une étagère, des dossiers
surveillés, et les deux langues.

---

## L'audit du 3 décembre 2026

Revue statique du code en 0.14.3, dix constats, **aucune faille critique** :
pas d'exécution de code à distance, pas de télémétrie, pas de keylogger. Les
dix sont corrigés en 0.14.4.

Ce que l'audit a trouvé solide : la mise à jour vérifiée par signature,
l'interception des touches limitée à la roue ouverte, pas d'injection shell
dans les conversions, la transcription vraiment hors ligne, aucune télémétrie.

Ce qu'il demande d'accepter, et qui n'a pas changé : l'app n'est **ni notarisée
ni signée par un Developer ID**, toute la sécurité des mises à jour repose sur
**une seule clé privée auto-signée** sans révocation possible, et les releases
sont construites à la main en local, sans intégration continue.
