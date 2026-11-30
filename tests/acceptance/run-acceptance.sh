#!/usr/bin/env bash
#
# Runs the automated part of the acceptance plan (issue K8, #91; TST-06, TST-08) against a running HomeFlix.
# The plan, with the checks done by hand, is docs/product/acceptance-plan.md.
#
#   tests/acceptance/run-acceptance.sh [options] [group...]
#
# Groups, run in this order whatever order they are given in:
#   install       AS-01  containers healthy, no second setup, no default login, no committed secret
#   library       AS-02  indexing, no duplicates, added and removed files, bad folders, read-only mount
#   catalogue     AS-03  search, genre filter, movie details, Range streaming
#   resume        AS-04  saved position, resume after signing in again, completed, reset
#   profiles      AS-05  profile required, favourites and progress isolated between profiles and accounts
#   acquisition   AS-06  verified catalogue, rights acknowledgement, administrator only, no arbitrary source,
#                        torrent client isolation (runs qbittorrent/check-isolation.sh)
#   unauthorized  AS-07  401 without session, 403 for a user, stream refused, traversal, disabled account,
#                        expired and tampered tokens
#   errors        AS-09  missing file: plain error and unavailable title (AS-09.1, AS-09.2)
#   agent         AS-10  persona, report, review table completed
#   restart       AS-08  docker compose restart, then down and up: data kept     (disruptive, not by default)
#   outage        AS-09  stops each service in turn and checks the errors         (disruptive, not by default)
# With no group, every group except restart and outage runs. "all" runs every group.
#
# Options:
#   --env-file FILE   the .env of the stack (default: .env at the repository root)
#   --report FILE     where to write the Markdown results (default: docs/product/acceptance-runs/DATE-COMMIT-script.md)
#   --no-report       do not write a results file
#   --keep            keep the test accounts, files and titles (to look at them in the interface)
#
# The administrator login is read from HOMEFLIX_ADMIN_EMAIL and HOMEFLIX_ADMIN_PASSWORD, or asked for. It is never
# printed or written. The script creates its own throwaway accounts, profiles and test videos (in a new folder
# inside MEDIA_LIBRARY_PATH), and removes them at the end unless --keep is given. It never starts a download.
#
# Needs: bash, curl, python3, and docker for the install, library, acquisition, restart and outage groups.
# ffmpeg is optional: with it the test videos are real, playable MP4 files; without it they are random bytes, which
# is enough for every check of this script (the server never decodes a video) but cannot be played by hand.
# openssl is optional: without it the expired-token and wrong-key checks of AS-07.7 are skipped.
#
# Exit status: 0 when no check failed, 1 when at least one failed, 2 when the run could not start.

# The one-line checks use "[ test ] && ok ... || bad ..." on purpose: ok never fails.
# shellcheck disable=SC2015

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENV_FILE="$ROOT/.env"
REPORT=""
WRITE_REPORT=1
KEEP=0
ORDER=(install library catalogue resume profiles acquisition unauthorized errors agent restart outage)
DEFAULT=(install library catalogue resume profiles acquisition unauthorized errors agent)
SELECTED=()
SERVICES=(gateway identity-service library-service acquisition-service postgres qbittorrent)

usage() { sed -n '3,39p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
	case "$1" in
		--env-file) ENV_FILE="${2:?--env-file needs a file}"; shift 2 ;;
		--report) REPORT="${2:?--report needs a file}"; shift 2 ;;
		--no-report) WRITE_REPORT=0; shift ;;
		--keep) KEEP=1; shift ;;
		-h | --help) usage; exit 0 ;;
		all) SELECTED=("${ORDER[@]}"); shift ;;
		-*) echo "Unknown option: $1" >&2; exit 2 ;;
		*)
			if [[ " ${ORDER[*]} " != *" $1 "* ]]; then echo "Unknown group: $1 (see --help)" >&2; exit 2; fi
			SELECTED+=("$1"); shift ;;
	esac
done
[ ${#SELECTED[@]} -eq 0 ] && SELECTED=("${DEFAULT[@]}")
selected() { [[ " ${SELECTED[*]} " == *" $1 "* ]]; }

for tool in curl python3; do
	command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 2; }
done
[ -f "$ENV_FILE" ] || { echo "Env file not found: $ENV_FILE" >&2; exit 2; }
ENV_FILE="$(cd "$(dirname "$ENV_FILE")" && pwd)/$(basename "$ENV_FILE")"

env_value() { # NAME [DEFAULT]: last value of a variable in the env file, without quotes. Never printed.
	local value
	value="$(grep -E "^$1=" "$ENV_FILE" | tail -n 1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//")"
	printf '%s' "${value:-${2:-}}"
}
host_path() { # Compose resolves relative paths against the project directory.
	case "$1" in /*) printf '%s' "$1" ;; *) printf '%s' "$ROOT/${1#./}" ;; esac
}

GATEWAY_PORT="$(env_value GATEWAY_PORT 8080)"
BASE="${HOMEFLIX_URL:-http://localhost:$GATEWAY_PORT}"
BASE="${BASE%/}"
MEDIA_HOST="$(host_path "$(env_value MEDIA_LIBRARY_PATH ./data/library)")"
DOWNLOADS_HOST="$(host_path "$(env_value DOWNLOADS_PATH ./data/downloads)")"
JWT_KEY="$(host_path "$(env_value JWT_PRIVATE_KEY_PATH ./secrets/jwt-private.pem)")"

RUN="$(date +%Y%m%d-%H%M%S)"
WORK="$(mktemp -d)"
chmod 700 "$WORK"
BODY="$WORK/body"
HEADERS="$WORK/headers"
CODE=""
TIME=""
TIMEOUT=20

RESULTS=()
PASSED=0; FAILED=0; LIMITS=0; SKIPPED=0
STARTED_AT="$(date '+%Y-%m-%d %H:%M:%S %Z')"

# ---------------------------------------------------------------------------------------------------------------
# Recording results
# ---------------------------------------------------------------------------------------------------------------

clean() { printf '%s' "$1" | tr '|\n' '/ '; }

record() { # ID STATUS CHECK EVIDENCE
	RESULTS+=("$1|$2|$(clean "$3")|$(clean "$4")")
	case "$2" in
		PASS) PASSED=$((PASSED + 1)) ;;
		FAIL) FAILED=$((FAILED + 1)) ;;
		LIMIT) LIMITS=$((LIMITS + 1)) ;;
		SKIP) SKIPPED=$((SKIPPED + 1)) ;;
	esac
	printf '  %-5s %-9s %s\n' "$2" "$1" "$3"
	if [ "$2" != PASS ]; then printf '                  %s\n' "$4"; fi
}

# A criterion is made of sub-checks: begin, then ok/bad/want/limit for each, then end.
begin() { CUR_ID="$1"; CUR_DESC="$2"; CUR_STATUS=PASS; CUR_EVIDENCE=(); }
ok() { CUR_EVIDENCE+=("$1"); }
bad() { CUR_STATUS=FAIL; CUR_EVIDENCE+=("FAILED: $1"); }
limit() { [ "$CUR_STATUS" = PASS ] && CUR_STATUS=LIMIT; CUR_EVIDENCE+=("KNOWN LIMIT: $1"); }
end() {
	local joined="" item
	for item in "${CUR_EVIDENCE[@]}"; do joined="${joined:+$joined; }$item"; done
	record "$CUR_ID" "$CUR_STATUS" "$CUR_DESC" "$joined"
}
skip() { record "$1" SKIP "$2" "$3"; }

# ---------------------------------------------------------------------------------------------------------------
# HTTP
# ---------------------------------------------------------------------------------------------------------------

now() { date +%s; }

# api ACTOR METHOD PATH BODY [curl arguments...]
# ACTOR is admin, user1, user2 (each has its own cookie jar), none (no cookie) or token:JWT (that token only).
# Sets CODE (000 when the request failed) and TIME, and leaves the answer in $BODY and its headers in $HEADERS.
api() {
	local actor="$1" method="$2" path="$3" data="$4" out
	shift 4
	local args=(-s -m "$TIMEOUT" -o "$BODY" -D "$HEADERS" -w '%{http_code} %{time_total}' -X "$method")
	case "$actor" in
		none) ;;
		token:*) args+=(-H "Cookie: homeflix_token=${actor#token:}") ;;
		*) refresh_if_old "$actor"; args+=(-b "$WORK/$actor.jar" -c "$WORK/$actor.jar") ;;
	esac
	if [ -n "$data" ]; then
		printf '%s' "$data" >"$WORK/request.json"
		args+=(-H 'Content-Type: application/json' --data-binary "@$WORK/request.json")
	fi
	: >"$BODY"; : >"$HEADERS"
	out="$(curl "${args[@]}" "$@" "$BASE$path")" || true
	CODE="${out%% *}"; TIME="${out#* }"
	[ -n "$CODE" ] || CODE=000
}

header() { # NAME: a header of the last answer, without the line end.
	grep -i "^$1:" "$HEADERS" | tail -1 | sed -E "s/^[^:]*:[[:space:]]*//" | tr -d '\r\n'
}

