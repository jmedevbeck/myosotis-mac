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

## Ce qui change depuis 0.14.6

### Le journal de mise à jour se lit enfin

La boîte « Installer la version … ? » s'ouvrait au milieu du journal, le
défilement saccadait, et les phrases étaient coupées en plein milieu. C'est
maintenant une simple zone de texte : ouverte en haut, phrases entières,
défilement fluide.

Ce correctif se voit à la mise à jour suivante : c'est l'app déjà installée
qui affiche cette boîte.

Pour la lecture à voix haute, CSV ↔ JSON et les data URI arrivés en 0.14.6,
voir le [journal complet](https://github.com/jmedevbeck/myosotis-mac/blob/main/CHANGELOG.md).
