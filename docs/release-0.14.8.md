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

## Ce qui change depuis 0.14.7

### Les images sortaient en double sur un écran Retina

Si vous avez converti une **page web** ou un **SVG** en image depuis la 0.14.5,
vous avez obtenu le double de la taille demandée. « 1024 px » rendait 2048 px.
La pétale annonçait une taille qu'elle ne tenait pas.

Pire : le résultat dépendait de l'écran. Le même fichier, la même pétale, deux
Mac différents, deux tailles différentes. Ce n'est pas ce qu'on attend d'un
convertisseur.

C'est corrigé. La taille demandée est maintenant la taille obtenue, partout.

La cause, pour qui aime savoir : la fonction de capture de WebKit prend une
largeur en **points**, pas en pixels, et l'image qui revient est multipliée par
l'échelle de l'écran. L'image est désormais redessinée à la taille exacte. On
descend presque toujours, donc rien n'est perdu : il y avait plus de pixels à
l'arrivée que n'en demande la sortie.

Et pourquoi ça a tenu trois versions : les tests tournaient aussi sur une
machine de vérification publique, qui est en 1×. Ils passaient là et
échouaient sur un Mac Retina. Les tests annoncent maintenant l'échelle de
l'écran sur lequel ils tournent.

### Ouvrir au démarrage

Myosotis n'a pas d'icône dans le Dock et n'apparaît pas dans ⌘Tab. Quand elle
était quittée, il n'y avait plus rien à cliquer.

Le menu a maintenant une case **« Ouvrir au démarrage »**. Un outil de barre de
menus ne devrait pas avoir à être lancé : il est là au réveil du Mac, ou il
n'est pas là.

Deux choses à savoir :

- Si macOS demande votre autorisation, la case affiche un **tiret** au lieu
  d'une coche. Cliquer dessus ouvre le panneau où vous pouvez la donner.
- L'app doit être dans **`/Applications`**. macOS retient l'élément d'ouverture
  par son chemin : une app posée sur un disque externe s'enregistre très bien,
  puis ne s'ouvre pas au démarrage, le disque n'étant pas monté à ce
  moment-là. L'app vous le dit maintenant au lieu de ne rien faire.

### Et pour la relancer à la main ?

**⌘espace → « Myosotis » → ⏎.**

L'absence d'icône dans le Dock ne la retire ni de Spotlight ni du Launchpad :
elle y est, avec son icône, dès qu'elle est dans `/Applications`.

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
