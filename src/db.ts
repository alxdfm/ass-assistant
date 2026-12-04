import pg from "pg";
import { config } from "./config.js";

// Devolve colunas DATE como texto (AAAA-MM-DD), sem conversão de fuso.
pg.types.setTypeParser(pg.types.builtins.DATE, (v) => v);

export const pool = new pg.Pool({ connectionString: config.databaseUrl });

export const vetor = (v: number[]) => JSON.stringify(v);

/** Roda o trabalho em uma transação: grava tudo ou nada. */
export async function emTransacao<T>(trabalho: (cliente: pg.PoolClient) => Promise<T>): Promise<T> {
  const cliente = await pool.connect();
  try {
    await cliente.query("BEGIN");
    const resultado = await trabalho(cliente);
    await cliente.query("COMMIT");
    return resultado;
  } catch (erro) {
    await cliente.query("ROLLBACK");
    throw erro;
  } finally {
    cliente.release();
  }
}
