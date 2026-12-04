import { readdir, readFile } from "node:fs/promises";
import { join } from "node:path";
import { dividir } from "./chunk.js";
import { config } from "./config.js";
import { emTransacao, pool, vetor } from "./db.js";
import { embed } from "./llm.js";

// Trechos por requisição: cada lote tem o seu próprio LLM_TIMEOUT_MS
const LOTE = 16;

class PastaNaoEncontrada extends Error {}

/** Arquivos *.md da pasta (sem subpastas), em ordem de nome. */
async function listarMarkdown(pasta: string): Promise<string[]> {
  try {
    const entradas = await readdir(pasta, { withFileTypes: true });
    const nomes: string[] = [];
    for (const entrada of entradas.filter((e) => e.name.endsWith(".md"))) {
      // Links simbólicos não são seguidos: poderiam trazer arquivos de fora da pasta
      if (entrada.isFile()) nomes.push(entrada.name);
      else console.error(`Skipped ${entrada.name}: not a regular file`);
    }
    return nomes.sort();
  } catch (erro) {
    const codigo = (erro as NodeJS.ErrnoException).code;
    if (codigo === "ENOENT" || codigo === "ENOTDIR") {
      throw new PastaNaoEncontrada(`Folder not found: ${pasta}`, { cause: erro });
    }
    throw erro;
  }
}

async function ingerir(pasta: string, nome: string): Promise<void> {
  const trechos = dividir(await readFile(join(pasta, nome), "utf8"));
  // Todos os embeddings antes da transação (parte lenta), em lotes sequenciais
  const vetores: number[][] = [];
  for (let i = 0; i < trechos.length; i += LOTE) {
    vetores.push(...(await embed(trechos.slice(i, i + LOTE))));
  }

  // Apaga e insere na mesma transação: rodar de novo não duplica.
  // Arquivo esvaziado: só apaga os trechos antigos.
  await emTransacao(async (cliente) => {
    await cliente.query("DELETE FROM trechos WHERE origem = $1", [nome]);
    for (const [i, conteudo] of trechos.entries()) {
      await cliente.query(
        "INSERT INTO trechos (origem, conteudo, embedding, modelo_embedding) VALUES ($1,$2,$3,$4)",
        [nome, conteudo, vetor(vetores[i]!), config.embedModel],
      );
    }
  });
  console.log(`${nome}: ${trechos.length} chunks`);
}

const pasta = process.argv[2] ?? "knowledge";

try {
  for (const nome of await listarMarkdown(pasta)) {
    await ingerir(pasta, nome);
  }
} catch (erro) {
  const mensagem = erro instanceof Error ? erro.message : String(erro);
  console.error(erro instanceof PastaNaoEncontrada ? mensagem : `Ingest failed: ${mensagem}`);
  process.exitCode = 1;
} finally {
  await pool.end();
}
