# Backup and restore

This page explains what HomeFlix stores, what to back up, how to back it up and how to restore it (OPS-09). It follows [ADR-0004](../adr/0004-docker-compose-deployment.md) (named volumes) and [ADR-0006](../adr/0006-postgresql-database-per-service.md) (one database per service), and answers the risks R-27 (data loss), R-28 (a restore that does not work), R-29 (backups that expose secrets) and R-30 (database users created only once) in the [risk register](../risks.md).

> **Status: not yet tested end to end.** Every command on this page was written from `compose.yaml`, `db/init/01-create-databases.sh` and `.env.example`. **They have not yet been run on a real installation.** Until the checklist in [Restore test still to perform](#restore-test-still-to-perform) is done and ticked, treat them as a starting point, and test a restore on a copy before you rely on it (R-28).

## What holds state

| What | Where | Holds | Back it up? |
|---|---|---|---|
| Volume `postgres-data` | Docker named volume (`homeflix_postgres-data` on your computer) | The three databases: accounts, profiles, catalogue, favourites, viewing progress, downloads | **Yes**, with `pg_dump` (below) |
| Volume `qbittorrent-config` | Docker named volume | The torrent client's settings and its list of torrents. **Sensitive** (R-29) | Optional |
| Volume `qbittorrent-incomplete` | Docker named volume | Downloads in progress (partial files) | **No** |
| `MEDIA_LIBRARY_PATH` folder (`./data/library`) | Folder on your computer | Your videos. HomeFlix mounts it read-only and never writes to it | **Yes**, it is your own data. Back it up as you already do |
| `DOWNLOADS_PATH` folder (`./data/downloads`) | Folder on your computer | Completed downloads | Optional: you can download them again |
| `.env` | Project folder | Database passwords, service secrets, torrent client login | **Yes**, privately |
| `secrets/` (`jwt-private.pem`, `jwt-public.pem`) | Project folder, or the paths in `JWT_PRIVATE_KEY_PATH` and `JWT_PUBLIC_KEY_PATH` | The RSA key pair that signs sessions | **Yes**, privately |

Nothing else needs saving: the images are rebuilt from the repository with `docker compose up --build`.

### What to back up, and what not

- **Back up:** the three databases, `.env`, the `secrets/` folder and your media folder.
- **The database dump is not enough without `.env`.** The passwords of the three database users live in `.env`. A dump does not contain them (it holds data, not the PostgreSQL users), so you need the matching `.env` to start the services again.
- **Do not back up** `qbittorrent-incomplete`, the containers or the images.
- **The torrent client's login and seeding limits are applied again from `.env` at every start** ([torrent-client.md](../acquisition/torrent-client.md)). The `qbittorrent-config` volume therefore mainly adds the list of torrents it knew. Skipping it loses that list, not your library.

### Keep backups private (R-29)

A backup contains personal data and secrets: the password hashes of the accounts, the session private key, the database passwords and the torrent client's configuration. Store backups on a disk or in a folder that only you can read, not in a shared folder, in Git, or in a message. Use `chmod 700` on the backup folder, and encrypt it if it leaves your computer.

## Back up

Run these commands from the project folder, with HomeFlix running (the `postgres` service must be up). They write into `backup/`, which you can move elsewhere afterwards.

```bash
mkdir -p backup && chmod 700 backup
```

### The three databases

One dump per database. The administrator of the PostgreSQL server (`POSTGRES_USER`, `homeflix_admin` by default) is available inside the container as `$POSTGRES_USER`, so you type no password. `-Fc` writes PostgreSQL's compressed custom format, which `pg_restore` reads.

```bash
for db in homeflix_identity homeflix_library homeflix_acquisition; do
  docker compose exec -T postgres sh -c "pg_dump -U \"\$POSTGRES_USER\" -Fc --no-owner -d $db" \
    > "backup/$db-$(date +%F).dump"
done
```

`-T` stops Docker from adding a terminal, which would corrupt the file. `--no-owner` leaves the owner out of the dump, because the restore sets it again. Check that each file is not empty:

```bash
ls -l backup/
```

The databases are `homeflix_identity` (accounts and profiles), `homeflix_library` (catalogue, favourites, progress) and `homeflix_acquisition` (downloads), as created by [`db/init/01-create-databases.sh`](../../db/init/01-create-databases.sh).

### `.env` and the session keys

```bash
cp .env "backup/env-$(date +%F)"
cp -r secrets "backup/secrets-$(date +%F)"
```

If you changed `JWT_PRIVATE_KEY_PATH` or `JWT_PUBLIC_KEY_PATH`, copy the files they point to instead. When restoring, copy these back to `.env` and `secrets/`.

### The torrent client volume (optional)

This copies the volume with a short-lived container that reuses the PostgreSQL image already on your computer. The volume name is the project name, `homeflix`, followed by `_qbittorrent-config` (check with `docker volume ls`).

```bash
docker run --rm \
  -v homeflix_qbittorrent-config:/data:ro \
  -v "$PWD/backup":/backup \
  postgres:17.12-alpine3.24 \
  tar czf "/backup/qbittorrent-config-$(date +%F).tar.gz" -C /data .
```

For a copy that is certain to be consistent, run `docker compose stop qbittorrent` first and `docker compose start qbittorrent` afterwards.

### Your videos

Back up `MEDIA_LIBRARY_PATH` (and `DOWNLOADS_PATH` if you want to keep downloads) with the tool you already use for your files, for example `rsync -a`. HomeFlix never changes the library folder.

## Restore

A restore puts a backup back into a HomeFlix that has the same `.env` and keys as the one it came from. It works over an existing installation (for example after a mistake) and on a new computer or after `docker compose down -v`.

### Order

1. **Put the project files back.** Clone the repository, copy the saved `.env` to `.env` and the saved keys to `secrets/` (at the paths `.env` says). Create the media folders (`mkdir -p data/library data/downloads`) and restore your videos into them.
2. **Start only the database.** `docker compose up -d postgres`, and wait until `docker compose ps postgres` says `healthy`. On an empty volume, this first start creates the three databases and their users from the passwords in `.env` ([configuration](configuration.md#database-setup-and-migrations)). They are empty.
3. **Stop everything that uses the databases.** `docker compose stop identity-service library-service acquisition-service`. (On a new computer they do not exist yet: that is fine.)
4. **Restore each database** (next section).
5. **Restore the torrent client volume** (optional, below).
6. **Start everything.** `docker compose up --build -d`, then check `docker compose ps`.
7. **Verify** with [How to verify a restore](#how-to-verify-a-restore).

### Restore the three databases

`--clean --if-exists` removes the objects of the target database before it loads the dump, so the same command works on an empty database and on one that has data. `--role` makes the restored tables belong to the service's own user again. `--exit-on-error` stops at the first problem instead of leaving a half restore.

```bash
docker compose exec -T postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d homeflix_identity --clean --if-exists --no-owner --role=homeflix_identity --exit-on-error' \
  < backup/homeflix_identity-YYYY-MM-DD.dump
docker compose exec -T postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d homeflix_library --clean --if-exists --no-owner --role=homeflix_library --exit-on-error' \
  < backup/homeflix_library-YYYY-MM-DD.dump
docker compose exec -T postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d homeflix_acquisition --clean --if-exists --no-owner --role=homeflix_acquisition --exit-on-error' \
  < backup/homeflix_acquisition-YYYY-MM-DD.dump
```

Replace `YYYY-MM-DD` with the date in the file name. Restore the three databases from the **same day**: favourites and progress in the library refer to profiles in the identity database, and downloads in the acquisition database refer to titles in the library ([consistency rules](../architecture/consistency-rules.md)).

Each service keeps its Flyway history in its own database (ADR-0007), so the dump carries it: at the next start a service sees its earlier migrations as applied and only runs newer ones. Restoring a dump from **a newer version** of HomeFlix into an older one is not supported.

### Restore the torrent client volume (optional)

With the torrent client stopped (`docker compose stop qbittorrent`):

```bash
docker run --rm \
  -v homeflix_qbittorrent-config:/data \
  -v "$PWD/backup":/backup:ro \
  postgres:17.12-alpine3.24 \
  sh -c 'cd /data && tar xzf /backup/qbittorrent-config-YYYY-MM-DD.tar.gz'
```

If the volume does not exist yet, run `docker compose up --no-start qbittorrent` first so that Compose creates it.

### If the passwords in `.env` differ

The dump holds no database passwords. If `.env` is not the one that created the volume, the services cannot connect (R-30). Either use the original `.env`, or set the passwords again with the [README procedure](../../README.md#change-a-database-password-after-the-first-start).

## What a restore does to sessions

A session is a signed token that lives 15 minutes and is not stored in the database ([identity and permissions design](../architecture/identity-and-permissions.md)).

- **Same key pair restored** (the normal case): the restore does not sign anyone out. A token still valid keeps working, and its next renewal reads the account again, so an account that is not in the restored database gets a 401 and its session ends.
- **New key pair** (for example you lost `secrets/` and created another): **everyone is signed out** and signs in again. Accounts and data are not affected ([README](../../README.md#troubleshooting)). Restart `identity-service`, `library-service` and `acquisition-service` so that all three load the same pair.
- **Keys without databases**: the keys alone restore nothing. With empty databases the welcome page appears again and creates a new administrator.

## How to verify a restore

1. `docker compose ps`: every service is `healthy`. If one restarts in a loop, read `docker compose logs <service>`.
2. List the tables of each database and compare with the source (the tables are in the [data model](../architecture/data-model.md)):

   ```bash
   docker compose exec postgres sh -c 'psql -U "$POSTGRES_USER" -d homeflix_identity -c "\dt"'
   docker compose exec postgres sh -c 'psql -U "$POSTGRES_USER" -d homeflix_library -c "\dt"'
   docker compose exec postgres sh -c 'psql -U "$POSTGRES_USER" -d homeflix_acquisition -c "\dt"'
   ```

3. Open HomeFlix. The welcome page must **not** appear (an administrator exists). Sign in with an account that existed before the backup.
4. Your profiles are there, each with its own favourites and continue-watching list.
5. In **Administration**, **Library**, the titles are listed. Titles whose file is not in the restored media folder show as unavailable: restore the videos and scan again, and the title returns with its favourites and progress.
6. Play a film, seek, and check that progress is saved.

## Restore test still to perform

R-28 asks for one full restore before delivery, included in the acceptance run (TST-06). It has not been done. When it is, record the date, the commit and the result here.

- [ ] Start a fresh HomeFlix, create the administrator and at least two accounts with profiles, scan a video, add a favourite and watch part of a film.
- [ ] Run every backup command of this page. Check that the files exist and are not empty.
- [ ] Run `docker compose down -v` (the data is deleted on purpose).
- [ ] Follow [Restore](#restore) from step 1 on a clean checkout, and note every command that fails or needed a change.
- [ ] Walk through [How to verify a restore](#how-to-verify-a-restore): the welcome page does not reappear, and accounts, profiles, favourites and progress are back.
- [ ] Repeat once over an existing installation (restore on top of data, without `down -v`).
- [ ] Restore with a **new** key pair and check that users are signed out and can sign in again.
- [ ] Restore the optional torrent client volume and check that the torrent client starts and the acquisition service still connects.
- [ ] Correct this page for every difference found, then remove the "not yet tested" note at the top.

## Related

- [Configuration](configuration.md): variables, volumes and the database setup.
- [Environments and limits](environments-and-limits.md).
- `docker compose down -v` deletes the volumes. See the warning in the [README](../../README.md#stop-restart-and-update).
