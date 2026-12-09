# ass-assistant

A local personal assistant and learning project: you write short reports in Portuguese
(typed or spoken), and it turns them into structured notes, answers questions about them
and about your own documents (RAG), and can create Google Calendar events. It is built
with TypeScript, Ollama, Postgres + pgvector, whisper.cpp and Google Calendar. The rule
that drives the design: **the LLM suggests, the code validates and executes**.

> **Status**
> - `src/` is implemented following the [Spec contract](docs/guide-deviations.md#spec-contract).
>   `npm run verify` and `npm run test:integration` (fake Ollama, throwaway database, stubbed Google
>   client) cover most of `src/`. Behaviour the Spec contract marks "Specified (not tested)" (for example `cancelarChamadas` and the `ingest` edge cases) is not asserted. Also not covered: `login-google`, voice recording and transcription in
>   `voz` (only its missing-configuration error is tested), and the keyboard-only behaviour of
>   `main` (Ctrl+C, Ctrl+D, discarding type-ahead; the tests use redirected input).
> - The host-side configuration (`host/` kit, nginx proxy, systemd hardening, GPU via
>   Vulkan) is **untested**: it was written from documentation, without access to the host.
> - Voice, real models and the real Google services are untested as well.

## Topology (hybrid)

```
 VM (Ubuntu 24.04, no GPU)                      HOST (GPU)
 +--------------------------------+             +----------------------------------------+
 | Node app (chat, ingest, eval)  |             | nginx  192.168.122.1:11434 (bridge)    |
 | Postgres + pgvector (Docker)   |  POST only  |   allows only POST /api/chat           |
 | whisper.cpp (CPU)              | ----------> |   and POST /api/embed, from the VM IP  |
 | Google credentials + token     |             |        |                               |
 +--------------------------------+             |        v                               |
                                                | Ollama 127.0.0.1:11435 (GPU, Vulkan)   |
                                                | holds sensitive assets -> protected    |
                                                +----------------------------------------+
```

Why: the GPU is on the host, but the host holds sensitive assets, so only the model server
runs there and everything else stays in the VM. See
[ADR 0001](docs/decisions/0001-hybrid-topology.md) and [docs/security.md](docs/security.md).

## Quickstart

1. **Host** (once, by you, after reviewing every file): follow
   [docs/runbooks/host-setup.md](docs/runbooks/host-setup.md).
2. **VM**: follow [docs/runbooks/vm-setup.md](docs/runbooks/vm-setup.md)
   (`scripts/setup-system.sh`, `scripts/bootstrap.sh`, `npm run proxy:check`, whisper).
3. **Google Calendar** (optional): [docs/runbooks/google-calendar.md](docs/runbooks/google-calendar.md).
4. `npm run verify`, then `npm run ingest` and `npm run chat`. `npm run eval` measures intent
   classification with the real chat model (`eval/casos.json`).
   In the chat, `apagar #<id>` deletes one note after confirmation (ids appear when you list a period).

## npm commands

| Command | What it does |
|---|---|
| `npm run chat` | Interactive assistant (`src/main.ts`) |
| `npm run ingest` | Ingest `knowledge/*.md` into `trechos` |
| `npm run eval` | Intent evaluation with the real chat model (`eval/casos.json`); non-zero exit on any miss |
| `npm run auth:google` | One-time Google OAuth login (loopback + SSH tunnel) |
| `npm run check` | `tsc --noEmit` |
| `npm test` | Unit tests (`node:test` via `tsx`) |
| `npm run test:integration` | Integration tests against a throwaway DB on port 5434 |
| `npm run verify` | `check` + `test` |
| `npm run db:up` / `db:down` | Start / stop the dev database |
| `npm run db:psql` | `psql` shell in the dev database |
| `npm run db:backup` / `db:restore` | Backup / restore (`scripts/backup-db.sh`, `restore-db.sh`) |
| `npm run proxy:check` | Check the Ollama proxy from the VM |
| `npm run health` | Overall health report |
| `npm run voice:test` | Record a few seconds and transcribe |
| `npm run lint:sh` | `shellcheck` on all shell scripts |
| `npm run lint:public` | Check public files against the local-only denylist |

## Scripts

VM scripts (`scripts/`, run from the repo root):

| Script | Args / env | Notes |
|---|---|---|
| `setup-system.sh` | `[--with-ffmpeg]` | Installs apt packages with `sudo` |
| `bootstrap.sh` | none | Creates `.env`, `npm ci`, starts the DB. Does not run tests |
| `check-ollama-proxy.sh` | `[--quick]` | Embed/chat OK and policy 403 checks |
| `health.sh` | none | OK/WARN/FAIL report |
| `backup-db.sh` | env `DB_NAME` | `backups/<db>-YYYYmmdd-HHMMSS.dump`, mode 600 |
| `restore-db.sh` | `<file> --yes` | Refuses without `--yes`; validates the dump, takes a safety backup, restores in one transaction |
| `install-whisper.sh` | env `WHISPER_DIR`, `WHISPER_REF`, `WHISPER_MODEL_NAME` | Builds whisper.cpp in `$HOME/whisper.cpp` |
| `test-voice.sh` | `[seconds]` | Default 5 |
| `test-integration.sh` | env `KEEP_TEST_DB=1` | Brings the test DB up and down |
| `test-proxy-policy.sh` | none | Tests the nginx template locally, not the deployed host |
| `check-public-text.sh` | none | `npm run lint:public`. Fails closed: scans the working tree, index, commit history (authors, messages and file contents of every commit) and the git identity against the local-only denylist; a missing or empty denylist is an error. Exit 0 clean, 1 leak or missing denylist, 2 tool or pattern error. WARNs when `user.email` is not a GitHub noreply address |

Host kit (`host/`, copied to the host, reviewed, then run by you; `01`-`05` honour `DRY_RUN=1`; `verify.sh` does not, and is read-only):
`01-install-ollama.sh`, `02-harden-ollama.sh`, `03-setup-proxy.sh`, `04-firewall.sh`,
`05-pull-models.sh`, `verify.sh`. Details in [host-setup](docs/runbooks/host-setup.md).

## Repository layout

```
.env.example  package.json  tsconfig.json  docker-compose.yml  docker-compose.test.yml
sql/001_init.sql            schema (runs only on an empty volume)
src/                        app modules + src/__tests__/ (the spec)
eval/casos.json             evaluation phrases
eval/run.ts                 intent evaluation (npm run eval)
knowledge/                  RAG input (gitignored except .gitkeep)
scripts/                    VM-side scripts
host/                       host kit (never executed by agents)
docs/                       architecture, feasibility, security, troubleshooting, ADRs, runbooks
docs/private/               local-only notes (gitignored, not in the repo)
```

## Documentation

- [docs/architecture.md](docs/architecture.md) - pipeline, modules, data model
- [docs/feasibility.md](docs/feasibility.md) - hardware, VRAM, disk, untested areas
- [docs/security.md](docs/security.md) - threats and controls
- [docs/troubleshooting.md](docs/troubleshooting.md)
- [docs/guide-deviations.md](docs/guide-deviations.md) - deviations and the spec contract
- [docs/decisions/](docs/decisions/0000-template.md) - ADRs 0001-0005
- [docs/runbooks/](docs/runbooks/host-setup.md) - host, VM and Google runbooks
- [CLAUDE.md](CLAUDE.md) - instructions for coding agents
