# ADR-0027: Run on the home network only, and document the requirements for any Internet exposure

- **Status:** Proposed
- **Date:** 2026-11-30
- **Deciders:** Clement Callejon. Awaiting review by another learner, as required by the ADR process.
- **Related:** SEC-11, R-09, R-12, [ADR-0009](0009-jwt-rs256-httponly-cookie.md), [ADR-0013](0013-nginx-gateway.md), [ADR-0023](0023-qbittorrent-peer-port-and-enforced-settings.md), raw_tasks.md ("Safe behavior"), [out of scope](../product/out-of-scope.md)

## Context

The brief asks to "document the requirements for any future Internet exposure, including HTTPS", and states that remote access itself is not required. Requirement SEC-11 repeats this, and remote Internet access is out of scope.

Today the gateway listens on plain HTTP (port 8080 in the container, published by `compose.yaml`). The identity service can add the `Secure` attribute to the session cookie through `homeflix.session.cookie-secure`, which defaults to `false`; `compose.yaml` does not pass it. The gateway forwards `X-Forwarded-For` and `X-Forwarded-Proto` to the services.

## Decision

We will support HomeFlix on a trusted home network only, over plain HTTP, and we will **not** implement TLS, certificates or remote access in this version. No code or configuration changes are needed for this decision.

We will document what any future Internet exposure would require (the list below), so that SEC-11 is met by documentation, as the brief asks, without building a feature the product does not need.

### Requirements for any future Internet exposure

1. **HTTPS only.** TLS ends at a reverse proxy or at the gateway, with a certificate from a trusted authority. Plain HTTP is not reachable from the Internet, and a redirect sends HTTP to HTTPS.
2. **Secure cookie.** `homeflix.session.cookie-secure` must be `true` (the identity service then adds `Secure` to the session cookie). `compose.yaml` does not pass this setting today, so it has to be passed through, and the sign-in and renewal flow must be tested over HTTPS.
3. **Forwarded headers.** The proxy sets `X-Forwarded-Proto` and `X-Forwarded-For` correctly and nothing else can set them from outside. The gateway does not do this today: it sets `X-Forwarded-Proto` to its own `$scheme` (so `http` behind a TLS proxy) and appends to the `X-Forwarded-For` the client sent (`$proxy_add_x_forwarded_for` in `gateway/proxy-common.inc`), so a client can forge it. The gateway configuration must change for this setup, to trust and pass on the proxy's values only.
4. **One entry point.** Only the HTTPS port of the proxy or gateway is published. The services, the databases and qBittorrent's web interface stay unpublished (R-12, ADR-0023). Only qBittorrent's peer port stays published, as today.
5. **Abuse limits.** Sign-in needs protection against password guessing (rate limit or lockout), which the product does not have today. The password rules are the existing ones (at least 12 characters, no default account, no password reset).
6. **Secrets and keys** are regenerated for the exposed instance, not copied from a development setup, and kept out of the repository.
7. **Maintenance.** Images and dependencies are updated, backups exist and a restore has been tested, and logs are checked, because an exposed instance is attacked.
8. **Rights.** The copyright and peer-to-peer rules still apply, and an exposed instance makes the owner's address visible to peers.
9. **Re-run the security review** (K4 to K6 style: authorization, validation, CSRF, secrets, errors) against the exposed setup before opening it.

None of these has been tested. A change that turns this into a supported feature needs a new ADR that supersedes this one.

## Alternatives considered

- **Support HTTPS now** (TLS at the gateway, a `cookie-secure` environment variable, a certificate procedure): meets SEC-11 and more, but needs changes to the gateway image and `compose.yaml`, certificate handling and tests, for a feature the brief explicitly does not require.
- **Set `cookie-secure=true` by default:** breaks sign-in over plain HTTP on the home network, because browsers drop `Secure` cookies on HTTP.
- **Say nothing:** fails SEC-11, which requires the requirements to be documented.

## Consequences

- No code change and no new risk now. The supported setup stays simple.
- The user documentation says clearly: do not expose HomeFlix to the Internet (README and configuration guide, already present).
- Anyone who exposes it anyway does so without support, and must meet the list above first.
- Open follow-up if the team ever wants remote access: HTTPS at the gateway, the `cookie-secure` pass-through, sign-in rate limiting, and a new security review.
