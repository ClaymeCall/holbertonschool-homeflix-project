# Screen captures of part 1

Scripts that record the captures C1 to C6 of [script.md](../script.md) in a browser, and assemble the silent draft of part 1 (issue #111). The video files are not committed (`out/` is ignored): they are made again with these scripts.

| File | Purpose |
|---|---|
| [record.py](record.py) | Drives Google Chrome with Playwright on a demo stack and records each scene as `out/<scene>.mp4` |
| [assemble.py](assemble.py) | Puts the animations and the scenes together on the timing of `script.md` |

## What the captures show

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

The `setup` step runs off camera, as the administrator, through the API. It adds `/media/downloads` as a media folder, creates the member account and its two profiles, and clears Alex's My List and progress. It also gives each film its genres, length and a one-line factual description, so the home page has categories. No poster is set: the films show HomeFlix's placeholder poster ([demo-videos.md](../../media/demo-videos.md#posters)).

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

C5 needs a peer seeding *Sintel* ([p2p-test-file.md](../../media/p2p-test-file.md#seeding-plan-risk-r-21)). If the demo stack does not find it through the tracker, set `DEMO_SEEDER` to that peer's `ip:port`, as seen from the containers. With Docker Desktop, the host is `192.168.65.254`. The script then adds the peer through the qBittorrent API, with the credentials read inside the container.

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
cd docs/video/capture
python3 record.py c1 setup c2 c3 c4 c5 c6
```

The order matters: C1 creates the administrator account and `setup` creates the member account. A scene can be recorded again on its own, for example `python3 record.py c4`. The sessions are kept in `state/`, which is ignored by git.

## Assembling the draft

Render the animations first ([README](../README.md#régénérer-les-animations)), then:

```bash
python3 ../animations/render.py all ../animations/out/
python3 assemble.py out/part1.mp4
```

The draft is 1 min 55 s at 1920 × 1080 and 30 fps, with a silent audio track for the voice-over (V4):

| Time | Image |
|---|---|
| 0:00–0:14 | `intro.mp4` |
| 0:14–0:22 | The home page (start of C3) |
| 0:22–1:35 | C1 to C6, each sped up to fit (C5 about ×8, the others ×1.4 to ×2.4) |
| 1:35–1:55 | `value.mp4` |

The speed-ups only make the draft fit the script's timing. At the final edit (V6), cutting the raw scenes to the voice-over will look better than speeding them up.
