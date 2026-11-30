# Identity and permissions design

How HomeFlix signs users in, who may do what, and how each service knows who is calling. Covers ACC-03, ACC-04, ACC-06, ACC-07, ACC-10, PRF-02 and PRF-04, and risks R-06, R-08, R-09, R-10 and R-12 (issue #14). The token format and cookie are decided in [ADR-0009](../adr/0009-jwt-rs256-httponly-cookie.md), which leaves the points below to this document. The endpoints are in [`docs/api/identity.yaml`](../api/identity.yaml). The implementation is G3 to G5, G8 and G9.

## Summary

| Question | Answer |
|---|---|
| Who signs tokens? | Only the identity service, with an RS256 private key. |
| Who verifies them? | Every service, with the public key, on every protected request. The gateway does not authenticate (R-12). |
| Where is the token? | In the `homeflix_token` cookie: `HttpOnly`, `SameSite=Strict`, `Path=/`. Never in JavaScript. |
| How long is it valid? | About 15 minutes, renewed through the identity service. |
| How is access ended? | The renewal fails for a disabled or deleted account. There is no revocation list. |
| Roles | Two: administrator and user (`account.is_admin`). |
| Where do the account and the profile come from? | From the signed token, never from a URL, a body or a header. |
| Passwords | BCrypt, strength 12. |

## Authentication flow

```mermaid
sequenceDiagram
    participant B as Browser
    participant G as Gateway
    participant I as Identity service
    participant L as Library service

    B->>G: POST /api/identity/auth/sign-in {email, password}
    G->>I: forward
    I->>I: check BCrypt hash, account not disabled
    I-->>B: 200 Account + Set-Cookie homeflix_token (no profile yet)
    B->>G: GET /api/identity/profiles
    G->>I: forward
    I-->>B: 200 the account's profiles
    B->>G: POST /api/identity/profiles/{id}/select
    G->>I: forward
    I->>I: the profile belongs to the account in the token
    I-->>B: 200 Account + new cookie with the profileId claim
    B->>G: GET /api/library/media (cookie sent automatically)
    G->>L: forward, cookie untouched
    L->>L: verify signature, expiry, issuer, then read the claims
    L-->>B: 200
    B->>G: POST /api/identity/auth/refresh (before expiry)
    G->>I: forward
    I->>I: the account still exists and is not disabled
    I-->>B: 200 + fresh cookie
```

### Token

A JWT signed with RS256 (ADR-0009).

| Claim | Meaning |
|---|---|
| `iss` | `homeflix-identity`. A service rejects any other issuer. |
| `sub` | The account id (uuid). |
| `admin` | `true` for an administrator. |
| `profileId` | The active profile (uuid). Absent until a profile is selected in this session. |
| `iat`, `exp` | Issued at, and expiry: `iat` plus 15 minutes. |

The token carries no email, no password or hash, and no name, so a leaked token reveals as little as possible (SEC-06). The `admin` claim is a copy of `is_admin` at the time of issue.

### Validation in each service

Every service does the same, before any controller logic runs:

1. Read the token from the `homeflix_token` cookie. A request without it is anonymous.
2. Accept **only RS256**, with the configured public key. Any other algorithm, including `none` and HS256, is rejected, so the public key cannot be used as a secret.
3. Check the signature, `exp` (with at most a few seconds of clock tolerance) and `iss`.
4. Expose `sub`, `admin` and `profileId` to the code as the caller. Nothing else about the caller is trusted.
5. Answer 401 `unauthenticated` for a missing, invalid or expired token, and 403 `forbidden` for a valid token that lacks the permission, using the common error body (ADR-0020).

No service reads the identity service's tables or calls it to validate a request (ACC-07). The identity service validates its own tokens the same way.

**How it is built (G5).** The three services share the same small set of classes, in their `security` package:

| Class | Role |
|---|---|
| `Caller` | `accountId`, `admin`, `profileId`: what the token says. |
| `CallerProvider` | Finds the caller of a request. The implementation, `TokenCallerProvider`, reads only the `homeflix_token` cookie: an `Authorization` header, a parameter or a header such as `X-Account-Id` is ignored (R-06). |
| `SessionTokenVerifier` | Library and acquisition: steps 2 and 3, with the public key read from `JWT_PUBLIC_KEY_FILE`. The identity service uses its own `TokenService`, which applies the same rules. |
| `AccessGuard` | `requireAccount(request)` and `requireAdmin(request)`; the library service's guard also has `requireProfile(request)` (see below). Each protected controller method starts with one of them; it throws `UnauthenticatedException` (401) or `ForbiddenException` (403), turned into the common error body by the service's `ApiExceptionHandler`. |

A service starts only with a valid key file (2048-bit RSA at least), and its tests use a public key from `src/test/resources` (its private key was discarded) or a key pair generated for the run. The guard calls are explicit, so a new endpoint is protected only if its method calls the guard: reviews check it, and the authorization review (K4) goes through every endpoint. In the identity service, `AuthenticationAndAuthorizationTests` also scans every mapped endpoint and fails if one that is not on its anonymous list (the `x-permission: anonymous` operations of the contract) answers an anonymous request with anything but 401 (or 400 when the endpoint reads a body, which is validated before the guard runs). The library service's `AccessGuard` also has `requireProfile(request)`, which returns the `profileId` claim or answers 403 `profile_not_selected`; the favourites and viewing progress operations use it. The identity service has no `requireProfile`: none of its operations needs a profile.

The CSRF rules of the identity service (Fetch Metadata filter, JSON-only bodies, no CORS) apply to the library and acquisition services too: each has the same `CrossSiteRequestFilter`.

CI checks on every pull request that only the gateway (and the torrent peer port, R-21) publishes a port to the host, so a service cannot be reached without going through the gateway, and even then it checks the token itself (R-12).

### Expiry and renewal

- The lifetime is **15 minutes** (R-10).
- `POST /auth/refresh` takes a **still valid** token and issues a new one for the same account and the same active profile. It reads the account again, so a disabled or deleted account gets a 401 and the session ends within 15 minutes (ACC-10). It does not accept an expired token.
- A role change (`is_admin`) or a disabled account therefore takes effect at the next renewal, at most 15 minutes later. This is accepted to keep the services stateless (ADR-0009, R-10).
- **Renewal is proactive.** The frontend renews at about two thirds of the lifetime (every 10 minutes) while the page is open, and when a hidden tab becomes visible again. A token that has already expired means signing in again, with the expired-session message (ACC-08). This also keeps a long video playing: each new range request carries the cookie, so the cookie must still be valid while the video is watched.
- Signing out is done by the server: `POST /auth/sign-out` answers with an expired `Set-Cookie` (empty value, `Max-Age=0`), because an `HttpOnly` cookie cannot be removed by JavaScript. The token itself stays valid until it expires, which is the cost of having no revocation list.

## Roles and permissions

Two roles, stored as `account.is_admin` (requirements, open question 3). A signed-in user without an active profile can only do the operations marked "account": that includes browsing the catalogue and streaming. Only favourites and viewing progress need a profile.

| Level | Who | Used for |
|---|---|---|
| `anonymous` | Nobody signed in | Setup status, first administrator creation, sign-in, sign-out |
| `account` | Any signed-in, enabled account | Profiles of its own account, the session, browsing the catalogue, streaming |
| `profile` | An account with an active profile in the token | Favourites, viewing progress |
| `admin` | An account with `admin = true` | Everything above for an account, plus management |

| Operation | Anonymous | User | Administrator |
|---|:-:|:-:|:-:|
| Check setup status, create the first administrator (only while none exists) | yes | n/a | n/a |
| Sign in, sign out | yes | yes | yes |
| Renew the session, read the current account | no | yes | yes |
| List, create, delete and select own profiles | no | yes | yes |
| Delete own account, with its profiles and their data (SEC-07) | no | yes | yes |
| Browse the catalogue, search, filter by genre | no | account | account |
| Stream a title | no | account | account |
| Favourites and viewing progress | no | own profile | own profile |
| Add, list and remove authorized folders; start an indexing | no | no | yes |
| Edit a title's metadata, remove a catalogue entry | no | no | yes |
| Create, disable, re-enable and delete accounts, change roles | no | no | yes |
| Browse the acquisition catalogue; start, view and cancel downloads | no | no | yes (ACQ-05) |

Rules that apply to every row:

- **The server enforces the matrix** (SEC-02). The interface hides what a user cannot do, but a request made by hand is refused all the same (AS-07).
- An administrator has no extra access to another profile's favourites or progress: they are reached only through the active profile in the token.
- The last administrator cannot be disabled, deleted or demoted, so the installation is never left without one (G8). Like the first-administrator setup (R-07), this is checked on the server and must hold under simultaneous requests: two administrators demoting each other at the same time must leave one. The service does the check and the change in one transaction, after taking a lock on the administrators (for example a PostgreSQL advisory lock, as in setup), and a test runs two such requests concurrently. Only enabled administrators count: a disabled administrator cannot sign in, so it would not keep the installation manageable.
- **Account management reads the caller from the database** (G8). Elsewhere the `admin` claim is enough, but a disabled or demoted administrator must not be able to undo that change with a token that is still valid. The account operations therefore check, after taking the administrators lock, that the caller is still an enabled administrator: 401 if it is disabled or deleted, 403 if it is no longer an administrator.
- A disabled account cannot sign in (`invalid_credentials`, the same answer as a wrong password, so accounts are not revealed) and cannot renew (ACC-10).

## Profile ownership

The account and the profile always come from the token.

- No endpoint takes an account id or a profile id as input to say *whose* data to read. Library routes such as `/favourites` and `/progress` have no profile in their path: the service uses the `profileId` claim (PRF-04, R-06).
- Where an id is in the URL, it identifies a resource of the caller, and the service checks ownership. `DELETE /profiles/{profileId}` and `POST /profiles/{profileId}/select` look the profile up **by id and by the account in the token**. A profile of another account answers 404, exactly like one that does not exist, so ids cannot be probed.
- A favourites or viewing progress operation that finds no profile in the token answers 403 `profile_not_selected`. Browsing the catalogue and streaming need only a signed-in account.
- Ids are random uuids (data model conventions), but this is defence in depth: the protection is the ownership check, not the secrecy of the id.
- Tests: profile isolation and disabled accounts (G11, see "Tests (TST-02)"), and a review of authorization in every service (K4).

## Selecting the active profile

1. Sign-in succeeds and sets a cookie with **no** `profileId`.
2. The interface lists the account's profiles (`GET /profiles`) and shows the profile screen.
3. The user picks one. `POST /profiles/{profileId}/select` checks that it belongs to the account, then **re-issues the cookie** with the `profileId` claim and a fresh 15 minutes. Because it issues a new token, it reads the account again like a renewal: a disabled or deleted account gets a 401, so selecting a profile cannot extend a session that renewal would refuse.
4. The interface goes to the catalogue. Switching profile repeats steps 2 and 3, and the old profile's data is no longer reachable (AS-05).

The library service trusts the signed claim for favourites and progress and never asks the identity service. If an account has exactly one profile, the interface may select it automatically; the server rule does not change.

If a profile is deleted while its id is still in a live token, the token stays valid for up to 15 minutes. The next renewal checks that the profile still belongs to the account and otherwise issues the token without a profile, so the interface goes back to the profile screen. The favourites and progress of that profile are removed by the cross-service rule (issue #13), so a leftover token can only create orphaned rows, which that rule must tolerate.

## Email address

- The email is only a sign-in identifier: HomeFlix sends no email in the MVP.
- It is trimmed and lower-cased, at most 254 characters, and validated with Bean Validation `@Email`, which accepts a domain without a dot (for example `admin@homeflix`). This is accepted on purpose: on a home installation such an address is a valid identifier, and requiring a public domain would add nothing.
- If HomeFlix ever sends email (for example password reset), validation must become stricter, and existing addresses without a dot must be handled at that point.

## Password storage

- Passwords are hashed with **BCrypt** through Spring Security's `BCryptPasswordEncoder`, **strength 12** (R-08, ACC-04). The salt is part of the BCrypt output.
- Plain passwords are never stored, logged, returned or put in an error message. `password` is write-only in the contract.
- BCrypt reads only the first 72 bytes, so a longer password is **refused** instead of being silently cut: 12 characters at least, 72 bytes at most.
- Sign-in compares against a dummy hash when the email is unknown, so the response time does not reveal which accounts exist (ACC-10).
- No default account or password exists (ACC-02): the first administrator comes from the setup screen, which the server accepts only while no administrator exists, and creates at most one even for simultaneous requests (R-07).
- Objects that hold a password or a hash (`SetupRequest`, `Credentials`, `AccountRecord`) print `***` in `toString()`, so they cannot leak into a log line by accident (SEC-04).
- PostgreSQL adds the failing row (`Failing row contains (...)`, `Key (email)=(...)`) to some constraint errors, which would put an email and a password hash into exceptions and logs. The driver setting `logServerErrorDetail=false` (Hikari `data-source-properties` in `application.yaml`) keeps only the error and the constraint name. **Do not remove it**: `PasswordAndSecretsTests` checks that constraint errors carry no email and no hash. Any other service that stores personal data or file paths should set it too.

## Keys and secrets

| Item | Held by | How it gets there |
|---|---|---|
| Private key (RS256, 2048 bits or more) | The identity service only | A file in a mounted secret, path given by `IDENTITY_JWT_PRIVATE_KEY_FILE`. |
| Public key | Every service | A file mounted read-only, path given by `JWT_PUBLIC_KEY_FILE`. |
| Database passwords, torrent login | Their own service | `.env`, never committed (SEC-05). |

- The key pair is generated by the operator with a documented command (`openssl genpkey`, then `openssl pkey -pubout`) and is **never committed**. Secret scanning is on (R-11).
- The documentation (L4) lists the variables and the command. The private key is mounted only into the identity container, so a compromise of another service cannot forge tokens (the reason for RS256 over HS256).
- A service that starts without its key file fails to start, with a clear message in the log, instead of accepting unsigned requests.
- **Key rotation** is not part of the MVP. Replacing the key pair signs everyone out, which is acceptable for a home installation. The token carries no `kid` for now; adding one would allow a second public key to be trusted during a change.

## Protection against theft and forgery

- **XSS (R-09):** the cookie is `HttpOnly`, so a script cannot read the token. User text is rendered safely (SEC-03).
- **CSRF (R-09):** `SameSite=Strict`, and the frontend and APIs share one origin through the gateway (ADR-0013). Operations that change state use `POST`, `PUT` or `DELETE`, never `GET`. The identity service endpoints are reviewed below (G3); the whole application is reviewed in K5.
- **Cookie flags:** `Secure` is added only when the identity service property `homeflix.session.cookie-secure` is `true`. It is `false` by default (`application.yaml`), `compose.yaml` does not set it, and the gateway listens on plain HTTP (port 8080) with no TLS. HTTPS is therefore not provided by the repository: serving HomeFlix over HTTPS (a TLS-terminating proxy in front of the gateway) and turning this property on are both left to the operator, and are a requirement for any Internet exposure (L8). Over plain HTTP a `Secure` cookie would not be sent back by the browser, so the two must be changed together.
- **Direct calls (R-12):** services publish no port to the host. Even so, each one verifies the token itself, so a request that bypasses the gateway is still refused.
- **Errors (SEC-04):** a bad token, a wrong password and a missing permission each get a short message without technical details. Reasons go to the server log.
- **Brute force:** not limited in the MVP. Slow BCrypt hashing makes it costly. A delay or lockout after repeated failures is listed as a future extension.

### CSRF review of the identity service

`SameSite=Strict` is only a mitigation (ADR-0009, consequences), so each state-changing endpoint was reviewed (G3):

| Endpoint | Uses the cookie | Risk | Protection |
|---|---|---|---|
| `POST /setup/admin` | No | Another site makes the browser create the first administrator. | JSON body only, refused cross-site, closed once an administrator exists. |
| `POST /auth/sign-in` | No | Login CSRF: another site signs the user into the attacker's account. | JSON body only, refused cross-site. |
| `POST /auth/sign-out` | No | Another site signs the user out. Nuisance only. | Refused cross-site. |
| `POST /auth/refresh` | Yes | Another site renews the session. Gives the attacker nothing: the new cookie stays in the user's browser. | `SameSite=Strict`, refused cross-site. |

Protections, from the browser to the service:

1. **`SameSite=Strict` cookie:** not sent on requests started from another site.
2. **JSON-only bodies:** endpoints with a body accept `application/json` only, and a form post answers `415`. An HTML form on another site cannot send JSON.
3. **No CORS:** no `Access-Control-Allow-Origin` header is sent, so a script on another site cannot send JSON or read answers.
4. **Fetch Metadata check:** a `POST`, `PUT`, `PATCH` or `DELETE` whose `Sec-Fetch-Site` header is `cross-site` or `same-site` gets `403 forbidden`. HomeFlix pages come from the same origin through the gateway, so they send `same-origin`. Requests without the header (older browsers, scripts, tests) are covered by points 1 to 3.

The library and acquisition services apply the same rules (G5, see "How it is built").

## Tests (TST-02)

JUnit 5, Spring Boot Test and MockMvc, against a real PostgreSQL in Testcontainers (ADR-0011). CI runs every service's tests on each pull request (`./mvnw -B verify`).

| TST-02 point | Tests |
|---|---|
| Sign-in | Identity: `SessionTests` (cookie and claims, wrong password, unknown email, over-long password, missing fields), `AuthenticationAndAuthorizationTests` (sign-in as user and as administrator, renewal, failed and incomplete sign-ins open no session). |
| Anonymous access | Identity: `AuthenticationAndAuthorizationTests` (every endpoint outside the anonymous list refuses anonymous and forged sessions). Library and acquisition: `AccessGuardTests`, endpoint tests of each feature. |
| Administrator permissions | Identity: `AuthenticationAndAuthorizationTests` (user refused, administrator allowed, administrator role claimed by a user ignored, promotion and demotion at the next renewal), `AccountManagementTests` (user refused and nothing changed, administrator demoted or disabled since sign-in refused at once). Library: administrator endpoint tests (roots, scan, metadata). |
| Disabled accounts | Identity: `AccountManagementTests` (disabled through the administrator API: no sign-in, no renewal, until re-enabled), `ProfileIsolationAndDisabledAccountTests` (a live session with an active profile cannot be renewed, checked or used to select a profile; profiles are found again after re-enabling; a deleted account cannot renew). |
| Account deletion | Identity: `AccountDeletionTests` (an administrator deletes an account, or an account deletes itself: the library is asked to delete each profile's data, and nothing else, before the account goes; a library that fails or is stopped leaves the account and its profiles in place with a 503; a profile created meanwhile is cleared too; the last administrator cannot be deleted, even by two administrators at once; a deleted account cannot renew, check or select; users, anonymous and cross-site requests are refused). Library: `ProfileDataDeletionTests` (only favourites and progress are deleted, and the video file stays; K3). |
| Profile isolation | Identity: `ProfileTests` (another account's profile answers 404 on rename, delete and select), `ProfileIsolationAndDisabledAccountTests` (an administrator has no access to other accounts' profiles; another account's profile cannot be told from a missing one; a profile of another account carried by a token is dropped). Library: `ProfileDataEndpointTests` (favourites and progress per profile), `ProfileIsolationWithSignedTokensTests` (the same with **real signed tokens**: two profiles of one account, another account, a profile id in a parameter, the body or a header, a token in an `Authorization` header, no profile, forged, altered and expired tokens). |

Known limit (R-10, accepted, [ADR-0026](../adr/0026-stateless-token-window-for-disabled-accounts.md)): the library and acquisition services trust a token until it expires, so a disabled account keeps their access for at most 15 minutes. The identity service reads the account again on renewal, `GET /auth/me`, profile selection and every administrator operation. The same goes for a demoted or disabled administrator: the library and acquisition keep honouring the administrator claim of the token (remove titles, scan, start downloads) until it expires.

## Decisions and open points

Settled here, as ADR-0009 asks:

- Token lifetime 15 minutes, proactive renewal, no revocation list.
- Disabled-account handling: refuse sign-in and renewal.
- Claims: `iss`, `sub`, `admin`, `profileId`, `iat`, `exp`.
- Active profile: a re-issued cookie carrying `profileId`.
- Key distribution: private key in the identity container only, public key mounted into every service.

Resolved since this design was written: the frontend renews the session on a timer and when a hidden tab becomes visible again (see "Expiry and renewal"), and calls from one service to another use `/internal` endpoints with an `X-Service-Token`, not routed by the gateway ([ADR-0022](../adr/0022-internal-service-calls.md)).

Still open:

1. **Token size and the `admin` claim.** If the roles ever grow beyond administrator and user, the claim becomes a list. Not needed for the MVP.
