# Environments and limits

What HomeFlix needs to run, where it is tested, how to use a NAS, and what it does not do (OPS-11, LIB-13, GEN-06). The hardware figures are not measured yet, and this page says so instead of guessing.

## What you need

| | |
|---|---|
| Container runtime | Docker with Docker Compose v2 (`docker compose`, not `docker-compose`), see the [README](../../README.md#what-you-need) |
| Other tools | Git, and OpenSSL to create the [signing key](../../README.md#2-create-the-signing-key) |
| Browser | A modern web browser (Chrome, Firefox, Edge or Safari) |
| Network | A home network. HomeFlix uses plain HTTP and is not meant to be reachable from the Internet |

Java, Node.js and PostgreSQL run inside the containers (Java 21, PostgreSQL 17, Node 22 for the build). Nothing else is installed on the host.

## Supported video format

One format: **MP4 with H.264 video and AAC audio, with the index at the start of the file** ([ADR-0015](../adr/0015-mp4-h264-aac-video-format.md), [supported-video-format.md](supported-video-format.md)). The library recognises videos by their `.mp4` file name only and does not open the file ([media-identification.md](../library/media-identification.md)), so an `.mp4` with another codec inside is listed and may fail at playback. Other formats are not played and there is no transcoding.

## Ports

| Port | Where | Published? |
|---|---|---|
| `GATEWAY_PORT`, 8080 by default | Gateway: the web interface and the API | **Yes**, the address you open |
| `QBITTORRENT_PEER_PORT`, 6881 by default (TCP and UDP) | Torrent client peer port | **Yes**. Forwarding it on your router is optional and only helps downloads |
| 8081, 8082, 8083 | Identity, library and acquisition services | No, internal to the containers |
| 5432 | PostgreSQL | No |
| 8080 of the torrent client | Its web interface and API | No, only the acquisition service reaches it |

Source: `compose.yaml`. If a port is already in use on your computer, change the variable in `.env` ([configuration](configuration.md#access)).

## Settings that affect resources

HomeFlix sets few resource limits. These are the ones in the repository:

- The three Java services start with `-XX:MaxRAMPercentage=75` (their Dockerfiles): the Java heap is at most 75 % of the memory the container may use. `compose.yaml` sets no memory or CPU limit of its own, so a container may use what Docker gives it.
- The first start builds the web interface and three Java services, which takes several minutes ([README](../../README.md#5-start-homeflix)).
- The gateway is configured not to buffer the responses it relays (`proxy_buffering off`) and to allow long reads (`proxy_read_timeout 1h`), so that a film is passed on as it arrives instead of being held in memory. Its memory use while playing was not measured ([gateway checks](../../gateway/tests/README.md) cover Range answers, not load).
- The torrent client stops seeding at `QBITTORRENT_MAX_RATIO` (1.0) or `QBITTORRENT_MAX_SEEDING_MINUTES` (60), whichever comes first, which limits the upload it uses.
- Videos are sent as they are, with no transcoding, so playing needs little CPU on the server. The disk and network read speed matter more. This is how the design works, not a measurement.

## Tested on

The environments HomeFlix has been tested on, with the minimum resources found. **Nothing has been measured yet**: the cells stay `to be measured` until a real run fills them in (see the open point on tested environments in [requirements.md](../product/requirements.md)).

| Environment | Operating system | CPU | Memory | Docker and Compose versions | Library on | First start (build) | Result |
|---|---|---|---|---|---|---|---|
| Computer or server | to be measured | to be measured | to be measured | to be measured | to be measured | to be measured | to be measured |
| NAS with Docker | to be measured | to be measured | to be measured | to be measured | to be measured | to be measured | to be measured |
| Computer with a NAS share mounted | to be measured | to be measured | to be measured | to be measured | to be measured | to be measured | to be measured |

| Minimum resources | Value |
|---|---|
| Memory for the whole stack | to be measured |
| CPU | to be measured |
| Disk for images and databases | to be measured |
| Simultaneous playbacks | to be measured |

## Using a NAS (LIB-13)

HomeFlix does not speak any network protocol. It reads **a folder**, mounted into the container, so the rules below apply to any NAS or Internet box. Support for every NAS and protocol is out of scope ([out-of-scope.md](../product/out-of-scope.md)).

**HomeFlix on a computer or server, videos on a NAS**

1. **Mount the share on the host first**, for example with NFS or SMB/CIFS in `/etc/fstab`, at a fixed path such as `/mnt/nas/videos`. The container sees `MEDIA_LIBRARY_PATH` as a bind mount of a folder of the host: it cannot mount a share by itself.
2. Check that the folder is mounted and readable by your user before starting, for example `ls /mnt/nas/videos`. If the share is not mounted when Docker starts, the bind mount points to an empty folder and the titles appear as unavailable (see the [README](../../README.md#troubleshooting)). Mount the share before the containers start. If you remount it while HomeFlix runs, restart `library-service` and check that the titles are available again (this was not tested).
3. In `.env`, set `MEDIA_LIBRARY_PATH=/mnt/nas/videos`.
4. **The library is read-only.** HomeFlix mounts it with `:ro` and never writes to it, so a read-only share is enough and recommended.
5. **Permissions.** The library container must be able to read the files (see [file access](../library/file-access.md)). On a share, check the user and mode that the mount gives, not only the NAS permissions.
6. Only `.mp4` files are indexed. Convert other formats first ([supported-video-format.md](supported-video-format.md)).
7. `DOWNLOADS_PATH` is different: the torrent client **writes** there as `PUID` and `PGID`. Keep it on a local disk with write access for that user, not on the read-only share.

**HomeFlix on the NAS itself** (a NAS that runs Docker with Compose v2): the same `.env` applies, with `MEDIA_LIBRARY_PATH` set to the folder of the NAS that holds your videos. The NAS must provide Docker Compose v2 and be able to build the images (the first start builds them). Whether a given NAS model does so is not tested yet (see the table above).

**No Internet exposure.** Do not publish `GATEWAY_PORT` to the Internet and do not forward it on a router: the interface is plain HTTP ([README](../../README.md#getting-videos-by-peer-to-peer)).

## Known limits

Each item points to where it is stated.

| Limit | Source |
|---|---|
| One video format: MP4 with H.264 and AAC. No transcoding. | [ADR-0015](../adr/0015-mp4-h264-aac-video-format.md), [out-of-scope.md](../product/out-of-scope.md) |
| A disabled account, a deleted account or a changed role takes effect at the next renewal of the session token, **at most 15 minutes later**. This keeps the services stateless. | [identity and permissions design](../architecture/identity-and-permissions.md), [ADR-0009](../adr/0009-jwt-rs256-httponly-cookie.md), R-10 |
| A new signing key signs everyone out. | [configuration](configuration.md#session-key) |
| No password reset. An administrator creates a new account for the person. If the only administrator's password is lost, the only way back is deleting the data. | [README](../../README.md#troubleshooting) |
| No default account. The first administrator is created on the welcome page, and it is open to whoever reaches it first. | [configuration](configuration.md#first-administrator) |
| Local network only, plain HTTP. No remote Internet access, no HTTPS. | [out-of-scope.md](../product/out-of-scope.md) |
| No series or episodes, no recommendations, no parental controls, no mobile or TV app, English interface only. | [out-of-scope.md](../product/out-of-scope.md), [ADR-0021](../adr/0021-english-only-interface.md) |
| Posters come from an allowlist of hosts (`upload.wikimedia.org` by default), with no upload. | [ADR-0018](../adr/0018-posters-as-allowlisted-external-urls.md) |
| Peer-to-peer downloads come only from a verified catalogue. In the one real run recorded, a single peer (a seeder) was seen, and the backup seeder plan is untested. | [p2p-run.md](../acquisition/p2p-run.md) |
| The database users are created once, with the passwords of `.env` at that moment. | [configuration](configuration.md#database-setup-and-migrations), R-30 |
| The backup and restore commands have not been run end to end yet. | [backup-and-restore.md](backup-and-restore.md) |
| Hardware and environments are not measured yet. | [Tested on](#tested-on) |
