# VM setup runbook

> Host side must be set up first ([host-setup](host-setup.md)); it is untested. Everything
> here runs in the VM from the repo root.

## 1. System packages

`bash scripts/setup-system.sh [--with-ffmpeg]` runs `sudo apt-get` (build tools, cmake,
alsa-utils, shellcheck). It checks Node >= 24 and Docker Compose.

## 2. Bootstrap

`bash scripts/bootstrap.sh` creates `.env` (mode 600, generated database password), creates
`knowledge/` and `backups/`, runs `npm ci`, starts the database and checks the tables. It does
not run tests.

`npm ci` prints an `allow-scripts` warning for esbuild's postinstall and a `node-domexception`
deprecation. Both are harmless; `tsx` works. It aborts if `.env` is missing but the
database volume `ass-assistant_dados` exists: restore your `.env` instead.

## 3. Check the proxy

`npm run proxy:check` (`npm run proxy:check -- --quick` for embeddings only; the `--` is required). Expect OK for embed/chat and 403 for
everything else. See [troubleshooting](../troubleshooting.md) on failure.

## 4. Voice

`bash scripts/install-whisper.sh` (env `WHISPER_DIR`, `WHISPER_REF`, `WHISPER_MODEL_NAME`)
builds whisper.cpp and fills `WHISPER_BIN`/`WHISPER_MODEL` in `.env` if empty.
The `small`, `small-q5_1` and `base` models are checked against pinned SHA-256 values; other model
names are not verified (known gap).
`npm run voice:test [seconds]` records and transcribes. A headless VM may record silence.

## 5. Google

[google-calendar](google-calendar.md) (optional).

## 6. Check `src/`

The spec is in [guide-deviations](../guide-deviations.md#spec-contract). Run `npm run verify`.
For DB/LLM changes also run `npm run test:integration` (uses a throwaway database on port 5434
and a fake Ollama).

## 7. Using it

- `npm run ingest [folder]`: put fictitious `.md` files in `knowledge/` first. Emptying a file and
  ingesting again removes its chunks; deleting a file does not: its chunks stay until you run
  `DELETE FROM trechos WHERE origem = '<file name>'` (`npm run db:psql`).
- `npm run eval`: compares the real chat model's intents with `eval/casos.json`; prints `FAILED …` per miss and `<n>/<m> correct`, exits non-zero on any miss.
- `npm run chat`, with this manual script (no sensitive data):
  1. A report mentioning two companies in one sentence: check that two notes are proposed, then confirm with `s`.
  2. `O que eu fiz hoje?`
  3. A question about one of the notes.
  4. A question with no base in your data: it must say it has no base.
  5. Ask to schedule something tomorrow: answer `n` first, then repeat and confirm.
  6. `apagar #<id>` with an id from step 2: answer `n` first (`Nada foi apagado.`), then repeat and
     confirm (`Apagada.`). Use a note you do not need.
  7. `/voz` and speak one of the requests.
  Nothing is saved, deleted or scheduled without your `s`. There is no conversation memory.
  Ctrl+C or Ctrl+D right after an `s` waits for the save, deletion or event to finish; a second Ctrl+C
  quits at once (the note is not saved; the deletion may or may not have happened, list the period to
  check; check the calendar, the event may or may not exist).

## Backup and restore

`npm run db:backup` writes `backups/<db>-YYYYmmdd-HHMMSS.dump` (mode 600). It contains personal
notes: store it encrypted and off the VM; never commit it.
`bash scripts/restore-db.sh backups/<file> --yes` restores (refuses without `--yes`). It validates
the dump with `pg_restore --list`, prints the target database and its row counts, writes a safety
backup of the current contents first, then restores in a single transaction that stops at the first
error (a failed restore leaves the previous data in place). `DB_NAME` accepts letters, digits and `_`.

## Schema changes

`sql/001_init.sql` runs only on an empty volume. For later changes apply `ALTER TABLE` manually.
`docker compose down -v` deletes all notes: never use it on the dev stack. The `.env` password
must match an already initialised volume.
