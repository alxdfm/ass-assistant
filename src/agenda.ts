import { randomUUID } from "node:crypto";
import { calendar } from "@googleapis/calendar";
import { carregarCliente } from "./autorizacao.js";
import { config } from "./config.js";
import { calendario, proximoDiaCitado } from "./datas.js";
import { gerarJson } from "./llm.js";
import { Evento } from "./schemas.js";
import { limparTitulo } from "./titulo.js";

export async function extrairEvento(frase: string) {
  const evento = await gerarJson(
    Evento,
    `Extraia o compromisso. Use null no que não foi dito; não invente horário.
Use hora no formato HH:MM de 24 horas.
Calendário:
${calendario(new Date(), config.timezone)}`,
    frase,
  );
  return {
    ...evento,
    titulo: limparTitulo(evento.titulo, frase),
    data: proximoDiaCitado(frase, new Date(), config.timezone) ?? evento.data,
  };
}

function ehInvalidGrant(erro: unknown): boolean {
  const e = erro as { message?: unknown; response?: { data?: { error?: unknown } } } | null | undefined;
  return String(e?.message).includes("invalid_grant") || e?.response?.data?.error === "invalid_grant";
}

export async function criarEvento(titulo: string, inicio: string, fim: string): Promise<string | null | undefined> {
  const agenda = calendar({ version: "v3", auth: await carregarCliente() });
  // O ID é definido antes do envio: se a biblioteca reenviar o mesmo pedido,
  // o Google recusa o duplicado.
  const id = randomUUID().replaceAll("-", "");
  try {
    const r = await agenda.events.insert({
      calendarId: "primary",
      requestBody: {
        id,
        summary: titulo,
        start: { dateTime: inicio, timeZone: config.timezone },
        end: { dateTime: fim, timeZone: config.timezone },
      },
    });
    return r.data.htmlLink;
  } catch (erro) {
    if (ehInvalidGrant(erro)) {
      throw new Error(
        "Google authorization expired or revoked (invalid_grant). Delete token.json and run: npm run auth:google",
        { cause: erro },
      );
    }
    throw erro;
  }
}
