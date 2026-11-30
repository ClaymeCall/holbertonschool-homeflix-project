# ADR-0026: Stateless services and a 15-minute token window for disabled accounts

- **Status:** Proposed
- **Date:** 2026-11-30
- **Deciders:** Benjamin Bommier (owner of R-10) and Clement Callejon, from the decision of 2026-11-17 recorded in R-10. Awaiting review by another learner, as required by the ADR process.
- **Related:** [ADR-0009](0009-jwt-rs256-httponly-cookie.md), [ADR-0022](0022-internal-service-calls.md), R-10, ACC-10, AS-07.6, raw_tasks.md Task 1 (steps 3, 5, 7, 9), [identity-and-permissions.md](../architecture/identity-and-permissions.md)

## Context

The brief asks for "a justified session or token strategy" (Task 1, step 3), and for other services to verify identity "without reading identity-service tables" (step 7 and the success criteria). It also asks that administrators can disable accounts and that disabled accounts are tested (steps 5 and 9). It sets no delay within which a disabled account must lose access.

ADR-0009 chose a signed JWT (RS256) in an HttpOnly cookie, and noted that "revocation (for example disabled accounts) must be considered", leaving the details to the identity design. A signed token stays valid until it expires, so a disabled account keeps whatever access a still-valid token gives. This was recorded as R-10 on 2026-11-17, but only in the risk register and the identity design, not in an ADR.

## Decision

We will keep the library and acquisition services stateless with respect to sessions. They verify the token signature, expiry and claims with the public key only. They do not call the identity service on each request, and they share no revocation list.

We will give tokens a lifetime of **15 minutes**, renewed by `POST /auth/refresh` (the frontend renews about every 10 minutes while the page is open). Renewal reads the account again.

Disabling or deleting an account therefore has two effects:

- The identity service refuses the account at once: sign-in, renewal, `GET /auth/me`, profile selection and every administrator operation.
- The library and acquisition services refuse its old token once it expires, at most 15 minutes later. A change of role takes effect the same way.

The requirements state this window explicitly (ACC-10 and AS-07.6).

## Alternatives considered

- **Check the account on every request** (the library and acquisition call identity): closes the window, but couples every request to the identity service, adds a failure mode and latency to every stream range request, and comes close to what the brief asks us to avoid.
- **A shared revocation list or deny list**: closes the window, but needs shared state (a store or events) between services, which the architecture does not have, and adds an operational risk for a household-sized product.
- **A much shorter lifetime** (for example 1 to 2 minutes): narrows the window without coupling, but multiplies renewal traffic and makes a long video depend on frequent renewals. It remains the first option to take if the window is judged too long.

## Consequences

- Services stay simple and independent, and keep working if the identity service is briefly down, apart from sign-in and renewal.
- A disabled member keeps library and acquisition access for up to 15 minutes. This is a known and accepted limit (R-10). The user documentation (README and configuration guide) says so, and the demo must too.
- The same holds for roles: a demoted or disabled administrator keeps administrator rights in the library and acquisition (remove titles, scan, start downloads) until the current token expires, up to 15 minutes, while the identity service refuses administrator operations at once.
- Signing out expires the cookie, but the token itself stays valid until it expires, which is the cost of having no revocation list.
- Tests cover the identity side (no sign-in, no renewal, no profile selection for a disabled or deleted account). A test that the library refuses an old token before expiry would be wrong by design.
- If the product ever needs immediate revocation, a new ADR supersedes this one, and the likely first step is a shorter lifetime.
