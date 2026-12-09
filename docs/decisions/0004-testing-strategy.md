# 0004 - Testing strategy

## Context

The `src/` modules are typed by the user; the tests are written first and act as the spec.

## Options

1. Vitest: richer developer experience, but an extra dependency tree and resolution pipeline,
   and disk is tight.
2. `node:test` run by `tsx --test`: zero extra dependencies, same loader as runtime.

## Decision

`node:test` via `tsx --test`. Testability split: `config-schema.ts` is pure and `config.ts`
is eager; `schemas.ts` is separate; `datas.ts` takes the time zone explicitly. Tests are
tests-first with progressive red: each suite imports its module dynamically in `before()`, so a
missing module fails only its own suite. A fake Ollama (`fake-ollama.ts`) serves chat and
embeddings. Integration tests use a tmpfs Postgres on port 5434 with a guard that `DATABASE_URL`
points to `127.0.0.1:5434/assistente_test` (also confirmed with `SELECT current_database()` before the
first `TRUNCATE`).

## Consequences

- `npm run check` and `npm test` are red until the modules exist.
- Integration tests never touch the dev database.
- Real models are not covered by tests; use `npm run eval` for that.

## Status

Accepted

Note (2026-12-04): `src/` is now implemented against the spec. The progressive-red phase is over
and all suites are expected to stay green.

Note (2026-12-09): tests never call Google. `criarEvento` and `executarLogin` run in a temporary working
directory with fake `credentials.json`/`token.json`, with `OAuth2Client.prototype.request`/`getToken`
replaced by `node:test` mocks (no `src/` seam). `main` and `eval/run.ts` run as child processes against
the fake Ollama; `main` runs in a directory without Google files.

## Date

2026-11-26
