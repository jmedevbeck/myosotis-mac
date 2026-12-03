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

## Ce qui change depuis 0.14.2

Le film de la fenêtre « Comment ça marche » a été refait. Il se lisait comme
une animation générée, et il l'était : des courbes de Bézier partout, cinq
scènes réglées sur les mêmes chiffres, un curseur en forme de point lumineux.

- L'ouverture de la roue passe par un **ressort amorti** intégré à la main,
  plus par une courbe toute faite : il dépasse et revient, comme tout ce qui a
  une masse. Chaque pétale a sa propre raideur et part 34 ms après la
  précédente, donc aucune n'atterrit sur la même image.
- La fermeture dure **0,20 s** contre 0,64 s à l'ouverture. Une interface qui
  se referme lentement se lit comme une interface lente.
- Le tremblement de la main est du **bruit à trois octaves** de fréquences
  incommensurables, au lieu de deux sinusoïdes qui bouclaient en une seconde.
  Le curseur dépasse de 6 % le centre visé avant d'y revenir.
- Les cinq scènes ont chacune **leur tempo**. Elles tournaient toutes sur les
  mêmes chiffres, et c'est précisément ça qui sonnait mécanique.
- Un **vrai pointeur macOS**, du grain, une vignette, et des titres qui disent
  ce que la scène montre.

Un défaut réel corrigé au passage : sauter à une scène vous posait sur la
dernière image de la précédente.

**Rien ne change dans la conversion.** Si 0.14.2 tourne bien chez vous, cette
mise à jour est cosmétique.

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
Transcription **hors ligne** vers `.txt` ou `.srt` (le framework Speech d'Apple
avec la reconnaissance sur l'appareil toujours forcée — rien ne part sur un
serveur). Un deuxième anneau de réglages par pétale. La **taille du résultat
annoncée avant** de relâcher. Le cœur rejoue la dernière action. Une étagère
pour couper un glisser en deux. Des dossiers surveillés qui convertissent tout
seuls. Interface en **français ou en anglais**. Mise à jour depuis le menu.

## Ce qu'elle ne fait pas, et ce qui n'est pas vérifié

- **Pas de version Intel.**
- **Pas notarisée** — voir plus haut.
- **RAW non testé de bout en bout** : aucun fichier raw sur la machine de
  développement. Si vous en avez, c'est le retour qui m'intéresse le plus.
- Pas de fenêtre de file d'attente ni d'historique.
- Pas de `.dmg` : un zip.

## Signaler quelque chose

Les issues du dépôt, ou le fil du forum. Ce qui aide le plus : le format
d'entrée, la pétale utilisée, et ce que disait la carte de résultat.

Licence MIT.
