# Vidéo de présentation HomeFlix

**Vidéo en ligne : https://www.youtube.com/watch?v=bPrud-Ih3VY**

Vidéo de 2 à 6 minutes (livrable : lien YouTube public ou non listé), en deux parties :
1. **Produit et démo** (~2 min) : le problème, les utilisateurs, l'application en action.
2. **Technique** (~3 min 40) : conception, stack, architecture, base de données, streaming et P2P, agent IA.

| Fichier | Contenu |
|---|---|
| [script.md](script.md) | Script minuté, voix off, image associée, captures à enregistrer |
| [tasks.md](tasks.md) | Répartition des tâches, avec « Done when » prêts à copier dans des issues |
| homeflix-video-complete-music.mp4 | Vidéo finale complète, avec musique |
| homeflix-partie1.mp4, homeflix-partie2.mp4 | Les deux parties, sans musique |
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
