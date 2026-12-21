# Myosotis Mac

Un convertisseur de fichiers qui tient dans une roue. Tu glisses un fichier, tu
tiens une touche, une roue s'ouvre sous la souris, tu relâches sur une pétale.

**v0.15.6** — images, RAW, vidéo, audio, séquences EXR/DPX, documents, PDF,
CSV et JSON, archives, transcription et lecture à voix haute hors-ligne, deuxième anneau de réglages, taille de
sortie annoncée avant de relâcher, le cœur qui rejoue la dernière action, la
roue parcourue au clavier comme une carte, une étagère pour couper un glisser en deux, des
dossiers surveillés qui convertissent tout seuls, toute l'interface en
**français ou en anglais**, et une mise à jour qui va se chercher elle-même sur
GitHub.

Deux choses qu'on ne s'attend pas à trouver dans un convertisseur, et qui ne
demandent rien à installer :

- **Word sans Word.** Un `.docx`, `.doc`, `.odt` ou `.rtf` devient un PDF A4,
  Letter ou A5, ou du texte brut. Lu par macOS lui-même, Word n'est pas requis.
- **Les pages web, rendues comme dans un navigateur.** Un `.html` devient un PDF
  paginé ou une capture de la page entière, aux largeurs bureau, tablette et
  téléphone. La mise en page CSS est respectée, les scripts tournent, et rien
  n'est téléchargé. Le SVG passe par le même moteur : PNG à la taille voulue,
  tailles d'icône, ou PDF qui reste vectoriel.
- **Un texte lu à voix haute.** Un document ou un PDF devient un `.m4a`, dit par
  une voix de macOS, dans la langue du texte. Rien ne part sur le réseau.
- **Pour qui écrit du code.** CSV ↔ JSON dans les deux sens, CSV pour Excel, et
  une image ou un SVG en data URI dans le presse-papiers.

Dépôt : <https://github.com/jmedevbeck/myosotis-mac>
Ce que chaque version a changé : [CHANGELOG.md](CHANGELOG.md).

