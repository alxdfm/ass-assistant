import { readFile } from "node:fs/promises";
import { z } from "zod";
import { classificar } from "../src/intencao.js";
import { Intencao } from "../src/schemas.js";

// Avalia só a intenção, com o modelo real. Não importa db: não há pool para fechar.
const Casos = z.array(z.object({ frase: z.string().min(1), esperado: Intencao.shape.intencao })).min(1);

let casos: z.infer<typeof Casos> | undefined;
try {
  const texto = await readFile(new URL("./casos.json", import.meta.url), "utf8");
  const lido = Casos.safeParse(JSON.parse(texto));
  if (!lido.success) {
    console.error(`Invalid eval/casos.json: ${z.prettifyError(lido.error)}`);
    process.exitCode = 1;
  } else casos = lido.data;
} catch (erro) {
  console.error(`Invalid eval/casos.json: ${erro instanceof Error ? erro.message : String(erro)}`);
  process.exitCode = 1;
}

if (casos) {
  let acertos = 0;
  for (const { frase, esperado } of casos) {
    let obtido: string;
    try {
      obtido = await classificar(frase);
    } catch (erro) {
      console.error(`Error classifying "${frase}": ${erro instanceof Error ? erro.message : String(erro)}`);
      obtido = "ERROR";
    }
    if (obtido === esperado) acertos++;
    else console.log(`FAILED "${frase}": expected ${esperado}, got ${obtido}`);
  }
  console.log(`${acertos}/${casos.length} correct`);
  if (acertos < casos.length) process.exitCode = 1;
}
