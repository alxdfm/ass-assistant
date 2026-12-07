# 0005 - Deleting notes by number

## Context

Wrong or unwanted notes could only be removed with SQL. Deletion is destructive and cannot be
undone from the chat, so the model must not decide what is removed. `listarPeriodo` already shows
each note's id.

## Options

1. A new `apagar` intenção: the classifier recognises the request, code takes the id from the text.
2. A command read by code before the classifier: the model is not involved at all.
3. Delete by similarity search ("apagar a anotação sobre o relatório"). Rejected by the user.

## Decision

Option 2. `apagar #<id>` (and close variants) is parsed by `src/comandos.ts` before `classificar`,
one id per request. The note is shown and removed (hard delete) only after an explicit `s`. A
request that looks like a deletion but has no single valid id gets a help message.

## Consequences

- Works with Ollama down.
- Spelled-out numbers ("apagar a anotação doze") are not accepted.
- A phrase starting with a listed verb (the list is in `src/comandos.ts`) skips the classifier only
  when it is the verb alone, the verb is followed (optionally after `a`/`as` and `nota`/`notas`) by
  `#`, `nº`, `número` (as a whole word) or a digit, or it mentions anotação/anotações (accents
  optional). Exception: `exclui` followed by a bare digit and more words is read as a past-tense
  relato, unless the phrase mentions anotação (`exclui 12 anotações antigas` gets the help message).
- Other delete-like phrases (`apagar a nota de ontem`, `apaga o 12`) still reach the classifier.
  Nothing is deleted, and any note or event offered there still needs `Confirma?`.
- A relato that starts like a command (`Remover 2 usuários na Beta`) gets the help message.
- Backups taken earlier keep deleted notes.
- The intent evaluation (`eval/casos.json`) is unchanged.

## Status

Accepted

## Date

2026-12-07