[![Vérifications](https://github.com/jmedevbeck/myosotis-mac/actions/workflows/ci.yml/badge.svg)](https://github.com/jmedevbeck/myosotis-mac/actions/workflows/ci.yml)
Les vérifications tournent à chaque poussée sur une machine qui n'est pas
la mienne. Le détail est lisible sans rien installer : cliquer la pastille.

## Installer

Myosotis est signée avec un certificat **local**, pas notarisée par Apple. Il
n'y a pas de compte Apple Developer derrière ce projet. Conséquence : au premier
lancement, macOS la bloque et dit qu'elle « ne peut pas être ouverte ». Ce n'est
pas un bug et ce n'est pas un avertissement à prendre à la légère non plus —
c'est Gatekeeper qui fait son travail sur un logiciel qu'Apple n'a pas vérifié.

Pour l'ouvrir quand même, une fois :

1. Mettre `Myosotis.app` dans `/Applications`.
2. **Clic droit** sur l'app → **Ouvrir**, puis **Ouvrir** dans la boîte.

Si le bouton n'apparaît pas : Réglages Système → Confidentialité et sécurité →
descendre jusqu'au message sur Myosotis → **Ouvrir quand même**.

Quand le zip vient d'un navigateur, macOS y pose un attribut de quarantaine.
Pour l'enlever :

```bash
xattr -d com.apple.quarantine /Applications/Myosotis.app
```

Les mises à jour faites depuis l'app ne posent pas cette quarantaine : c'est le
navigateur qui la met, pas `URLSession`. Vérifié en 0.11.

Ensuite il faut **cocher Myosotis** dans Réglages Système → Confidentialité et
sécurité → Contrôle de l'appareil et accès aux données. Sans ça, l'app ne peut
pas voir le glisser, et c'est tout ce qu'elle sait faire.

### Pour notariser plus tard

Avec un compte Apple Developer, trois commandes remplacent toute cette page :

```bash
codesign --force --options runtime --timestamp \
  --sign "Developer ID Application: …" dist/Myosotis.app
xcrun notarytool submit dist/Myosotis-x.y.z.zip \
  --apple-id … --team-id … --password … --wait
xcrun stapler staple dist/Myosotis.app
```

Rien n'est scripté ici tant que le compte n'existe pas : un script qu'on ne
peut pas lancer n'est pas testé, et un script non testé ment.

## Lancer

```
./build.sh
open dist/Myosotis.app
```

L'app vit dans la barre des menus (pas d'icône dans le Dock).

### Et quand elle est fermée, on la relance comment ?

C'est la question que pose forcément une app sans icône dans le Dock et absente
de ⌘Tab : quand elle est quittée, il n'y a plus rien à cliquer.

- **⌘espace → « Myosotis » → ⏎.** `LSUIElement` retire l'icône du Dock, pas de
  Spotlight ni du Launchpad : l'app y est, avec son icône, dès qu'elle est dans
  `/Applications`.
- **Ou jamais.** Le menu a une case **« Ouvrir au démarrage »**. Un outil de
  barre de menus, on ne devrait pas avoir à le lancer : il est là au réveil du
  Mac, ou il n'est pas là.

Ce réglage passe par `SMAppService` (macOS 13+), et il n'est **pas** gardé dans
`UserDefaults` : on le redemande au système chaque fois que le menu s'ouvre.
Parce que n'importe qui peut décocher Myosotis dans Réglages Système → Général →
Ouverture, app fermée, et une case qui se souviendrait de sa propre réponse
mentirait à partir de là.

Il a **trois** états, parce que macOS en a trois : coché, décoché, et un tiret
quand macOS a enregistré l'app et attend l'autorisation. Dans ce dernier cas,
cliquer ouvre le panneau où on peut la donner — c'est la seule chose utile à
faire. Une case qui retomberait à « décoché » après un clic réussi ferait croire
à un bug qui n'existe pas.

Un dernier piège, dit à l'avance parce qu'il ne se voit pas : `SMAppService`
retient l'app **par son chemin**. Myosotis construite dans `dist/` sur un volume
externe s'enregistre très bien, puis ne s'ouvre pas au démarrage — à cet instant
le volume n'est pas monté. Cocher la case hors de `/Applications` le dit tout de
suite.

Au premier lancement, macOS demande l'accès **Accessibilité**. Sans lui, pas de
roue : c'est ce qui permet d'écouter la souris et les touches à l'échelle de la
session. Réglages système → Confidentialité et sécurité → Accessibilité → cocher
Myosotis.

> L'autorisation est liée à la signature du binaire. Comme `build.sh` signe en
> ad-hoc, il faut re-cocher Myosotis après chaque rebuild. Remplacer `-` par une
> identité auto-signée stable dans `build.sh` règle ça.

## Utilisation

⇧ Shift convertit · ⌃ Control outils · ⇧⌃ actions. Changer de touche pendant que
la roue est ouverte change d'anneau. Relâcher **hors de la roue** annule ; le
centre rejoue la dernière action (voir plus bas).

**⌥ et ⌘ sont laissés au Finder.** Le tap laisse passer les modificateurs, donc
le Finder voit les mêmes touches que nous et applique les siennes. Or pendant un
glisser, ⌥ veut dire « copier » et ⌘ « déplacer d'un volume à l'autre ». Tant
que Actions était sur ⌥, faire un ZIP laissait en plus une copie du fichier
derrière. C'est pour ça qu'Actions est passée sur ⇧⌃.

**Le clic de relâchement, lui, est avalé.** Le glisser dessous reste celui du
Finder. Laisser passer le relâchement termine le dépôt là où le curseur se
trouve — et sur un même volume, un dépôt Finder **déplace** le fichier, donc
l'original quittait son dossier. Le tap est donc en `.defaultTap`, il avale le
`leftMouseUp` tant que la roue est ouverte, et poste Échap pour annuler le
glisser du Finder. Vérifié à la main : l'original reste en place.

**Au clavier.** La roue s'ouvre à la souris, mais une fois ouverte elle se
pilote sans bouger le curseur, le bouton toujours enfoncé :

Les flèches sont des **directions à l'écran**, pas des rangs dans une liste :
la roue se parcourt comme une carte.

| | |
|---|---|
| flèches | se déplacer vers ce qui est dans cette direction, en sautant les pétales indisponibles |
| Espace, ⇥ | ouvrir ou refermer les réglages de la pétale choisie |
| ⏎ | lancer |
| ⎋ | annuler, et le glisser repart au Finder |

### Pourquoi une direction et pas un rang

Une flèche se décompose en deux contre la pétale où l'on est : une part **le
long de l'anneau**, une part **droit vers l'extérieur**. La plus grande gagne,
et **l'extérieur gagne les égalités**.

Conséquence, et c'était tout le problème : sur la pétale du **bas**, « → » va
vers la pétale qui est à droite *à l'écran*. L'ancien mappage allait à l'index
suivant, c'est-à-dire vers la gauche. Pareil sur les côtés : sur la pétale de
**droite**, ce sont « ↑ » et « ↓ » qui longent l'anneau, et « → » qui sort vers
les réglages.

L'égalité n'est pas un détail. Sur une roue de 8 pétales, une pétale en
diagonale voit ses quatre flèches à 45° : les deux parts sont égales. Faire
gagner la rotation rendait les réglages **inatteignables à la flèche** sur ces
pétales — c'est le bug qu'on a trouvé en s'en servant, sur PDF, HEIC et AVIF.
L'extérieur gagne, donc deux flèches ouvrent les réglages et les deux autres
suffisent à tourner dans les deux sens.

(Le `>=` tout nu ne suffisait pas : sur la diagonale, `cos(π/4)` et `sin(π/4)`
diffèrent d'un ulp, et la flèche repartait tourner. Il y a une tolérance.)

### Et pour en ressortir

Une fois la bande dépliée, « plus loin dehors » ne mène nulle part. Donc la
règle s'inverse : **la flèche qui pointe le plus vers le centre** referme la
bande, les autres la défilent.

« Le plus vers le centre », et pas « vers le centre plutôt que le long » :
une tuile de la bande ne tombe presque jamais sur un axe. Sur la tuile de
gauche de la pétale du haut, aucune flèche n'était assez rentrante, et on
restait coincé dans la bande — deuxième endroit où le même défaut mordait.
Maintenant, d'où qu'on soit dans la bande, une flèche ramène à l'anneau.

**Espace** marche partout, et reste le plus court quand on ne veut pas réfléchir
à l'orientation.

Une limite assumée : depuis une pétale en diagonale, aucune flèche ne descend
sur le **cœur** — les deux flèches rentrantes y sont à égalité avec la rotation,
et la rotation garde la priorité pour ne pas perdre un sens de parcours. Le cœur
reste joignable depuis les quatre pétales d'axe, et à la souris.

Vers l'intérieur, on tombe sur le cœur quand il y a une dernière action à
rejouer ; depuis le cœur, une flèche ressort vers la pétale qui pointe le plus
dans cette direction.

Ce qui est surligné est ce qui se lance : il n'y a pas une sélection pour la
souris et une autre pour le clavier. Rebouger la souris reprend la main, parce
que le pointeur a toujours raison.

Les touches ne sont avalées que pendant que la roue est ouverte. Ailleurs,
Myosotis ne touche pas au clavier.

**Deuxième anneau.** Laisser le curseur sur une pétale ~0,35 s ouvre ses réglages
en arc au-dessus d'elle : qualité, largeur, débit, images par seconde. Un petit
point sur la pétale indique qu'elle en a. Relâcher sur un réglage l'applique ;
relâcher sur la pétale garde son défaut. Aucune boîte de dialogue.

**Taille annoncée.** Chaque pétale affiche ce qu'elle va produire, et le centre
rappelle la taille de la source. Les réglages du deuxième anneau ont la leur
aussi. Les chiffres arrivent en arrière-plan, au fil du calcul.

Le signe devant le chiffre dit ce qu'il vaut :

| | |
|---|---|
| `1,2 Mo` | la taille exacte, à l'octet |
| `≈ 1,2 Mo` | un modèle ou l'estimation d'un framework |
| `≤ 1,2 Mo` | un plafond |
| *(rien)* | impossible à savoir sans faire le travail |

Pour les **images**, le chiffre est exact : ImageIO encode en mémoire et produit
exactement les octets qu'il écrirait sur disque (vérifié à l'octet, y compris sur
17,7 Mpx). Rien n'est extrapolé — une première version estimait les grandes
images depuis un proxy de 2048 px et se trompait de 88 %, parce que les octets
JPEG ne suivent pas le nombre de pixels. À la place, un budget de 1 s par pétale :
au-delà, Myosotis n'affiche rien plutôt que de deviner. En pratique seul l'AVIF
dépasse ce budget (86 ms/Mpx mesurés, ~20× les autres formats) ; choisir une
largeur dans le deuxième anneau le fait rentrer dedans.

Pour la **vidéo**, `estimateOutputFileLength` d'AVFoundation donne le budget du
preset, pas une prédiction : sur un plan simple le fichier réel sort très en
dessous (39× mesuré sur une animation synthétique). C'est donc affiché comme un
plafond, jamais comme une approximation.

Pour les **séquences**, c'est la première image encodée pour de vrai, multipliée
par le nombre d'images. Les films issus d'une séquence n'affichent rien : aucun
modèle honnête.

La roue s'adapte au fichier glissé :

| | ⇧ Convertir | ⌃ Outils |
|---|---|---|
| **Image** | JPG, PNG, HEIC, AVIF, TIFF (+ PSD), PDF, WEBP\* | compresser, 2048 px, 1080 px, nettoyer EXIF/GPS, **icône** |
| **RAW** | JPG q 95, HEIC q 90, PNG, TIFF, 2048 px, nettoyer EXIF/GPS | les mêmes que l'image |
| **Vidéo** | MP4, HEVC, ProRes 422, ProRes 4444, AV1\*, WEBM\* | 1080p, < 25 Mo, sans audio, image fixe, audio seul, **GIF**, **texte**, **sous-titres SRT** |
| **Audio** | MP3\*, WAV, AIFF, M4A, FLAC\*, OPUS\* | **texte**, **sous-titres SRT**, -14 LUFS\*, mono\*, fondus\*, denoise\* |
| **Séquence** | MP4 Rec.709, ProRes 4444, ProRes 422 HQ, PNG 16, TIFF 16, DNxHR\* | vérifier les trous, planche contact, MP4 1080p, 1re image, **GIF** |
| **Document** | PDF, DOCX, RTF, HTML, TXT | PDF A4, PDF Letter, PDF A5, TXT |
| **PDF** | JPG, PNG, TIFF, TXT | alléger, compresser (scans), fusionner, 1re page, TXT |
| **Archive** | extraire, lister | extraire, lister |

⇧⌃ Actions, pour tout type : copier le chemin, copier le fichier, ZIP, AirDrop,
déplacer vers…, étagère, Terminal ici, révéler dans le Finder.

\* nécessite ffmpeg. Sans lui, la pétale est grisée — le reste marche.

L'original n'est jamais modifié. Le résultat est écrit à côté, ou dans
~/Downloads si le dossier n'est pas accessible en écriture, sans jamais écraser
un fichier existant (`nom (1).jpg`).

### Le cœur rejoue la dernière action

Relâcher au centre de la roue refait ce que tu as fait la dernière fois, sur le
fichier que tu tiens. Le cœur affiche ce qu'il va rejouer (`↻ JPG q 90`). Pour
annuler, relâche **hors de la roue**.

Tant qu'il n'y a rien à rejouer, le cœur reste inerte et relâcher au centre
ferme simplement la roue — comme avant.

L'enregistrement ne garde pas l'action elle-même mais sa place : anneau, type de
fichier, position de la pétale, réglage, et l'étiquette qu'on a vue. Si les
anneaux changent de forme d'une version à l'autre, l'étiquette ne correspond
plus et l'enregistrement est écarté au lieu de tirer la mauvaise pétale. Et une
pétale JPG ne se propose pas sur une vidéo : la répétition ne s'offre que pour
le type de fichier pour lequel elle a été enregistrée.

### Les originaux

Dans le menu **Originaux** : garder l'original, le mettre à la corbeille, ou
demander à chaque conversion. Jamais une suppression définitive —
`FileManager.trashItem`, jamais `removeItem`. Et seulement quand la conversion a
entièrement réussi, et seulement pour une pétale qui remplace vraiment sa source :
« image fixe » garde la vidéo, « planche contact » garde la séquence, « 1re page »
garde le PDF.

### Séquences

Glisser **une seule image** d'une séquence suffit : Myosotis retrouve ses voisines
(même préfixe, même padding, même extension) et traite le plan entier. Glisser
plusieurs images prend exactement celles-là. Glisser un dossier prend la plus
grosse séquence qu'il contient.

« Vérifier les trous » annonce la longueur, la plage et les images manquantes
sans rien écrire. Utile avant un rendu : ffmpeg, lui, s'arrête au premier trou.

## Mise à jour

Myosotis regarde ses propres releases GitHub : au lancement, puis au plus une fois
toutes les six heures quand on ouvre le menu.

Rien ne s'affiche tant qu'il n'y a rien. Quand il y a quelque chose, une ligne
apparaît dans le menu — **Mise à jour disponible — 0.12.0**. Pas de fenêtre qui
surgit, pas de badge : une ligne de plus, qu'on clique ou pas.

Au clic : une confirmation, puis une petite fenêtre avec une barre qui se
remplit, « Mise à jour terminée », et Myosotis rouvre.

### Ce qui garde ça honnête

| | |
|---|---|
| **La signature est la seule chose qui compte** | la version téléchargée n'est installée que si `codesign` confirme qu'elle porte **le certificat de ce projet**, identifiant compris. Un zip substitué ou modifié échoue et part à la poubelle. Rien d'autre dans le transport n'est digne de confiance. |
| **L'exigence est écrite en dur** | elle n'est pas lue sur l'app qui tourne. Sinon une app déjà remplacée pourrait se porter garante de son remplaçante. |
| **`ditto`, jamais `unzip`** | c'est le seul qui préserve la signature d'un bundle. Avec `unzip`, la vérification échouerait pour la mauvaise raison. |
| **Rien ne bouge avant d'avoir vérifié** | le téléchargement, le dépaquetage et le contrôle se font dans un dossier temporaire. L'app installée n'est touchée qu'après. |
| **L'échange est un script** | un bundle ne peut pas se remplacer pendant que son exécutable tourne depuis lui. Un script attend la fin du processus, renomme l'ancienne, renomme la nouvelle, rouvre. Deux `mv` sur le même volume : la fenêtre où ni l'une ni l'autre n'est en place est aussi courte que possible. |
| **Ce que la version apporte** | avant d'installer, la boîte montre la section de `CHANGELOG.md` de chaque version entre celle installée et la nouvelle, la plus récente d'abord, versions non publiées comprises. Le fichier est lu au tag de la release, sur le même hôte que la vérification. S'il ne vient pas, la mise à jour est proposée quand même, sans notes. `tools/release.sh` refuse de publier une version qui n'a pas sa section. |
| **Rien sur toi ne part** | la requête ne porte qu'un `User-Agent` « Myosotis/version ». Pas de machine, pas d'identifiant, pas de compte. |

### Publier une release

```
./tools/release.sh
```

Lit la version dans `Info.plist`, refuse si le tag existe ou si des
modifications traînent, construit, passe l'autotest, **vérifie que la signature
est bien celle que le moteur exige**, zippe avec `ditto` et crée la release.

Les releases sont construites ici et pas sur un runner : l'app est signée avec
le certificat local « Myosotis Dev », et c'est exactement ce que le moteur de mise
à jour contrôle. Un runner n'y a pas accès, donc une release construite là-bas
ne pourrait jamais s'installer.

## ffmpeg

Sans lui : pas de WEBP, pas de VP9, pas d'AV1, pas d'Opus, pas de fondus, pas de
denoise. Les pétales concernées n'apparaissent simplement pas.

```
brew install ffmpeg
```

Puis quitter et rouvrir Myosotis. La ligne du menu passe de « ffmpeg : absent » à
« ffmpeg : prêt ». Cliquer sur cette ligne quand il est absent copie la commande
et ouvre le Terminal — Myosotis ne l'exécute pas elle-même : installer un logiciel
sur la machine de quelqu'un est sa décision, pas celle de l'app.

**Ce n'est pas un codec à activer.** Vérifié sur macOS 27.2 : ImageIO *lit* le
WebP mais ne sait pas l'*écrire*. Il écrit 22 types, WEBP n'en fait pas partie.
Il n'y a donc rien à cocher dans le système ; ffmpeg est la seule voie.

Myosotis le cherche dans le bundle, puis `/opt/homebrew/bin`, `/usr/local/bin` et
`/opt/local/bin`. Une app lancée depuis le Finder n'hérite pas du `PATH` du
shell, d'où les chemins en dur.

## Apparence

Menu de la barre → **Apparence**. Le choix est retenu entre deux lancements.

Chaque ligne porte son aperçu, pour reconnaître un thème sans avoir à
l'appliquer. Chacun montre ce que le réglage change vraiment : un thème change
les couleurs, il a donc une rosette de six quartiers dans sa propre palette ; un
style d'angles change la forme, il a donc trois tuiles de la bande des réglages,
coupées à vif ou adoucies. Aucun des deux ne fait semblant d'être l'autre — une
rosette de 24 points ne peut pas montrer honnêtement un arrondi de 14 points,
alors elle n'essaie pas.

| | |
|---|---|
| **Nuit** | verre presque noir, un seul accent. Se comporte comme un menu système. |
| **Vitrail** | six verres de couleur tenus par un plombage noir de 3 px. |
| **Spectre** | une teinte par format, toujours la même, sur un demi-tour de roue chromatique. |
| **Angles droits** | les quatre coins du quartier à vif. |
| **Angles arrondis** | les quatre coins adoucis à 14 pt. |

### Des quartiers, mais à bords parallèles

Un pétale est un quartier de camembert — un secteur d'anneau. Avant, chaque côté était
rogné d'un **angle** fixe (0,012 rad) : le côté restait donc un rayon partant du centre,
et le couloir entre deux pétales passait de **1,5 pt** au moyeu à **4,3 pt** à la pointe.
Il triplait.

Maintenant chaque côté est décalé d'une **distance** fixe de 4,5 pt, perpendiculairement
à sa frontière. Les deux bords qui se font face appartiennent à deux droites parallèles
distantes de 9 pt, donc le couloir fait **9 pt à tout rayon**. Le pétale reste un
quartier : il s'élargit vers l'extérieur et garde son arc.

La bascule tient en une ligne : le rognage angulaire vaut `asin(4,5 / r)` au lieu d'une
constante — 4,2° au moyeu, 1,4° à la pointe. C'est cet écart qui redresse les bords.

Le hit test reste **angulaire sur toute la tranche** : le couloir n'est pas une zone
morte, et un pétale dessiné plus étroit que sa tranche n'est pas plus dur à viser.
Deux autotests le vérifient, plus un qui mesure que le couloir fait bien la même
largeur au moyeu et à la pointe — c'est exactement ce que l'ancienne version ratait.

Géométrie inchangée par ailleurs : moyeu 62 pt, pétale jusqu'à 178 pt, réglages de
192 à 252 pt, panneau 560 pt. Coins à 0 pt (droits) ou 14 pt (arrondis), 9 pt pour les
tuiles de réglages.

### Le cœur, et les 4,5 pt qui manquaient

Le moyeu était un disque de rayon 62 pt. L'arc intérieur des pétales est lui aussi
à 62 pt, et le moyeu est dessiné en dernier : son remplissage et son trait se
posaient donc **pile sur le contour intérieur des pétales** et le coupaient.

Il repose maintenant sur 57,5 pt — une demi-largeur de canal en retrait. L'air
autour de lui fait 4,5 pt, exactement comme entre deux pétales, et aucun contour
n'est recouvert. C'est tout : la forme reste un rond.

Une version à pointes a été essayée, une par canal, pour que le centre suive la
roue au lieu d'être posé dessus. Géométriquement elle tenait — 1,90 pt d'air
restant, de 2 à 12 pétales — mais elle était moins belle qu'un rond franc, et
c'est le rond qui est resté. Le rayon seul réglait le défaut.

Deux autotests le tiennent : le retrait vaut bien une demi-largeur de canal, et
la roue redessinée hors écran montre du vide entre le bord du cœur et celui des
pétales.

### L'éclosion, en trois temps

Durée totale 460 ms, 260 ms quand on change d'anneau en cours de glisser.

| | |
|---|---|
| **Le cœur** | 0 → 100 ms. Le moyeu grandit depuis rien avec un léger dépassement (`easeOutBack`). |
| **Les pétales** | 75 → 440 ms. Chaque quartier pousse vers l'extérieur, s'ouvre de 55 % à son angle plein et se redresse de 7°. 25 ms de décalage entre voisins, sens horaire depuis le haut. |
| **Les étiquettes** | 195 → 460 ms. Nom, réglage et taille estimée, 120 ms après que leur pétale s'est posé. |

Animé à la main par un `Timer` à 60 Hz qui pousse une seule valeur de progression dans
la vue, pas par Core Animation : la roue est une vue dessinée d'un bloc, et l'animation
doit continuer à tourner alors qu'une autre app possède le glisser.

## Le motion design

`tools/motion/myosotis.html` — cinq scènes de cinq secondes, en boucle. Un
seul fichier, deux usages : ouvert dans un navigateur il sert à
l'enregistrement pour les réseaux, et `build.sh` le copie dans le bundle sous
`Resources/motion.html`, où la fenêtre « Comment ça marche » l'affiche dans un
`WKWebView`. Pas de seconde version à tenir à jour.

En mode embarqué la page enlève son propre cadre et garde ses cinq boutons de
scène — c'est eux, le « étape par étape ». Le navigateur l'active par le
fragment `#embed`, l'app par un `WKUserScript` injecté avant que le script de
la page ne tourne, parce que `loadFileURL` ne garde pas de fragment.

À ouvrir dans un navigateur : le geste, convertir, les outils, transcrire, les
actions.

### Graver le film

```bash
swift tools/make-film.swift                                  # 1920x1080, 60 i/s, 12 Mb/s
swift tools/make-film.swift forum.mp4 30 1280 720 3500000    # pour une pièce jointe
```

Arguments : sortie, images/s, largeur, hauteur, bits/s. Le débit est ce qui
décide de la taille du fichier, bien plus que la définition : du grain sur des
aplats est ce qu'il y a de plus cher à compresser. 27 s donnent 33 Mo à
12 Mb/s, 5 Mo à 3,5 Mb/s.

Pas un enregistrement d'écran : celui-ci dépend de la machine. La cadence
vacille, le curseur du système passe dans le champ, la fenêtre n'a jamais
exactement la bonne taille, et il faut être devant. L'outil charge la page dans
une `WKWebView` **hors écran**, lui demande une image à l'instant *t* —
`window.__film.seek(t)`, qui ne lit aucune horloge — et pousse la capture dans
un `AVAssetWriter`. **Deux gravures donnent le même fichier**, parce que même le
grain est semé à partir de *t* et non de l'heure qu'il est.

Pas de ffmpeg : H.264 est dans AVFoundation, que l'app utilise déjà pour
convertir. Rien à installer.

Le drapeau `window.__myosotisFilm`, injecté avant que le script de la page ne
tourne, met la page en mode film : le cadre occupe toute la fenêtre, et les
boutons de scène disparaissent — le fichier produit ne doit contenir que
l'image. C'est le troisième mode de la page, après le navigateur et la fenêtre
« Comment ça marche », et le même fichier les porte tous les trois.

La roue n'y est pas redessinée à l'œil : les rayons (62 / 178), l'épaisseur du
plomb (3 pt), les huit verres du thème « vitrail » et surtout le couloir à
**distance constante** sont repris de `WheelView.swift`. Au radius `r`, le
décalage angulaire vaut `asin(4,5 / r)` — c'est ce calcul, et pas un angle
fixe, qui donne les bords parallèles. Si la roue est retouchée dans l'app, les
constantes en tête du script sont les seules à reprendre.

La scène est une vraie fenêtre de dossier, au milieu du cadre. Le fichier qui
joue occupe la case centrale et **ne bouge pas** : la roue s'ouvre *sur lui*,
comme dans l'app — on ne porte rien au milieu de l'écran, on presse une touche
et la roue est là. Le résultat **apparaît dans le dossier**, à côté de
l'original qui reste.

Quatre choses font que ça ne ressemble pas à une animation :

**La pétale allumée est déduite de la position du curseur**, par le même test
d'angle que `WheelView.hitTest` — pas par un minutage. Le curseur sort du
centre vers une pétale, puis **balaie l'arc** à rayon constant jusqu'à la
suivante ; le survol traverse donc les pétales du chemin au lieu de sauter de
l'une à l'autre. Un minutage donnait un changement sec que l'œil lit tout de
suite comme faux.

**Rien ne suit une courbe de Bézier.** L'ouverture de la roue, le rayon du
moyeu et la sortie du curseur passent par `spring(t, omega, zeta)`, un ressort
amorti intégré à la main : avec `zeta < 1` il dépasse et revient, comme tout ce
qui a une masse. Chaque pétale a sa propre raideur (`10,5 - i × 0,25`) et part
34 ms après la précédente, donc **aucune n'atterrit sur la même image** et la
roue se déplie en éventail au lieu de surgir d'un bloc. La fermeture dure
`T.close` = 0,20 s contre `T.open` = 0,64 s à l'ouverture : une interface qui
se referme lentement se lit comme une interface lente.

**Le tremblement de la main est du bruit, pas une boucle.** `hand(t, seed)`
somme trois octaves aux fréquences incommensurables (1, 1+√2, 3√3) : la somme
ne se répète pas à l'œil. Deux sinusoïdes, c'est ce qu'il y avait avant, et
elles se trahissaient en une seconde. Le curseur **dépasse en plus de six pour
cent** le centre de la pétale visée avant d'y revenir — un dépassement qui
reste dans la tranche, puisque la visée arrondit au centre le plus proche.

**Les cinq scènes n'ont pas le même tempo.** Elles tournaient toutes sur
`open: 0,55 · reach: 1,2 · release: 3,2`, et c'est précisément ça qui sonnait
mécanique. Maintenant chacune a ses mesures : la main est sûre sur les outils
et les actions (2,84 à 2,92 s), elle cherche sur la transcription (3,62 s).

Le curseur est **un vrai pointeur macOS**, pas un point lumineux : un halo
blanc flottant ne ressemble à aucune souris. Le cadre porte 5 ‰ de grain
re-semé dix fois par seconde et une vignette : une image parfaitement lisse se
lit comme un rendu, un peu de bruit se lit comme une captation.

Trois partis pris de fond, parce que ce sont les trois choses que l'app fait et
qu'on ne devine pas : la taille du résultat est annoncée **avant** de relâcher,
l'original **reste** (il pâlit pendant le glisser, il ne disparaît pas), et la
transcription s'écrit en local.

La typographie est **SF Pro**, par `-apple-system`. Pas de fonte distante : la
page est chargée depuis le bundle, sans réseau, et un `@import` Google Fonts
tomberait en silence sur un substitut. C'est de toute façon la bonne fonte pour
un film sur une app macOS. Les titres ne sont plus des aphorismes (« On ne
l'ouvre jamais. ») mais ce que la scène montre, et la barre sous le cadre est
faite de libellés soulignés, pas de pastilles.

Côté couleur, l'habillage est **blanc et neutre** — touches allumées, liseré de
la pétale visée, libellés. Aucun beige : il tirait
l'ensemble vers une identité qui n'est pas la sienne. Les verres de la roue,
eux, sont les **valeurs exactes de `Theme.swift`** (les huit du vitrail, et
`#2A5BC9` pour la pétale ouverte), pas une version éclaircie « pour l'écran ».

Les icônes de fichier sont dessinées : une feuille au coin replié, et dedans ce
que le fichier contient — une photo, une onde, des lignes de texte. Des emoji y
étaient avant ; ils changent de dessin d'une machine à l'autre et ne
ressemblent à rien d'imprimable.

## L'icône

`Resources/mark.png` est le dessin d'origine : des traits clairs sur du
transparent. `tools/make-icon.sh` en fabrique `Resources/AppIcon.icns`. Il
recadre d'abord sur l'encre — le fichier source a de larges marges vides, sans
quoi la fleur sortirait minuscule au centre — puis repeint le trait en encre
sombre et le pose sur un carré arrondi presque blanc.

Le carré va **bord à bord**, sans marge. Une marge donne une icône dans
l'icône : macOS applique sa propre forme au carré entier, et un carré arrondi
dessiné en retrait flotte au milieu avec du vide autour. C'est la différence
visible entre une icône bricolée et les autres lignes de la liste
Accessibilité.

Le trait laissé pâle sur un fond sombre avait été essayé d'abord : le fond noir
se voyait plus que le dessin. `./tools/make-icon.sh dark` refait cette version
si besoin.

La teinture se fait dans un calque transparent à part. `.sourceAtop` appliqué
sur l'icône entière repeindrait aussi le fond, qui est déjà opaque à ce
moment-là — ce qui donne un carré plein, et rien d'autre.

À 32 et 64 px le trait est grossi d'une fraction de pixel — le même dessin,
redessiné sur un petit cercle de décalages — sans quoi il tombe sous le pixel et
devient une bouillie grise. Au-delà, il se tient seul.

À 16 px rien de tout ça ne suffit : le trait et le vide qu'il entoure font chacun
moins d'un pixel, et la fleur se remplit. Le dessin y est donc remplacé par sa
silhouette, six pastilles et un cœur, pleins. Même fleur, lisible, plutôt que le
même dessin illisible. Ce n'est pas une taille rare : c'est celle de la liste
Accessibilité dans les Réglages Système.

L'icône de la barre des menus reste le symbole système `circle.hexagongrid`, pas
ce dessin : à 18 px le trait fin devient la même bouillie qu'à 16 px, alors que le
symbole est fait pour cette taille.

## La fenêtre « Comment ça marche »

En 0.13.0 elle s'ouvrait **vide**. La cause n'est pas celle que j'ai cru
d'abord : remonté à l'identique dans un banc d'essai, le `NSTextView` sans
cadre se met en page très bien, parce que `contentView = scroll` le
redimensionne au passage. Ce que je n'ai pas pu reproduire ici, je ne le
raconte pas comme acquis.

Ce qui est corrigé, et qui tient quelle que soit la cause :

- la vue de texte est montée selon la recette complète — cadre de départ réel,
  hauteur libre de croître, largeur épinglée sur la vue défilante, conteneur
  qui suit cette largeur — au lieu d'un `NSTextView()` nu ;
- TextKit 1 explicitement (`usingTextLayoutManager: false`), parce que TextKit 2
  laisse `layoutManager` à nil et rend la hauteur immesurable ;
- **le fond est peint, plus hérité.** `labelColor` est défini contre
  `textBackgroundColor` : les apparier est la seule combinaison dont macOS
  garantit la lisibilité dans les deux thèmes. Une fenêtre qui peint son fond et
  laisse le texte en couleur dynamique espère que les deux s'accordent — et
  c'est exactement ce qui a raté.

Et un test qui l'aurait vu : il ne demande pas « y a-t-il du texte dans le
modèle » (il y en avait : 2 082 caractères) mais **combien de points ce texte
occupe une fois mis en page**. 989 pt à 460 de large, 1 176 pt à 380 — plus
étroit, donc plus haut, ce qui vérifie au passage que le retour à la ligne suit
la largeur.

Rien dans cette app n'est devinable : pas d'icône dans le Dock, pas de fenêtre
principale, et un geste — glisser puis tenir une touche — que personne ne
trouve tout seul.

Elle s'ouvre donc **une fois**, au tout premier lancement, après la demande
d'autorisation. Clé `seenIntro`, posée *avant* l'affichage : un plantage
pendant qu'elle est ouverte ne doit pas la faire revenir à chaque fois. Elle
reste accessible par le menu → *Comment ça marche…*.

`Settings.isSelfTest` la court-circuite, comme pour la politique des
originaux : `--selftest` ne doit jamais ouvrir de fenêtre. Un autotest le
vérifie.

Les deux lignes d'aide en haut du menu restent : elles rappellent, la fenêtre
explique.

## PDF

Tout en natif : CoreGraphics écrit les pages, PDFKit les relit, et le système de texte
d'AppKit lit Word, RTF, ODT, HTML et texte brut. Aucun binaire externe, Word pas requis.

| | |
|---|---|
| **Photo → PDF** | toute la sélection dans un seul PDF, une page par image. A4, Lettre (format US), A5 (demi-A4) ou Image telle quelle (la page fait la taille de l'image, sans marge). Sur un papier nommé, la page suit l'orientation de l'image. |
| **Word → PDF** | `.docx`, `.doc`, `.rtf`, `.odt`, `.html`, `.txt`. Pagination par `NSLayoutManager`, marges de 54 pt. |
| **Document → DOCX / RTF / HTML / TXT** | par les writers d'AppKit. Chaque pétale est grisé si ce build d'AppKit ne sait pas écrire le format. |
| **PDF → JPG / PNG / TIFF** | une image par page, 72 / 150 / 300 dpi. |
| **Alléger un PDF** | seules les images du PDF sont réencodées en JPEG et ramenées à 150 dpi (200 ou 100 en option). Le texte reste du texte, sélectionnable et cherchable ; liens et sommaire sont gardés. C'est le filtre Quartz du « Réduire la taille du fichier » d'Aperçu, avec nos propres réglages. Mesuré : 4,1 Mo → 281 ko sur un PDF texte + photo. |
| **Compresser un PDF (scans)** | chaque page devient une image JPEG à un dpi donné. Brutal : le texte n'est plus sélectionnable. Pour un PDF de scans, où il n'y a que des images de toute façon. |
| **Jamais plus lourd** | pour ces deux pétales, un résultat qui n'est pas plus léger que l'original est effacé et la carte le dit : « pas plus léger que l'original, rien d'écrit ». L'original n'est alors jamais mis à la corbeille. |
| **Fusionner** | plusieurs PDF en un. |
| **Couche texte** | le texte du PDF en `.txt`. Dit explicitement « ce PDF est une image » quand il n'y a pas de couche texte, au lieu d'écrire un fichier vide. |

La taille estimée est **exacte** pour photo → PDF : le PDF est construit en mémoire
avec un `CGDataConsumer`, donc le chiffre affiché est le fichier (écart mesuré 0,0 %).
Pour Word → PDF et les opérations sur PDF, rien n'est affiché : il faudrait faire tout
le rendu pour savoir.

**Limite à connaître** : Word → PDF, c'est la lecture du fichier par AppKit, pas celle
de Word. Le texte, les styles et les tableaux simples passent ; les objets flottants et
les mises en page exotiques, non.

## L'aperçu en bas à droite : ce n'était pas nous

Un aperçu « fichier copié » apparaissait en bas à droite de l'écran à chaque
usage de l'app. L'hypothèse de départ — une conversion qui écrit dans le
presse-papier — était fausse, et un autotest le mesurait déjà : il compte le
`changeCount` autour d'une vraie conversion, avec « Copier le fichier » comme
témoin qui, lui, doit le faire bouger.

Le témoin posé dehors a tranché. Deux fenêtres de 200 s, mêmes gestes :

| | glissers | écritures |
|---|---|---|
| Myosotis quittée | faits | 0 |
| Myosotis lancée | faits | 0 pendant les conversions |

Les seules écritures attrapées étaient d'une autre nature :

```
Finder au premier plan
types : public.file-url, NSFilenamesPboardType, public.png, public.tiff
url   : ~/Desktop/captures écran/Capture d'écran … à 12.38.41.png
```

Capture prise à 12:38:41, écrite dans le presse-papier à 12:38:44. **Trois
secondes de retard** : ce n'est pas `screencapture` qui écrit, c'est quelque
chose qui surveille le dossier. Dans le binaire d'OtterIsland, un gestionnaire
de presse-papier installé sur cette machine : `ScreenshotWatcher`,
`screenshotAutoCopy`, `screenshotPreviewEnabled`, `ScreenshotToastController`.

La corrélation était réelle mais retournée : une capture d'écran était prise à
chaque usage de Myosotis, pour en montrer le résultat. Rien à changer dans le
code.

**Confirmé ensuite par l'observation inverse**, qui est la plus nette des deux :
le dossier de captures est sur le Bureau, et **modifier n'importe quel fichier
qui s'y trouve** déclenche l'aperçu — alors que la même opération sur une photo
rangée ailleurs ne déclenche rien. C'est bien le dossier qui est surveillé, pas
l'action. Un convertisseur qui écrit son résultat à côté de l'original le
déclenche donc chaque fois que l'original est une capture d'écran, et jamais
autrement.

## Pages web

Un `.html` n'est plus un document, c'est un genre à part. Les deux veulent des
choses opposées : un document veut qu'on en sorte le texte, une page veut être
**vue**.

Myosotis lisait déjà l'HTML, par le système de texte d'AppKit. Ce lecteur est
meilleur que sa réputation — mesuré : il respecte les polices, les tailles et
les couleurs. Ce qu'il ne sait pas faire, c'est **mettre en page** : une grille
CSS ressort cellule après cellule, le flex est aplati, et aucun script ne
tourne. Pour une page écrite pour être regardée, le résultat c'est le texte, pas
la page.

La page passe donc par une `WKWebView` hors écran — le même procédé que
`tools/make-film.swift`, qui filme le motion design : une fenêtre posée très
loin de tout écran compose normalement et n'est jamais vue. Ce qui en sort est
ce qu'un navigateur montre.

| Pétale | Ce que ça donne |
|---|---|
| PDF A4 / Letter / A5 | paginé par la machinerie d'impression, donc `@media print` est respecté |
| PDF page entière | une seule page, à la forme du contenu |
| PNG / JPG | la page entière en image, capturée à 2× |
| Bureau 1440 · Tablette 820 · Téléphone 390 | la même page aux largeurs qu'on vérifie vraiment |
| TXT / DOCX / RTF | ce que la page *dit*, par le système de texte |

### Rien n'est téléchargé

Une `WKContentRuleList` bloque tous les schémas sauf `file:` et `data:`.
Convertir une page ne peut donc pas la faire appeler dehors — ni une fonte
distante, ni un mouchard, ni un pixel de suivi. Une page qui veut une fonte
distante rend avec une fonte de repli : c'est le bon compromis pour un
convertisseur qu'on utilise sur des fichiers qu'on n'a pas écrits.

Vérifié à la main, une fois, avec un serveur local : sans la règle la page prend
la feuille distante, avec la règle elle ne la prend pas. **Ce blocage n'a pas de
test automatique** — il en faudrait un serveur dans l'autotest.

### Le piège qui a coûté une heure

`NSPrintOperation.run()` bloque le fil sur lequel il est appelé jusqu'à ce que
le travail soit fini. Pour une `WKWebView`, le travail n'est pas fini tant que
le processus web n'a pas paginé — et il répond sur le fil principal, que `run()`
tient. Les deux s'attendent pour toujours. L'autotest a tourné dix minutes sans
avancer d'une ligne. `runModal` rend la main tout de suite et rappelle plus
tard : le fil principal reste libre pour faire le travail que le rappel attend.

## SVG

Le SVG était dans la liste des choses pas faites, avec la bonne raison : ImageIO
ne le lit ni ne l'écrit. Mais c'était la mauvaise question. WebKit dessine du
SVG depuis vingt ans, et il est déjà dans l'app. Ce qui manquait n'était pas un
moteur, c'était d'admettre qu'**un SVG n'a pas de taille** : il faut la
demander.

Il a donc son propre anneau, à côté de celui des images. Et il y arrive par un
détour qui vaut d'être noté : pour le système, un `.svg` **est** une
`public.image`. Il tombait donc dans l'anneau image, où ImageIO n'en lisait pas
un seul. `MediaKind.of` le reconnaît maintenant avant le test d'image.

| Pétale | Ce que ça donne |
|---|---|
| PNG 2× · 1024 · 2048 · 512 | la transparence est gardée |
| JPG 2× · 1024 · 2048 | sur fond blanc, forcément |
| HEIC 2× · TIFF 2× | |
| PDF | **toujours vectoriel** — pas une image dans un PDF |
| Taille d'icône 1024 · 512 · 256 · 128 | la série dont on a besoin pour un jeu d'icônes |
| Retina 3× · Taille d'origine 1× | |

Les trois tailles d'un même dessin ne s'écrasent pas : le nom porte la largeur.

### La taille annoncée est la taille obtenue

`WKSnapshotConfiguration.snapshotWidth` est en **points**, pas en pixels.
L'image qui revient est donc multipliée par l'échelle de l'écran sur lequel la
fenêtre hors écran se trouve. Mesuré : `snapshotWidth = 100` rend 200 × 100
pixels sur un écran 2×, et 100 × 50 sur un 1×.

Résultat, pendant deux versions : « 1024 px » rendait **2048 px** sur un Mac
Retina. La pétale annonçait une taille qu'elle ne tenait pas, et la sortie
dépendait de la machine. La CI ne voyait rien, parce que son runner est en 1× —
les tests passaient là et échouaient sur un Mac normal.

La capture est maintenant redessinée dans un tampon à la taille exacte. On
descend presque toujours (une capture 2× vers la taille demandée), donc aucun
détail n'est inventé : l'échantillonnage a plus de pixels que la sortie.

`tools/make-film.swift` documentait déjà ce piège exact, avec le commentaire qui
le dit, et le contournait. `WebJobs` ne le faisait pas. La leçon était écrite
dans le dépôt et elle n'avait pas servi.

Depuis, l'autotest **annonce l'échelle de l'écran** dans son en-tête. Un bilan
vert ne veut rien dire si on ne sait pas sur quelle échelle il a tourné.

17 vérifications. Les dimensions exactes à chaque échelle, la proportion gardée
quand on impose une largeur, un pixel bleu échantillonné là où le dessin est
peint — ImageIO ne rendrait rien, donc c'est WebKit qu'on mesure —, l'alpha à 0
là où il n'y a rien, et un PDF fouillé à l'octet pour vérifier qu'il ne contient
aucune image pixellisée. La pétale dit « toujours vectoriel » ; il faut donc le
prouver, pas le promettre.

## L'étagère

### L'alignement, et pourquoi les lignes tombaient au fond

Le panneau listait ses fichiers collés au bas d'une fenêtre vide, chaque croix
posée juste après son nom, donc en escalier. Trois causes, trois corrections.

**Les lignes au fond.** Une vue défilante pose son document depuis le bas tant
que ce document ne dit pas le contraire. Il manquait un `isFlipped` : le
document est maintenant une `FlippedView`, et la liste commence en haut.

**La colonne de croix.** Les trois vues d'une ligne étaient dans une
`NSStackView` horizontale, donc chacune à sa largeur naturelle, et la croix
suivait la fin du nom. Elles sont maintenant contraintes à la main : icône
calée à gauche, croix calée à droite, et le nom seul en priorité d'étreinte
basse — c'est lui qui absorbe la largeur qui reste et lui seul qui se tronque,
**par le milieu**, parce que l'extension est la dernière chose à couper.

**La largeur des lignes.** Une pile verticale alignée à gauche laisse chaque
vue à sa largeur propre : sans une contrainte de largeur sur la pile, une
colonne de croix alignées est impossible par construction.

Au passage : le pied de page (le compte et « Vider l'étagère ») est sorti de la
zone défilante, chaque ligne a sa forme arrondie et s'éclaire au survol, la
taille du fichier est affichée, et un double-clic révèle le fichier dans le
Finder — l'étagère garde des chemins, pas des copies, donc « il est où
vraiment ? » est la question qu'elle doit savoir répondre.

Un glisser doit se faire d'un seul geste : la destination doit être à l'écran
avant de commencer. Si elle est derrière une autre fenêtre, dans un autre
bureau, ou pas encore ouverte, c'est bloqué.

L'étagère coupe le geste en deux. Tu déposes, tu vas chercher la destination
tranquillement, tu reprends.

| | |
|---|---|
| **Déposer** | la pétale « Étagère » (⇧⌃), ou glisser directement dans le panneau. |
| **Reprendre** | glisser une ligne hors du panneau. Le fichier **part** : la ligne disparaît avec lui. |
| **Persistance** | des chemins, pas des bookmarks. Un fichier déplacé derrière notre dos doit disparaître de l'étagère, pas être suivi ailleurs. Une ligne dont le fichier n'existe plus n'est pas affichée. |
| **Le panneau** | flottant, non activant, mais ordinaire : il doit accepter les clics, démarrer ses propres glissers et recevoir des dépôts — contrairement à la roue, qui ignore la souris exprès. |
| **L'ouvrir** | menu de la barre → *Étagère*. L'entrée porte le compte (« Étagère — 2 fichier(s) »), ce qui suffit à savoir que la pétale a marché. |
| **Sortir déplace** | réglage, **allumé par défaut**. Avant, le masque de glisser était `[.copy, .move, .generic]`, donc c'était le dossier d'arrivée qui décidait : déposer sur le même disque déplaçait, déposer sur un autre copiait. Même geste, deux résultats, et aucun moyen de savoir lequel. Le masque ne contient plus qu'une opération, celle du réglage. |
| **La ligne morte** | quand un fichier était déplacé, la ligne restait et pointait vers un chemin vide. `draggingSession(_:endedAt:operation:)` la retire maintenant si l'opération s'est faite en `.move`. |
| **L'ouvrir au dépôt** | réglage, **éteint par défaut** : une fenêtre qui apparaît toute seule à la fin d'un geste gêne plus souvent qu'elle n'aide. Allumé, le panneau se montre dès que la pétale « Étagère » gare un fichier. |

## Recettes et dossiers surveillés

Une **recette** est une pétale nommée et gardée. Un **dossier surveillé** est un
dossier à qui on a collé une recette : tout ce qui y tombe est converti.

Une recette s'enregistre depuis le menu, à partir de la dernière action faite
dans la roue. Elle est stockée comme l'est la dernière action — par sa place
dans un anneau plus l'étiquette vue à l'écran — pour la même raison : si les
anneaux changent de forme d'une version à l'autre, l'étiquette ne correspond
plus et la recette est marquée périmée au lieu de tirer la mauvaise pétale.

| | |
|---|---|
| **FSEvents** | pas un minuteur. C'est ce que le système fait déjà tourner pour Spotlight, ça survit à la veille, et ça dit quels chemins ont changé au lieu de nous faire parcourir le dossier. Démarré à `kFSEventStreamEventIdSinceNow` : rejouer l'historique du dossier à chaque lancement reconvertirait tout. |
| **La boucle, évitée** | les résultats vont dans un sous-dossier `Converti/`, exclu de la surveillance. Convertir sur place déposerait un fichier dans le dossier surveillé, ce qui réveillerait la surveillance, qui le convertirait, sans fin. C'est la seule raison d'être de ce sous-dossier. |
| **Fichier encore en écriture** | on attend que la taille arrête de bouger (jusqu'à 8 s). Un fichier en cours de copie a une taille qui change, et le convertir à moitié écrit donne du déchet. |
| **Traité une fois** | empreinte chemin + taille + date de modification, **liens symboliques résolus** : FSEvents annonce `/private/var/…` là où le même dossier est aussi joignable en `/var/…`, et les deux écritures compteraient sinon pour deux fichiers différents. Modifie le fichier et il compte comme neuf, ce qui est le comportement voulu. Marqué **avant** la conversion, pas après : une pétale qui échoue ne doit pas être retentée à chaque événement pour l'éternité. |
| **Un à la fois** | convertir quatre fichiers en parallèle sur un portable est plus lent que les faire à la suite, et la carte de progression ne peut dire qu'une chose. |
| **L'original** | reste dans le dossier surveillé. La règle « Originaux » du menu ne s'applique pas ici. |
| **Sortie redirigée** | `Converter.destinationOverride` est un `@TaskLocal`, pas une propriété stockée : deux conversions simultanées ne peuvent pas lire la destination l'une de l'autre. |

## Deux langues

L'interface est en français ou en anglais. **Menu de barre → Langue** : *Suivre
le système*, *Français*, *English*. Par défaut Myosotis suit le système : une
langue système qui commence par `fr` donne le français, tout le reste l'anglais.

Le choix est appliqué tout de suite. Les titres du menu ont été résolus au
moment où le menu a été construit, donc changer de langue reconstruit le menu
entier plutôt que de le parcourir ; le panneau de l'étagère est réétiqueté de la
même façon.

### Pourquoi une table Swift et pas des `.strings`

Myosotis n'a pas de projet Xcode : le bundle est assemblé à la main par
`build.sh`. Deux conséquences.

| | |
|---|---|
| **`--selftest` n'a pas de bundle** | il tourne sur l'exécutable nu, où `Bundle.main.localizedString` rendrait la clé telle quelle. Le français ne serait donc jamais testé. Une table compilée dans le binaire se comporte pareil dans le bundle et en dehors. |
| **Les clés sont le texte anglais** | une clé oubliée retombe sur de l'anglais lisible, pas sur un identifiant visible à l'écran. |
| **Mais le système, lui, lit le bundle** | les alertes d'autorisation sont dessinées par macOS depuis `Info.plist`, hors de portée d'une table Swift. Ces quelques chaînes-là ont donc de vrais `.lproj` : `Resources/en.lproj/InfoPlist.strings` et `fr.lproj`, copiés par `build.sh`. |

`./tools/check-strings.sh` compare les clés `L("…")` des sources à la table :
toute clé manquante ou inutilisée fait sortir le script en erreur. 191 clés
aujourd'hui, 0 manquante, 0 inutilisée.

Le `--selftest` reste en français : c'est de la sortie de développement, pas de
l'interface.

### Le dossier de sortie, qui change de nom

`Converti/` devient `Converted/` en anglais. Du coup la surveillance ignore
**les deux** noms, pas seulement celui de la langue en cours : sinon, quelqu'un
qui change de langue verrait l'ancien dossier traité comme une nouvelle arrivée,
et la boucle que ce sous-dossier existe précisément pour éviter reviendrait.

## Transcription, en local

Audio ou vidéo → `.txt` ou `.srt`. Par le framework `Speech` d'Apple, avec
`requiresOnDeviceRecognition` **toujours** activé, jamais relâché.

C'est le point important : sans ce réglage, `Speech` a le droit d'envoyer l'audio
aux serveurs d'Apple. Un convertisseur qui marche hors-ligne ne doit pas se
mettre à téléverser les fichiers de l'utilisateur parce qu'un pack de langue
manque. Quand une langue n'est pas disponible hors-ligne, la pétale le dit et
n'écrit rien — elle ne se rabat pas sur le réseau.

| | |
|---|---|
| **Langue** | celle du système par défaut. `français` et `english` en réglages. 62 langues reconnues sur cette machine, `fr-FR` et `en-US` vérifiées disponibles hors-ligne. |
| **Vidéo** | l'audio est exporté à part d'abord. Donner le film directement à `Speech` marche selon le conteneur et échoue en silence sinon. |
| **SRT** | les segments portent chacun un horodatage et une durée. Les cues sont groupées, coupées à une fin de phrase quand il y en a une, sinon à 5,5 s ou 84 caractères. Timecode `HH:MM:SS,mmm` — virgule, pas point. |
| **Autorisation** | demandée au premier usage (`NSSpeechRecognitionUsageDescription`). Tant qu'elle n'est pas accordée, l'auto-test saute la partie réelle au lieu de bloquer sur une boîte de dialogue. **Et elle ne survit pas à une recompilation** : l'app étant signée par un certificat local, TCC épingle l'empreinte du binaire au lieu du certificat. Chaque `build.sh` la remet à zéro, donc la partie réelle est à redemander après chaque build. L'autorisation d'accessibilité, elle, tient. |
| **Garde-fou** | 10 minutes par fichier. Une tâche de reconnaissance bloquée n'a ni erreur ni fin, et condamnerait la pétale. |

## Lecture à voix haute, en local

Un document (`.txt`, `.md`, `.rtf`, `.docx`, `.odt`…) ou un PDF → `.m4a`. Par
`AVSpeechSynthesizer`, avec les voix déjà installées pour VoiceOver et le
Contenu énoncé. Le son est écrit dans le fichier, jamais joué.

| | |
|---|---|
| **Langue** | détectée dans le texte (`NaturalLanguage`). `français` et `english` en réglages pour forcer. |
| **Voix** | la meilleure installée pour la langue : premium, puis améliorée, puis celle du système. Les voix gadget (Bells, Boing…) et Eloquence ne servent qu'en dernier recours. |
| **Voix basique** | la carte de résultat le dit. Une voix premium se télécharge dans Réglages Système → Accessibilité → Contenu énoncé → Voix du système → Gérer les voix. |
| **Long texte** | découpé par paragraphes, environ 1 500 caractères par morceau. La carte suit l'avancement. |
| **Garde-fou** | 20 s sans un seul échantillon et le morceau est abandonné : une voix listée mais pas vraiment installée ne bloque pas la pétale. |
| **Mesuré** | une phrase de 6,3 s générée en 0,8 s, voix Thomas, sur M-series. |

## CSV, JSON et data URI

Un `.csv`, `.tsv` ou `.json` a son propre anneau : **JSON** (indenté ou compact),
**CSV** (virgules, ou **Excel** : points-virgules, CRLF et BOM pour que les accents
passent), **TSV**. Les trois marchent depuis n'importe lequel des trois.

| | |
|---|---|
| **Ordre des colonnes** | gardé. Le JSON est lu par un analyseur maison : `JSONSerialization` oublie l'ordre des clés, et l'ordre des clés est l'ordre des colonnes. |
| **Types** | une cellule devient nombre ou booléen seulement si rien ne se perd : `045`, `1e3` et un identifiant à 20 chiffres restent du texte. |
| **JSON → CSV** | liste d'objets (colonnes = union des clés, dans l'ordre), liste de listes, ou liste de valeurs. Un tableau imbriqué reste en JSON dans sa cellule. |
| **Encodage** | UTF-8, puis Windows-1252 (un CSV sorti d'Excel français), puis Latin-1. |
| **Erreur** | un JSON cassé dit la ligne et la colonne. Un JSON qui n'est pas une liste le dit aussi. |

**Data URI** : dans l'anneau outils des images et des SVG. `data:…;base64,…` brut,
ou prêt à coller en CSS (`url(…)`) ou en HTML (`<img>`). Au-delà de 32 Ko la
carte prévient que c'est lourd à intégrer ; au-delà de 10 Mo rien n'est copié.

## Audio : le débit AAC n'est qu'une demande

La pétale M4A dit « AAC 256k ». Ce n'est pas un contrat : AAC refuse un débit
trop haut pour la source. À 22 050 Hz mono — ce que `say` écrit, ce que sont la
plupart des mémos vocaux — le plafond est **64 kbps**. Au-dessus,
`AVAudioFile(forWriting:)` ne renvoie pas un fichier médiocre : il refuse de
s'ouvrir. La conversion échouait donc d'un bloc sur une voix, alors qu'elle
marchait sur de la musique en 44 100 Hz stéréo.

Plutôt que de porter ma propre table de débits, je demande à l'encodeur.
Configuré avec le vrai taux d'échantillonnage et le vrai nombre de canaux,
`kAudioConverterApplicableEncodeBitRates` liste ce qu'il accepte ; on garde le
meilleur débit au plus égal à celui demandé. Mesuré sur cette machine :

| source | plafond AAC |
|---|---|
| 8 000 Hz mono | 24 kbps |
| 22 050 Hz mono | 64 kbps |
| 44 100 Hz mono | 256 kbps |
| 44 100 Hz stéréo | 320 kbps |

L'estimation de taille passe par le même calcul. Sans ça la pétale annonçait
64 ko là où le fichier en fait 18 — quatre fois trop, parce qu'elle croyait au
256k demandé.

Un M4A dont l'atome `moov` manque fait quand même sa taille sur le disque :
l'auto-test rouvre donc le fichier produit et vérifie sa durée, au lieu de se
contenter de peser.

## RAW, icônes, GIF, archives

| | |
|---|---|
| **RAW** | macOS lit 29 formats raw. La détection passe avant `public.image`, parce que tout type raw s'y conforme aussi. Le développement est celui de macOS : on ré-encode ce qu'ImageIO rend. Les qualités sont un cran au-dessus de celles de l'image, le raw étant le négatif — c'est le seul encodage qu'il aura. **Non testé de bout en bout : aucun fichier raw sur cette machine.** |
| **Icône** | `.icns` par `iconutil`, les dix faces de 16 à 1024 px, @2x comprises. Le writer `.icns` d'ImageIO laisse tomber 64 et 1024 sans rien dire (mesuré) : il ne sert que de secours, et les tests disent lequel des deux a tourné. `.ico` par ImageIO, six tailles de 16 à 256. Une image non carrée est centrée sur de la transparence, pas déformée. |
| **GIF animé** | écrit par ImageIO, donc sans rien à installer. Depuis une vidéo (`AVAssetImageGenerator`), depuis une séquence EXR, ou depuis plusieurs images glissées ensemble. Plafonné à 300 images ; une séquence plus longue est échantillonnée, pas tronquée. Les délais GIF sont en centièmes de seconde, donc 12 i/s devient 0,08 s. ffmpeg construit une meilleure palette et reste proposé en réglage quand il est là. |
| **PSD** | en réglage de la pétale TIFF. ImageIO sait l'écrire ; une couche, pas un montage. |
| **AirDrop / Déplacer / Terminal** | `NSSharingService(named: .sendViaAirDrop)`, un `NSOpenPanel` de dossier puis `moveItem` (qui copie-puis-délie tout seul d'un volume à l'autre), et `Terminal.app` — pas iTerm : il n'y a pas de « terminal par défaut » à demander au système. Les trois activent l'app, parce qu'une feuille de partage et un sélecteur de fichier veulent une app au premier plan, et que Myosotis n'a normalement aucune fenêtre. Le message dit « AirDrop ouvert », pas « envoyé » : ce qui part ensuite est entre l'utilisateur et l'autre machine. |
| **Archives** | `.zip` par `ditto` (il garde les forks), `.tar` / `.tgz` / `.tbz` / `.txz` / `.tar.gz` par `tar`. Un `.gz` seul n'est pas une archive et n'est pas proposé. L'extraction crée un dossier à côté, jamais par-dessus : deux extractions de suite donnent `nom` puis `nom (1)`. « Lister » copie la liste dans le presse-papier, parce qu'une carte de résultat ne peut pas la contenir. |

## Choix techniques

**Les frameworks système d'abord, ffmpeg en appoint.** macOS écrit nativement
JPEG, PNG, TIFF, HEIC, AVIF **et EXR** (ImageIO), encode H.264, HEVC et toutes
les variantes ProRes via VideoToolbox, et écrit WAV, AIFF et AAC (CoreAudio).
Donc pas de dépendance pour les chemins courants, pas de binaire GPL à embarquer
et à signer, et la conversion HDR→SDR est gratuite.

ffmpeg ne sert que pour ce que le système ne sait pas faire : WEBP, AV1, WEBM,
GIF, MP3, FLAC, OPUS, DNxHR, les filtres audio — **et tout le DPX**. Vérifié sur
cette machine : ImageIO ne déclare aucun type DPX, pas même un UTType. L'EXR,
lui, passe en natif (`com.ilm.openexr-image`, lecture et écriture).

Cherché dans `Contents/Resources/ffmpeg` du bundle, puis `/opt/homebrew/bin`,
`/usr/local/bin`, `/opt/local/bin`. Pour l'embarquer : poser un binaire dans
`vendor/ffmpeg`, `build.sh` le copie.

**Le drag.** Windows offre un hook que macOS n'a pas. On combine deux choses :
un `CGEventTap` de session pour la souris et les modificateurs, et le presse-papier
de glisser (`NSPasteboard(name: .drag)`), lisible *pendant* le glisser. La roue
n'a donc pas besoin d'être une cible de dépôt : elle ignore la souris, ne prend
jamais le focus, et toutes les positions viennent du tap.

**GPU.** NVENC n'existe pas sur Mac ; VideoToolbox le remplace et fait le travail
en matériel sur Apple Silicon. AV1 en encodage matériel seulement sur M3 et au-delà,
d'où le passage par ffmpeg (libsvtav1, logiciel).

**Débit AAC.** `AVAudioFile` ignore `AVEncoderBitRateKey` et encode l'AAC en VBR
qualité : sur du matériau dense il dépassait du double le débit demandé. Le chemin
M4A passe donc par un couple `AVAssetReader`/`AVAssetWriter`, qui l'honore
vraiment (281 kbps mesurés pour 256k demandés). Une pétale « 256k » tient sa
promesse.

**Profondeur.** Les EXR arrivent en float 32 bits. ProRes 4444 passe par des
pixel buffers `64RGBALE` (16 bits par canal) avec repli automatique en 8 bits si
l'encodeur refuse ; le message de fin dit lequel a servi. Les sorties PNG/TIFF
sont redessinées à la profondeur annoncée, dans les deux sens.

**« < 25 Mo »** s'appuie sur `fileLengthLimit` d'AVAssetExportSession plutôt que
sur un calcul de bitrate maison.

## Tests

```
./build.sh && dist/Myosotis.app/Contents/MacOS/Myosotis --selftest /tmp/myosotis-test
```

Douze phases, sortie 0 si tout passe :

1. **Géométrie de la roue** — hit test angulaire à froid, sans fenêtre : pétale du
   haut, sens horaire, centre = annulation quand il n'y a rien à rejouer, et
   l'anneau de réglages (ouvert,
   fermé, sur une autre pétale). Visé sur les métriques vivantes de la vue, pas
   sur des rayons écrits en dur, pour que la roue reste réglable sans réécrire
   ses tests. Vérifie aussi les invariants du découpage : le couloir mesure la
   même largeur au moyeu et à la pointe (9,00 pt des deux côtés), y compris dans
   la bande des réglages, et l'éclosion ne déplace jamais la cible sous la souris.
2. **Matrice de pétales** — fixtures fabriquées sur place (PNG en dégradé, 2 s de
   sine + bruit, clip H.264 720p muxé avec son, séquence EXR de 12 images avec un
   trou volontaire en 1005, un document multi-pages dans chaque format que ce
   build d'AppKit sait écrire — `.txt`, `.rtf` et un vrai `.docx` —, et deux PDF
   avec couche texte), puis chaque pétale **et chaque option** tirée dessus.
   L'anneau PDF reçoit les deux fichiers d'un coup, parce que « Fusionner » en
   exige deux.
3. **Vérifications de sortie** — une pétale seule dans un dossier vide, puis on
   mesure : la qualité JPG change bien la taille, l'option 720 px donne bien
   720 px, le débit AAC change bien le fichier, et PNG 16 / PNG 8 sortent bien à
   la profondeur annoncée. Le plafond AAC est vérifié sur quatre formats de
   source, et une voix en 22 050 Hz mono est convertie puis **relue** pour que sa
   durée soit constatée, pas déduite de sa taille.
4. **PDF** — on relit le résultat au lieu de constater qu'un fichier est sorti :
   une page par image, format de page A4 à 1,5 pt près, page aux pixels de
   l'image en mode « pixels », un document de 60 paragraphes qui pagine sur 3
   pages et dont le texte est retrouvable dans le PDF produit, 72 dpi plus léger
   que 300 dpi à nombre de pages égal, les pages qui s'additionnent à la fusion,
   et un PDF sans texte qui refuse l'extraction au lieu d'écrire un fichier vide.
5. **Justesse des estimations** — pour chaque cas, on lance l'estimation *et* la
   conversion réelle sur le même fichier, et on compare. « exact » doit tomber à
   l'octet, « ≈ » dans sa tolérance, « ≤ » ne doit jamais passer sous le fichier
   réel. Inclut une image de 17,7 Mpx, pour vérifier que les formats abordables
   restent exacts et que celui qui dépasse le budget n'annonce rien.

6. **Icônes, PSD, GIF, archives, répétition** — on relit chaque sortie : le
   nombre de faces et la plus grande taille de l'`.icns`, les six tailles de
   l'`.ico`, le PSD relu par ImageIO à la largeur de la source, le GIF et ses
   quatre images avec un délai de 0,10 s et une boucle infinie, l'archive listée
   puis extraite avec contenu intact et sans recouvrement à la deuxième
   extraction, le routage RAW sur `.cr2` et `.arw`, la répétition qui se retrouve,
   s'écarte quand son étiquette a vieilli ou que son index sort de l'anneau, ne
   s'offre pas sur un autre type de fichier — et le cœur qui répond `.hub` quand
   il y a quelque chose à rejouer, `.none` sinon.
7. **Clavier** — le mapping lu depuis de vrais `CGEvent`, donc par code de
   touche et pas par caractère : les quatre flèches, Espace, ⇥, ⏎ et celui du
   pavé numérique, ⎋, et une lettre qui ne doit **rien** faire ni être avalée.
   Plus le marquage de l'Échap que Myosotis poste elle-même : sans lui il se
   lirait comme une annulation de l'utilisateur et la roue se fermerait à
   chaque lancement. Puis la **règle de déplacement** elle-même, visée sur les
   angles de la vue et pas sur des degrés écrits à la main : sur une roue de 8
   pétales, les quatre flèches depuis la pétale du haut, du bas, de droite et de
   gauche, soit seize cas, plus les quatre depuis une pétale en diagonale. Le
   cas qui a motivé la réécriture est dedans : en bas, « → » doit aller vers la
   droite de l'écran, là où l'ancien mappage allait à l'index suivant, donc vers
   la gauche. Et l'invariant qui compte, vérifié sur **chaque** pétale de
   **chaque** taille d'anneau que la roue peut afficher, de 2 à 12 : d'où qu'on
   soit, les réglages sont atteignables à la flèche et l'anneau tourne des deux
   côtés — 77 pétales, 308 appuis. C'est précisément ce que la première version
   cassait sur les pétales en diagonale. Puis le même invariant **dans** la
   bande dépliée, où le défaut a mordu une deuxième fois : chaque tuile, de
   chaque taille de bande de 1 à 5, sur chaque pétale, de chaque taille
   d'anneau — 1 155 tuiles, 4 620 appuis — doit pouvoir revenir à l'anneau, doit
   défiler des deux côtés, et aucune flèche ne doit prétendre sortir plus loin.
8. **Transcription** — le timecode SRT est de l'arithmétique pure, donc vérifié
   toujours (zéro, 1,5 s, plus d'une heure, un temps négatif). Puis, si
   l'autorisation est accordée, le bout en bout : une phrase prononcée par
   `/usr/bin/say` — même texte à chaque exécution, rien à embarquer — reconnue
   en `.txt`, puis en `.srt` dont on relit la forme (numérotation, ligne
   `-->`, millisecondes après une virgule et pas un point, cues séparées par une
   ligne vide), puis la même phrase muxée sur un clip muet pour exercer le
   chemin vidéo. Sans autorisation, cette partie est **ignorée**, pas réussie.
9. **Étagère, recettes, dossiers surveillés** — l'étagère : ajout, doublon
   refusé, fichier inexistant refusé, et un fichier supprimé derrière notre dos
   qui disparaît de la liste. Les recettes : fabriquée depuis la dernière
   action, résolue en pétale, écartée quand son étiquette a vieilli ou que son
   index sort de l'anneau, et supprimer une recette libère bien les dossiers qui
   s'en servaient. Puis un **vrai** dossier surveillé : on y dépose un fichier,
   on attend que FSEvents le remarque, et on vérifie que le résultat est arrivé
   dans `Converti/` et **pas** à côté de la source, que l'original est toujours
   là, qu'il est marqué traité — et qu'après deux secondes de plus rien de
   nouveau n'est apparu, c'est-à-dire que le résultat n'est pas reconverti en
   boucle. Tout ce que cette phase touche dans les préférences est sauvegardé
   et remis en place.
10. **Mise à jour** — tout ce qui se décide sans réseau. La comparaison de
   versions, y compris les cas qu'une comparaison de chaînes rate (0.2.10 contre
   0.2.9, 1.0.0 contre 0.99.99, le « v » du tag, une version courte complétée par
   des zéros). Puis la lecture de la réponse de GitHub sur des JSON enregistrés :
   la bonne release, le `.zip` et pas la première pièce jointe venue, un
   brouillon ignoré, une release sans zip qui ne donne rien, du JSON qui n'en est
   pas. Et deux garde-fous : sans bundle il n'y a pas de version installée — une
   app sans version ne doit jamais conclure que tout est plus récent qu'elle — et
   l'exigence de signature nomme bien l'identifiant et le certificat. Le
   téléchargement et l'échange ne sont pas joués ici : ils demandent une vraie
   release, et un test qui en simulerait une testerait la simulation.
11. **Les deux langues** — les 191 traductions, une par une, pas un
   échantillon : chaque valeur française porte les mêmes `%@` et `%d`, dans le
   même ordre, que sa clé (une inversion est un crash dans `String(format:)`,
   pas un défaut cosmétique) ; aucune n'est vide ; aucune n'est restée identique
   à l'anglais, sauf celles qui le sont exprès (`remux`, `Mono`, `1 s`,
   `archive`…) et qui sont listées nommément, pour qu'un oubli ne puisse pas se
   cacher parmi elles. Puis la résolution : « suivre le système » tombe bien sur
   une vraie langue, les deux choix explicites tiennent, une clé absente retombe
   sur l'anglais, les arguments se placent. Puis **toutes** les pétales de
   chaque anneau pour chacun des 9 types de média, dans les deux langues. Enfin
   les surfaces qui lisent une valeur stockée plutôt qu'un littéral — noms de
   thèmes, langues, politique des originaux, angles — et le nom du dossier de
   sortie, qui doit changer avec la langue *et* rester reconnu sous ses deux
   orthographes.
12. **Les originaux** — la corbeille est bien la corbeille : le fichier quitte son
   dossier, il est toujours là dans la corbeille, son contenu est intact. Plus
   les pétales qui ne doivent jamais consommer leur source. Et une empreinte
   SHA-256 de chaque entrée avant et après **chacune** des ~280 pétales tirées :
   « aucun fichier source modifié ou supprimé » est mesuré, pas affirmé.

Les pétales indisponibles sur la machine sont comptées « ignoré », pas « échec ».

Dernier passage (Apple Silicon, sans ffmpeg) : **371 ok, 0 échec, 87 ignoré**
depuis le bundle, 370 en exécutable nu — l'écart est la version installée, qui
n'existe que dans un bundle.

Les 87 ignorés, et pourquoi :

| | |
|---|---|
| pétales ffmpeg | ffmpeg n'est pas installé |
| AirDrop, Déplacer, Terminal, Finder | ouvriraient une feuille, un sélecteur ou une app, et attendraient un clic |
| Texte, Sous-titres | testées à part, sur un fichier parlé — la fixture audio est une sinusoïde, et « aucune parole reconnue » est la bonne réponse, pas un échec |
| transcription réelle | autorisation de reconnaissance vocale pas encore accordée |
| Étagère | testée à part, pour ne pas laisser les fixtures sur l'étagère de l'utilisateur |
| développement RAW | aucun fichier raw sur la machine |
Codecs vérifiés à la main : `avc1`, `hvc1`, `apcn`, `ap4h`, `apcs`, `aac`, `lpcm`.

## Fichiers

| | |
|---|---|
| `Sources/Myosotis/main.swift` | point d'entrée, `--selftest` ou app normale |
| `Sources/Myosotis/AppController.swift` | item de barre de menus, permission, câblage |
| `Sources/Myosotis/DragMonitor.swift` | event tap + lecture du presse-papier de glisser |
| `Sources/Myosotis/WheelController.swift` | le `NSPanel` flottant, coordonnées, temporisation du survol |
| `Sources/Myosotis/WheelView.swift` | dessin de la roue, découpage des quartiers, éclosion, hit test |
| `Sources/Myosotis/Strings.swift` | la table de traduction et `L("…")` |
| `Sources/Myosotis/HelpWindow.swift` | la fenêtre « Comment ça marche », premier lancement et menu |
| `Sources/Myosotis/Theme.swift` | Nuit / Vitrail / Spectre, angles droits ou arrondis, persistance |
| `Sources/Myosotis/ThemeSwatch.swift` | les vignettes d'aperçu du menu Apparence |
| `tools/make-icon.swift` | fabrique `AppIcon.icns` à partir de `Resources/mark.png` |
| `Sources/Myosotis/Updater.swift` | releases GitHub, signature, échange du bundle |
| `Sources/Myosotis/UpdateController.swift` | la ligne du menu, la confirmation, la barre |
| `Sources/Myosotis/MediaKind.swift` | image / RAW / vidéo / audio / séquence / document / PDF / archive |
| `Sources/Myosotis/Petals.swift` | les anneaux et leurs options, par type de média |
| `Sources/Myosotis/Converter.swift` | dispatcher async, chemins de sortie, ffmpeg, ZIP |
| `Sources/Myosotis/ImageJobs.swift` | ImageIO |
| `Sources/Myosotis/AVJobs.swift` | AVFoundation / VideoToolbox / CoreAudio |
| `Sources/Myosotis/PDFJobs.swift` | CoreGraphics, PDFKit, système de texte d'AppKit |
| `Sources/Myosotis/LoginItem.swift` | « Ouvrir au démarrage », et les trois états de macOS |
| `Sources/Myosotis/WebJobs.swift` | pages web et SVG rendus par WebKit, hors écran et hors ligne |
| `Sources/Myosotis/IconJobs.swift` | `.icns` par iconutil, `.ico` par ImageIO |
| `Sources/Myosotis/GIFJobs.swift` | GIF animé par ImageIO, depuis vidéo / séquence / images |
| `Sources/Myosotis/Archives.swift` | extraire et lister, par `ditto` et `tar` |
| `Sources/Myosotis/SpeechJobs.swift` | transcription hors-ligne, TXT et SRT |
| `Sources/Myosotis/VoiceJobs.swift` | lecture à voix haute hors-ligne, M4A |
| `Sources/Myosotis/DataJobs.swift` | CSV ↔ JSON, data URI |
| `Sources/Myosotis/FileActions.swift` | AirDrop, déplacer vers…, Terminal ici |
| `Sources/Myosotis/Shelf.swift` | l'étagère : stockage, panneau, glisser sortant |
| `Sources/Myosotis/Recipes.swift` | une pétale nommée et gardée |
| `Sources/Myosotis/FolderWatcher.swift` | un flux FSEvents par dossier |
| `Sources/Myosotis/WatchedFolders.swift` | stockage + conversion à l'arrivée |
| `Sources/Myosotis/Settings.swift` | sort de l'original, dernière action rejouable |
| `Sources/Myosotis/FrameSequence.swift` | détection de séquence, padding, trous |
| `Sources/Myosotis/SequenceJobs.swift` | séquence → film, stills, planche contact |
| `Sources/Myosotis/SizeEstimator.swift` | taille attendue, avec son niveau de confiance |
| `Sources/Myosotis/ToastController.swift` | carte de progression / résultat |
| `Sources/Myosotis/SelfTest.swift` | fixtures, matrice, géométrie, vérifications |
| `Resources/en.lproj`, `fr.lproj` | les seules chaînes que le système lit lui-même |
| `tools/check-strings.sh` | clés `L("…")` des sources ↔ table de traduction |
| `tools/make-signing-identity.sh` | le certificat qui fait survivre l'autorisation |
| `tools/release.sh` | construit, vérifie la signature, publie la release et son empreinte |
| `.github/workflows/ci.yml` | les mêmes vérifications, en public, à chaque poussée |
| `tools/motion/myosotis.html` | le film : navigateur, fenêtre d'aide, gravure |
| `tools/make-film.swift` | grave ce film en .mp4, hors écran, sans ffmpeg |
| `CHANGELOG.md` | ce que chaque version a changé, build par build |

## Pas encore fait

- Fenêtre file d'attente + historique
- Mode sans glisser (double-tap sur la sélection du Finder)
- Développement RAW 16 bits (pour l'instant on ré-encode ce que rend ImageIO)
- WEBP en sortie : ImageIO le lit mais ne l'écrit pas, ffmpeg reste nécessaire
- Outils image de l'original : rogner, dégradé, flèche, lumière, lire le texte,
  masquer les visages
- Envoi iPhone (AirDrop plutôt que LocalSend sur Mac ?)
- Roue configurable, apps où la roue reste fermée
- Notarisation, .dmg

## Licence

**MIT** — voir [LICENSE](LICENSE). © 2026 Jules Becker — Human Love Digital.

N'importe qui peut s'en servir, le modifier, le redistribuer, y compris
commercialement, à condition de garder la mention de copyright. Le logiciel est
fourni sans garantie.

ffmpeg n'est pas embarqué : il s'installe par Homebrew, chez l'utilisateur. Sa
licence ne porte donc pas sur ce qui est distribué ici. Si un binaire finissait
dans `vendor/`, ce ne serait plus vrai.

L'icône du balai (« Vider ») vient de [UIcons by Flaticon](https://www.flaticon.com/uicons)
(Regular Rounded, `fi-rr-broom`), sous la licence Flaticon, qui demande ce crédit.
