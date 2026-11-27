# 0003 - Headless Google OAuth

## Context

`@google-cloud/local-auth` for Desktop clients listens on a random port on all interfaces,
never prints the authorization URL and only calls `xdg-open`. That does not work on a
headless VM. The `googleapis` package also weighs about 246 MB unpacked.

## Options

1. `@google-cloud/local-auth` with a forwarded desktop.
2. Own loopback flow with `google-auth-library`.

## Decision

Own flow (`src/autorizacao.ts`): fixed port on `127.0.0.1` (`GOOGLE_OAUTH_PORT`, default 8085),
PKCE S256, random `state`, `prompt=consent`, `token.json` written mode 600, a separate
`npm run auth:google` (never inside the chat), and an SSH tunnel from the host browser.
Use `@googleapis/calendar` (0.8 MB) and `google-auth-library` instead of `googleapis`.

## Consequences

- The login needs a second terminal on the host for the tunnel.
- One `google-auth-library` major in the tree.
- `invalid_grant` is handled by deleting `token.json` and logging in again.

## Status

Accepted

## Date

2026-11-26