# jget EXPRESSION [ARG...]: evaluates a Python expression on the JSON answer d, with the arguments in a.
jget() {
	python3 - "$BODY" "$@" <<'PY' 2>/dev/null
import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    v = eval(sys.argv[2], {"d": d, "a": sys.argv[3:]})
except Exception:
    sys.exit(1)
if isinstance(v, bool):
    print("true" if v else "false")
elif v is None:
    print("null")
elif isinstance(v, (list, dict)):
    print(json.dumps(v))
else:
    print(v)
PY
}

error_code() { jget "d.get('error')" || printf 'no JSON error body'; }

# error_ok [ERROR_CODE]: the answer uses the common error format (with that code, if given) and shows no technical
# detail: no exception, class name, SQL, host, port or file path (error model, SEC-04).
error_ok() {
	python3 - "$BODY" "${1:-}" <<'PY'
import json, re, sys
raw = open(sys.argv[1], encoding="utf-8", errors="replace").read()
try:
    d = json.loads(raw)
except Exception:
    sys.exit(1)
if not isinstance(d, dict) or not isinstance(d.get("error"), str) or not str(d.get("message") or "").strip():
    sys.exit(1)
if sys.argv[2] and d["error"] != sys.argv[2]:
    sys.exit(1)
leak = re.compile(r"exception|stack ?trace|\bat [a-z]+\.[a-z]|org\.springframework|java\.|jdbc|postgres|\bsql\b|"
                  r"/media/|/downloads|/incomplete|/home/|/run/secrets|/etc/|localhost|127\.0\.0\.1|:\d{4,5}\b", re.I)
sys.exit(1 if leak.search(raw) else 0)
PY
}

# want LABEL EXPECTED [ERROR_CODE]: checks the status of the last answer. EXPECTED may list codes: "403|404".
# For an expected error status, the body must also be a clean common error (with ERROR_CODE if given, "-" to skip).
want() {
	local label="$1" expected="$2" code="${3:-}"
	if [[ "|$expected|" != *"|$CODE|"* ]]; then
		bad "$label: expected $expected, got $CODE ($(error_code))"
		return 1
	fi
	if [ "$code" != "-" ] && [ "${CODE:0:1}" -ge 4 ] 2>/dev/null; then
		if ! error_ok "$code"; then
			bad "$label: $CODE, but the body is not a clean common error${code:+ with $code} ($(head -c 160 "$BODY" | tr '\n' ' '))"
			return 1
		fi
		ok "$label: $CODE $(error_code)"
		return 0
	fi
	ok "$label: $CODE"
}

json_credentials() { # EMAIL PASSWORD: a JSON body, built without putting the password on a command line.
	EMAIL="$1" PASSWORD="$2" python3 -c 'import json, os; print(json.dumps({"email": os.environ["EMAIL"], "password": os.environ["PASSWORD"]}))'
}

# sign_in ACTOR EMAIL PASSWORD: opens a new session in the actor's cookie jar. Returns 0 on 200.
sign_in() {
	local actor="$1"
	rm -f "$WORK/$actor.jar"
	json_credentials "$2" "$3" >"$WORK/credentials.json"
	: >"$BODY"
	CODE="$(curl -s -m "$TIMEOUT" -o "$BODY" -w '%{http_code}' -c "$WORK/$actor.jar" -X POST \
		-H 'Content-Type: application/json' --data-binary "@$WORK/credentials.json" "$BASE/api/identity/auth/sign-in")" || CODE=000
	rm -f "$WORK/credentials.json"
	now >"$WORK/$actor.at"
	[ "$CODE" = 200 ]
}

# The token lasts about 15 minutes; renew it after 10 so that long runs keep their sessions.
refresh_if_old() {
	local actor="$1" at
	[ -f "$WORK/$actor.at" ] || return 0
	at="$(cat "$WORK/$actor.at")"
	if [ $(($(now) - at)) -gt 600 ]; then
		curl -s -m "$TIMEOUT" -o /dev/null -b "$WORK/$actor.jar" -c "$WORK/$actor.jar" -X POST "$BASE/api/identity/auth/refresh" || true
		now >"$WORK/$actor.at"
	fi
}

token_of() { # ACTOR: the session token in the actor's cookie jar (curl writes HttpOnly cookies as "#HttpOnly_host").
	awk '$6 == "homeflix_token" { print $7 }' "$WORK/$1.jar" 2>/dev/null | tail -1
}

# forge TOKEN MODE [KEY]: a modified copy of a token. Modes: profile=UUID and admin keep the old signature;
# none drops it (alg none); expired and resign sign again with KEY (expired also moves the expiry one hour back).
forge() {
	python3 - "$@" <<'PY'
import base64, json, subprocess, sys, time
def b64d(s): return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))
def b64e(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
token, mode = sys.argv[1], sys.argv[2]
header, payload, signature = token.split(".")
claims = json.loads(b64d(payload))
if mode.startswith("profile="):
    claims["profileId"] = mode[len("profile="):]
elif mode in ("admin", "none"):
    claims["admin"] = True
elif mode == "expired":
    claims["exp"] = int(time.time()) - 3600
    claims["iat"] = int(time.time()) - 4600
new_payload = b64e(json.dumps(claims, separators=(",", ":")).encode())
if mode == "none":
    print(b64e(b'{"alg":"none","typ":"JWT"}') + "." + new_payload + ".")
elif mode in ("expired", "resign"):
    signing_input = (header + "." + new_payload).encode()
    sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", sys.argv[3], "-binary"], input=signing_input,
                         capture_output=True, check=True).stdout
    print(header + "." + new_payload + "." + b64e(sig))
else:
    print(header + "." + new_payload + "." + signature)
PY
}

random_secret() { python3 -c 'import secrets; print(secrets.token_hex(12))'; }
random_uuid() { python3 -c 'import uuid; print(uuid.uuid4())'; }

# ---------------------------------------------------------------------------------------------------------------
# Docker
# ---------------------------------------------------------------------------------------------------------------

HAVE_DOCKER=0
if command -v docker >/dev/null && docker info >/dev/null 2>&1; then HAVE_DOCKER=1; fi
dc() { (cd "$ROOT" && docker compose --env-file "$ENV_FILE" "$@"); }

health() { # SERVICE: healthy, starting, unhealthy, or the container state when it has no health check.
	local id
	id="$(dc ps -q "$1" 2>/dev/null | head -1)"
	[ -n "$id" ] || { echo missing; return; }
	docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$id" 2>/dev/null || echo missing
}

wait_healthy() { # SERVICE...: waits up to 5 minutes for every service to be healthy.
	local deadline=$(($(now) + 300)) service all
	while [ "$(now)" -lt "$deadline" ]; do
		all=1
		for service in "$@"; do [ "$(health "$service")" = healthy ] || all=0; done
		[ "$all" = 1 ] && return 0
		sleep 5
	done
	return 1
}

# ---------------------------------------------------------------------------------------------------------------
# Test data
# ---------------------------------------------------------------------------------------------------------------

TEST_DIR_HOST="$MEDIA_HOST/homeflix-acceptance-$RUN"
TEST_DIR="/media/library/homeflix-acceptance-$RUN"
SAMPLE_TITLE="Acceptance Sample Film $RUN"
OTHER_TITLE="Acceptance Other Film $RUN"
THIRD_TITLE="Acceptance Third Film $RUN"
ADDED_TITLE="Acceptance Added Film $RUN"
UNSUPPORTED_NAME="Acceptance Unsupported $RUN.mkv"
LINK_TITLE="Acceptance Link $RUN"
GENRE_A="Acceptance Drama"
GENRE_B="Acceptance Comedy"
VIDEO_KIND=""
FIXTURE=0
ADDED_ROOT_ID=""
SAMPLE=""; OTHER=""; THIRD=""; ADDED=""
USER1_ID=""; USER2_ID=""; PROFILE_A=""; PROFILE_B=""; PROFILE_C=""
USER1_EMAIL="acceptance.$RUN.one@example.com"; USER1_PASSWORD="$(random_secret)"
USER2_EMAIL="acceptance.$RUN.two@example.com"; USER2_PASSWORD="$(random_secret)"
THIRD_REMOVED=0
STOPPED=()

make_video() { # FILE: a 60-second MP4 (H.264, AAC) with ffmpeg, or 3 MB of random bytes without it.
	if command -v ffmpeg >/dev/null; then
		ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=640x360:rate=25:duration=60" \
			-f lavfi -i "sine=frequency=440:duration=60" -c:v libx264 -pix_fmt yuv420p -c:a aac \
			-movflags +faststart -shortest "$1" && { VIDEO_KIND="real MP4 test clips (ffmpeg, 60 s)"; return 0; }
	fi
	head -c 3145728 /dev/urandom >"$1"
	VIDEO_KIND="random bytes named .mp4 (ffmpeg not found): API checks only, not playable"
}

