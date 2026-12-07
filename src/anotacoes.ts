import { config } from "./config.js";
import { calendario } from "./datas.js";
import { emTransacao, pool, vetor } from "./db.js";
import { embed, gerarJson } from "./llm.js";
import { Extracao } from "./schemas.js";
import type { Anotacao } from "./schemas.js";

export function extrair(frase: string) {
  return gerarJson(
    Extracao,
    `Transforme o relato em anotações. Crie uma anotação para cada assunto ou empresa.
Não invente nada: se a empresa ou a tarefa não foi dita, use null.
Se nenhuma data foi dita, use a de hoje.
Calendário:
${calendario(new Date(), config.timezone)}`,
    frase,
  );
}

export async function salvar(anotacoes: Anotacao[], original: string): Promise<void> {
  // 1) Gera todos os embeddings antes de abrir a transação (parte lenta).
  const textos = anotacoes.map((a) => [a.empresa, a.tarefa, a.resumo].filter(Boolean).join(" | "));
  const vetores = await embed(textos);

  // 2) Grava tudo ou nada.
  await emTransacao(async (cliente) => {
    for (const [i, a] of anotacoes.entries()) {
      await cliente.query(
        `INSERT INTO anotacoes
           (data, empresa, tarefa, status, resumo, texto_original, embedding, modelo_embedding)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8)`,
        [a.data, a.empresa, a.tarefa, a.status, a.resumo, original, vetor(vetores[i]!), config.embedModel],
      );
    }
  });
}

export type AnotacaoSalva = Anotacao & { id: string }; // o pg devolve bigint como texto

export async function obter(id: number): Promise<AnotacaoSalva | null> {
  const { rows } = await pool.query<AnotacaoSalva>(
    "SELECT id, data, empresa, tarefa, status, resumo FROM anotacoes WHERE id = $1",
    [id],
  );
  return rows[0] ?? null;
}

export async function apagar(id: number): Promise<boolean> {
  const { rowCount } = await pool.query("DELETE FROM anotacoes WHERE id = $1", [id]);
  return (rowCount ?? 0) > 0;
}
