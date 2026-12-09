# Deviations from the original guide

This project started from a step-by-step Portuguese guide ("Assistente pessoal local").
That guide is kept as local-only notes (`docs/private/`, not in the repo). This page lists
every place where the repository differs from it, and why. It also contains the
specification of the `src/` modules that the tests assert (see [Spec contract](#spec-contract)).

> Status: `src/` implements the spec below; the tests in `src/__tests__/` are written against it.
> It has not been exercised against real models or Google.

## Deviations

| Area | Guide | This repo | Reason |
|---|---|---|---|
| RAG input folder | `docs/` | `knowledge/` (gitignored except `.gitkeep`) | `docs/` is project documentation; RAG input may be private. See [ADR 0002](decisions/0002-knowledge-folder.md) |
| Ollama location | local, `localhost:11434` | host Ollama behind an nginx allowlist proxy; `OLLAMA_URL=http://192.168.122.1:11434` | Hybrid topology, see [ADR 0001](decisions/0001-hybrid-topology.md) |
| Ollama port / CLI | default port | Ollama binds `127.0.0.1:11435`; the host CLI needs `OLLAMA_HOST=127.0.0.1:11435` | The proxy owns 11434 on the bridge |
| Host packages | build tools, cmake, alsa, whisper on the machine with the GPU | host gets only `mesa-vulkan-drivers`, `vulkan-tools`, `zstd`, `ca-certificates`, `curl`, `gettext-base`, `jq`, `nginx`; whisper.cpp, cmake and ALSA live in the VM | Keep the host surface small |
| Google client | `googleapis` | `@googleapis/calendar` + `google-auth-library` | 0.8 MB vs 246 MB unpacked; one auth-library major. See [ADR 0003](decisions/0003-headless-google-oauth.md) |
| Google login | `@google-cloud/local-auth` inside the chat | own loopback OAuth (PKCE S256, `state`) run as `npm run auth:google` over an SSH tunnel | local-auth listens on a random port on all interfaces, never prints the URL and only calls `xdg-open`: unusable on a headless VM |
| Node typings / engine | `@types/node` latest | `@types/node ^24`, `engines.node >=24` | Match the runtime |
| Config | single `config.ts` reading `process.env` | `config-schema.ts` (pure `parseConfig`) + `config.ts` (eager, fail-fast) | Testability |
| Schemas | inside `intencao/anotacoes/consultas/agenda` | `schemas.ts` (pure) | Testability; `STATUS_ANOTACAO` is checked against the SQL `CHECK` |
| Dates | `datas.ts` read the configured time zone | `hoje(agora, fuso)` and `calendario(agora, fuso)` take the zone explicitly; `datas.ts` does not import config | Pure, testable |
| `calcularFim` | in `agenda.ts` | moved to `datas.ts` | Pure function, testable without Google |
| Chunking | flush condition `atual && length > maximo` | adds `atual !== titulo` | The guide produced a title-only chunk when the first paragraph was larger than the limit |
| `llm.ts` | hard-coded timeout, Portuguese errors | timeout from `LLM_TIMEOUT_MS`, English errors, embedding count guard, route + status in HTTP errors | Diagnosability |
| Language | Portuguese everywhere | docs, errors, logs and dev-tool output in English; chat UI, LLM prompts, enum values and eval phrases stay Portuguese | Product text is data, not docs |
| Compose | `pg18-trixie`, fixed password | pinned `pgvector/pgvector:0.8.7-pg18-trixie`, generated password from `.env`, TCP healthcheck, explicit project name `ass-assistant`, separate `docker-compose.test.yml` on tmpfs (port 5434) | Reproducibility and safe integration tests |
| tsconfig | basic strict | adds `noUncheckedIndexedAccess`, `verbatimModuleSyntax`, `isolatedModules` | Stricter; the guide code already complies |
| Tests | none | `src/__tests__/unit.test.ts`, `integration.test.ts`, `fake-ollama.ts`, `pasta-temporaria.ts` | Tests-first scaffold, see [ADR 0004](decisions/0004-testing-strategy.md) |
| Scripts | manual commands | `scripts/` (VM) and `host/` (host kit) | Repeatable setup; host kit is never run by agents |
| `.gitignore` | minimal | also ignores `.env*`, Google files (`credentials.json`, `client_secret*.json`, `token.json`), `backups/`, `knowledge/*`, `*.wav`, `docs/private/` | Public repo |
| whisper.cpp | latest | pinned to `v1.9.6`, model `small` | Reproducibility |
| Backups | `pg_dump > backup.sql` | `pg_dump -Fc` into `backups/` (mode 600, dir 700) | Validated, restorable, off-repo |
| Eval | one appointment phrase with a work-specific wording | replaced by `Marca dentista amanhã às 15` | Neutral example for a public repo |
| `eval/run.ts` | provided | English output; `eval/casos.json` validated against `Intencao`; reason for each `ERROR` on stderr; exit 1 on any miss (the validation path is specified, not tested) | Fails loudly in scripts and when the model is down |
| Postgres | 16 tested | 18 image | Simple SQL, low risk |
| End of input in the chat | `question()` loop with top-level await | terminal `close` aborts every `question()`; the loop ends, a pending confirmation counts as no, the pool is closed | The guide loop exits with code 13 (unsettled top-level await) on EOF |
| Login URL | printed by the CLI | printed by `executarLogin` after the callback server is listening; `login-google.ts` prints only the tunnel command | The URL needs the per-login `state` and PKCE challenge |
| Closing the chat | model calls in flight keep running | When stdin is a terminal, Ctrl+C or Ctrl+D cancels model calls (`cancelarChamadas`), never a started transaction, deletion or event creation. While a confirmed side effect runs (`salvar`, including its embedding call, `apagar` or `criarEvento`), it is not cancelled: a notice is printed and the chat exits after it ends; a second Ctrl+C exits at once (the note is not saved; the deletion may or may not have happened; the event may or may not exist). With redirected input, end of input lets the request in progress finish and print its result (a confirmation reached afterwards counts as no) | Quitting is prompt at the keyboard; piped use still gets its answer |
| Type-ahead at the confirmation | text typed without Enter stays in the line | discarded before each confirmation, including `Apagar a anotação #<id>? (s/N)` | A bare Enter must never confirm a side effect |
| Deleting notes | not in the guide | `apagar #<id>` is read by code before intent classification, one id per request; the note is shown and deleted only on `s`, with no model call (see [ADR 0005](decisions/0005-deleting-notes-by-number.md)) | The LLM never chooses what is deleted |
| RAG context | note text without dates | notes carry their date and field labels and are given to the model newest first (never newer than the day recorded; same date: last recorded first), documents undated and last; the prompt states today's date | The model could not tell which of two conflicting notes was current |
| Ollama timeout error | raw abort error | `Ollama request to <route> timed out after <ms> ms` (original error as `cause`) | Diagnosability |

## Spec contract

All modules are ESM TypeScript under `src/`, imported with `.js` specifiers (NodeNext). "Asserted" = a test
checks it; "Specified" = documented, not tested. Error-text assertions use regexes on the quoted fragment for third-party or variable text; exact messages are
allowed where the text is this project's own wording.

### 4.1 `src/config-schema.ts` — pure, no side effects, does not read `process.env` (NEW vs guide)
```ts
export type Config = {
  databaseUrl: string; ollamaUrl: string; chatModel: string; embedModel: string;
  timezone: string; maxDistance: number; llmTimeoutMs: number; googleOauthPort: number;
  whisperBin?: string; whisperModel?: string;
};
export function parseConfig(env: Record<string, string | undefined>): Config;
```
Rules (zod; empty string ⇒ treated as unset; unknown keys ignored):
| Env key | Rule | Maps to |
|---|---|---|
| `DATABASE_URL` | required URL, protocol `postgres` or `postgresql` | `databaseUrl` |
| `OLLAMA_URL` | required URL, protocol `http`/`https`; all trailing `/` stripped | `ollamaUrl` |
| `CHAT_MODEL`, `EMBED_MODEL` | required non-empty; reject if matches `/cloud/i` with message containing `cloud model tags send data off-machine; use a local model` | `chatModel`, `embedModel` |
| `TIMEZONE` | required; valid IANA (`new Intl.DateTimeFormat("en-US", { timeZone })` does not throw) | `timezone` |
| `MAX_DISTANCE` | required number, `> 0` and `<= 2` | `maxDistance` |
| `LLM_TIMEOUT_MS` | optional int `> 0`, default `180000` | `llmTimeoutMs` |
| `GOOGLE_OAUTH_PORT` | optional int `1024..65535`, default `8085` | `googleOauthPort` |
| `WHISPER_BIN`, `WHISPER_MODEL` | optional strings | `whisperBin`, `whisperModel` |

On failure: throws `Error` whose message **starts with** `Invalid environment configuration` and contains
**every** offending env key name (suggested: `"Invalid environment configuration (compare .env with .env.example):\n" + z.prettifyError(err)`). (Asserted.)
Also asserted: `LLM_TIMEOUT_MS` of `0`, `abc`, `-1` and `1.5` is rejected; `GOOGLE_OAUTH_PORT` accepts `1024` and
`65535` and rejects `1023` and `65536`; an empty string for any required key is treated as unset and the key is
named as missing.

### 4.2 `src/config.ts` (CHANGED vs guide)
`export const config: Config = parseConfig(process.env);` — keeps fail-fast at startup. Not imported by unit tests.

### 4.3 `src/schemas.ts` — pure (NEW; schemas moved out of intencao/anotacoes/consultas/agenda)
```ts
export const STATUS_ANOTACAO = ["em_andamento", "avancou", "concluida", "bloqueada", "nota"] as const;
export const Intencao  // z.object({ intencao: z.enum(["anotar","listar_periodo","perguntar","agendar","desconhecida"]) })
export const Extracao  // guide's definition; status: z.enum(STATUS_ANOTACAO); anotacoes .min(1)
export type Anotacao = z.infer<typeof Extracao>["anotacoes"][number];
export const Periodo   // guide's: { de: z.iso.date(), ate: z.iso.date(), empresa: z.string().nullable() }
export const Evento    // guide's: titulo nullable, data z.iso.date().nullable(),
                       // hora z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/).nullable(),
                       // duracaoMinutos z.number().int().min(5).max(1440).nullable()
```
`STATUS_ANOTACAO` must equal the `CHECK (status IN (...))` list in `sql/001_init.sql` (asserted).

### 4.4 `src/datas.ts` — pure, does NOT import config (CHANGED)
```ts
export function hoje(agora: Date, fuso: string): string;          // "YYYY-MM-DD" in fuso (guide body)
export function calendario(agora: Date, fuso: string): string;    // 15 lines, guide body/format
export function calcularFim(inicio: string, minutos: number): string; // MOVED here from agenda.ts; guide body
export function proximoDiaCitado(frase: string, agora: Date, fuso: string): string | null; // NEW: weekday date computed by code
```
Both parameters required (callers pass `new Date(), config.timezone`). Line format (asserted):
`YYYY-MM-DD <weekday pt-BR long>` + `" (hoje)"` / `" (amanhã)"` / `" (ontem)"` for delta 0/+1/−1.
`proximoDiaCitado` returns the next date after today for the single weekday named in the sentence (accents optional;
today's weekday means next week). The name counts only at the end, before punctuation, or before a time or `que vem`
(so `segunda via` is ignored). It returns `null` for two different weekdays or when the sentence gives another date
(`hoje`, `amanhã`, `daqui`, `semana/mês que vem`, `próxima/outra semana`, `dia N`, `dia primeiro`, `N/N`, `N de <month>`).

`calcularFim` returns `YYYY-MM-DDTHH:MM:SS` without `Z` (wall-clock arithmetic, no time-zone conversion).

### 4.5 `src/chunk.ts` — pure (CHANGED: bug fix)
`export function dividir(markdown: string, maximo = 1500): string[]` — guide's code with the flush condition
changed to `if (atual && atual !== titulo && atual.length + paragrafo.length > maximo)` so a chunk is never
just the title. Everything else as the guide (char-based limit; giant paragraph not cut; `#` in code blocks
treated as a heading — documented limitation).

### 4.6 `src/db.ts` (CHANGED: transaction helper)
`export const pool: pg.Pool` (DATE parsed as `"YYYY-MM-DD"` text); `export const vetor = (v: number[]) => JSON.stringify(v)`;
`export function emTransacao<T>(trabalho: (cliente: pg.PoolClient) => Promise<T>): Promise<T>` (one client, `BEGIN`,
the callback, `COMMIT`; `ROLLBACK` and rethrow on error; always releases). Used by `salvar` and `ingest`.

### 4.7 `src/llm.ts` (CHANGED: English texts, timeout from config, count guard)
```ts
export function gerarTexto(sistema: string, usuario: string): Promise<string>;
export async function gerarJson<T extends z.ZodType>(schema: T, sistema: string, usuario: string, tentativas = 2): Promise<z.infer<T>>;
export async function embed(textos: string[]): Promise<number[][]>;
export function cancelarChamadas(): void;
```
- Requests as guide: `/api/chat` body `{ model: config.chatModel, messages, format, stream: false, think: false, options: { temperature: 0, num_ctx: 8192 } }`; `/api/embed` body `{ model: config.embedModel, input: textos, options: { num_gpu: 0 } }`; `signal: AbortSignal.any([AbortSignal.timeout(config.llmTimeoutMs), <module-level cancel signal>])`. Asserted: the chat request has `options.num_ctx === 8192`, the embed request has `options.num_gpu === 0`, and `LLM_TIMEOUT_MS` drives the fetch timeout (the integration test sets it to 1000 before importing the app modules and delays the fake Ollama's answer; the call must fail near the timeout with an error mentioning timeout/abort).
- `gerarJson` sends `format` = `z.toJSONSchema(schema)` (an object); on invalid JSON it appends the assistant's text and a Portuguese user correction message (prompt, stays Portuguese) and retries; max `tentativas` calls.
- Asserted error texts: non-2xx → contains `Ollama request to /api/chat failed with HTTP 500` (route + status; body truncated to 500 chars, asserted: the first 500 characters are kept, the 501st is not); after all attempts → contains `Model did not return valid JSON after 2 attempts`; embedding count mismatch → contains `Ollama returned 1 embeddings for 2 inputs`.
- Specified log (stderr): `[llm] <ms>ms prompt_tokens=<n> output_tokens=<n>`.
- Specified (not tested): `cancelarChamadas()` aborts a module-level `AbortController`: model calls in flight and any later ones reject with an `AbortError` (not reported as a timeout). `main` calls it when the terminal closes and stdin is a terminal (Ctrl+C, Ctrl+D), not on end of redirected input, and not while a confirmed side effect (`salvar`, `apagar`, `criarEvento`) is running: it prints a Portuguese notice and lets the action finish; a second Ctrl+C ends the process at once (the note is not saved; the deletion may or may not have happened; the event may or may not exist). It affects model calls only: a `salvar` transaction, an `apagar` statement or a Google `events.insert` already started is never aborted. A network failure throws `Ollama request to <url> failed: <reason>` with the original error as `cause`.

### 4.8 `src/intencao.ts` (imports `Intencao` from schemas) — `export async function classificar(frase: string): Promise<"anotar"|"listar_periodo"|"perguntar"|"agendar"|"desconhecida">`.
Asserted (integration, fake Ollama): for each of the five values, `classificar` returns it after exactly one `/api/chat` call and no `/api/embed`; `messages[1].content` is the phrase; `format.properties.intencao.enum` lists the five values; invalid JSON, or a value outside the enum (`apagar`), is retried once with the assistant's text and a `JSON inválido…` message appended (four messages); two invalid answers reject with `Model did not return valid JSON after 2 attempts`.

### 4.9 `src/anotacoes.ts`
```ts
export function extrair(frase: string): Promise<{ anotacoes: Anotacao[] }>;   // system prompt includes calendario(new Date(), config.timezone)
export async function salvar(anotacoes: Anotacao[], original: string): Promise<void>; // guide: embed first, then one transaction
export type AnotacaoSalva = Anotacao & { id: string };                        // pg returns bigint as text
export async function obter(id: number): Promise<AnotacaoSalva | null>;
export async function apagar(id: number): Promise<boolean>;                   // false when no row had that id
```
Asserted: `extrair`'s system message contains a line with `(hoje)`; `salvar` stores `texto_original = original`
and `modelo_embedding = config.embedModel` for each row; a DB error on any row rolls back all rows.
`obter` returns `{ id, data, empresa, tarefa, status, resumo }` (`id` as text) or `null`; `apagar` deletes only
that row and returns `true`, or `false` and deletes nothing for an unknown id; neither touches `trechos` or calls
the model.

### 4.10 `src/consultas.ts`
```ts
export async function listarPeriodo(frase: string): Promise<string>;
export type Fonte = {
  fonte: string; conteudo: string; data: string | null; id: string | null; criadoEm: Date | null; distancia: number;
};
export async function buscar(pergunta: string, limite = 5): Promise<Fonte[]>;
export async function perguntar(pergunta: string): Promise<string>;
```
Asserted (guide's SQL and strings): `listarPeriodo` lines `#${id} ${data} | ${empresa ?? "-"} | ${status} | ${resumo}`
joined by `\n`, ordered by `data, id`, empresa compared case-insensitively; empty → exactly
`Não encontrei anotações com esse filtro.`. `buscar` returns at most `limite` rows (default 5, asserted; an explicit limit is honoured), orders by ascending `distancia` (number) and only returns
rows whose `modelo_embedding = config.embedModel`; annotation sources look like `anotação #<id> (<data>)`,
chunk sources are the file name. `perguntar` filters `distancia <= config.maxDistance`; none → exactly
`Não encontrei base para responder.` **without calling the chat model**; otherwise returns
`<answer>\n\nTrechos consultados:\n[1] <fonte>...`. Specified logs: `[filter] ...`, `[search] ...`.
Dates (asserted): `data` is `YYYY-MM-DD`, `id` is text and `criadoEm` a `Date` for annotations; all three are `null`
for chunks. An annotation's `conteudo` is `empresa: … | tarefa: … | status: … | resumo: …`, omitting the labels of null
fields. `perguntar` orders the relevant rows as follows: notes by effective date descending (`data`, but never later
than the local date of `criado_em`), then `id` descending; chunks last in distance order. That order is used for both
the context and the sources list. Context tags are `<trecho n="1" tipo="anotação" data="YYYY-MM-DD">` for a note,
`<trecho n="2" tipo="plano" previsto="YYYY-MM-DD" registrado="YYYY-MM-DD">` for a note dated after the day it was
recorded, and `<trecho n="3" tipo="documento">` for a chunk; the first tag also gets `atual="sim"` when it is a note.
`<trecho` and `</trecho` found inside any content are escaped to `&lt;…`. The system prompt starts with
`Hoje é <YYYY-MM-DD>.` (configured time zone).
Specified (not tested): the prompt says that when notes disagree the first one, marked `atual="sim"`, prevails, that a
`plano` is a forecast and not something that happened, and asks for the date of any note the answer uses (the real chat
model follows this only part of the time); precedence between a note and a document is not defined; attributes hold
only code-controlled values; the `[search]` log keeps the distance order.
Known limit (measured with `qwen3.5:4b`, three phrasings per case): the model does not always respect the precedence.
Two notes of the same day ("delivered", then "error in production") gave the current state in 2 of 3 answers (0 of 3
without the `atual`/`plano` markers); a future-dated plan followed by "blocked" in 3 of 3 (0 of 3 without them), one of
them leading with the forecast date. The sources list under the answer shows the order the code used.
`atual="sim"` marks one note overall, not one per subject; for the other subjects only the order gives precedence. The
effect on the real model when several subjects each have conflicting notes was not measured.

### 4.11 `src/ingest.ts` (CLI, top-level await; CHANGED default folder)
`tsx src/ingest.ts [folder]`, default folder `knowledge`. Non-recursive; only `*.md`; per file: `dividir` →
`embed` in sequential batches of 16 chunks → in one transaction `DELETE FROM trechos WHERE origem = <file name>` + inserts (idempotent).
Specified (not tested): an emptied file still deletes its old chunks and prints `<file>: 0 chunks` (no embed call);
a file deleted from the folder keeps its chunks (remove them with `DELETE FROM trechos WHERE origem = '<file name>'`);
`*.md` entries that are not regular files (symlinks, directories) are not followed and are reported on stderr as
`Skipped <name>: not a regular file`.
Asserted: stdout line `<file>: <n> chunks`; missing folder → non-zero exit and stderr containing `Folder not found`;
re-running does not duplicate; non-`.md` files ignored.

### 4.12 `src/autorizacao.ts` (NEW; Google authorization only; does NOT import config)
```ts
export const ESCOPOS: readonly string[];              // ["https://www.googleapis.com/auth/calendar.events"]
export const CAMINHO_CREDENCIAIS = "credentials.json";
export const CAMINHO_TOKEN = "token.json";
export type Credenciais = { clientId: string; clientSecret: string };
export function lerCredenciais(json: unknown): Credenciais;
export function montarUrlAutorizacao(cred: Credenciais, porta: number, estado: string, desafioPkce: string): string;
export function validarCallback(url: URL, estadoEsperado: string): string;
export async function carregarCredenciais(): Promise<Credenciais>; // reads and validates credentials.json
export async function carregarCliente(): Promise<OAuth2Client>;   // from google-auth-library
export async function executarLogin(porta: number): Promise<void>;
```
Asserted:
- `lerCredenciais`: accepts `{ installed: { client_id, client_secret, ... } }`; anything else (`{ web: ... }`, `{}`, a string) throws with message containing `Desktop app`.
- `montarUrlAutorizacao`: returns a `https://accounts.google.com/...` URL whose query has `client_id`, `redirect_uri=http://127.0.0.1:<porta>`, `response_type=code`, `access_type=offline`, `prompt=consent`, `code_challenge=<desafioPkce>`, `code_challenge_method=S256`, `state=<estado>`, and `scope` containing the calendar.events scope; the client secret never appears in the URL. (Use `new OAuth2Client({ clientId, clientSecret, redirectUri })` + `generateAuthUrl` with `CodeChallengeMethod.S256`.)
- `validarCallback` (checks in this order): `error` param → throws containing `Authorization rejected by Google: <error>`; `state` ≠ expected → throws containing `OAuth state mismatch`; no `code` → throws containing `without authorization code`; else returns the code.
Asserted (unit; temporary working directory with fake credentials, `OAuth2Client.prototype.getToken` mocked, callbacks sent to `127.0.0.1`):
- `carregarCliente`: loads the token into the client; missing `token.json` → `Google token not found. Run: npm run auth:google`; missing `credentials.json` → `credentials.json not found. See docs/runbooks/google-calendar.md`; invalid JSON → `token.json is not valid JSON` without the file content.
- `executarLogin`: state matches `/^[0-9a-f]{32}$/`; the printed URL's `code_challenge` is the SHA-256 (base64url) of the `codeVerifier` passed to `getToken` together with the code and `redirect_uri`; only `GET /` with `code`/`error`/`state` is handled (`/favicon.ico` and `POST` → 404 `Not found`); success → 200 `Authorization complete. You can close this tab.`, `token.json` written with mode 600 even over an older 644 file, `Saved token.json (mode 600).` logged, server closed; state mismatch → 400 `Authorization failed. See the terminal for details.`, rejection `OAuth state mismatch`, no `getToken`, no `token.json`; `error=access_denied` → rejection `Authorization rejected by Google: access_denied`; occupied port → `Port <n> on 127.0.0.1 is already in use`; missing `credentials.json` → runbook message and the port stays free; 5-minute timeout → `Timed out waiting for the Google callback` and the server is closed; no `refresh_token` → `console.warn` mentioning it.

Specified (not tested): the callback server is bound only to `127.0.0.1` (the tests reach it over loopback but do not
prove it is unreachable from other interfaces).

### 4.13 `src/comandos.ts` — pure (NEW)
```ts
export type PedidoApagar = { tipo: "apagar"; id: number } | { tipo: "invalido" };
export function lerPedidoApagar(frase: string): PedidoApagar | null; // null = not a delete request
```
- Normalization: NFC, lower case, runs of whitespace collapsed to one space, trimmed, trailing `.`, `!`, `?` removed.
- Verbs: `apagar apaga apague excluir exclui exclua remover remove remova deletar deleta delete`. Past forms are
  excluded on purpose.
- Grammar (the whole input; optional leading `/`): verb, optional `a`, optional `anotação`/`nota`, optional
  `nº`/`número`, optional `#`, then 1 to 15 digits. Accents in `anotação` and `número` are optional.
- Outcomes:
  1. `{ tipo: "apagar", id }` (`id` is a number): the grammar matches.
  2. `{ tipo: "invalido" }`: the input is only a verb; or it starts with a verb (as a whole word) and either the verb
     is followed (optionally after `a`/`as` and then `nota`/`notas`) by `#`, `nº`, `número` (as a whole word) or a
     digit, or the input contains `anotaç`/`anotac`. Exception, for `exclui` only (also the past tense typed without
     the accent): a bare digit (no `nota`, `#`, `nº` or `número` before it) followed by words does not count.
  3. `null`: anything else; it goes to `classificar`.

Asserted: `apagar 12`, `/apagar 12`, `apague anotação nº 12`, `Apagar a anotação 12.`, `apagar #012` and decomposed
accents, `exclui 12`, `exclui #12`, `exclui a anotação 12` and `apagar número12` give the id; `apagar`,
`apagar a última anotação`, `apagar #12 e #13`, `apagar a anotação 12 da Alfa`, `Apague a nota 12, por favor`,
`apagar a nota 12 da Alfa`, `apagar notas 12 e 13`, `apagar as notas 12 e 13`, `exclui a nota 12 da Alfa`,
`exclui #12 e #13`, `Remover 2 usuários na Beta` and a 16-digit number are invalid; `Apaguei os logs antigos da Alfa`,
`Deletei as anotações antigas`, `apagar o cache`, `apagar a nota de ontem`, `apagar a nota fiscal 12`, `apaga o 12`,
`Remover números duplicados da planilha da Alfa`, `exclui 12 usuários de teste`, `apagar12` and
`Como apagar o cache do servidor?` give `null`.

### 4.14 `src/titulo.ts` — pure, no imports (NEW)
```ts
export function limparTitulo(titulo: string | null, frase: string): string | null; // null = no usable title
```
- Why: the local model may repeat the request in the event title (`Marca teste`); cleaning it in code keeps the
  prompt unchanged. `frase` is the user's sentence: only the verb that opened the request is removed.
- Request verbs: `marca marque marcar agenda agende agendar cria crie criar coloca coloque colocar adiciona adicione
  adicionar`. Separator: optional punctuation (`, . : ; ! ? …` or a dash), then whitespace or the end.
- Matching is case-insensitive, after NFC normalization and trimming of both inputs.
- Steps:
  1. `titulo` is `null`: return `null`.
  2. `frase` must start with a request verb followed by whitespace, `, . : ; ! ? …` or the end.
  3. The title must start with that same verb form, followed by a separator.
  4. Nothing is removed if what follows starts with `de da do das dos` (whole word) or `d'`/`d’`.
  5. Remove once: the verb, then optionally `na agenda`/`na minha agenda`, `um`/`uma`, and `evento`/`compromisso`
     followed by `de`/`para`, each with its separator.
  6. Return `null` if no letter or digit remains; otherwise upper-case the first character.
  If step 2, 3 or 4 does not allow the removal, only step 6 applies.
- Known limitation: a title that itself opens the sentence with a request verb loses it
  (`Criar conta no banco amanhã às 10` gives `Conta no banco`). The title is shown before the `s` confirmation.

### 4.15 Other user modules (asserted and specified)
- `src/login-google.ts` (CLI, not tested): checks `credentials.json` first (`carregarCredenciais`), then prints the `ssh -N -L <port>:127.0.0.1:<port> <user>@<vm-ip>` instructions and calls `executarLogin(config.googleOauthPort)`, which prints the authorization URL once it is listening.
- `src/agenda.ts`: `extrairEvento(frase)` (Evento from schemas, `calendario(new Date(), config.timezone)`, `titulo` passed through `limparTitulo(titulo, frase)`, `data` replaced by `proximoDiaCitado` when it is not `null`); `criarEvento(titulo, inicio, fim): Promise<string | null | undefined>` using `calendar` from `@googleapis/calendar` with `auth: await carregarCliente()`, pre-set id (`randomUUID` without dashes), `timeZone: config.timezone`; maps `invalid_grant` to `Google authorization expired or revoked (invalid_grant). Delete token.json and run: npm run auth:google` (with `{ cause }`). No interactive login inside the chat.
  Asserted (integration; temporary working directory with fake credentials, `OAuth2Client.prototype.request` mocked, no network): `criarEvento` returns the `htmlLink`; one `POST https://www.googleapis.com/calendar/v3/calendars/primary/events` whose body is `{ id, summary, start: { dateTime, timeZone }, end: { dateTime, timeZone } }` with `id` matching `/^[0-9a-f]{32}$/` and different on each call; the client carries the token from `token.json`; `invalid_grant` (in `response.data.error` or in the message) → the re-login message with the original error as `cause`; any other error is rethrown unchanged; missing `token.json` → `Google token not found…` and no request.
- `src/voz.ts`: `ouvir(terminal)` as guide but paths from `config.whisperBin`/`config.whisperModel`; missing → `Set WHISPER_BIN and WHISPER_MODEL in .env (run scripts/install-whisper.sh)`. Asserted only the missing-configuration message (through `main`'s `/voz`); recording and transcription are not tested.
- `src/main.ts`: guide's loop; when stdin is a terminal, input typed without Enter is discarded before each confirmation; imports `calcularFim` from `./datas.js`; logs `[intent] ...` and `Error: ...`; Portuguese UI kept (`Confirma? (s/N)`, `Salvo.`, `Descartado.`, `Não entendi. Pode reformular?`, etc.).
  Commands (`lerPedidoApagar`) are checked before `classificar`, so `/voz` transcripts are covered. An invalid request logs `[command] apagar: no single valid id` and prints `Para apagar, diga o número de uma anotação por vez, por exemplo: apagar #12. Os números aparecem quando você lista um período.`. A valid one logs `[command] apagar #<id>`; an unknown id prints `Não encontrei a anotação #<id>.` without prompting; otherwise the note is shown and `Apagar a anotação #<id>? (s/N)` is asked. Results: `Apagada.`; `Não encontrei a anotação #<id>; nada foi apagado.` (row gone between showing and `s`); `Nada foi apagado.` (declined, end of input or Ctrl+C at the prompt). Ctrl+C notice during the deletion: `Apagando a anotação confirmada antes de sair… (Ctrl+C de novo encerra sem cancelar: a anotação pode ser apagada mesmo assim; liste o período para conferir)`.
  Asserted (integration; `main.ts` as a child process with redirected stdin, fake Ollama, test database, in a folder with no Google files): `anotar` + `s` saves one row with `texto_original` = the phrase (stderr has `[intent] anotar`), `n`, a bare Enter and end of input at `Confirma? (s/N) ` print `Descartado.` and save nothing; an answer typed ahead with redirected input is not taken as the confirmation; a request in progress finishes when input ends; `agendar` shows the table (title, start, end, time zone) and only after `s` calls `criarEvento` (which fails with `Error: credentials.json not found…` and no `Criado:`), `n` never touches Google, a missing time prints `Faltou informação. Repita o pedido completo: o quê, dia e hora.`; `apagar #<id>` with `s` deletes only that note without calling the model, `n` or end of input prints `Nada foi apagado.`, a row removed before `s` prints `Não encontrei a anotação #<id>; nada foi apagado.`, an unknown id prints `Não encontrei a anotação #<id>.` without a prompt, an invalid request prints the help text; a model error prints `Error: …` and the prompt returns; `desconhecida` prints `Não entendi. Pode reformular?`; `/voz` without configuration prints the `Set WHISPER_BIN…` error; `sair` exits 0.
  Not tested: terminal (TTY) behaviour (Ctrl+C and Ctrl+D cancelling, the side-effect notice, discarding type-ahead), `voz` recording, `login-google`.
- `eval/run.ts`: validates `eval/casos.json` (`{ frase, esperado }[]`, `esperado` one of the five intents; otherwise stderr `Invalid eval/casos.json: …` and exit 1); runs the cases in order with `classificar`; English output `FAILED "<frase>": expected <x>, got <y>` per miss, then `<n>/<m> correct`; a failing call prints `Error classifying "<frase>": <reason>` on stderr and counts as `ERROR`; exit 1 on any miss.
  Asserted (integration, fake Ollama): the exact stdout and exit code 1 with one `ERROR` and one wrong intent, and `<m>/<m> correct` with exit 0 when all match.
  Specified (not tested): the `Invalid eval/casos.json: …` validation path (exit 1, no model call).

### 4.16 Language rule
English: thrown errors, `console.error` diagnostics, output of dev tools (ingest, eval, auth CLI, scripts).
Portuguese: chat UI text, LLM prompts (incl. the JSON-correction message), schema/DB enum values, eval phrases, user-facing return strings in `consultas.ts`, command words in `comandos.ts`. Inline comments may be Portuguese.
