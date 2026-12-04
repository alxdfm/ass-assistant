import { z } from "zod";
import { config } from "./config.js";

type Mensagem = { role: "system" | "user" | "assistant"; content: string };

const cancelamento = new AbortController();

/** O fetch só diz "fetch failed": o motivo (ECONNREFUSED etc.) vem em cause. */
function motivoDaFalha(erro: unknown): string {
  if (!(erro instanceof Error)) return String(erro);
  const causa = erro.cause as { code?: string; message?: string } | undefined;
  const detalhe = causa?.code ?? causa?.message;
  return detalhe ? `${erro.message} (${detalhe})` : erro.message;
}

/** Aborta as chamadas ao modelo em andamento e recusa as próximas (usado ao encerrar o chat). */
export function cancelarChamadas(): void {
  cancelamento.abort();
}

async function ollama<T>(rota: string, corpo: unknown): Promise<T> {
  const url = `${config.ollamaUrl}${rota}`;
  let resposta: Response;
  let texto: string;
  // O try cobre também a leitura do corpo: o timeout pode estourar depois dos headers
  try {
    resposta = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(corpo),
      signal: AbortSignal.any([AbortSignal.timeout(config.llmTimeoutMs), cancelamento.signal]),
    });
    texto = await resposta.text();
  } catch (erro) {
    // Cancelamento sobe como AbortError, para o chat sair sem mensagem de erro
    if (cancelamento.signal.aborted) throw cancelamento.signal.reason;
    if (erro instanceof Error && (erro.name === "TimeoutError" || erro.name === "AbortError")) {
      throw new Error(`Ollama request to ${rota} timed out after ${config.llmTimeoutMs} ms`, { cause: erro });
    }
    throw new Error(`Ollama request to ${url} failed: ${motivoDaFalha(erro)}`, { cause: erro });
  }
  if (!resposta.ok) {
    throw new Error(`Ollama request to ${rota} failed with HTTP ${resposta.status}: ${texto.slice(0, 500)}`);
  }
  return JSON.parse(texto) as T;
}

async function chat(mensagens: Mensagem[], format?: unknown): Promise<string> {
  const inicio = Date.now();
  const r = await ollama<{
    message: { content: string };
    prompt_eval_count?: number;
    eval_count?: number;
  }>("/api/chat", {
    model: config.chatModel,
    messages: mensagens,
    format,
    stream: false,
    think: false,
    options: { temperature: 0, num_ctx: 8192 },
  });
  console.error(`[llm] ${Date.now() - inicio}ms prompt_tokens=${r.prompt_eval_count} output_tokens=${r.eval_count}`);
  return r.message.content;
}

export function gerarTexto(sistema: string, usuario: string): Promise<string> {
  return chat([
    { role: "system", content: sistema },
    { role: "user", content: usuario },
  ]);
}

/** Motivo em uma linha, para o erro final (o modelo recebe o erro completo na correção). */
function resumirErro(erro: unknown): string {
  if (erro instanceof SyntaxError) return "response is not parseable JSON";
  const texto =
    erro instanceof z.ZodError
      ? erro.issues.map((i) => `${i.path.join(".") || "(root)"}: ${i.message}`).join("; ")
      : String(erro instanceof Error ? erro.message : erro);
  return texto.length > 200 ? `${texto.slice(0, 200)}...` : texto;
}

/** Pede JSON, valida com Zod e tenta de novo (poucas vezes) se vier errado. */
export async function gerarJson<T extends z.ZodType>(
  schema: T,
  sistema: string,
  usuario: string,
  tentativas = 2,
): Promise<z.infer<T>> {
  const jsonSchema = z.toJSONSchema(schema);
  const mensagens: Mensagem[] = [
    {
      role: "system",
      content: `${sistema}\nResponda somente com JSON neste schema:\n${JSON.stringify(jsonSchema)}`,
    },
    { role: "user", content: usuario },
  ];

  let ultimoErro: unknown;
  for (let i = 0; i < tentativas; i++) {
    const texto = await chat(mensagens, jsonSchema);
    try {
      return schema.parse(JSON.parse(texto));
    } catch (erro) {
      ultimoErro = erro;
      const detalhe = erro instanceof Error ? erro.message : String(erro);
      mensagens.push(
        { role: "assistant", content: texto },
        { role: "user", content: `JSON inválido: ${detalhe}. Corrija.` },
      );
    }
  }
  throw new Error(`Model did not return valid JSON after ${tentativas} attempts: ${resumirErro(ultimoErro)}`, {
    cause: ultimoErro,
  });
}

export async function embed(textos: string[]): Promise<number[][]> {
  const r = await ollama<{ embeddings: number[][] }>("/api/embed", {
    model: config.embedModel,
    input: textos,
    options: { num_gpu: 0 }, // roda o embedding na CPU e poupa VRAM
  });
  if (r.embeddings.length !== textos.length) {
    throw new Error(`Ollama returned ${r.embeddings.length} embeddings for ${textos.length} inputs`);
  }
  return r.embeddings;
}
