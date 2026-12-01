# Acceptance checks

`run-acceptance.sh` runs the automated part of the [acceptance plan](../../docs/product/acceptance-plan.md) against a running HomeFlix, through the gateway (issue K8, #91; TST-06, TST-08). It needs `bash`, `curl` and `python3`, plus `docker` for some groups. `ffmpeg` and `openssl` are optional.

```bash
export HOMEFLIX_ADMIN_EMAIL='the administrator email'
read -rs HOMEFLIX_ADMIN_PASSWORD && export HOMEFLIX_ADMIN_PASSWORD

tests/acceptance/run-acceptance.sh                  # every group that leaves the stack running
tests/acceptance/run-acceptance.sh restart outage   # restarts and stops containers (AS-08, AS-09)
tests/acceptance/run-acceptance.sh --help           # groups and options
```

It prints one line per criterion (PASS, FAIL, LIMIT or SKIP) and writes the results to `docs/product/acceptance-runs/`. It exits with `1` when a check failed. It creates its own test accounts and videos, and removes them at the end unless `--keep` is given. It never starts a download.

What each group checks, what is checked by hand, and how to record the results: see the [acceptance plan](../../docs/product/acceptance-plan.md).
