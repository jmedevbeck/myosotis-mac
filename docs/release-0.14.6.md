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

## Ce qui change depuis 0.14.5

### Lire un texte à voix haute

Un document (`.txt`, `.md`, `.rtf`, `.docx`, `.odt`) ou un PDF, dans l'anneau
**⌃** : **Lire à voix haute** écrit un `.m4a` à côté. La langue du texte est
détectée et la meilleure voix installée est choisie. Ce sont les voix de macOS :
rien ne quitte le Mac.

Quand la carte dit « voix basique », une voix bien meilleure est à un clic :
Réglages Système → Accessibilité → Contenu énoncé → Voix du système → **Gérer
les voix**, puis télécharger une voix « Premium » ou « Améliorée » de la langue.

### CSV ↔ JSON

Les `.csv`, `.tsv` et `.json` ont leur anneau : JSON indenté ou compact, CSV,
CSV pour Excel (points-virgules, accents gardés), TSV. L'ordre des colonnes est
gardé, un code postal comme `045` reste du texte, et un JSON cassé dit à quelle
ligne.

### Data URI

Une image ou un SVG, anneau **⌃** : **Data URI** copie `data:image/…;base64,…`.
En option, prête à coller en CSS ou en HTML.

### La mise à jour montre ce qu'elle apporte

À partir de cette version, la fenêtre de mise à jour affiche le journal de
chaque version entre celle installée et la nouvelle.
