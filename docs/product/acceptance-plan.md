# Acceptance plan for the 10 MVP scenarios

How the team checks every acceptance criterion of the brief on the evaluated version, and where the results go (issue K8, #91; TST-06, TST-08). The criteria are in [acceptance-criteria.md](acceptance-criteria.md) (B3, #7), with the IDs `AS-01.1` to `AS-10.4` used here. The results are recorded in [acceptance-results.md](acceptance-results.md). Failures become fixes or documented known limits (K12, #95).

## How each criterion is checked

There are 60 criteria. Each one is checked in one of three ways:

- **Script:** `tests/acceptance/run-acceptance.sh` checks it against the running stack, through the gateway, with real HTTP requests. It can be rerun at any time and writes its own results file.
- **By hand:** a person checks it in the browser, following the steps [below](#steps-by-hand), and keeps a screenshot or a terminal copy as evidence.
- **Both:** the script checks what the server does (status codes, data, refusals), and a person checks what the interface shows. A criterion marked "Both" passes only when both parts pass.

The server-side refusals (SEC-02) are always checked by the script, with the interface bypassed, as the criteria ask.

## Before the run

### The version

Run the plan on the commit that will be presented: the latest `main` once the issues of milestone A are merged, then tagged by L9 (#105). Write the commit at the top of the results page. If a fix is merged after the run, rerun the script and the steps by hand that the fix touches, and record the rerun.

### The machine and the stack

- A machine that runs the [documented prerequisites](../../README.md#what-you-need). Record its system, processor, memory, Docker and Compose versions, and the browser used. These also feed the tested environments (L3, #99).
- A stack installed by following the README. AS-01.1 and AS-01.5 are checked on that installation itself (see [AS-01](#as-01-install-from-the-repository)). For the other scenarios, any stack installed from the README works.
- `MEDIA_LIBRARY_PATH` must be writable by you, because the script creates its test videos there.
- For AS-06, a teammate seeds *Sintel* (main seeder, [p2p-test-file.md](../media/p2p-test-file.md#seeding-plan-risk-r-21)), and `/media/downloads` is an authorized folder (README, "Getting videos by peer-to-peer").

### Accounts

- The administrator is the one created on the first-run screen (AS-01.3). Its password is never written in the repository or in the results.
- The script creates two throwaway user accounts with their own random passwords, and deletes them at the end.
- For the steps by hand, create one household account in **Administration > Accounts** (for example `member@example.com`), with two profiles, as the demonstration procedure describes (OPS-12, L6 #102).

### Videos

- **Script:** it makes its own videos. With `ffmpeg` installed, they are real 60-second MP4 files (H.264, AAC, a test pattern and a tone made by the team, so there is no rights question). Without `ffmpeg`, they are random bytes named `.mp4`. That is enough for the script, because the server never decodes a video, but those files cannot be played by hand.
- **By hand:** the [demonstration videos](../media/demo-videos.md) (*Big Buck Bunny* and *Tears of Steel* in the library, *Sintel* by peer-to-peer). Where the criteria say "Sample Film" and "Other Film", use two of them. Run the script with `--keep` (and `ffmpeg`) to keep its test clips, titled `Acceptance Sample Film <run>` and so on, if you prefer them.
- **AS-09.8 only:** a file in the wrong codec but with the `.mp4` name, which the indexer accepts (it decides from the name, [media identification](../library/media-identification.md#rules)) and the browser cannot play:

  ```bash
  ffmpeg -f lavfi -i testsrc2=size=640x360:rate=25:duration=20 -c:v mpeg4 -an "data/library/Wrong Codec.mp4"
  ```

### Evidence

- The script writes its results to `docs/product/acceptance-runs/DATE-COMMIT-script.md`. Commit that file.
- Screenshots go to `docs/product/acceptance-runs/evidence/`, named `DATE-as-XX.Y-what.png` (for example `2026-11-26-as-04.2-continue-watching.png`).
- As in the J10 run, no password, token, cookie, real email address or peer IP address appears in a screenshot or a results file.

## Running the script

From the repository root, with the stack running and healthy:

```bash
export HOMEFLIX_ADMIN_EMAIL='the administrator email'
read -rs HOMEFLIX_ADMIN_PASSWORD && export HOMEFLIX_ADMIN_PASSWORD   # typed, not shown, not in the history

tests/acceptance/run-acceptance.sh                  # every check that leaves the stack running (about a minute)
tests/acceptance/run-acceptance.sh restart outage   # AS-08 and the outage part of AS-09: restarts and stops containers
```

Without the two variables, the script asks for the login. It prints one line per criterion and exits with `1` if any check failed.

| Option or argument | Effect |
|---|---|
| a group name | Only that group: `install`, `library`, `catalogue`, `resume`, `profiles`, `acquisition`, `unauthorized`, `errors`, `agent`, `restart`, `outage`. `all` runs every group. |
| `--env-file FILE` | The `.env` of the stack, if it is not the one at the repository root. |
| `--keep` | Keep the test accounts, folder and titles, to look at them in the interface. They are removed otherwise. |
| `--report FILE`, `--no-report` | Write the results somewhere else, or not at all. |

What it does to the stack:

- It creates a folder `homeflix-acceptance-<run>` inside `MEDIA_LIBRARY_PATH`, authorizes it if no authorized folder covers it, and scans the library. Each run uses new file names, so runs never collide. At the end it removes its titles, the folder, the authorized folder if it added one, and its two accounts.
- It sets two genres, `Acceptance Drama` and `Acceptance Comedy`, on its own titles only, and removes them before deleting the titles.
- It never starts a download. If a request that must be refused starts one anyway, it cancels it at once and reports a failure.
- The expired-token check of AS-07.7 signs a token with `secrets/jwt-private.pem` on your machine, so that only the expiry is wrong. The token goes only to your own stack. Without `openssl` or without the key, that check is skipped.
- `restart` runs `docker compose restart`, then `docker compose down` and `docker compose up -d` (never `-v`). `outage` stops the acquisition, library and identity services one after the other and starts each again. If the script is interrupted, it starts again the services it stopped.

Each criterion gets one of four results:

| Result | Meaning |
|---|---|
| PASS | Every sub-check passed. |
| FAIL | At least one did. The line says which one (`FAILED:`) and what was received. |
| LIMIT | The only difference is a known limit that is already documented (`KNOWN LIMIT:`, with its reference). It must also be listed in K12. |
| SKIP | Not run, with the reason (Docker not reachable, no `openssl`). Run it again where it can run, or check it by hand. |

## Coverage

| Criterion | How | Script group |
|---|---|---|
| AS-01.1 every container healthy, no undocumented step | Both | install |
| AS-01.2 first-run screen, no default password | Both | install |
| AS-01.3 first administrator, setup only once | Both | install |
| AS-01.4 no secret in the repository | Script | install |
| AS-01.5 the README works for someone else | By hand | |
| AS-02.1 3 videos indexed, each once | Both | library |
| AS-02.2 no duplicate on a second scan | Script | library |
| AS-02.3 an added video appears | Script | library |
| AS-02.4 a removed file is unavailable, information kept | Both | library |
| AS-02.5 an unsupported file is reported, not indexed | Both | library |
| AS-02.6 a bad folder gets a plain message | Both | library |
| AS-02.7 a user cannot configure or index | Script | library |
| AS-02.8 the media mount is read-only | Script | library |
| AS-03.1 search | Both | catalogue |
| AS-03.2 genre filter | Both | catalogue |
| AS-03.3 movie page | Both | catalogue |
| AS-03.4 playback controls | By hand | |
| AS-03.5 seeking | Both | catalogue |
| AS-03.6 Range answer, session required | Script | catalogue |
| AS-03.7 placeholder poster | Both | catalogue |
| AS-04.1 position saved | Both | resume |
| AS-04.2 continue watching after signing in again | Both | resume |
| AS-04.3 completed | Both | resume |
| AS-04.4 reset | Both | resume |
| AS-05.1 profile required | Both | profiles |
| AS-05.2 favourites and progress of profile A | Both | profiles |
| AS-05.3 profile B is empty | Both | profiles |
| AS-05.4 A's data refused by changing the profile id | Script | profiles |
| AS-05.5 another account's profile refused | Script | profiles |
| AS-06.1 verified catalogue with source and licence | Both | acquisition |
| AS-06.2 rights reminder before the first download | Both | acquisition |
| AS-06.3 real transfer: queued, downloading, completed | By hand | |
| AS-06.4 cancel | By hand | |
| AS-06.5 the download becomes a playable title | By hand | |
| AS-06.6 a user cannot use acquisition | Both | acquisition |
| AS-06.7 qBittorrent unreachable | Script | acquisition |
| AS-06.8 an arbitrary source refused | Script | acquisition |
| AS-07.1 401 without a session | Script | unauthorized |
| AS-07.2 403 on every administrator endpoint | Script | unauthorized |
| AS-07.3 no administration area for a user | By hand | |
| AS-07.4 stream refused without a session | Script | unauthorized |
| AS-07.5 no path outside the authorized folders | Script | unauthorized |
| AS-07.6 disabled account | Script | unauthorized |
| AS-07.7 expired or tampered token | Script | unauthorized |
| AS-08.1 healthy after restart, and after down and up | Script | restart |
| AS-08.2 data kept | Script | restart |
| AS-08.3 resumes after restart | Both | restart |
| AS-08.4 source files untouched | Script | restart |
| AS-09.1 a missing file gets a plain message | Both | errors |
| AS-09.2 the title is unavailable, information kept | Script | errors |
| AS-09.3 acquisition stopped: browsing and playback work | Both | outage |
| AS-09.4 acquisition stopped: its screen says unavailable | Both | outage |
| AS-09.5 library stopped: error with a way to retry | Both | outage |
| AS-09.6 identity stopped: sign-in error | Both | outage |
| AS-09.7 errors in the common format, no technical detail | Script | errors, outage |
| AS-09.8 unsupported codec explained | By hand | |
| AS-10.1 the agent's role is documented | Script | agent |
| AS-10.2 a findings report exists | Script | agent |
| AS-10.3 each finding is reviewed | Script | agent |
| AS-10.4 accepted findings lead to a fix or a risk | By hand | |

## Steps by hand

Each step names the criteria it checks. Sign in as the household member unless the step says administrator.

### AS-01: Install from the repository

Done by a teammate who did not write the README, on a machine that has never run HomeFlix (this is also L2, #98).

1. Clone the repository and follow the README from step 1 to step 6, word for word. Write down every place where help was needed or a step was missing, and the time it took. **AS-01.1, AS-01.5**
2. Run `docker compose ps`: every service says `healthy`. Keep the output. **AS-01.1**
3. Open the address. The **Welcome to HomeFlix** screen is shown (screenshot). **AS-01.2**
4. Create the administrator, then sign in. Open `/setup` again: the setup screen is not shown. **AS-01.3**
5. Follow README step 7 until a video plays. **AS-01.5**

### AS-02: Configure a media library

As administrator, in **Administration > Library**, with three demonstration videos in `data/library`:

1. Add `/media/library` and press **Scan the folders**: the three titles are listed once each. Scan again: still three. **AS-02.1, AS-02.2**
2. Move one video out of the folder and scan: the title is still listed, shown as unavailable. Put it back and scan: it is available again. **AS-02.4**
3. Put a `.mkv` file in the folder and scan: the scan report lists it as not supported. **AS-02.5**
4. Type `/media/library/nothing-here`, then `/etc`, in **Folder to add**: each time a plain message is shown, with no technical detail, and no folder is added (screenshot). **AS-02.6**

### AS-03: Search and play a movie

1. Type part of a title in the search: it is in the results, and a title that does not match is not. **AS-03.1**
2. Choose a genre in the filter: only titles of that genre are shown (an administrator sets genres in **Administration > Library**, on each title). **AS-03.2**
3. Open a title: title, description, poster or placeholder, genre, duration and availability are shown. A title without a poster shows the placeholder. **AS-03.3, AS-03.7**
4. Press play: play, pause, volume and fullscreen all work. **AS-03.4**
5. Click the middle of the timeline: playback continues from there within a few seconds. In the browser's network tools, the request to `/stream` answers `206`. **AS-03.5**

### AS-04: Pause and resume

1. Play a title for at least 30 seconds, pause, and go back to the home page. **AS-04.1**
2. Sign out, sign in again and choose the same profile. The title is in **Continue watching**. Open it: it resumes within 10 seconds of where it was paused (screenshot of the row and of the player time). **AS-04.2**
3. Seek near the end and let it finish: the title is shown as completed and leaves **Continue watching**. **AS-04.3**
4. On another started title, reset its progress: it is no longer started and plays from 0. **AS-04.4**

### AS-05: Switch profiles

1. Sign in: the profile choice is shown before the catalogue. **AS-05.1**
2. With profile A, add a title to **My List** and watch part of another. Both show for A. **AS-05.2**
3. Switch to profile B: My List and Continue watching are empty, and nothing of A is shown. **AS-05.3**

### AS-06: Acquire missing content

Follow the procedure of the [J10 run](../acquisition/p2p-run.md): remove *Sintel* first if it is already in the library, check that its seeder is on, and record the date, times, size, peer seen (without its address) and SHA-256 of the received file.

1. As administrator, open **Administration > Downloads**: every entry shows its source and licence. **AS-06.1**
2. Start *Sintel*: the rights reminder is shown first, and nothing starts before it is acknowledged. **AS-06.2**
3. Watch the states Queued, Downloading (with the percentage) and Completed. While it runs, the title is shown as downloading in the catalogue. **AS-06.3, AS-06.5**
4. When it is complete, the title is available in the catalogue and plays. Compare its SHA-256 with the one recorded in J1. **AS-06.5**
5. Remove the title as in J10, start the download again and cancel it at about 20 %: the job is shown as cancelled, and no partial title is offered. **AS-06.4**
6. As the household member, there is no **Administration** link, and `/admin/downloads` typed in the address bar does not show the screen. **AS-06.6**

### AS-07: Attempt an unauthorized action

1. As the household member, type `/admin`, `/admin/accounts`, `/admin/library` and `/admin/downloads` in the address bar: none shows the administration area (screenshot of one). **AS-07.3**

### AS-08: Restart the containers

After the script's `restart` group, or by hand around `docker compose restart` and then `docker compose down` and `docker compose up -d`:

1. Before: pause a title at a known time, for example 2:00. After each restart: sign in, choose the profile, open the title: it resumes there. **AS-08.3**

### AS-09: Make a file or service unavailable

1. Remove the file of an indexed title, then open the title and press play: the interface says the video is unavailable, in plain language, with no path or technical detail (screenshot). **AS-09.1**
2. `docker compose stop acquisition-service`: browse and play a title, which works. As administrator, open **Administration > Downloads**: an understandable "service unavailable" message is shown at once. `docker compose start acquisition-service`. **AS-09.3, AS-09.4**
3. `docker compose stop library-service`: open the home page: an understandable error is shown with a way to retry. `docker compose start library-service`. **AS-09.5**
4. `docker compose stop identity-service`, sign out, and try to sign in: an understandable error is shown. `docker compose start identity-service`. **AS-09.6**
5. Scan the folder that holds `Wrong Codec.mp4` (see [Videos](#videos)), open the title and press play: the interface says that the format is not supported. Remove the file afterwards. **AS-09.8**

### AS-10: Review the AI agent

1. For each finding of [report 001](../team/ai-agent-reports/001.md) marked accepted, find the fix (pull request or commit) or the residual risk in [risks.md](../risks.md), and note it in the results. **AS-10.4**

## Recording the results

Fill in [acceptance-results.md](acceptance-results.md) during the run: for each criterion, the result, the evidence (the script's results file, a screenshot, or a short note of what was seen) and who checked it.

When a criterion fails:

1. Open an issue that names the criterion, with what was expected and what was seen. Note it in the failures table of the results page.
2. If it can be fixed before the evaluated version, fix it, then rerun the script group or the steps by hand that cover it, and record the rerun.
3. Otherwise it becomes a known limit, with its reason, impact and workaround, recorded by K12 (#95). The result stays FAIL or becomes LIMIT, never PASS.

## Known before the run

These are already known, so the testers can expect them. Each one is decided in K11 (#94) or K12 (#95), not in this plan.

| Criterion | What is known | Where |
|---|---|---|
| AS-07.6 | The library and acquisition services trust a token until it expires, so a disabled account keeps their access for up to 15 minutes. The script reports LIMIT if this happens. Finding F1 of the agent suggests rewording AS-07.6 and ACC-10. | R-10, ADR-0009, [report 001](../team/ai-agent-reports/001.md) F1 |
| AS-06.4 | A cancelled download is shown with a **Failed** badge and "This download was cancelled.", not a dedicated "Cancelled" badge. | [J10 run](../acquisition/p2p-run.md#what-this-run-does-not-show) |
| AS-10.3 | The review table of report 001 is empty until K11 is done, so the script fails this criterion until then. | K11 (#94) |
| AS-06.3 | Incoming peer connections and the backup seeder were never checked, and the presentation network is not known yet. | R-21, L10 (#106) |
