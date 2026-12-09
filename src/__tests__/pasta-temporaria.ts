import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";

// Helper compartilhado (não é teste: fora dos globs unit/integration, mas passa no `tsc`).
// Código de Google só roda numa pasta temporária com credenciais FALSAS: a raiz do repositório
// guarda o credentials.json/token.json reais.
const RAIZ_DO_REPO = fileURLToPath(new URL("../../", import.meta.url)).replace(/\/$/, "");

export async function emPasta<T>(pasta: string, trabalho: () => Promise<T>): Promise<T> {
  const antes = process.cwd();
  process.chdir(pasta);
  try {
    assert.notEqual(process.cwd(), RAIZ_DO_REPO, "must never run Google code from the repo root");
    return await trabalho();
  } finally {
    process.chdir(antes);
  }
}

export const CREDENCIAIS_FALSAS = {
  installed: { client_id: "fake-id.apps.googleusercontent.com", client_secret: "fake-secret" },
};

export const TOKEN_FALSO = { access_token: "fake-access", refresh_token: "fake-refresh", expiry_date: 4102444800000 };
