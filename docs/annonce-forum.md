# Post pour le forum — à copier-coller

> Brouillon. Le ton est volontairement direct et sans promesse : on demande des
> testeurs, pas des clients. Adapter le premier et le dernier paragraphe au
> forum, le reste est factuel.

---

**Myosotis — un convertisseur de fichiers qui tient dans une roue (macOS, open source)**

Salut tout le monde,

J'ai passé les dernières semaines sur un petit outil macOS et j'aimerais bien
quelques retours avant d'aller plus loin.

**Le problème que ça règle.** Convertir un fichier sur Mac, c'est ouvrir une
app, chercher le fichier, choisir un format, choisir un dossier de sortie,
valider. Cinq étapes pour quelque chose qu'on fait vingt fois par jour.

**Ce que fait Myosotis.** On ne l'ouvre jamais. Elle vit dans la barre de menus.
On glisse un fichier — depuis le Finder, depuis n'importe où — et **pendant le
glisser** on tient une touche. Une roue s'ouvre sous la souris. On relâche sur
une pétale. Le fichier converti est écrit à côté de l'original, qui reste.

- **⇧** les formats · **⌃** les outils (compresser, redimensionner, transcrire)
  · **⇧⌃** les actions (copier, déplacer, AirDrop, étagère)

*(La vidéo ci-dessous montre les cinq gestes en 27 secondes — c'est plus clair
que n'importe quelle description.)*

Trois détails qui comptent à l'usage :

- **La taille du résultat est annoncée avant de relâcher.** Chaque pétale dit ce
  que pèsera le fichier. On choisit en connaissance de cause.
- **L'original n'est jamais supprimé en douce.** Par défaut il reste ; le menu
  peut le mettre à la corbeille ou demander à chaque fois.
- **La transcription audio tourne en local.** Framework Speech d'Apple avec la
  reconnaissance sur l'appareil forcée en dur. Quand une langue n'est pas
  disponible hors ligne, la pétale le dit et n'écrit rien — elle ne se rabat
  jamais sur le réseau.

Deux usages qu'on n'attend pas d'un convertisseur :

- **Word sans Word.** Un `.docx`, `.doc`, `.odt` ou `.rtf` glissé sur la roue
  ressort en PDF. C'est macOS qui lit le fichier, pas besoin d'Office.
- **Les pages web, rendues pour de vrai.** Un `.html` ressort en PDF paginé ou
  en capture de la page entière, aux largeurs bureau, tablette et téléphone —
  la grille CSS est mise en page et les scripts tournent, comme dans Safari.
  Rien n'est téléchargé pendant la conversion. Un `.svg` passe par le même
  moteur : PNG à la taille voulue, ou PDF vectoriel.
- **Un texte lu à voix haute.** Un document ou un PDF ressort en `.m4a`, dit
  par une voix de macOS dans la langue du texte. Hors ligne, comme la
  transcription.
- **Pour les devs.** CSV ↔ JSON (et CSV pour Excel), et une image en data URI
  dans le presse-papiers.

Images et RAW, vidéo, audio, séquences EXR/DPX, documents, PDF, CSV/JSON, archives.
Interface en français ou en anglais.

---

**Téléchargement :** https://github.com/jmedevbeck/myosotis-mac/releases/latest
**Code :** https://github.com/jmedevbeck/myosotis-mac — MIT

---

**À savoir avant d'installer, honnêtement :**

- **macOS 13+, Apple Silicon uniquement.** Pas de version Intel.
- **L'app n'est pas notarisée par Apple.** Je n'ai pas de compte développeur.
  macOS va donc la bloquer au premier lancement. Pour l'ouvrir : clic droit sur
  l'app → Ouvrir → Ouvrir. Ce n'est pas un avertissement à balayer d'un revers
  de main — c'est Gatekeeper qui fait son travail sur un binaire qu'Apple n'a
  pas vu. Le code est ouvert, vous pouvez le lire avant de faire confiance.
- **Elle demande l'autorisation d'accessibilité.** macOS ne donne à une app
  aucun moyen de savoir qu'un glisser est en cours. Myosotis écoute la souris et
  les touches modificatrices, et c'est cette écoute qui demande l'autorisation.
  Elle ne tape jamais à votre place et ne lit jamais ce que vous tapez.
- **ffmpeg est optionnel** (`brew install ffmpeg`). Sans lui, les pétales WEBP,
  VP9, AV1 et Opus n'apparaissent pas.

**Ce qui n'est pas vérifié :** le développement RAW de bout en bout — je n'ai
aucun fichier raw sous la main. Si vous en avez, c'est le retour qui
m'intéresse le plus.

**Ce qui aide le plus comme retour :** le format d'entrée, la pétale utilisée,
et ce que disait la carte de résultat. Les issues du dépôt ou ce fil, comme vous
préférez.

Merci d'avance à ceux qui essaient.

Jules
