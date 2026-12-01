# Acceptance results

Results of the [acceptance plan](acceptance-plan.md) on the evaluated version (issue K8, #91; TST-06, TST-08). Each criterion is defined in [acceptance-criteria.md](acceptance-criteria.md). Failures and the known limits they lead to are followed up in the table at the end and recorded by K12 (#95).

> **Status: not run yet.** Fill in this page during the run. Keep "Not run" for anything not checked, never leave a guess.

## The run

| | |
|---|---|
| Evaluated commit or tag | |
| Date | |
| Testers | |
| Machine | System, processor, memory, Docker and Compose versions |
| Browser | |
| Network for the peer-to-peer transfer | |
| Script results | `docs/product/acceptance-runs/…-script.md` (one file per run of `tests/acceptance/run-acceptance.sh`) |
| Summary | 0 passed, 0 failed, 0 known limits, 60 not run |

Result values: **PASS**, **FAIL**, **LIMIT** (fails only because of a documented known limit, listed in K12) or **Not run**. For a criterion checked "Both", write PASS only when the script and the check by hand both pass. Evidence is the script's results file, a screenshot in `docs/product/acceptance-runs/evidence/`, or a short note of what was seen.

## Results

### AS-01: Install from the repository

| Criterion | How | Result | Evidence | Checked by |
|---|---|---|---|---|
| AS-01.1 every container healthy, no undocumented step | Both | Not run | | |
| AS-01.2 first-run screen, no default password | Both | Not run | | |
| AS-01.3 first administrator, setup only once | Both | Not run | | |
| AS-01.4 no secret in the repository | Script | Not run | | |
| AS-01.5 the README works for someone else | By hand | Not run | | |

### AS-02: Configure a media library

| Criterion | How | Result | Evidence | Checked by |
|---|---|---|---|---|
| AS-02.1 3 videos indexed, each once | Both | Not run | | |
| AS-02.2 no duplicate on a second scan | Script | Not run | | |
| AS-02.3 an added video appears | Script | Not run | | |
| AS-02.4 a removed file is unavailable, information kept | Both | Not run | | |
| AS-02.5 an unsupported file is reported, not indexed | Both | Not run | | |
| AS-02.6 a bad folder gets a plain message | Both | Not run | | |
| AS-02.7 a user cannot configure or index | Script | Not run | | |
| AS-02.8 the media mount is read-only | Script | Not run | | |

### AS-03: Search and play a movie

| Criterion | How | Result | Evidence | Checked by |
|---|---|---|---|---|
| AS-03.1 search | Both | Not run | | |
| AS-03.2 genre filter | Both | Not run | | |
| AS-03.3 movie page | Both | Not run | | |
| AS-03.4 playback controls | By hand | Not run | | |
| AS-03.5 seeking | Both | Not run | | |
| AS-03.6 Range answer, session required | Script | Not run | | |
| AS-03.7 placeholder poster | Both | Not run | | |

### AS-04: Pause and resume

| Criterion | How | Result | Evidence | Checked by |
|---|---|---|---|---|
| AS-04.1 position saved | Both | Not run | | |
| AS-04.2 continue watching after signing in again | Both | Not run | | |
| AS-04.3 completed | Both | Not run | | |
| AS-04.4 reset | Both | Not run | | |

### AS-05: Switch profiles

| Criterion | How | Result | Evidence | Checked by |
|---|---|---|---|---|
| AS-05.1 profile required | Both | Not run | | |
| AS-05.2 favourites and progress of profile A | Both | Not run | | |
| AS-05.3 profile B is empty | Both | Not run | | |
| AS-05.4 A's data refused by changing the profile id | Script | Not run | | |
| AS-05.5 another account's profile refused | Script | Not run | | |

### AS-06: Acquire missing content

| Criterion | How | Result | Evidence | Checked by |
|---|---|---|---|---|
| AS-06.1 verified catalogue with source and licence | Both | Not run | | |
| AS-06.2 rights reminder before the first download | Both | Not run | | |
| AS-06.3 real transfer: queued, downloading, completed | By hand | Not run | | |
| AS-06.4 cancel | By hand | Not run | | |
| AS-06.5 the download becomes a playable title | By hand | Not run | | |
| AS-06.6 a user cannot use acquisition | Both | Not run | | |
| AS-06.7 qBittorrent unreachable | Script | Not run | | |
| AS-06.8 an arbitrary source refused | Script | Not run | | |

### AS-07: Attempt an unauthorized action

| Criterion | How | Result | Evidence | Checked by |
|---|---|---|---|---|
| AS-07.1 401 without a session | Script | Not run | | |
| AS-07.2 403 on every administrator endpoint | Script | Not run | | |
| AS-07.3 no administration area for a user | By hand | Not run | | |
| AS-07.4 stream refused without a session | Script | Not run | | |
| AS-07.5 no path outside the authorized folders | Script | Not run | | |
| AS-07.6 disabled account | Script | Not run | | |
| AS-07.7 expired or tampered token | Script | Not run | | |

### AS-08: Restart the containers

| Criterion | How | Result | Evidence | Checked by |
|---|---|---|---|---|
| AS-08.1 healthy after restart, and after down and up | Script | Not run | | |
| AS-08.2 data kept | Script | Not run | | |
| AS-08.3 resumes after restart | Both | Not run | | |
| AS-08.4 source files untouched | Script | Not run | | |

### AS-09: Make a file or service unavailable

| Criterion | How | Result | Evidence | Checked by |
|---|---|---|---|---|
| AS-09.1 a missing file gets a plain message | Both | Not run | | |
| AS-09.2 the title is unavailable, information kept | Script | Not run | | |
| AS-09.3 acquisition stopped: browsing and playback work | Both | Not run | | |
| AS-09.4 acquisition stopped: its screen says unavailable | Both | Not run | | |
| AS-09.5 library stopped: error with a way to retry | Both | Not run | | |
| AS-09.6 identity stopped: sign-in error | Both | Not run | | |
| AS-09.7 errors in the common format, no technical detail | Script | Not run | | |
| AS-09.8 unsupported codec explained | By hand | Not run | | |

### AS-10: Review the AI agent

| Criterion | How | Result | Evidence | Checked by |
|---|---|---|---|---|
| AS-10.1 the agent's role is documented | Script | Not run | | |
| AS-10.2 a findings report exists | Script | Not run | | |
| AS-10.3 each finding is reviewed | Script | Not run | | |
| AS-10.4 accepted findings lead to a fix or a risk | By hand | Not run | | |

## Failures and follow-up

One line per failure or known limit found by the run.

| Criterion | What was seen | Action: issue, fix, or known limit (K12) | Status |
|---|---|---|---|
| | | | |

## Reruns

After a fix is merged into the evaluated version, rerun the script group or the steps by hand that cover it, and add a line here.

| Date | Commit | What was rerun | Results |
|---|---|---|---|
| | | | |
