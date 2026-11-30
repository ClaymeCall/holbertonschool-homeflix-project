# Developer workflow and test commands

How to work on HomeFlix on your machine, and how to rerun every test (TST-08). For branches, commits and pull requests, see [CONTRIBUTING.md](../CONTRIBUTING.md). To run HomeFlix as a user, see the [README](../README.md#install-and-run).

## Tools

The repository has a [`devenv.nix`](../devenv.nix) for [devenv](https://devenv.sh/), which provides:

- **Node.js 22** with npm, for the frontend (the version CI and the gateway Dockerfile use).
- **Java 21 (JDK)**, the version of the Temurin 21 images in the service Dockerfiles.

Each service ships its own Maven wrapper (`./mvnw`), so no system Maven is needed. Using devenv is optional: any machine with Node 22, a JDK 21 and Docker works. **Docker must run** for the service tests and the gateway checks.

## The pieces

| Folder | What | Run its tests with |
|---|---|---|
| `services/identity-service` | Accounts, sessions, profiles | `./mvnw -B verify` |
| `services/library-service` | Catalogue, indexing, playback | `./mvnw -B verify` |
| `services/acquisition-service` | Downloads with the torrent client | `./mvnw -B verify` |
| `frontend` | React, TypeScript, Vite | `npm test` |
| `gateway` | Nginx configuration | `gateway/tests/check-gateway.sh` |
| `qbittorrent` | Torrent client image and its isolation | `qbittorrent/check-isolation.sh` |

## Services (Java)

Run the commands from the service folder:

```bash
cd services/library-service
./mvnw -B verify          # compile and run all tests (what CI runs)
./mvnw test               # tests only
./mvnw test -Dtest=RangeRequestTest   # one test class
```

The tests use JUnit 5, Spring Boot Test, MockMvc and Testcontainers, which starts a throwaway real PostgreSQL ([ADR-0011](adr/0011-backend-testing-strategy.md)). That is why Docker must be running. The Flyway migrations run against it like they do for real ([ADR-0007](adr/0007-flyway-migrations.md)). Do the same in `identity-service` and `acquisition-service`.

To run a service by hand you need a PostgreSQL database and the settings of `compose.yaml` (`SPRING_DATASOURCE_*`, the key files, the service tokens). The simpler way to try a change is to rebuild the stack, below.

## Frontend

```bash
cd frontend
npm ci                    # install exactly what package-lock.json says
npm run dev               # Vite development server
npm run lint              # oxlint
npm run build             # type check (tsc -b) and bundle
npm test                  # Vitest, once (vitest run)
```

### Does `npm run dev` reach the services?

**No, not on its own.** The frontend calls relative addresses such as `/api/identity/setup/status`, and [`vite.config.ts`](../frontend/vite.config.ts) has **no proxy**: Vite serves the pages, but every `/api/...` call goes to the Vite server itself and does not reach any service. The sign-in and every data page therefore do not work in `npm run dev` alone. (The unit tests are not affected: they replace the network calls with mocks.)

What works today:

1. **Use the compose gateway.** Run `docker compose up --build -d` and open `http://localhost:8080`. After a change to the frontend, rebuild it with `docker compose up --build -d gateway`: the gateway image builds the React app and serves it with Nginx. It is slower than hot reload, but the whole chain is real.
2. Use `npm run dev` for pure interface work that does not need data, and rely on `npm test` for behaviour.

Adding a Vite proxy of `/api` to the gateway port would give hot reload with real services. It is not done, so it is not documented as available.

## The whole stack

```bash
cp .env.example .env      # then fill in the values (see the README, step 4)
docker compose up --build
```

Rebuild one service after changing it: `docker compose up --build -d library-service`. Logs: `docker compose logs -f <service>`. Never use `docker compose down -v` unless you want to delete the data ([configuration](user/configuration.md#data-and-volumes)).

## Gateway checks

```bash
gateway/tests/check-gateway.sh
```

Starts the real `gateway/nginx.conf` next to a stand-in service on a private Docker network and checks Range answers, blocked paths, the poster policy and the `503` answer. It leaves nothing behind. What it checks, and what it does not, is in [gateway/tests/README.md](../gateway/tests/README.md).

## Torrent client isolation

```bash
docker compose --env-file .env up -d --build gateway qbittorrent
qbittorrent/check-isolation.sh            # uses .env, or pass another env file
```

Checks that the torrent client is reachable only by the acquisition service, publishes only its peer port and has the enforced settings ([ADR-0014](adr/0014-qbittorrent-p2p-client.md), [ADR-0023](adr/0023-qbittorrent-peer-port-and-enforced-settings.md), [torrent-client.md](acquisition/torrent-client.md)). It prints one `PASS` or `FAIL` line per check and exits with 1 if any fails. It never prints secrets.

## Continuous integration

[`.github/workflows/ci.yml`](../.github/workflows/ci.yml) runs on every pull request and every push to `main` ([ADR-0012](adr/0012-github-actions-ci.md)):

| Job | Runs |
|---|---|
| Service (one job per service) | `./mvnw -B verify` in the service folder, with Java 21 |
| Frontend | `npm ci`, `npm run lint`, `npm run build`, `npm test`, with Node 22 |
| Gateway | `gateway/tests/check-gateway.sh` |
| Docker Compose | `docker compose config` with placeholder values, a check that only the gateway and the torrent peer port are published, `docker compose build`, then `qbittorrent/check-isolation.sh` |

Run the same commands locally before opening a pull request, and the result is the one CI will give.

## Test command index (TST-08)

Everything, from the repository root:

```bash
for s in identity-service library-service acquisition-service; do
  (cd services/$s && ./mvnw -B verify)
done
(cd frontend && npm ci && npm run lint && npm run build && npm test)
gateway/tests/check-gateway.sh
# Needs a filled .env and the stack started as shown above:
docker compose up -d --build --wait gateway qbittorrent
qbittorrent/check-isolation.sh
```

The acceptance scenarios, which are checked through the interface, are in [acceptance-criteria.md](product/acceptance-criteria.md). The recorded results of the acceptance run (TST-06) are not part of this page. Tests of specific areas are described in [playback-tests.md](library/playback-tests.md) and [identity-and-permissions.md](architecture/identity-and-permissions.md).
