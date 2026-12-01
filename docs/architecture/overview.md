# Architecture overview

Service boundaries, who owns what, and how the parts talk to each other. Covers ARC-01 to ARC-04 and DOC-04. The decisions behind it are in [ADR-0003](../adr/0003-microservice-boundaries.md), [ADR-0006](../adr/0006-postgresql-database-per-service.md), [ADR-0008](../adr/0008-rest-inter-service-communication.md) and [ADR-0013](../adr/0013-nginx-gateway.md).

## Diagram

```mermaid
flowchart LR
    browser([Browser])

    subgraph backend [backend network]
        gateway["Gateway (Nginx)<br/>serves the React app, routes /api/*<br/>only web entry point"]
        identity["Identity service<br/>accounts, roles, profiles, JWT"]
        library["Library service<br/>indexing, catalogue, streaming, progress"]
        postgres[("PostgreSQL<br/>3 databases, 3 users")]
    end

    subgraph both [backend and p2p networks]
        acquisition["Acquisition service<br/>verified catalogue, downloads"]
    end

    subgraph p2p [p2p network]
        qbit["qBittorrent<br/>web UI not published,<br/>peer port published"]
    end

    peers([BitTorrent peers])

    media[/"Media library<br/>(read-only mount)"/]
    downloads[/"Downloads folder"/]

    browser -->|HTTP| gateway
    gateway -->|/api/identity| identity
    gateway -->|/api/library| library
    gateway -->|/api/acquisition| acquisition

    acquisition -.->|REST: download started, completed, failed| library
    identity -.->|REST: delete profile data| library

    identity --- postgres
    library --- postgres
    acquisition --- postgres

    acquisition -->|qBittorrent API| qbit
    peers <-->|peer port, TCP and UDP| qbit
    qbit -->|writes| downloads
    library -->|reads, read-only| media
    library -->|reads, read-only| downloads
```

Solid arrows are the request path or data access. Dotted arrows are calls between services (ADR-0008). Only two ports are published: the gateway's, and qBittorrent's BitTorrent peer port (TCP and UDP), so that other peers can connect ([ADR-0023](../adr/0023-qbittorrent-peer-port-and-enforced-settings.md)). qBittorrent's web interface and API are not published. The acquisition service is the only service on both networks, so it is the only one that can reach them.

## Responsibilities

| Component | Responsibility | Owns | Lead |
|---|---|---|---|
| Gateway | Serves the frontend, routes API paths, turns off buffering on the video route. It does not authenticate anything. | Nothing | Clement |
| Identity and profiles | Accounts, sign-in, roles, viewing profiles, signing the token | `account`, `profile` | Benjamin |
| Library and playback | Indexing, catalogue, metadata, HTTP Range streaming, favourites, viewing progress | `media_root`, `media_file`, `media_item`, `genre`, `media_item_genre`, `favourite`, `progress` | Clement |
| Acquisition | Verified acquisition catalogue, starting and tracking downloads, handing completed files to the library | `acquisition_entry`, `download_job` | Thomas |
| qBittorrent | The BitTorrent engine (third party, ADR-0014) | Its own configuration volume | n/a |

The full table list and relationships are in the [data model](data-model.md).

## Why this is not a distributed monolith

A distributed monolith is several containers that cannot work, change or fail independently. These are the reasons HomeFlix is not one.

1. **Distinct responsibilities (ARC-02).** Each service answers a different question: who is this person, what can they watch, what can we download. None of them is a copy of another.
2. **Each service owns its data (ARC-04).** There is one database and one database user per service, and the user has rights only on its own database (ADR-0006, `db/init/01-create-databases.sh`). No foreign key crosses a service: a reference to another service's row is a plain `uuid` ([data model](data-model.md#references-between-services)). Nobody reads another service's tables.
3. **Services meet only through documented APIs.** Calls go through the REST contracts in [`docs/api`](../api/README.md) (ADR-0008, ADR-0010). The calls from one service to another use `/internal` paths with an `X-Service-Token` for each caller, and the gateway does not route them to the browser ([ADR-0022](../adr/0022-internal-service-calls.md)). There is no shared library of business code and no shared schema.
4. **Identity is verified without calling the identity service for every request.** The token is signed with RS256 and the other services hold only the public key (ADR-0009). They check the signature themselves and read the role from the token.
5. **Failure is contained and visible.** Calls use timeouts, one retry for idempotent GET requests, and a common error format (ADR-0020). When a service is down, the others return an understandable error instead of hanging ([error model](error-model.md), ADR-0020). Playback of an already indexed video does not need the acquisition service.
6. **Each service deploys and tests on its own.** It has its own Dockerfile, its own Flyway migrations, and its own CI job (matrix in `.github/workflows/ci.yml`). A change inside one service does not force a change in another unless its API contract changes.

### Honest limits

- The calls between services are synchronous (ADR-0008), so an outage can spread: if the acquisition service cannot reach the library, a handoff is repeated until it works, and if the identity service cannot reach the library, deleting a profile is refused with a 503. The [consistency rules](consistency-rules.md) say what happens in each case, and the [error model](error-model.md) says what the user sees.
- Deleting an account must reach every service (SEC-07). This is a cross-service rule, written in issue #13, not something the database enforces.

## Network and storage

| Concern | Decision |
|---|---|
| Entry point | One published port for the application, on the gateway ([ADR-0013](../adr/0013-nginx-gateway.md)). The only other published port is qBittorrent's BitTorrent peer port, never its web interface ([ADR-0023](../adr/0023-qbittorrent-peer-port-and-enforced-settings.md)). |
| Networks | `backend` for the gateway, services and PostgreSQL. `p2p` is private between the acquisition service and qBittorrent (the acquisition service is on both networks). |
| Source media | Mounted read-only into the library service (LIB-11). |
| Downloads | qBittorrent writes to the downloads folder. The library service mounts it read-only (ACQ-06). |
| Persistent data | Named volumes for PostgreSQL and the qBittorrent configuration (OPS-04). |

The Compose file is the source of truth: [`compose.yaml`](../../compose.yaml).
