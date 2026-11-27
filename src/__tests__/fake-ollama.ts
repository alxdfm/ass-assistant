import { createServer, type IncomingMessage } from "node:http";
import type { AddressInfo } from "node:net";

const DIMENSOES = 1024;

/** Hash FNV-1a de 32 bits. */
function fnv1a(texto: string): number {
  let h = 0x811c9dc5;
  for (const byte of Buffer.from(texto, "utf8")) {
    h ^= byte;
    h = Math.imul(h, 0x01000193) >>> 0;
  }
  return h >>> 0;
}

/**
 * Embedding falso e determinístico: bag-of-words hasheado em 1024 dimensões,
 * normalizado (L2). Sem palavras vira o vetor unitário do índice 0, porque a
 * distância de cosseno do pgvector com vetor zero é NaN.
 */
export function vetorFalso(texto: string): number[] {
  const vetor = new Array<number>(DIMENSOES).fill(0);
  const tokens = texto
    .toLowerCase()
    .split(/[^\p{L}\p{N}]+/u)
    .filter(Boolean);
  if (tokens.length === 0) {
    vetor[0] = 1;
    return vetor;
  }
  for (const token of tokens) {
    const i = fnv1a(token) % DIMENSOES;
    vetor[i] = (vetor[i] ?? 0) + 1;
  }
  const norma = Math.sqrt(vetor.reduce((soma, v) => soma + v * v, 0));
  return vetor.map((v) => v / norma);
}

export type ChamadaFake = { rota: string; corpo: any };

export type FakeOllama = {
  url: string;
  filaChat: string[];
  chamadas: ChamadaFake[];
  /** A próxima requisição responde este erro, uma única vez. */
  forcarErro(status: number, corpo: string): void;
  /** /api/embed devolve n vetores em vez de input.length (undefined desliga). */
  forcarContagemEmbeddings(n: number | undefined): void;
  /** A próxima requisição só responde depois de ms milissegundos, uma única vez. */
  atrasarProximaResposta(ms: number): void;
  resetar(): void;
  fechar(): Promise<void>;
};

async function lerCorpo(req: IncomingMessage): Promise<string> {
  const partes: Buffer[] = [];
  for await (const parte of req) partes.push(parte as Buffer);
  return Buffer.concat(partes).toString("utf8");
}

export async function iniciarFakeOllama(): Promise<FakeOllama> {
  let erroForcado: { status: number; corpo: string } | undefined;
  let contagemForcada: number | undefined;
  let atrasoForcado: number | undefined;

  const fake: FakeOllama = {
    url: "",
    filaChat: [],
    chamadas: [],
    forcarErro(status, corpo) {
      erroForcado = { status, corpo };
    },
    forcarContagemEmbeddings(n) {
      contagemForcada = n;
    },
    atrasarProximaResposta(ms) {
      atrasoForcado = ms;
    },
    resetar() {
      fake.filaChat.length = 0;
      fake.chamadas.length = 0;
      erroForcado = undefined;
      contagemForcada = undefined;
      atrasoForcado = undefined;
    },
    fechar: () => Promise.resolve(),
  };

  const servidor = createServer(async (req, res) => {
    const rota = (req.url ?? "").split("?")[0] ?? "";
    const texto = await lerCorpo(req);
    let corpo: any = undefined;
    try {
      corpo = texto ? JSON.parse(texto) : undefined;
    } catch {
      corpo = texto;
    }
    fake.chamadas.push({ rota, corpo });

    // O atraso vale só para esta requisição; o conteúdo já foi decidido antes de esperar
    const atraso = atrasoForcado;
    atrasoForcado = undefined;

    const responder = async (status: number, conteudo: string) => {
      if (atraso) await new Promise<void>((resolve) => setTimeout(resolve, atraso).unref());
      res.writeHead(status, { "Content-Type": "application/json" });
      res.end(conteudo);
    };

    if (erroForcado) {
      const { status, corpo: resposta } = erroForcado;
      erroForcado = undefined;
      await responder(status, resposta);
      return;
    }

    if (req.method === "POST" && rota === "/api/embed") {
      const entrada: string[] = Array.isArray(corpo?.input) ? corpo.input : [];
      const quantidade = contagemForcada ?? entrada.length;
      const embeddings = Array.from({ length: quantidade }, (_, i) => vetorFalso(entrada[i] ?? ""));
      await responder(200, JSON.stringify({ embeddings }));
      return;
    }

    if (req.method === "POST" && rota === "/api/chat") {
      const content = fake.filaChat.shift();
      if (content === undefined) {
        await responder(500, JSON.stringify({ error: "fake queue empty" }));
        return;
      }
      await responder(
        200,
        JSON.stringify({
          message: { role: "assistant", content },
          prompt_eval_count: 1,
          eval_count: 1,
        }),
      );
      return;
    }

    await responder(404, JSON.stringify({ error: "not found" }));
  });

  await new Promise<void>((resolve, reject) => {
    servidor.once("error", reject);
    servidor.listen(0, "127.0.0.1", resolve);
  });
  const { port } = servidor.address() as AddressInfo;
  fake.url = `http://127.0.0.1:${port}`;
  fake.fechar = () =>
    new Promise<void>((resolve, reject) => {
      servidor.closeAllConnections();
      servidor.close((erro) => (erro ? reject(erro) : resolve()));
    });
  return fake;
}
