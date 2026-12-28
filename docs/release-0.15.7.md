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

## Ce qui change depuis 0.15.6

### Plusieurs fichiers, plusieurs types

Dans une sélection mélangée, le type le plus fréquent décide de la roue. Les
autres fichiers sont laissés de côté, et c'est dit.

### Dossiers

Un dossier glissé ouvre la roue de ce qu'il contient : ses fichiers sont
convertis, pas ceux des sous-dossiers. ZIP prend le dossier entier. Si vos
originaux vont à la Corbeille, les fichiers convertis du dossier y vont aussi.

Plusieurs dossiers de séquence déposés ensemble sont tous traités.

### Correction

La roue pouvait ne pas s'ouvrir du tout pendant un glisser. Corrigé.

### Rappel

Depuis la 0.15.5, déplacer une fenêtre avec ⇧ n'ouvre plus la roue.

## Ce qui n'est pas vérifié

- **Pas de version Intel.**
- **Pas notarisée.** Toute la sécurité des mises à jour repose sur une seule clé
  privée, la mienne, sans moyen de la révoquer. Si ça vous gêne, compilez le
  projet vous-même avec `./build.sh` : trois minutes, aucune dépendance.
- **RAW non testé de bout en bout** : aucun fichier raw sur la machine de
  développement. Si vous en avez, c'est le retour qui m'intéresse le plus.

L'historique complet est dans
[CHANGELOG.md](https://github.com/jmedevbeck/myosotis-mac/blob/main/CHANGELOG.md).

Licence MIT.
