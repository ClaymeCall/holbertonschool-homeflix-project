# Vidéo de présentation HomeFlix

**Vidéo en ligne : https://www.youtube.com/watch?v=bPrud-Ih3VY**

Vidéo de 2 à 6 minutes (livrable : lien YouTube public ou non listé), en deux parties :
1. **Produit et démo** (~2 min) : le problème, les utilisateurs, l'application en action.
2. **Technique** (~3 min 40) : conception, stack, architecture, base de données, streaming et P2P, agent IA.

| Fichier | Contenu |
|---|---|
| [script.md](script.md) | Script minuté, voix off, image associée, captures à enregistrer |
| [tasks.md](tasks.md) | Répartition des tâches, avec « Done when » prêts à copier dans des issues |
| [Vidéo complète, avec musique](https://github.com/ClaymeCall/holbertonschool-homeflix-project/releases/download/video-v1/homeflix-video-complete-music.mp4) | Vidéo finale, hébergée dans la [release video-v1](https://github.com/ClaymeCall/holbertonschool-homeflix-project/releases/tag/video-v1) |
| [Partie 1](https://github.com/ClaymeCall/holbertonschool-homeflix-project/releases/download/video-v1/homeflix-partie1.mp4), [partie 2](https://github.com/ClaymeCall/holbertonschool-homeflix-project/releases/download/video-v1/homeflix-partie2.mp4) | Les deux parties, sans musique, même release |
| [animations/](animations/) | Source des schémas et titres animés (HTML) et script de rendu en MP4 |
| [capture/](capture/) | Captures C1 à C6 de la partie 1, scènes de la partie 2 (diagrammes Mermaid du dépôt, terminal) et montage des brouillons |

## Chaîne de production

```
captures (capture/)     ┐
voix off (audio)        ├─► montage ─► export 1080p ─► YouTube (non listé) ─► lien
animations (animations/)┘
```

## Régénérer les animations

Prérequis : Python 3, `pip install playwright`, Google Chrome ou Chromium, ffmpeg, police Inter.

```bash
cd video/animations
python3 render.py all out/            # 10 clips dans out/ (≈ 2 min)
python3 render.py arch prev 6,40      # aperçus JPEG dans out/, sans encoder la vidéo
```

Les textes et durées de chaque scène sont dans `scenes.html` (objet `S`, une entrée par scène).
Les couleurs reprennent les tokens du frontend (`frontend/src/styles/tokens.css`).
Les clips MP4 ne sont pas versionnés (dossier `out/` ignoré) : ils se régénèrent.

## Règles d'exactitude

Tout ce qui est dit doit correspondre à ce qui fonctionne : distinguer clairement le réalisé de l'envisagé
(le transcodage, les séries, les applications mobiles ne sont **pas** faits). Chaque auteur de segment
vérifie son texte contre le dépôt (README, ADR, `docs/architecture/`).

## Fichiers vidéo et musique

Les fichiers MP4 (environ 70 Mo) ne sont pas dans Git, pour ne pas alourdir chaque clone : ils sont dans la
[release `video-v1`](https://github.com/ClaymeCall/holbertonschool-homeflix-project/releases/tag/video-v1), et la vidéo est sur YouTube (lien en haut de cette page).
Le dossier `video/*.mp4` est ignoré.

**Musique :** la piste de la vidéo complète a été générée par Claude (IA, Anthropic). Elle ne vient d'aucun catalogue
ni d'aucun artiste tiers, donc aucune licence tierce n'est à respecter.
