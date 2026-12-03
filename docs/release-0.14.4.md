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

## Ce qui change depuis 0.14.3

Le code a été passé en revue de fond en comble. Dix remarques, **aucune faille
critique** : rien qui exécute du code venu d'ailleurs, aucune télémétrie, aucun
enregistrement de ce que vous tapez. Les dix sont corrigées ici.

### Deux bugs pouvaient vous coûter un fichier

Si vous vous servez des **dossiers surveillés** ou du réglage **« Originaux →
Corbeille »**, cette mise à jour n'est pas facultative.

- **La corbeille jetait le mauvais fichier.** Avec « Originaux → Corbeille »
  activé — il ne l'est pas par défaut — glisser **une seule image d'une
  séquence** convertissait toute la séquence mais ne mettait à la corbeille que
  celle-là : un trou au milieu de la prise. Et glisser **un dossier** mettait le
  dossier entier à la corbeille, y compris ce qui n'avait pas servi. Maintenant,
  ce qui part est exactement ce qui a été utilisé.
- **Deux dossiers surveillés pouvaient se mélanger.** Si un fichier arrivait
  dans un dossier pendant qu'un autre était encore en cours de traitement, il
  pouvait sortir converti avec la recette du premier, et rangé chez lui. Chaque
  fichier porte désormais sa propre recette.

### Deux dossiers surveillés qui ne marchaient pas

- **Un dossier atteint par un raccourci ne se déclenchait jamais.** Un dossier
  derrière un lien — `/tmp`, certains disques externes, certains dossiers
  synchronisés — était bien enregistré, et il ne se passait rien. Sans message,
  sans erreur, rien. Corrigé.
- **Une recette « séquence » ne peut plus surveiller un dossier.** Ça n'a jamais
  pu fonctionner : chaque image qui arrivait relançait le traitement de toute la
  prise. L'app le refuse maintenant au lieu de faire semblant.

### Le reste : du durcissement

Rien de visible, mais c'est ce qu'on attend d'un outil à qui on confie
l'autorisation d'Accessibilité.

- **Extraire une archive ne peut plus remplir le disque.** Une archive piégée de
  quelques kilo-octets peut en produire des téraoctets. L'extraction est
  désormais pesée pendant qu'elle se fait, et arrêtée si elle s'emballe.
- **Les raccourcis qui sortent du dossier extrait sont retirés.** Une archive
  n'a aucune raison d'y glisser un lien vers ailleurs sur votre disque.
- **ffmpeg n'est plus pris dans un dossier où n'importe qui peut écrire**, et il
  ne peut plus ouvrir une connexion réseau parce qu'un fichier d'entrée le lui
  demande.
- **Un fichier dont le nom commence par un tiret** ne trompe plus la compression
  ZIP.
- **La mise à jour ne peut plus vous laisser sans app** : si le remplacement
  échoue, l'ancienne version est remise en place. Et un chemin contenant un
  guillemet ou un dollar ne la casse plus.

29 vérifications automatiques ont été ajoutées, une par remarque ou presque.
L'app en compte **423, toutes au vert**.

**Rien ne change dans ce que l'app sait convertir.**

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
