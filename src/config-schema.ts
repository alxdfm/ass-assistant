import { z } from "zod";

export type Config = {
  databaseUrl: string;
  ollamaUrl: string;
  chatModel: string;
  embedModel: string;
  timezone: string;
  maxDistance: number;
  llmTimeoutMs: number;
  googleOauthPort: number;
  whisperBin?: string;
  whisperModel?: string;
};

const modeloLocal = z
  .string()
  .min(1)
  .refine((v) => !/cloud/i.test(v), "cloud model tags send data off-machine; use a local model");

function fusoValido(fuso: string): boolean {
  try {
    new Intl.DateTimeFormat("en-US", { timeZone: fuso });
    return true;
  } catch {
    return false;
  }
}

const Ambiente = z.object({
  DATABASE_URL: z.url({ protocol: /^postgres(ql)?$/ }),
  OLLAMA_URL: z.url({ protocol: /^https?$/ }).transform((v) => v.replace(/\/+$/, "")),
  CHAT_MODEL: modeloLocal,
  EMBED_MODEL: modeloLocal,
  TIMEZONE: z.string().refine(fusoValido, "unknown IANA time zone"),
  MAX_DISTANCE: z.coerce.number().gt(0).lte(2),
  LLM_TIMEOUT_MS: z.coerce.number().int().positive().default(180_000),
  GOOGLE_OAUTH_PORT: z.coerce.number().int().min(1024).max(65535).default(8085),
  WHISPER_BIN: z.string().optional(),
  WHISPER_MODEL: z.string().optional(),
});

export function parseConfig(env: Record<string, string | undefined>): Config {
  // String vazia conta como não definida (o .env.example deixa chaves em branco)
  const definidas = Object.fromEntries(
    Object.entries(env).map(([chave, valor]) => [chave, valor === "" ? undefined : valor]),
  );
  const resultado = Ambiente.safeParse(definidas);
  if (!resultado.success) {
    throw new Error(
      `Invalid environment configuration (compare .env with .env.example):\n${z.prettifyError(resultado.error)}`,
    );
  }
  const e = resultado.data;
  return {
    databaseUrl: e.DATABASE_URL,
    ollamaUrl: e.OLLAMA_URL,
    chatModel: e.CHAT_MODEL,
    embedModel: e.EMBED_MODEL,
    timezone: e.TIMEZONE,
    maxDistance: e.MAX_DISTANCE,
    llmTimeoutMs: e.LLM_TIMEOUT_MS,
    googleOauthPort: e.GOOGLE_OAUTH_PORT,
    whisperBin: e.WHISPER_BIN,
    whisperModel: e.WHISPER_MODEL,
  };
}
