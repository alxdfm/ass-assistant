# CLAUDE.md

## Session start

Read in this order: `README.md` -> `docs/architecture.md` -> `docs/decisions/` ->
`docs/guide-deviations.md` (the `## Spec contract` section).

## Topology and reach

Hybrid: the VM runs the Node app, Postgres + pgvector, whisper.cpp and Google credentials.
The host runs only Ollama (loopback `127.0.0.1:11435`) behind an nginx allowlist
proxy at `192.168.122.1:11434` (only `POST /api/chat` and `POST /api/embed`, only from the VM IP).

**Agents can reach only the VM.** Never run anything in `host/`, never SSH to the host.
The host holds sensitive assets; the host kit is reviewed and run by the user.

## Status

`src/` implements the spec in `docs/guide-deviations.md#spec-contract`; the tests in
`src/__tests__/` remain the spec and must stay green. Change `src/` only when the user asks.
Host-side configuration is untested.

## Commands and definition of done

- `npm run verify` (`check` + `test`) must be green for `src/` changes.
- `npm run test:integration` when DB or LLM code changes (uses fake Ollama + test DB on 5434).
- `npm run lint:sh` when scripts change.
- `npm run lint:public` before any commit.
- Other commands: see the table in `README.md`.

## Code rules

- Errors and logs in English. Inline comments may be Portuguese; technical docs in English.
- Unit tests in `__tests__/unit.test.ts`, integration tests in `__tests__/integration.test.ts`.
- No `forEach` with async: use `for...of` or `Promise.all`.
- Prefer `Map` over repeated `find`/`filter` on large arrays.
- No TODO without a linked issue or decision.
- Language rule: English for thrown errors, `console.error`, dev-tool output (ingest, eval,
  auth CLI, scripts). Portuguese for chat UI text, LLM prompts, enum/DB values, eval phrases,
  command words and user-facing return strings in `consultas.ts`.
- Commits: Conventional Commits, English, first line only, no trailers, stage files explicitly.

## Glossary (identifiers stay in Portuguese)

- **anotação**: structured note extracted from a relato.
- **relato**: free-text report typed or spoken by the user.
- **trecho**: chunk of an ingested document (table `trechos`).
- **origem**: source file of a trecho.
- **intenção**: `anotar | listar_periodo | perguntar | agendar | desconhecida`.
- **comando**: chat input read by code before intent classification and never sent to the model; today only `apagar #<id>` (deletes one anotação). Not an intenção.
- **período**: date-range filter `de/ate/empresa`.
- **fonte**: cited source in an answer.
- **distância**: pgvector cosine distance (lower = closer); cut-off `MAX_DISTANCE`.
- **calendário**: 15-day reference table given to the model.
- **evento**: Google Calendar event.
- **ingestão**: ingestion of documents into `trechos`.
- `knowledge/`: RAG input folder.

## Guardrails

- Never commit `.env`, `credentials.json`, `token.json`, `backups/`, `knowledge/*`, `docs/private/`.
- Public repo: public files describe host assets generically. The denylist lives in
  `docs/private/` and checks run with `npm run lint:public`; never quote its words in public files.
- Host scripts: no home-directory references, no `curl | sh`.
- Only local models: no `cloud` tags (also rejected by `parseConfig`).
- The LLM never writes SQL or calls Google directly; code validates and executes.
- Side effects (saving notes, creating events, deleting notes) require an explicit `s` confirmation.
- Never run `docker compose down -v` on the dev stack (`ass-assistant`); it deletes all notes.
- Integration tests run only against `assistente_test`.
- Disk is tight: no automatic `docker prune`.

## Notes for the tester

- Integration tests use a fake Ollama (`src/__tests__/fake-ollama.ts`) and the test DB on port 5434.
- Real Ollama can be used only after the host is set up (`npm run proxy:check`).
- Tests that touch Google run in a temp directory with fake credentials and a stubbed `OAuth2Client`;
  never run them from the repo root (it holds the real `credentials.json`/`token.json`).
- `scripts/test-proxy-policy.sh` validates the nginx template locally; it does not prove the
  deployed host is configured correctly.
