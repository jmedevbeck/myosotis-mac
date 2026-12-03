Un convertisseur de fichiers qui tient dans une roue. On ne l'ouvre jamais : on
glisse un fichier, on tient une touche, une roue s'ouvre **sous la souris**, on
relâche sur une pétale. Le résultat est écrit à côté de l'original, qui reste.

---

## Avant d'installer — à lire

Myosotis est signée avec un certificat **local**, pas notarisée par Apple. Il
n'y a pas de compte Apple Developer derrière ce projet. Au premier lancement,
macOS la bloque et dit qu'elle « ne peut pas être ouverte ». Ce n'est pas un bug,
et ce n'est pas un avertissement à balayer : c'est Gatekeeper qui fait son
travail sur un logiciel qu'Apple n'a pas vérifié. Le code est ouvert, vous
pouvez le lire avant de faire confiance.

1. Mettre `Myosotis.app` dans `/Applications`.
2. **Clic droit** sur l'app → **Ouvrir**, puis **Ouvrir** dans la boîte.
3. Si le bouton n'apparaît pas : Réglages Système → Confidentialité et sécurité
   → descendre jusqu'au message sur Myosotis → **Ouvrir quand même**.

Le zip vient d'un navigateur, donc macOS y pose un attribut de quarantaine. Pour
l'enlever :

```bash
xattr -d com.apple.quarantine /Applications/Myosotis.app
```

Puis **cocher Myosotis** dans Réglages Système → Confidentialité et sécurité →
*Contrôle de l'appareil et accès aux données*. macOS ne donne à une app aucun
moyen de savoir qu'un glisser est en cours : Myosotis écoute la souris et les
modificateurs, et c'est cette écoute qui demande l'autorisation. Elle ne tape
jamais à votre place et ne lit jamais ce que vous tapez.

## Il faut

- **macOS 13** ou plus récent
- un Mac **Apple Silicon** (le binaire est arm64 ; pas de version Intel)
- `ffmpeg` **en option** : sans lui, pas de WEBP, VP9, AV1, Opus ni fondus — les
  pétales concernées n'apparaissent simplement pas.
  `brew install ffmpeg`, puis quitter et rouvrir l'app.

## Ce qui change depuis 0.14.4

### Les pages web, rendues comme dans un navigateur

Un `.html` n'est plus lu comme un texte. Il passe par le moteur de Safari, hors
écran, et ce qui en sort est ce qu'un navigateur montre : la mise en page CSS
respectée, les scripts exécutés.

- **⇧** : PDF A4 paginé (Lettre, A5 ou page entière en option), PNG ou JPG de
  toute la page.
- **⌃** : la même page en largeur **bureau 1440**, **tablette 820** ou
  **téléphone 390**.

**Rien n'est téléchargé** pendant la conversion : une page ne peut pas aller
chercher une police, un mouchard ou une image sur internet.

### Le SVG

Un `.svg` devient un PNG, JPG, HEIC ou TIFF à la taille voulue, les tailles
d'icône de 1024 à 128, ou un **PDF qui reste vectoriel**. La transparence est
gardée. Avant, l'app proposait des conversions pour un SVG et aucune ne
marchait.

### Alléger un PDF sans perdre le texte

Nouvelle pétale **Alléger**, la première de l'anneau ⌃ d'un PDF. Seules les
images du document sont réduites ; le texte reste sélectionnable et
cherchable, les liens et le sommaire sont gardés. Mesuré sur un PDF texte +
photo : 4,1 Mo → 281 ko.

**Compresser** reste là pour les scans : elle transforme chaque page en image,
et le dit maintenant (*scans · 150 dpi*).

Et pour les deux : **jamais un fichier plus lourd**. Si le résultat ne pèse pas
moins que l'original, rien n'est écrit et la carte le dit.

### Des formats de papier qui s'expliquent

« Letter », « A5 » et « pixels » devenaient des devinettes. Chaque option porte
maintenant une deuxième ligne : **Lettre** · *format US*, **A5** · *demi-A4*,
**Image** · *telle quelle* — la page à la taille de l'image, sans marge.

*Si vous aviez une recette sur l'une de ces options ou sur un outil PDF, elle
ne se déclenchera plus : recréez-la.*

### La mise à jour dira ce qu'elle apporte

À partir de la **prochaine** version, la boîte « Installer la version … ? »
montrera ce que chaque version apporte, versions sautées comprises. *Celle-ci
arrive encore par l'ancienne boîte, qui ne sait pas le faire.*

### Ce qu'on peut vérifier sans me croire sur parole

- Les vérifications tournent en public sur GitHub à chaque modification.
- Ces notes se terminent par l'**empreinte du zip** et la commande pour vérifier
  la signature vous-même.
- **Hardened runtime** : une autre app ne peut plus faire charger son code dans
  Myosotis.

L'app compte **473 vérifications, toutes au vert**.

## Le geste

1. Commencer à glisser un fichier, depuis le Finder ou ailleurs.
2. Toujours en glissant, tenir une touche :
   - **⇧** convertir · **⌃** outils · **⇧⌃** actions
3. Relâcher sur une pétale.

Relâcher la touche referme la roue et rend le glisser au Finder. **⎋** annule.
Les flèches parcourent la roue comme une carte, **espace** ouvre les réglages
d'une pétale, **⏎** lance.

Une fenêtre « Comment ça marche » s'ouvre au premier lancement, avec une
animation des cinq gestes. Elle est rouvrable depuis le menu.

## Ce qu'elle sait faire

Images et RAW, vidéo, audio, séquences EXR/DPX, documents, PDF, archives.
**Word sans Word** : un `.docx`, `.doc`, `.odt` ou `.rtf` ressort en PDF, sans
Office. **Pages web** rendues comme dans un navigateur, et **SVG**.
Transcription **hors ligne** vers `.txt` ou `.srt` (le framework Speech d'Apple
avec la reconnaissance sur l'appareil toujours forcée — rien ne part sur un
serveur). Un deuxième anneau de réglages par pétale. La **taille du résultat
annoncée avant** de relâcher. Le cœur rejoue la dernière action. Une étagère
pour couper un glisser en deux. Des dossiers surveillés qui convertissent tout
seuls. Interface en **français ou en anglais**. Mise à jour depuis le menu.

La mise à jour **ne s'installe jamais toute seule** : l'app regarde s'il y en a
une, le dit dans son menu, et attend que vous cliquiez puis confirmiez.

## Ce qu'elle ne fait pas, et ce qui n'est pas vérifié

- **Pas de version Intel.**
- **Pas notarisée** — voir plus haut. Toute la sécurité des mises à jour repose
  sur une seule clé privée, la mienne, sans moyen de la révoquer. Si ça vous
  gêne, compilez le projet vous-même avec `./build.sh` : c'est trois minutes et
  aucune dépendance à installer.
- **RAW non testé de bout en bout** : aucun fichier raw sur la machine de
  développement. Si vous en avez, c'est le retour qui m'intéresse le plus.
- Pas de fenêtre de file d'attente ni d'historique.
- Pas de `.dmg` : un zip.

## Signaler quelque chose

Les issues du dépôt, ou le fil du forum. Ce qui aide le plus : le format
d'entrée, la pétale utilisée, et ce que disait la carte de résultat.

L'historique complet des versions est dans
[CHANGELOG.md](https://github.com/jmedevbeck/myosotis-mac/blob/main/CHANGELOG.md).

Licence MIT.