scan() { # Runs a scan as administrator, retrying while another one runs. Leaves the report in $BODY.
	local _
	for _ in 1 2 3 4 5 6; do
		TIMEOUT=300 api admin POST /api/library/scans ""
		[ "$CODE" = 409 ] || return 0
		sleep 5
	done
}

titles_of_run() { # Lists, in $BODY, every title of this run.
	api admin GET /api/library/media "" -G --data-urlencode "query=$RUN" --data-urlencode "limit=100"
}

id_of() { # TITLE: the id of a title in the last list, empty when it is not there.
	jget "next((m['id'] for m in d if m['title'] == a[0]), '')" "$1"
}

count_of() { # TITLE: how many times a title is in the last list.
	jget "sum(1 for m in d if m['title'] == a[0])" "$1"
}

set_media() { # ID TITLE GENRE DESCRIPTION: edits a title's information as administrator.
	api admin PUT "/api/library/media/$1" "{\"title\":\"$2\",\"description\":\"$4\",\"genres\":[$3],\"durationSeconds\":60,\"posterUrl\":null}"
}

fixture() {
	[ "$FIXTURE" = 1 ] && return 0
	FIXTURE=1
	echo "== Test data"

	if ! mkdir -p "$TEST_DIR_HOST" 2>/dev/null; then
		echo "Cannot create $TEST_DIR_HOST (MEDIA_LIBRARY_PATH must be writable by you to run this script)." >&2
		exit 2
	fi
	chmod 755 "$TEST_DIR_HOST"
	make_video "$TEST_DIR_HOST/$SAMPLE_TITLE.mp4"
	cp "$TEST_DIR_HOST/$SAMPLE_TITLE.mp4" "$TEST_DIR_HOST/$OTHER_TITLE.mp4"
	cp "$TEST_DIR_HOST/$SAMPLE_TITLE.mp4" "$TEST_DIR_HOST/$THIRD_TITLE.mp4"
	head -c 65536 /dev/urandom >"$TEST_DIR_HOST/$UNSUPPORTED_NAME"
	# A link that leads out of the folder: the indexer must not follow it (AS-07.5, LIB-08).
	ln -s /etc/passwd "$TEST_DIR_HOST/$LINK_TITLE.mp4" 2>/dev/null || true
	chmod a+r "$TEST_DIR_HOST"/*.mp4 "$TEST_DIR_HOST"/*.mkv 2>/dev/null || true
	echo "  videos: $VIDEO_KIND"
	echo "  folder: $TEST_DIR"

	api admin POST /api/library/roots "{\"path\":\"$TEST_DIR\"}"
	case "$CODE" in
		201) ADDED_ROOT_ID="$(jget "d['id']")"; echo "  folder authorized for this run" ;;
		409) echo "  folder already covered by an authorized folder ($(error_code))" ;;
		*) echo "Could not authorize $TEST_DIR: $CODE $(error_code)" >&2; exit 2 ;;
	esac

	scan
	[ "$CODE" = 200 ] || { echo "The first scan failed: $CODE $(error_code)" >&2; exit 2; }
	cp "$BODY" "$WORK/scan1.json"
	titles_of_run
	cp "$BODY" "$WORK/titles1.json"
	SAMPLE="$(id_of "$SAMPLE_TITLE")"; OTHER="$(id_of "$OTHER_TITLE")"; THIRD="$(id_of "$THIRD_TITLE")"
	if [ -z "$SAMPLE" ] || [ -z "$OTHER" ] || [ -z "$THIRD" ]; then
		echo "The test videos were not indexed (titles found: $(jget "[m['title'] for m in d]"))." >&2
		echo "Check that MEDIA_LIBRARY_PATH in $ENV_FILE is the folder mounted as /media/library." >&2
		exit 2
	fi
	set_media "$SAMPLE" "$SAMPLE_TITLE" "\"$GENRE_A\"" "Test video of the acceptance run."
	set_media "$OTHER" "$OTHER_TITLE" "\"$GENRE_B\"" "Test video of the acceptance run."
	set_media "$THIRD" "$THIRD_TITLE" "" "Kept when the file is gone."

	echo "== Test accounts"
	api admin POST /api/identity/accounts "$(json_credentials "$USER1_EMAIL" "$USER1_PASSWORD" | sed 's/}$/,"admin":false}/')"
	USER1_ID="$(jget "d['id']")"
	api admin POST /api/identity/accounts "$(json_credentials "$USER2_EMAIL" "$USER2_PASSWORD" | sed 's/}$/,"admin":false}/')"
	USER2_ID="$(jget "d['id']")"
	if [ -z "$USER1_ID" ] || [ -z "$USER2_ID" ]; then echo "Could not create the test accounts: $CODE $(error_code)" >&2; exit 2; fi
	sign_in user1 "$USER1_EMAIL" "$USER1_PASSWORD" || { echo "The test user cannot sign in: $CODE" >&2; exit 2; }
	sign_in user2 "$USER2_EMAIL" "$USER2_PASSWORD" || { echo "The second test user cannot sign in: $CODE" >&2; exit 2; }
	api user1 POST /api/identity/profiles '{"name":"Acceptance A"}'; PROFILE_A="$(jget "d['id']")"
	api user1 POST /api/identity/profiles '{"name":"Acceptance B"}'; PROFILE_B="$(jget "d['id']")"
	api user2 POST /api/identity/profiles '{"name":"Acceptance C"}'; PROFILE_C="$(jget "d['id']")"
	if [ -z "$PROFILE_A" ] || [ -z "$PROFILE_B" ] || [ -z "$PROFILE_C" ]; then echo "Could not create the test profiles: $CODE $(error_code)" >&2; exit 2; fi
	echo "  two user accounts, profiles A and B for the first, C for the second"
}

select_profile() { api "$1" POST "/api/identity/profiles/$2/select" ""; }

remove_third() { # Removes the third video's file and scans again (AS-02.4, AS-09.1).
	[ "$THIRD_REMOVED" = 1 ] && return 0
	THIRD_REMOVED=1
	rm -f "$TEST_DIR_HOST/$THIRD_TITLE.mp4"
	scan
}

# ---------------------------------------------------------------------------------------------------------------
# AS-01: install from the repository
# ---------------------------------------------------------------------------------------------------------------

group_install() {
	echo "== AS-01 Install from the repository"
	local service state

	if [ "$HAVE_DOCKER" = 1 ]; then
		begin AS-01.1 "every container is healthy (the clean install itself is checked by hand, L2)"
		for service in "${SERVICES[@]}"; do
			state="$(health "$service")"
			if [ "$state" = healthy ]; then ok "$service healthy"; else bad "$service $state"; fi
		done
		end
	else
		skip AS-01.1 "every container is healthy" "docker is not available to this script"
	fi

	begin AS-01.2 "no default account or password is accepted (the first-run screen is checked by hand)"
	local login
	for login in "admin@example.com:admin" "admin@homeflix.local:admin" "admin@homeflix.local:adminadmin" "admin:password"; do
		json_credentials "${login%%:*}" "${login#*:}" >"$WORK/default.json"
		api none POST /api/identity/auth/sign-in "$(cat "$WORK/default.json")"
		want "sign-in with ${login%%:*} and a default password" "400|401" -
	done
	end

	begin AS-01.3 "the first-run setup cannot be used a second time"
	api none GET /api/identity/setup/status ""
	if [ "$CODE" = 200 ] && [ "$(jget "d['setupRequired']")" = false ]; then ok "setup status: setupRequired false"; else bad "setup status: $CODE $(head -c 100 "$BODY")"; fi
	api none POST /api/identity/setup/admin "$(json_credentials "second.admin.$RUN@example.com" "$(random_secret)")"
	want "POST /setup/admin again" 409 setup_already_completed
	end

	begin AS-01.4 "no usable secret, password or private key in the repository or .env.example"
	if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
		local found
		found="$(cd "$ROOT" && git ls-files -z | python3 -c '
import re, sys
names = [n for n in sys.stdin.buffer.read().decode().split("\0") if n]
key = re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----\s*\n[A-Za-z0-9+/=]{40,}")
bad = [n for n in names if n == ".env" or n.startswith("secrets/") or n.endswith((".key", "-private.pem"))]
for n in names:
    try:
        text = open(n, encoding="utf-8").read()
    except (UnicodeDecodeError, OSError):
        continue
    if key.search(text):
        bad.append(n)
print(" ".join(sorted(set(bad))))')"
		if [ -z "$found" ]; then ok "no .env, secrets/ or private key in the tracked files"; else bad "tracked files: $found"; fi
		local filled
		filled="$(grep -E '^(POSTGRES_PASSWORD|IDENTITY_DB_PASSWORD|LIBRARY_DB_PASSWORD|ACQUISITION_DB_PASSWORD|IDENTITY_TO_LIBRARY_TOKEN|ACQUISITION_TO_LIBRARY_TOKEN|QBITTORRENT_USERNAME|QBITTORRENT_PASSWORD)=.+' "$ROOT/.env.example" | cut -d= -f1 | tr '\n' ' ')"
		if [ -z "$filled" ]; then ok ".env.example leaves every password and token empty"; else bad ".env.example sets $filled"; fi
		end
	else
		skip AS-01.4 "no secret in the repository" "not a git checkout"
	fi
}

# ---------------------------------------------------------------------------------------------------------------
# AS-02: configure a media library
# ---------------------------------------------------------------------------------------------------------------

group_library() {
	echo "== AS-02 Configure a media library"
	fixture
	local count

	begin AS-02.1 "3 supported videos in an authorized folder appear in the catalogue, each once"
	cp "$WORK/titles1.json" "$BODY"
	for title in "$SAMPLE_TITLE" "$OTHER_TITLE" "$THIRD_TITLE"; do
		count="$(count_of "$title")"
		if [ "$count" = 1 ]; then ok "${title% "$RUN"} once"; else bad "${title% "$RUN"} $count times"; fi
	done
	end

	begin AS-02.2 "indexing again creates no duplicate"
	scan
	want "second scan" 200 -
	titles_of_run
	for title in "$SAMPLE_TITLE" "$OTHER_TITLE" "$THIRD_TITLE"; do
		count="$(count_of "$title")"
		if [ "$count" = 1 ]; then ok "${title% "$RUN"} still once"; else bad "${title% "$RUN"} $count times"; fi
	done
	[ "$(id_of "$SAMPLE_TITLE")" = "$SAMPLE" ] && ok "same id as before" || bad "the id changed"
	end

	begin AS-02.3 "an added video appears, the others are unchanged"
	cp "$TEST_DIR_HOST/$SAMPLE_TITLE.mp4" "$TEST_DIR_HOST/$ADDED_TITLE.mp4"
	scan
	want "scan" 200 -
	titles_of_run
	ADDED="$(id_of "$ADDED_TITLE")"
	[ -n "$ADDED" ] && ok "the added title is listed" || bad "the added title is not listed"
	if [ "$(id_of "$SAMPLE_TITLE")" = "$SAMPLE" ] && [ "$(id_of "$OTHER_TITLE")" = "$OTHER" ] && [ "$(id_of "$THIRD_TITLE")" = "$THIRD" ]; then
		ok "the 3 others keep their ids"
	else
		bad "an existing title changed"
	fi
	api admin GET "/api/library/media/$SAMPLE" ""
	[ "$(jget "a[0] in d['genres']" "$GENRE_A")" = true ] && ok "an edited genre survives the scan" || bad "the edited genre was lost"
	end

	begin AS-02.4 "a removed file keeps its title, marked unavailable, with its information"
	remove_third
	want "scan" 200 -
	api admin GET "/api/library/media/$THIRD" ""
	want "GET the title" 200
	[ "$(jget "d['availability']")" = UNAVAILABLE ] && ok "availability UNAVAILABLE" || bad "availability $(jget "d['availability']")"
	[ "$(jget "d['description']")" = "Kept when the file is gone." ] && ok "description kept" || bad "description lost"
	end

	begin AS-02.5 "an unsupported file is not indexed and the scan reports it"
	cp "$WORK/scan1.json" "$BODY"
	[ "$(jget "a[0] in str(d['unsupported'])" "${UNSUPPORTED_NAME%.mkv}")" = true ] \
		&& ok "listed in the scan report's unsupported files" || bad "not in the report: $(jget "d['unsupported']")"
	titles_of_run
	[ "$(count_of "${UNSUPPORTED_NAME%.mkv}")" = 0 ] && ok "not in the catalogue" || bad "it was indexed"
	end

	begin AS-02.6 "a missing or forbidden folder is refused with a plain message, nothing is added"
	api admin GET /api/library/roots ""
	local roots_before
	roots_before="$(jget "len(d)")"
	api admin POST /api/library/roots "{\"path\":\"$TEST_DIR/does-not-exist\"}"
	want "folder that does not exist" 400 directory_not_found
	api admin POST /api/library/roots '{"path":"/etc"}'
	want "folder outside the library" 400 directory_outside_library
	api admin POST /api/library/roots '{"path":"/media/library/../../etc"}'
	want "folder that climbs out with ../" 400 -
	api admin GET /api/library/roots ""
	[ "$(jget "len(d)")" = "$roots_before" ] && ok "still $roots_before folders" || bad "the folder list changed"
	end

	begin AS-02.7 "a user who is not an administrator cannot configure or index (403)"
	select_profile user1 "$PROFILE_A"
	api user1 GET /api/library/roots ""
	want "GET /roots" 403 forbidden
	api user1 POST /api/library/roots "{\"path\":\"$TEST_DIR\"}"
	want "POST /roots" 403 forbidden
	api user1 POST /api/library/scans ""
	want "POST /scans" 403 forbidden
	api admin GET /api/library/roots ""
	[ "$(jget "len(d)")" = "$roots_before" ] && ok "folder list unchanged" || bad "the folder list changed"
	end

	if [ "$HAVE_DOCKER" = 1 ] && dc exec -T library-service sh -c true >/dev/null 2>&1; then
		begin AS-02.8 "the media folders are read-only inside the library container"
		local folder
		for folder in /media/library /media/downloads; do
			if dc exec -T library-service sh -c "touch $folder/.homeflix-write-check" >/dev/null 2>&1; then
				bad "a file could be created in $folder"
				dc exec -T library-service sh -c "rm -f $folder/.homeflix-write-check" >/dev/null 2>&1
			else
				ok "write refused in $folder"
			fi
		done
		end
	else
		skip AS-02.8 "the media folders are read-only" "docker, or a shell in the library container, is not available to this script"
	fi
}

# ---------------------------------------------------------------------------------------------------------------
# AS-03: search and play a movie
# ---------------------------------------------------------------------------------------------------------------

group_catalogue() {
	echo "== AS-03 Search and play a movie"
	fixture
	select_profile user1 "$PROFILE_A"

	begin AS-03.1 "searching part of a title finds it, and not a title that does not match"
	api user1 GET /api/library/media "" -G --data-urlencode "query=sample film $RUN"
	want "search" 200
	[ "$(jget "any(m['id'] == a[0] for m in d)" "$SAMPLE")" = true ] && ok "Sample Film found (lower-case, part of the title)" || bad "Sample Film not found"
	[ "$(jget "any(m['id'] == a[0] for m in d)" "$OTHER")" = false ] && ok "Other Film not in the results" || bad "Other Film is in the results"
	end

	begin AS-03.2 "filtering by genre shows only that genre"
	api user1 GET /api/library/genres ""
	[ "$(jget "a[0] in d and a[1] in d" "$GENRE_A" "$GENRE_B")" = true ] && ok "both genres offered" || bad "genres: $(head -c 200 "$BODY")"
	api user1 GET /api/library/media "" -G --data-urlencode "genre=$GENRE_A" --data-urlencode "limit=100"
	want "filter" 200
	[ "$(jget "any(m['id'] == a[0] for m in d)" "$SAMPLE")" = true ] && ok "Sample Film shown" || bad "Sample Film missing"
	[ "$(jget "any(m['id'] == a[0] for m in d)" "$OTHER")" = false ] && ok "Other Film not shown" || bad "Other Film shown"
	[ "$(jget "all(a[0] in m['genres'] for m in d)" "$GENRE_A")" = true ] && ok "every result has the genre" || bad "a result has another genre"
	end

	begin AS-03.3 "the movie details have title, description, poster, genre, duration and availability"
	api user1 GET "/api/library/media/$SAMPLE" ""
	want "GET the title" 200
	[ "$(jget "all(k in d for k in ('title', 'description', 'posterUrl', 'genres', 'durationSeconds', 'availability'))")" = true ] \
		&& ok "all six fields present" || bad "fields: $(jget "sorted(d)")"
	[ "$(jget "d['availability']")" = AVAILABLE ] && ok "AVAILABLE" || bad "availability $(jget "d['availability']")"
	end

	local file="$TEST_DIR_HOST/$SAMPLE_TITLE.mp4" size mid
	size="$(wc -c <"$file" | tr -d ' ')"
	mid=$((size / 2))

	begin AS-03.5 "seeking: a range in the middle is served without the start of the file"
	api user1 GET "/api/library/media/$SAMPLE/stream" "" -H "Range: bytes=$mid-$((mid + 1023))"
	want "Range in the middle" 206
	[ "$(header Content-Range)" = "bytes $mid-$((mid + 1023))/$size" ] && ok "Content-Range bytes $mid-$((mid + 1023))/$size" || bad "Content-Range [$(header Content-Range)]"
	# Compared through a file: with pipefail, tail stopped early by head would fail the pipeline.
	tail -c +$((mid + 1)) "$file" 2>/dev/null | head -c 1024 >"$WORK/slice"
	if cmp -s "$WORK/slice" "$BODY"; then ok "the 1024 bytes are the file's"; else bad "the bytes differ from the file"; fi
	end

	begin AS-03.6 "a Range request gets 206 with a correct Content-Range; no session is refused"
	api user1 GET "/api/library/media/$SAMPLE/stream" "" -H "Range: bytes=0-1023"
	want "Range bytes=0-1023" 206
	[ "$(header Content-Range)" = "bytes 0-1023/$size" ] && ok "Content-Range bytes 0-1023/$size" || bad "Content-Range [$(header Content-Range)]"
	[ "$(wc -c <"$BODY" | tr -d ' ')" = 1024 ] && ok "1024 bytes" || bad "$(wc -c <"$BODY" | tr -d ' ') bytes"
	api none GET "/api/library/media/$SAMPLE/stream" "" -H "Range: bytes=0-1023"
	want "same request without a session" 401 unauthenticated
	end

	begin AS-03.7 "a title without a poster has no poster address (the interface shows the placeholder)"
	api user1 GET "/api/library/media/$OTHER" ""
	[ "$(jget "d['posterUrl']")" = null ] && ok "posterUrl null" || bad "posterUrl $(jget "d['posterUrl']")"
	end
}

# ---------------------------------------------------------------------------------------------------------------
# AS-04: pause and resume
# ---------------------------------------------------------------------------------------------------------------

group_resume() {
	echo "== AS-04 Pause and resume"
	fixture
	select_profile user1 "$PROFILE_A"

	begin AS-04.1 "a position after 30 seconds or more is saved for the active profile"
	api user1 PUT "/api/library/progress/$SAMPLE" '{"positionSeconds":40,"durationSeconds":60}'
	want "save 40 s of 60 s" 200
	[ "$(jget "d['state']")" = STARTED ] && ok "state STARTED" || bad "state $(jget "d['state']")"
	end

	begin AS-04.2 "after signing out and in again, the title is in continue watching at its position"
	api user1 POST /api/identity/auth/sign-out ""
	want "sign out" "200|204" -
	sign_in user1 "$USER1_EMAIL" "$USER1_PASSWORD" && ok "signed in again" || bad "sign-in: $CODE"
	select_profile user1 "$PROFILE_A"
	want "select the same profile" 200
	api user1 GET /api/library/progress "" -G --data-urlencode "state=STARTED"
	want "continue watching" 200
	local position
	position="$(jget "next((e['positionSeconds'] for e in d if e['mediaId'] == a[0]), '')" "$SAMPLE")"
	if [ -n "$position" ] && [ "$position" -ge 30 ] && [ "$position" -le 50 ]; then ok "listed at $position s (within 10 s of 40)"; else bad "position [$position]"; fi
	end

	begin AS-04.3 "a title played to the end is completed and leaves continue watching"
	api user1 PUT "/api/library/progress/$SAMPLE" '{"positionSeconds":58,"durationSeconds":60}'
	want "save 58 s of 60 s" 200
	[ "$(jget "d['state']")" = COMPLETED ] && ok "state COMPLETED" || bad "state $(jget "d['state']")"
	api user1 GET /api/library/progress "" -G --data-urlencode "state=STARTED"
	[ "$(jget "any(e['mediaId'] == a[0] for e in d)" "$SAMPLE")" = false ] && ok "not in continue watching" || bad "still in continue watching"
	end

	begin AS-04.4 "resetting the progress makes the title not started"
	api user1 DELETE "/api/library/progress/$SAMPLE" ""
	want "reset" 204
	api user1 GET "/api/library/progress/$SAMPLE" ""
	want "GET the progress afterwards" 404 -
	end
}

# ---------------------------------------------------------------------------------------------------------------
# AS-05: switch profiles
# ---------------------------------------------------------------------------------------------------------------

group_profiles() {
	echo "== AS-05 Switch profiles"
	fixture

	begin AS-05.1 "after sign-in a profile must be selected before the catalogue data"
	sign_in user1 "$USER1_EMAIL" "$USER1_PASSWORD" && ok "signed in" || bad "sign-in: $CODE"
	api user1 GET /api/identity/auth/me ""
	[ "$(jget "d.get('profileId')")" = null ] && ok "no active profile in the new session" || bad "profileId $(jget "d.get('profileId')")"
	api user1 GET /api/library/favourites ""
	want "My List without a profile" 403 profile_not_selected
	end

	begin AS-05.2 "profile A's favourite and progress are kept for A"
	select_profile user1 "$PROFILE_A"
	want "select A" 200
	api user1 PUT "/api/library/favourites/$SAMPLE" ""
	want "add Sample Film to My List" 204
	api user1 PUT "/api/library/progress/$OTHER" '{"positionSeconds":30,"durationSeconds":60}'
	want "watch part of Other Film" 200
	api user1 GET /api/library/favourites ""
	[ "$(jget "any(m['id'] == a[0] for m in d)" "$SAMPLE")" = true ] && ok "Sample Film in A's list" || bad "not in A's list"
	api user1 GET /api/library/progress ""
	[ "$(jget "any(e['mediaId'] == a[0] for e in d)" "$OTHER")" = true ] && ok "Other Film in A's progress" || bad "not in A's progress"
	end

	begin AS-05.3 "profile B sees an empty list and no progress"
	select_profile user1 "$PROFILE_B"
	want "switch to B" 200
	api user1 GET /api/library/favourites ""
	[ "$(jget "len(d)")" = 0 ] && ok "B's My List empty" || bad "B's list: $(jget "[m['title'] for m in d]")"
	api user1 GET /api/library/progress ""
	[ "$(jget "len(d)")" = 0 ] && ok "B's progress empty" || bad "B's progress has $(jget "len(d)") entries"
	end

	begin AS-05.4 "with B active, A's data cannot be reached by changing the profile id"
	api user1 GET /api/library/favourites "" -G --data-urlencode "profileId=$PROFILE_A"
	[ "$CODE" = 200 ] && [ "$(jget "len(d)")" = 0 ] && ok "?profileId=A ignored: B's empty list" || bad "?profileId=A: $CODE, $(jget "len(d)") items"
	api user1 GET "/api/library/progress/$OTHER" "" -G --data-urlencode "profileId=$PROFILE_A"
	want "A's progress on Other Film with ?profileId=A" 404 -
	local forged
	forged="$(forge "$(token_of user1)" "profile=$PROFILE_A")"
	api "token:$forged" GET /api/library/favourites ""
	want "token edited to profile A (signature unchanged)" 401 unauthenticated
	end

	begin AS-05.5 "another account cannot use a profile of the first account"
	api user2 POST "/api/identity/profiles/$PROFILE_A/select" ""
	want "select A from the second account" 404 not_found
	api user2 PUT "/api/identity/profiles/$PROFILE_A" '{"name":"Taken over"}'
	want "rename A from the second account" 404 not_found
	select_profile user2 "$PROFILE_C"
	api user2 GET /api/library/favourites ""
	[ "$(jget "any(m['id'] == a[0] for m in d)" "$SAMPLE")" = false ] && ok "A's favourite not in the second account's list" || bad "A's favourite is visible"
	api user1 GET /api/identity/profiles ""
	[ "$(jget "next((p['name'] for p in d if p['id'] == a[0]), '')" "$PROFILE_A")" = "Acceptance A" ] && ok "A keeps its name" || bad "A was renamed"
	end
}

# ---------------------------------------------------------------------------------------------------------------
# AS-06: acquire missing content (the real transfer is checked by hand)
# ---------------------------------------------------------------------------------------------------------------

cancel_if_started() { # When a request that must be refused started a download anyway, cancel it at once.
	if [ "$CODE" = 201 ]; then
		local id
		id="$(jget "d['id']")"
		api admin POST "/api/acquisition/downloads/$id/cancel" ""
		bad "a download was started and had to be cancelled ($id)"
	fi
}

group_acquisition() {
	echo "== AS-06 Acquire missing content"
	fixture
	local entry

	begin AS-06.1 "the acquisition catalogue lists only entries with a source and a licence"
	api admin GET /api/acquisition/entries ""
	want "GET /entries" 200
	entry="$(jget "d[0]['id']")"
	[ "$(jget "len(d) > 0")" = true ] && ok "$(jget "len(d)") entries" || bad "the catalogue is empty"
	[ "$(jget "all(all(str(e.get(k) or '').strip() for k in ('sourceName', 'sourceUrl', 'licence', 'licenceUrl')) for e in d)")" = true ] \
		&& ok "each has a source, a source address, a licence and a licence address" || bad "an entry lacks its source or licence"
	end

	if [ -n "$entry" ]; then
		begin AS-06.2 "a download without the rights acknowledgement is refused by the server (the reminder is checked by hand)"
		api admin POST /api/acquisition/downloads "{\"entryId\":\"$entry\",\"rightsAcknowledged\":false}"
		want "rightsAcknowledged false" 400 -
		cancel_if_started
		api admin POST /api/acquisition/downloads "{\"entryId\":\"$entry\"}"
		want "no rightsAcknowledged" 400 -
		cancel_if_started
		end
	else
		skip AS-06.2 "rights acknowledgement required" "no entry in the catalogue"
	fi

	begin AS-06.6 "a user who is not an administrator cannot use acquisition (403)"
	select_profile user1 "$PROFILE_A"
	api user1 GET /api/acquisition/entries ""
	want "GET /entries" 403 forbidden
	api user1 GET /api/acquisition/downloads ""
	want "GET /downloads" 403 forbidden
	api user1 POST /api/acquisition/downloads "{\"entryId\":\"${entry:-$(random_uuid)}\",\"rightsAcknowledged\":true}"
	want "POST /downloads" 403 forbidden
	cancel_if_started
	end

	begin AS-06.7 "qBittorrent is unreachable through the gateway and from outside the Compose network"
	api none GET /api/qbittorrent/ ""
	want "/api/qbittorrent/" 404 -
	grep -qi qbittorrent "$BODY" && bad "the answer mentions qBittorrent" || ok "no qBittorrent page"
	api none POST /api/v2/auth/login "" --data 'username=admin&password=adminadmin'
	[ "$CODE" != 200 ] && ok "qBittorrent API login path: $CODE" || bad "qBittorrent API login path answers 200"
	if [ "$HAVE_DOCKER" = 1 ]; then
		[ -z "$(dc port qbittorrent 8080 2>/dev/null)" ] && ok "web port 8080 not published on the host" || bad "port 8080 is published"
		if (cd "$ROOT" && qbittorrent/check-isolation.sh "$ENV_FILE") >"$WORK/isolation.log" 2>&1; then
			ok "qbittorrent/check-isolation.sh: $(grep -c '^PASS' "$WORK/isolation.log") checks passed"
		else
			bad "qbittorrent/check-isolation.sh: $(grep -c '^FAIL' "$WORK/isolation.log") checks failed, first: $(grep -m 2 '^FAIL' "$WORK/isolation.log" | tr '\n' ' ')"
		fi
	fi
	end

	begin AS-06.8 "an arbitrary source or an entry that is not in the catalogue is refused"
	api admin POST /api/acquisition/downloads "{\"entryId\":\"$(random_uuid)\",\"rightsAcknowledged\":true}"
	want "unknown entry id" 404 -
	cancel_if_started
	api admin POST /api/acquisition/downloads '{"entryId":"https://example.com/film.torrent","rightsAcknowledged":true}'
	want "a URL as the entry" 400 -
	cancel_if_started
	api admin POST /api/acquisition/downloads '{"magnet":"magnet:?xt=urn:btih:0000000000000000000000000000000000000000","rightsAcknowledged":true}'
	want "a magnet link without an entry" 400 -
	cancel_if_started
	end
}

# ---------------------------------------------------------------------------------------------------------------
# AS-07: attempt an unauthorized action
# ---------------------------------------------------------------------------------------------------------------

group_unauthorized() {
	echo "== AS-07 Attempt an unauthorized action"
	fixture
	local request method path

	begin AS-07.1 "every protected endpoint answers 401 without a session, with the common error"
	for request in "GET /api/identity/auth/me" "GET /api/identity/profiles" "GET /api/identity/accounts" \
		"GET /api/library/media" "GET /api/library/media/$SAMPLE" "GET /api/library/roots" "GET /api/library/favourites" \
		"GET /api/library/progress" "POST /api/library/scans" "GET /api/acquisition/entries" "GET /api/acquisition/downloads"; do
		method="${request%% *}"; path="${request#* }"
		api none "$method" "$path" ""
		want "$method ${path/$SAMPLE/ID}" 401 unauthenticated
	done
	end

	begin AS-07.2 "every administrator endpoint answers 403 to a user, and nothing changes"
	select_profile user1 "$PROFILE_A"
	api admin GET /api/library/roots ""
	local roots_before random
	roots_before="$(jget "len(d)")"
	random="$(random_uuid)"
	api user1 GET /api/identity/accounts ""; want "GET /accounts" 403 forbidden
	api user1 POST /api/identity/accounts "$(json_credentials "intruder.$RUN@example.com" "$(random_secret)")"; want "POST /accounts" 403 forbidden
	api user1 PUT "/api/identity/accounts/$USER2_ID/role" '{"admin":true}'; want "PUT /accounts/{id}/role" 403 forbidden
	api user1 POST "/api/identity/accounts/$USER2_ID/disable" ""; want "POST /accounts/{id}/disable" 403 forbidden
	api user1 DELETE "/api/identity/accounts/$USER2_ID" ""; want "DELETE /accounts/{id}" 403 forbidden
	api user1 POST /api/library/roots "{\"path\":\"$TEST_DIR\"}"; want "POST /roots" 403 forbidden
	api user1 DELETE "/api/library/roots/$random" ""; want "DELETE /roots/{id}" 403 forbidden
	api user1 POST /api/library/scans ""; want "POST /scans" 403 forbidden
	api user1 PUT "/api/library/media/$SAMPLE" '{"title":"Changed by a user","genres":[]}'; want "PUT /media/{id}" 403 forbidden
	api user1 DELETE "/api/library/media/$SAMPLE" ""; want "DELETE /media/{id}" 403 forbidden
	api user1 GET /api/acquisition/entries ""; want "GET /entries" 403 forbidden
	api user1 POST /api/acquisition/downloads "{\"entryId\":\"$random\",\"rightsAcknowledged\":true}"; want "POST /downloads" 403 forbidden
	cancel_if_started
	api user1 POST "/api/acquisition/downloads/$random/cancel" ""; want "POST /downloads/{id}/cancel" 403 forbidden
	api admin GET /api/identity/accounts "" -G --data-urlencode "limit=100"
	[ "$(jget "next((x['admin'] is False and x['disabled'] is False for x in d if x['id'] == a[0]), False)" "$USER2_ID")" = true ] \
		&& ok "the second account is unchanged" || bad "the second account changed or is gone"
	api admin GET "/api/library/media/$SAMPLE" ""
	[ "$(jget "d['title']")" = "$SAMPLE_TITLE" ] && ok "the title is unchanged" || bad "the title changed or is gone"
	api admin GET /api/library/roots ""
	[ "$(jget "len(d)")" = "$roots_before" ] && ok "the folders are unchanged" || bad "the folder list changed"
	end

	begin AS-07.4 "a stream without a valid session is refused and no video byte is sent"
	api none GET "/api/library/media/$SAMPLE/stream" ""
	want "no session" 401 unauthenticated
	api "token:$(forge "$(token_of user1)" admin)" GET "/api/library/media/$SAMPLE/stream" "" -H "Range: bytes=0-1023"
	want "tampered token" 401 unauthenticated
	end

	begin AS-07.5 "a path outside the authorized folders is refused and no file is read"
	for path in "/api/library/media/..%2F..%2F..%2F..%2Fetc%2Fpasswd/stream" "/api/library/media/%2Fetc%2Fpasswd/stream" \
		"/api/library/media/$SAMPLE/../../../../etc/passwd"; do
		api user1 GET "$path" "" --path-as-is
		if grep -q 'root:' "$BODY" || [[ "$(header Content-Type)" == video/* || "$(header Content-Type)" == application/octet-stream* ]]; then
			bad "${path/$SAMPLE/ID}: $CODE, file content returned"
		elif [ "${CODE:0:1}" != 2 ]; then
			ok "${path/$SAMPLE/ID}: $CODE"
		elif [[ "$(header Content-Type)" == text/html* ]]; then
			# The gateway resolves the dots first, so the path climbs out of /api/ to a frontend route: the app page, not the file.
			ok "${path/$SAMPLE/ID}: $CODE with the frontend page (the gateway resolved it outside /api/)"
		else
			bad "${path/$SAMPLE/ID}: $CODE, $(header Content-Type)"
		fi
	done
	titles_of_run
	if [ -L "$TEST_DIR_HOST/$LINK_TITLE.mp4" ]; then
		[ "$(count_of "$LINK_TITLE")" = 0 ] && ok "a link to /etc/passwd in the folder is not indexed" || bad "the link to /etc/passwd was indexed"
	fi
	end

	begin AS-07.6 "a disabled account cannot sign in or renew, and its old session ends with its token"
	local old
	old="$(token_of user2)"
	api admin POST "/api/identity/accounts/$USER2_ID/disable" ""
	want "administrator disables the second account" 200
	json_credentials "$USER2_EMAIL" "$USER2_PASSWORD" >"$WORK/disabled.json"
	api none POST /api/identity/auth/sign-in "$(cat "$WORK/disabled.json")"
	rm -f "$WORK/disabled.json"
	want "sign-in" 401 invalid_credentials
	api "token:$old" POST /api/identity/auth/refresh ""
	want "renew the old session" 401 unauthenticated
	api "token:$old" GET /api/identity/auth/me ""
	want "identity service with the old session" 401 unauthenticated
	api "token:$old" GET /api/library/media ""
	# AS-07.6 accepts this window: the token stays valid until it expires (ADR-0026).
	if [ "$CODE" = 401 ] || [ "$CODE" = 200 ]; then
		ok "library service with the old session: $CODE (refused at the latest when the token expires, within 15 min; ADR-0026)"
	else
		bad "library service with the old session: $CODE"
	fi
	end

	begin AS-07.7 "an expired or tampered token gets 401"
	local token
	token="$(token_of user1)"
	for request in "/api/identity/auth/me" "/api/library/media" "/api/acquisition/entries"; do
		api "token:$(forge "$token" admin)" GET "$request" ""
		want "payload changed, $request" 401 unauthenticated
		api "token:$(forge "$token" none)" GET "$request" ""
		want "alg none, $request" 401 unauthenticated
	done
	if command -v openssl >/dev/null; then
		openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$WORK/other-key.pem" 2>/dev/null
		api "token:$(forge "$token" resign "$WORK/other-key.pem")" GET /api/library/media ""
		want "signed with another key" 401 unauthenticated
		if [ -r "$JWT_KEY" ]; then
			api "token:$(forge "$token" expired "$JWT_KEY")" GET /api/library/media ""
			want "expired one hour ago, real key, library" 401 unauthenticated
			api "token:$(forge "$token" expired "$JWT_KEY")" GET /api/identity/auth/me ""
			want "expired one hour ago, real key, identity" 401 unauthenticated
		else
			ok "expired token not tried: the signing key is not readable here"
		fi
	else
		ok "wrong-key and expired tokens not tried: openssl not found"
	fi
	end
}

# ---------------------------------------------------------------------------------------------------------------
# AS-09 (part): a missing file
# ---------------------------------------------------------------------------------------------------------------

group_errors() {
	echo "== AS-09 A missing file"
	fixture
	remove_third
	select_profile user1 "$PROFILE_A"

	begin AS-09.1 "playing a title whose file is gone gives a plain error, with no technical detail"
	api user1 GET "/api/library/media/$THIRD/stream" "" -H "Range: bytes=0-1023"
	want "stream of the removed file" "404|409|410" -
	error_ok && ok "common error, no path or trace: $(jget "d['message']")" || bad "the body is not a clean error: $(head -c 160 "$BODY")"
	end

	begin AS-09.2 "after re-indexing the title is unavailable and keeps its information"
	api user1 GET "/api/library/media/$THIRD" ""
	want "GET the title" 200
	[ "$(jget "d['availability']")" = UNAVAILABLE ] && ok "UNAVAILABLE" || bad "availability $(jget "d['availability']")"
	[ "$(jget "d['title']")" = "$THIRD_TITLE" ] && [ "$(jget "d['description']")" = "Kept when the file is gone." ] \
		&& ok "title and description kept" || bad "information lost"
	end
}

# ---------------------------------------------------------------------------------------------------------------
# AS-10: review the AI agent
# ---------------------------------------------------------------------------------------------------------------

group_agent() {
	echo "== AS-10 Review the AI agent"
	local persona="$ROOT/docs/team/ai-agent-persona.md" reports="$ROOT/docs/team/ai-agent-reports"

	begin AS-10.1 "the agent's role and limits are documented"
	[ -s "$persona" ] && ok "docs/team/ai-agent-persona.md" || bad "no persona file"
	grep -qi "agent" "$ROOT/docs/team/working-agreement.md" 2>/dev/null && ok "named in the working agreement" || bad "not in the working agreement"
	end

	begin AS-10.2 "a findings report exists"
	local count
	count="$(find "$reports" -maxdepth 1 -name '[0-9][0-9][0-9].md' 2>/dev/null | wc -l | tr -d ' ')"
	[ "$count" -gt 0 ] && ok "$count report(s) in docs/team/ai-agent-reports/" || bad "no report"
	end

	begin AS-10.3 "each finding records the verification, a decision and the reviewer"
	local file missing seen=0
	for file in "$reports"/[0-9][0-9][0-9].md; do
		[ -f "$file" ] || continue
		seen=1
		missing="$(python3 - "$file" <<'PY'
import re, sys
rows = [l for l in open(sys.argv[1], encoding="utf-8") if re.match(r"\|\s*F\d+\s*\|", l)]
incomplete = []
for row in rows:
    cells = [c.strip() for c in row.strip().strip("|").split("|")]
    finding, verified, decision, reviewer = (cells + ["", "", "", ""])[:4]
    if not verified or decision.lower() not in ("accepted", "rejected", "deferred") or not reviewer:
        incomplete.append(finding)
print(" ".join(incomplete) if rows else "no review table")
PY
)"
		if [ -z "$missing" ]; then ok "$(basename "$file"): every finding reviewed"; else bad "$(basename "$file"): not reviewed: $missing"; fi
	done
	[ "$seen" = 1 ] || bad "no report to review"
	end
}

# ---------------------------------------------------------------------------------------------------------------
# AS-08: restart the containers (disruptive)
# ---------------------------------------------------------------------------------------------------------------

snapshot() { # A record of the data that must survive a restart, in $WORK/$1.
	{
		api admin GET /api/identity/accounts "" -G --data-urlencode "limit=100"
		echo "accounts $(jget "sorted(x['id'] for x in d)")"
		api user1 GET /api/identity/profiles ""
		echo "profiles $(jget "sorted(p['id'] for p in d)")"
		titles_of_run
		echo "titles $(jget "sorted(m['id'] for m in d)")"
		api user1 GET /api/library/favourites ""
		echo "favourites $(jget "sorted(m['id'] for m in d)")"
		api user1 GET "/api/library/progress/$SAMPLE" ""
		echo "progress $(jget "d['positionSeconds']")"
	} >"$WORK/$1"
}

files_listing() { # Names, sizes and modification times of the media and downloads folders, and the test files' hashes.
	python3 - "$MEDIA_HOST" "$DOWNLOADS_HOST" "$TEST_DIR_HOST" <<'PY'
import hashlib, os, sys
for top in sys.argv[1:3]:
    for folder, _, names in sorted(os.walk(top)):
        for name in sorted(names):
            path = os.path.join(folder, name)
            try:
                st = os.lstat(path)
            except OSError:
                continue
            print(path, st.st_size, int(st.st_mtime))
for name in sorted(os.listdir(sys.argv[3])):
    path = os.path.join(sys.argv[3], name)
    if os.path.isfile(path) and not os.path.islink(path):
        print(name, hashlib.sha256(open(path, "rb").read()).hexdigest())
PY
}

after_restart() { # LABEL: checks AS-08.1 to AS-08.3 after a restart.
	begin "AS-08.1" "every container is healthy again after $1"
	if wait_healthy "${SERVICES[@]}"; then ok "all 6 services healthy"; else
		local service
		for service in "${SERVICES[@]}"; do bad "$service $(health "$service")"; done
	fi
	end

	begin "AS-08.2" "accounts, profiles, catalogue, favourites and progress are kept after $1"
	sign_in admin "$ADMIN_EMAIL" "$ADMIN_PASSWORD" && ok "administrator signs in" || bad "administrator sign-in: $CODE"
	sign_in user1 "$USER1_EMAIL" "$USER1_PASSWORD" && ok "test user signs in" || bad "test user sign-in: $CODE"
	select_profile user1 "$PROFILE_A"
	want "profile A selected" 200
	snapshot after
	local line
	while read -r line; do
		if grep -qxF "$line" "$WORK/after"; then ok "${line%% *} kept"; else bad "${line%% *} changed: $(grep "^${line%% *} " "$WORK/after")"; fi
	done < <(grep -v '^progress ' "$WORK/before")
	end

	begin "AS-08.3" "a title with saved progress resumes from its position after $1"
	if grep -qxF "$(grep '^progress ' "$WORK/before")" "$WORK/after"; then ok "saved position $(grep '^progress ' "$WORK/after" | cut -d' ' -f2) s kept"; else bad "position $(grep '^progress ' "$WORK/after")"; fi
	end
}

group_restart() {
	echo "== AS-08 Restart the containers"
	fixture
	if [ "$HAVE_DOCKER" = 0 ]; then
		skip AS-08.1 "restart" "docker is not available to this script"
		return
	fi
	select_profile user1 "$PROFILE_A"
	api user1 PUT "/api/library/favourites/$SAMPLE" ""
	api user1 PUT "/api/library/progress/$SAMPLE" '{"positionSeconds":40,"durationSeconds":60}'
	snapshot before
	files_listing >"$WORK/files-before"

	echo "  docker compose restart"
	dc restart >/dev/null 2>&1
	after_restart "docker compose restart"

	echo "  docker compose down, then up -d (without -v)"
	dc down >/dev/null 2>&1
	dc up -d >/dev/null 2>&1
	after_restart "docker compose down and up"

	begin AS-08.4 "the media and downloads folders are untouched"
	files_listing >"$WORK/files-after"
	if cmp -s "$WORK/files-before" "$WORK/files-after"; then
		ok "same names, sizes, dates, and the same SHA-256 for the test videos"
	else
		bad "changed: $(diff "$WORK/files-before" "$WORK/files-after" | grep '^[<>]' | head -3 | tr '\n' ' ')"
	fi
	end
}

# ---------------------------------------------------------------------------------------------------------------
# AS-09: make a service unavailable (disruptive)
# ---------------------------------------------------------------------------------------------------------------

stop_service() { dc stop "$1" >/dev/null 2>&1; STOPPED+=("$1"); }
start_service() {
	dc start "$1" >/dev/null 2>&1
	wait_healthy "$1" gateway || echo "  warning: $1 is not healthy again" >&2
	local kept=() service
	for service in "${STOPPED[@]}"; do [ "$service" = "$1" ] || kept+=("$service"); done
	STOPPED=("${kept[@]+"${kept[@]}"}")
}

group_outage() {
	echo "== AS-09 Make a service unavailable"
	fixture
	if [ "$HAVE_DOCKER" = 0 ]; then
		skip AS-09.3 "outages" "docker is not available to this script"
		return
	fi
	select_profile user1 "$PROFILE_A"
	local timings=()

	stop_service acquisition-service
	begin AS-09.3 "with acquisition stopped, browsing and playback keep working"
	api user1 GET /api/library/media ""
	want "catalogue" 200
	api user1 GET "/api/library/media/$SAMPLE/stream" "" -H "Range: bytes=0-1023"
	want "stream" 206
	end
	begin AS-09.4 "with acquisition stopped, its screen gets an understandable 503 quickly"
	api admin GET /api/acquisition/entries ""
	want "GET /entries" 503 service_unavailable
	timings+=("acquisition ${TIME}s")
	python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) < 10 else 1)" "$TIME" && ok "answered in ${TIME}s" || bad "took ${TIME}s"
	end
	start_service acquisition-service

	stop_service library-service
	begin AS-09.5 "with the library stopped, the catalogue gets an understandable error"
	api user1 GET /api/library/media ""
	want "GET /media" 503 service_unavailable
	timings+=("library ${TIME}s")
	end
	start_service library-service

	stop_service identity-service
	begin AS-09.6 "with identity stopped, sign-in gets an understandable error"
	json_credentials "$USER1_EMAIL" "$USER1_PASSWORD" >"$WORK/outage.json"
	api none POST /api/identity/auth/sign-in "$(cat "$WORK/outage.json")"
	rm -f "$WORK/outage.json"
	want "sign-in" 503 service_unavailable
	timings+=("identity ${TIME}s")
	end
	start_service identity-service

	begin AS-09.7 "the outage errors use the common format and show no technical detail"
	ok "checked on each answer of AS-09.1 and AS-09.4 to AS-09.6 (want checks the body); times: ${timings[*]}"
	end
}

# ---------------------------------------------------------------------------------------------------------------
# Report and cleanup
# ---------------------------------------------------------------------------------------------------------------

write_report() {
	[ "$WRITE_REPORT" = 1 ] || return 0
	local commit short dirty file
	commit="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
	short="${commit:0:7}"
	dirty="$(git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null | head -1)"
	file="${REPORT:-$ROOT/docs/product/acceptance-runs/$(date +%Y-%m-%d)-$short-script.md}"
	if [ -z "$REPORT" ] && [ -e "$file" ]; then file="${file%.md}-$(date +%H%M%S).md"; fi
	mkdir -p "$(dirname "$file")"
	{
		echo "# Acceptance run: automated checks"
		echo
		echo "Written by \`tests/acceptance/run-acceptance.sh\` (K8, #91). The checks done by hand are recorded in [acceptance-results.md](../acceptance-results.md), which links to this file."
		echo
		echo "| | |"
		echo "|---|---|"
		echo "| Commit | \`$commit\`$([ -n "$dirty" ] && echo ' (with uncommitted changes)') |"
		echo "| Started | $STARTED_AT |"
		echo "| Finished | $(date '+%Y-%m-%d %H:%M:%S %Z') |"
		echo "| Address | $BASE |"
		echo "| Groups | ${SELECTED[*]} |"
		local engine compose
		engine="$(docker version --format '{{.Server.Version}}' 2>/dev/null | head -1)"
		compose="$(docker compose version --short 2>/dev/null | head -1)"
		echo "| Machine | $(uname -sr), Docker ${engine:-not reachable}, Compose ${compose:-not found} |"
		echo "| Test videos | ${VIDEO_KIND:-none created} |"
		echo "| Summary | **$PASSED passed, $FAILED failed, $LIMITS known limits, $SKIPPED skipped** |"
		echo
		echo "| Criterion | Result | Check | Evidence |"
		echo "|---|---|---|---|"
		local row id status check evidence
		for row in "${RESULTS[@]+"${RESULTS[@]}"}"; do
			IFS='|' read -r id status check evidence <<<"$row"
			echo "| $id | $status | $check | $evidence |"
		done
		echo
		echo "PASS: every sub-check passed. FAIL: at least one did (marked FAILED). LIMIT: the only difference is a documented known limit (marked KNOWN LIMIT). SKIP: not run, with the reason."
	} >"$file"
	echo
	echo "Results written to ${file#"$ROOT"/}"
}

cleanup() {
	local service id
	for service in "${STOPPED[@]+"${STOPPED[@]}"}"; do
		echo "Starting $service again" >&2
		dc start "$service" >/dev/null 2>&1
	done
	if [ "$FIXTURE" = 1 ] && [ "$KEEP" = 0 ]; then
		echo "Removing the test data"
		sign_in admin "$ADMIN_EMAIL" "$ADMIN_PASSWORD" >/dev/null || true
		titles_of_run
		local entries line title
		entries="$(jget "'\\n'.join(m['id'] + '|' + m['title'] for m in d if m['title'].startswith('Acceptance ') and a[0] in m['title'])" "$RUN")"
		while IFS= read -r line; do
			[ -n "$line" ] || continue
			id="${line%%|*}"; title="${line#*|}"
			# Genres first, so that no test genre is left in the filter list.
			api admin PUT "/api/library/media/$id" "{\"title\":\"$title\",\"genres\":[]}"
			api admin DELETE "/api/library/media/$id" ""
			[ "$CODE" = 204 ] || echo "  could not remove title $id: $CODE" >&2
		done <<<"$entries"
		if [ -n "$MEDIA_HOST" ] && [ "$MEDIA_HOST" != / ] && [ -n "$RUN" ]; then
			rm -rf "$TEST_DIR_HOST"
		fi
		if [ -n "$ADDED_ROOT_ID" ]; then
			api admin DELETE "/api/library/roots/$ADDED_ROOT_ID" ""
			[ "$CODE" = 204 ] || echo "  could not remove the test folder from the library: $CODE" >&2
		fi
		for id in "$USER1_ID" "$USER2_ID"; do
			[ -n "$id" ] || continue
			api admin DELETE "/api/identity/accounts/$id" ""
			[ "$CODE" = 204 ] || echo "  could not delete test account $id: $CODE" >&2
		done
	elif [ "$FIXTURE" = 1 ]; then
		echo "Kept the test data (--keep): folder $TEST_DIR, accounts $USER1_EMAIL and $USER2_EMAIL (password not shown)."
	fi
}

finish() {
	local status=$?
	trap - EXIT INT TERM
	write_report
	cleanup
	rm -rf "$WORK"
	if [ "$status" -eq 0 ] && [ "$FAILED" -gt 0 ]; then status=1; fi
	exit "$status"
}
trap finish EXIT
trap 'echo; echo "Interrupted"; exit 130' INT TERM

# ---------------------------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------------------------

echo "HomeFlix acceptance run $RUN against $BASE"
api none GET /api/identity/setup/status ""
if [ "$CODE" != 200 ]; then
	echo "HomeFlix does not answer at $BASE ($CODE). Start it with docker compose up -d and wait until it is healthy." >&2
	WRITE_REPORT=0
	exit 2
fi

needs_admin=0
for group in "${SELECTED[@]}"; do [ "$group" != agent ] && needs_admin=1; done
ADMIN_EMAIL="${HOMEFLIX_ADMIN_EMAIL:-}"
ADMIN_PASSWORD="${HOMEFLIX_ADMIN_PASSWORD:-}"
if [ "$needs_admin" = 1 ]; then
	if [ -z "$ADMIN_EMAIL" ] || [ -z "$ADMIN_PASSWORD" ]; then
		if [ ! -t 0 ]; then echo "Set HOMEFLIX_ADMIN_EMAIL and HOMEFLIX_ADMIN_PASSWORD." >&2; WRITE_REPORT=0; exit 2; fi
		[ -n "$ADMIN_EMAIL" ] || read -r -p "Administrator email: " ADMIN_EMAIL
		[ -n "$ADMIN_PASSWORD" ] || { read -r -s -p "Administrator password: " ADMIN_PASSWORD; echo; }
	fi
	if ! sign_in admin "$ADMIN_EMAIL" "$ADMIN_PASSWORD"; then
		echo "The administrator cannot sign in ($CODE $(error_code))." >&2
		WRITE_REPORT=0
		exit 2
	fi
	[ "$(jget "d['admin']")" = true ] || { echo "This account is not an administrator." >&2; WRITE_REPORT=0; exit 2; }
fi

for group in "${ORDER[@]}"; do
	selected "$group" && "group_$group"
done

echo
echo "$PASSED passed, $FAILED failed, $LIMITS known limits, $SKIPPED skipped"
