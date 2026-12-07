import { createInterface } from "node:readline/promises";
import { setTimeout as esperar } from "node:timers/promises";
import { criarEvento, extrairEvento } from "./agenda.js";
import { apagar, extrair, obter, salvar } from "./anotacoes.js";
import { lerPedidoApagar } from "./comandos.js";
import type { PedidoApagar } from "./comandos.js";
import { config } from "./config.js";
import { listarPeriodo, perguntar } from "./consultas.js";
import { calcularFim } from "./datas.js";
import { pool } from "./db.js";
import { classificar } from "./intencao.js";
import { cancelarChamadas } from "./llm.js";
import { ouvir } from "./voz.js";

// Com teclado, o readline controla a linha (modo raw) mesmo se a saída for redirecionada
const terminal = createInterface({
  input: process.stdin,
  output: process.stdout,
  terminal: process.stdin.isTTY || undefined,
});
// Sem isto, um EOF deixa a pergunta pendente e o Node sai com código 13 sem fechar o pool
const fechamento = new AbortController();
// Definido só enquanto um efeito já confirmado com "s" está em andamento
let avisoDeEfeito: string | undefined;

terminal.once("close", () => {
  fechamento.abort();
  // Com entrada redirecionada o fim do arquivo chega antes das respostas: o pedido em andamento termina
  if (!process.stdin.isTTY) return;
  // No teclado, fechar (Ctrl+C, Ctrl+D) é desistir e cancela a chamada ao modelo. Exceção: efeito já
  // confirmado vai até o fim (salvar ainda chama o modelo para os embeddings). Com o readline fechado
  // o terminal sai do modo raw, e um segundo Ctrl+C é um SIGINT que encerra na hora.
  // Decide no próximo tick: se o Enter e o Ctrl+C chegam na mesma leitura, o "close" dispara antes de
  // a confirmação ser processada e o aviso ainda não foi definido.
  setImmediate(() => {
    if (avisoDeEfeito) console.log(avisoDeEfeito);
    else cancelarChamadas();
  });
});
const { signal } = fechamento;

const foiCancelado = (erro: unknown) => erro instanceof Error && erro.name === "AbortError";

/** Descarta o que foi digitado sem Enter: senão, um Enter sozinho confirmaria um "s" antigo. */
async function limparLinhaPendente(): Promise<void> {
  if (!process.stdin.isTTY || signal.aborted) return;
  await esperar(50); // deixa o readline consumir o que ainda está no buffer do terminal
  if (signal.aborted) return;
  terminal.write(null, { ctrl: true, name: "e" });
  // ctrl+u redesenha subindo a altura da linha anterior: as linhas em branco protegem a prévia
  process.stdout.write("\n".repeat(terminal.getCursorPos().rows + 1));
  terminal.write(null, { ctrl: true, name: "u" });
}

async function confirmar(pergunta = "Confirma? (s/N) "): Promise<boolean> {
  await limparLinhaPendente();
  try {
    return (await terminal.question(pergunta, { signal })).trim().toLowerCase() === "s";
  } catch (erro) {
    if (foiCancelado(erro)) return false; // sem "s" explícito, nada acontece
    throw erro;
  }
}

async function concluirConfirmado<T>(aviso: string, efeito: () => Promise<T>): Promise<T> {
  avisoDeEfeito = aviso;
  try {
    return await efeito();
  } finally {
    avisoDeEfeito = undefined;
  }
}

async function tratarApagar(pedido: PedidoApagar) {
  if (pedido.tipo === "invalido") {
    console.error("[command] apagar: no single valid id");
    console.log(
      "Para apagar, diga o número de uma anotação por vez, por exemplo: apagar #12. Os números aparecem quando você lista um período.",
    );
    return;
  }
  const { id } = pedido;
  console.error("[command] apagar", `#${id}`);
  const anotacao = await obter(id);
  if (!anotacao) {
    console.log(`Não encontrei a anotação #${id}.`);
    return;
  }
  console.table([anotacao]);
  if (await confirmar(`Apagar a anotação #${id}? (s/N) `)) {
    const apagada = await concluirConfirmado(
      "Apagando a anotação confirmada antes de sair… (Ctrl+C de novo encerra sem cancelar: a anotação pode ser apagada mesmo assim; liste o período para conferir)",
      () => apagar(id),
    );
    console.log(apagada ? "Apagada." : `Não encontrei a anotação #${id}; nada foi apagado.`);
  } else console.log("Nada foi apagado.");
}

async function processar(frase: string) {
  const pedido = lerPedidoApagar(frase);
  if (pedido) return tratarApagar(pedido);
  const intencao = await classificar(frase);
  console.error("[intent]", intencao);
  switch (intencao) {
    case "anotar": {
      const { anotacoes } = await extrair(frase);
      console.table(anotacoes);
      if (await confirmar()) {
        await concluirConfirmado("Salvando a anotação confirmada antes de sair… (Ctrl+C de novo encerra sem salvar)", () =>
          salvar(anotacoes, frase),
        );
        console.log("Salvo.");
      } else console.log("Descartado.");
      break;
    }
    case "listar_periodo":
      console.log(await listarPeriodo(frase));
      break;
    case "perguntar":
      console.log(await perguntar(frase));
      break;
    case "agendar": {
      const e = await extrairEvento(frase);
      if (!e.titulo || !e.data || !e.hora) {
        console.log("Faltou informação. Repita o pedido completo: o quê, dia e hora.");
        break;
      }
      const inicio = `${e.data}T${e.hora}:00`;
      const fim = calcularFim(inicio, e.duracaoMinutos ?? 60);
      console.table({ titulo: e.titulo, inicio, fim, fuso: config.timezone });
      const { titulo } = e;
      if (await confirmar()) {
        const link = await concluirConfirmado(
          "Criando o evento confirmado antes de sair… (Ctrl+C de novo encerra; confira a agenda)",
          () => criarEvento(titulo, inicio, fim),
        );
        console.log("Criado:", link);
      } else console.log("Descartado.");
      break;
    }
    default:
      console.log("Não entendi. Pode reformular?");
  }
}

try {
  console.log('Assistente pronto. Digite "sair" para encerrar.');
  while (true) {
    let frase: string;
    try {
      frase = (await terminal.question("\n> ", { signal })).trim();
    } catch (erro) {
      if (foiCancelado(erro)) break;
      throw erro;
    }
    if (frase === "sair") break;
    if (!frase) continue;
    try {
      if (frase === "/voz") {
        frase = await ouvir(terminal);
        console.log(`Entendi: ${frase}`);
        if (!frase) continue;
      }
      await processar(frase);
    } catch (erro) {
      if (signal.aborted && foiCancelado(erro)) break;
      console.error("Error:", erro instanceof Error ? erro.message : erro);
    }
  }
} finally {
  terminal.close();
  await pool.end();
}
