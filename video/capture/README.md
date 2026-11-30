# Screen captures

Scripts that make the scenes of the video in a browser and assemble the silent drafts, on the timing of [script.md](../script.md): the captures C1 to C6 of part 1 (issue #111), and the scenes of part 2 that show the repository itself (issue #112). The video files are not committed (`out/` is ignored): they are made again with these scripts.

| File | Purpose |
|---|---|
| [record.py](record.py) | Part 1: drives Google Chrome with Playwright on a demo stack and records each capture as `out/<scene>.mp4` |
| [part2.py](part2.py), [part2.html](part2.html) | Part 2: renders the repository's Mermaid diagrams and real terminal output as `out/<scene>.mp4` |
| [assemble.py](assemble.py) | Puts the animations and the scenes together: part 1, part 2 or both |

## Part 1: what the captures show

All of it is the real application. Nothing is simulated.

| Scene | Content | Raw length |
|---|---|---|
| C1 | First run: the administrator account, the folder `/media/library` added and scanned | 37 s |
| C2 | The member account signs in and picks the profile Alex | 16 s |
| C3 | Home page (recently added, categories), search for "sprite", *Sprite Fright* added to My List | 27 s |
| C4 | *Coffee Run* plays, jumps to the middle, is closed, then resumes from where it stopped | 30 s |
| C5 | **Administration > Downloads**: the rights reminder, then the real peer-to-peer download of *Sintel* to the end | 74 s |
| C6 | *Sintel* is in the catalogue and plays | 13 s |

The browser is 1536 × 864 at 125 %, so each frame is 1920 × 1080. A cursor is drawn in the page, because headless Chrome does not show one. The accounts are fictional (`admin@homeflix.test`, `famille@homeflix.test`, profiles Alex and Sam), so no personal data is on screen.

The `setup` step runs off camera, as the administrator, through the API. It adds `/media/downloads` as a media folder, creates the member account and its two profiles, and clears Alex's My List and progress. It also gives each film its genres, length and a one-line factual description, so the home page has categories. No poster is set: the films show HomeFlix's placeholder poster ([demo-videos.md](../../docs/media/demo-videos.md#posters)).

## Demo stack

Use a separate stack, so the recording starts from an empty install and leaves the usual one alone. Run this from the repository root, with the usual `.env`:

```bash
mkdir -p data/demo/library data/demo/downloads
# copy the films into data/demo/library and check their SHA-256 (docs/media/demo-videos.md);
# leave Sintel out, it is the film downloaded in C5
GATEWAY_PORT=8090 QBITTORRENT_PEER_PORT=6891 \
MEDIA_LIBRARY_PATH=./data/demo/library DOWNLOADS_PATH=./data/demo/downloads \
docker compose -p homeflix-demo up -d --build
```

C5 needs a peer seeding *Sintel* ([p2p-test-file.md](../../docs/media/p2p-test-file.md#seeding-plan-risk-r-21)). If the demo stack does not find it through the tracker, set `DEMO_SEEDER` to that peer's `ip:port`, as seen from the containers. With Docker Desktop, the host is `192.168.65.254`. The script then adds the peer through the qBittorrent API, with the credentials read inside the container.

To remove the stack afterwards: `docker compose -p homeflix-demo down -v`. `data/demo/` is ignored by git.

## Recording

Needs Python 3, `pip install playwright`, Google Chrome and ffmpeg.

| Variable | Use | Default |
|---|---|---|
| `DEMO_ADMIN_PASSWORD` | Password of the demo administrator, set in C1 | required |
| `DEMO_MEMBER_PASSWORD` | Password of the demo member account, set in `setup` | required |
| `DEMO_URL` | Address of the demo stack | `http://localhost:8090` |
| `DEMO_PROJECT` | `docker compose` project of the demo stack | `homeflix-demo` |
| `DEMO_SEEDER` | `ip:port` of a peer seeding *Sintel* | none |

Choose new passwords for the demo accounts only, and do not reuse them anywhere else.

```bash
cd video/capture
python3 record.py c1 setup c2 c3 c4 c5 c6
```

The order matters: C1 creates the administrator account and `setup` creates the member account. A scene can be recorded again on its own, for example `python3 record.py c4`. The sessions are kept in `state/`, which is ignored by git.

## Part 2: the scenes

Each scene shows a part of the repository as it is. The diagrams are read from the Mermaid blocks of `docs/architecture/` at render time, so they always match the documentation. What comes from the repository (diagrams, ADR titles, findings, code, terminal output) is shown in English as written, and only the scene titles around it are in French, like the voice-over. The diagrams appear part by part in reading order, with a camera that follows them, then show the whole diagram.

| Scene | Content | Source | Length |
|---|---|---|---|
| `adr` | The 25 ADRs, then the alternatives rejected by ADR-0008 | `docs/adr/` | 11 s |
| `openapi` | The streaming route of the contract, with its Range rules | `docs/api/library.yaml` | 10 s |
| `compose` | `docker compose ps`: every service healthy | demo stack | 8 s |
| `arch` | The architecture overview | `docs/architecture/overview.md` | 25 s |
| `jwt` | Sign-in, profile choice and a call to the library with the cookie | `docs/architecture/identity-and-permissions.md` | 20 s |
| `db` | The three databases, with the plain-uuid columns that link them highlighted | `docs/architecture/data-model.md` | 25 s |
| `range` | Two real range requests on *Sintel*: `206` and `Content-Range` | demo stack | 12 s |
| `p2p` | A download, from the catalogue to the library | `docs/architecture/consistency-rules.md` | 23 s |
| `report` | The ten findings of the AI agent's first report | `docs/team/ai-agent-reports/001.md` | 9 s |

`compose` and `range` run real commands against the demo stack, so it must be running, with *Sintel* downloaded (C5). `range` signs in as the demo member (`DEMO_MEMBER_PASSWORD`). The page loads the Inter and JetBrains Mono fonts and Mermaid 11.4.1 from the network.

```bash
python3 part2.py all                   # every scene into out/
python3 part2.py db prev 6,12,24       # JPEG previews of a scene at those seconds, without encoding
```

## Assembling the drafts

Render the animations first ([README](../README.md#régénérer-les-animations)), then:

```bash
python3 ../animations/render.py all ../animations/out/
python3 assemble.py part1 out/part1.mp4
python3 assemble.py part2 out/part2.mp4
python3 assemble.py full out/homeflix.mp4    # both parts, 5 min 40 s
```

For the final edit (V6), `python3 assemble.py clips out/clips/` writes each cut of both parts as its own clip, with no sound, numbered in the order of the video (`01-intro.mp4` to `23-conclusion.mp4`): put them end to end under the recorded voice and trim each one to its sentence.

Part 1:

The draft is 1 min 55 s at 1920 × 1080 and 30 fps, with a silent audio track for the voice-over (V4):

| Time | Image |
|---|---|
| 0:00–0:14 | `intro.mp4` |
| 0:14–0:22 | The home page (start of C3) |
| 0:22–1:35 | C1 to C6, each sped up to fit (C5 about ×8, the others ×1.4 to ×2.4) |
| 1:35–1:55 | `value.mp4` |

Part 2 is 3 min 45 s. It keeps Clément's animations for the divider, design, stack, AI agent and outro, and uses the diagrams and terminal scenes for the architecture, the databases, streaming and P2P. The cuts are listed in `PART2` in `assemble.py`:

| Time | Script segment | Image |
|---|---|---|
| 1:55–2:00 | Divider | `divider.mp4` |
| 2:00–2:40 | Design | `design.mp4` (first 22 s), `adr`, `openapi` |
| 2:40–3:20 | Stack | `stack.mp4` (first 32 s), `compose` |
| 3:20–4:05 | Architecture | `arch`, `jwt` |
| 4:05–4:30 | Database | `db` |
| 4:30–5:05 | Streaming and P2P | `range`, `p2p` |
| 5:05–5:25 | AI agent | `agent.mp4` (first 11 s), `report` |
| 5:25–5:40 | Outro | `outro.mp4` |

The speed-ups and cuts only make the drafts fit the script's timing. At the final edit (V6), cutting the raw scenes to the voice-over will look better than speeding them up.
