# Architecture

## Pipeline

```
voice -> Whisper -> text -+
keyboard -----------------+-> apagar #<id>? (code, no model) -> fetch by id -> confirm -> DELETE
                          |
                          `-> otherwise: classify intent
   |- anotar         -> extract JSON -> validate -> confirm -> embedding -> database
   |- listar_periodo -> extract filter -> SQL
   |- perguntar      -> embedding -> vector search -> LLM answers with sources
   `- agendar        -> extract event -> validate -> confirm -> Google Calendar
```

**The LLM suggests; the code validates and executes.** The model never writes SQL, never
calls Google and never chooses what is deleted. Its output is parsed by zod schemas, checked, and (for side effects) confirmed
by the user with an explicit `s`.

## Components

| Component | Where | Role |
|---|---|---|
| Node app (TypeScript, ESM) | VM | Orchestration, validation |
| Postgres + pgvector | VM (Docker, `127.0.0.1:5433`) | Exact (SQL) and similarity (vector) queries |
| Ollama (`qwen3.5:4b`, `bge-m3`) | host, behind an nginx allowlist | Chat and embeddings |
| whisper.cpp | VM (CPU) | Speech to text |
| Google Calendar | internet | Event creation (`calendar.events` scope) |

## Module map

Full signatures are in the [Spec contract](guide-deviations.md#spec-contract).

Pure modules (no env, no network, no DB; unit-tested): `config-schema`, `schemas`, `datas`,
`chunk`, `comandos`, `titulo`, and the helpers of `autorizacao` (`lerCredenciais`, `montarUrlAutorizacao`, `validarCallback`).

Impure modules: `config` (eager `parseConfig(process.env)`), `db`, `llm`, `anotacoes`,
`consultas`, `intencao`, `agenda`, `voz`, `main`, and the CLIs `ingest`, `login-google`.

Dependency direction: CLIs and `main` -> domain modules (`anotacoes`, `consultas`, `agenda`,
`intencao`) -> `llm` / `db` / `datas` / `schemas` -> `config` -> `config-schema`.
`main` -> `comandos` and `agenda` -> `titulo`; both targets import nothing.
`datas` and `autorizacao` do not import `config`; callers pass the time zone and port.

## Data model

Defined in `sql/001_init.sql`:

- `anotacoes`: `id`, `data` (date), `empresa`, `tarefa`, `status` (`CHECK` list), `resumo`,
  `texto_original`, `embedding vector(1024)`, `modelo_embedding`, `criado_em`.
- `trechos`: `id`, `origem`, `conteudo`, `embedding vector(1024)`, `modelo_embedding`.

Decisions:
- `vector(1024)`: bge-m3 emits 1024 numbers; another model may need another size.
- `modelo_embedding`: vectors from different models are not comparable; the column records
  which model produced each one and searches filter on the current model.
- `texto_original`: if extraction is wrong, the original text is not lost.
- `CHECK` on `status`: the database is the last barrier; `STATUS_ANOTACAO` in `schemas.ts`
  must equal that list (a test asserts it).
- No HNSW index yet: with little data, exact search is enough and loses nothing. Add one when
  slowness is measured.

## Two query paths

- **SQL** (`listarPeriodo`): the model extracts `{de, ate, empresa}`; code validates dates
  and runs a parameterised query.
- **Vector** (`buscar` / `perguntar`): the question is embedded, rows are ordered by cosine
  distance, rows above `MAX_DISTANCE` are discarded, and if nothing remains the chat model
  is not called at all. Notes reach the model with their date, newest first (by `data`,
  but never later than the day the note was recorded; same date: last recorded first); documents
  are undated and come after them, by distance. The most current note is marked as such, and a note
  dated after the day it was recorded is marked as a plan. Known limits: the chat model does not
  always respect these marks (measured: current state in 2 of 3 answers for two conflicting notes
  of the same day, 3 of 3 for a plan later blocked; 0 of 3 each without the marks);
  `atual="sim"` marks one note overall, not one per subject (the order still gives precedence), and
  its effect when several subjects each have conflicting notes was not measured; only the 5 closest
  rows by distance are retrieved, so the newest note on a subject can be missed; and nothing defines
  precedence between a note and a document, so a document can override a note.

## Trust boundaries

- **VM <-> host proxy**: the only channel is `POST /api/chat` and `POST /api/embed` over the
  virtual bridge, accepted only from the VM IP. Everything else returns 403.
- **VM <-> Google**: OAuth with the `calendar.events` scope; token stored mode 600.
- **Documents in `knowledge/`** are untrusted text (prompt injection is possible).

## Ollama endpoint allowlist is a contract

The set of Ollama routes the app uses equals the proxy allowlist. A new endpoint requires
a change to `host/files/nginx-ollama.conf.template` (its own exact `location` with a fixed
`proxy_pass` path and an emptied query string), a policy test in
`scripts/test-proxy-policy.sh`, and a new ADR.
