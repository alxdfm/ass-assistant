# 0002 - Knowledge folder

## Context

The original guide ingested `docs/`. Here `docs/` is project documentation, while the RAG
input may be private.

## Options

1. Ingest `docs/`.
2. Use a dedicated gitignored folder.

## Decision

RAG input lives in `knowledge/`, gitignored except `knowledge/.gitkeep`. `npm run ingest`
defaults to it. No README inside it (it would be ingested).

## Consequences

- Private material cannot be committed by accident.
- `ingest` is non-recursive and reads only `*.md`.

## Status

Accepted

## Date

2026-11-26
