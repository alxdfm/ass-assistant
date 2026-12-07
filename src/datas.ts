/** Data de hoje (AAAA-MM-DD) no fuso informado, não em UTC. */
export function hoje(agora: Date, fuso: string): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: fuso }).format(agora);
}

/** Um calendário pronto: o modelo consulta em vez de fazer conta. */
export function calendario(agora: Date, fuso: string): string {
  const base = new Date(`${hoje(agora, fuso)}T12:00:00Z`);
  const linhas: string[] = [];
  for (let delta = -7; delta <= 7; delta++) {
    const dia = new Date(base.getTime() + delta * 86_400_000);
    const semana = new Intl.DateTimeFormat("pt-BR", { weekday: "long", timeZone: "UTC" }).format(dia);
    const rotulo = delta === 0 ? " (hoje)" : delta === 1 ? " (amanhã)" : delta === -1 ? " (ontem)" : "";
    linhas.push(`${dia.toISOString().slice(0, 10)} ${semana}${rotulo}`);
  }
  return linhas.join("\n");
}

const DIAS = ["domingo", "segunda", "terca", "quarta", "quinta", "sexta", "sabado"];
// O dia só conta se o que vem depois mostra que é data: "segunda via" e "quarta parcela" ficam de fora
const DIA_CITADO = new RegExp(
  `(?<![\\p{L}\\p{N}])(${DIAS.join("|")})(?:[- ]feira)?(?=$|\\s*[,.;!?]| (?:que vem|as|a tarde|a noite|pela manha|pela tarde|de manha|de tarde|de noite|ao meio[- ]dia|meio[- ]dia|das \\d{1,2}(?:h(?:\\d{2})?|:\\d{2})?|\\d{1,2}(?:h(?:\\d{2})?|:\\d{2}| horas?))(?![\\p{L}\\p{N}]))`,
  "gu",
);
const QUALQUER_DIA = new RegExp(`(?<![\\p{L}\\p{N}])(?:${DIAS.join("|")})(?![\\p{L}\\p{N}])`, "gu");
// "hoje", "amanhã" ou uma data dita valem mais que o dia da semana ("amanhã, a retro da sexta")
const OUTRA_DATA =
  /(?<![\p{L}\p{N}])(?:hoje(?![\p{L}\p{N}])|amanha(?![\p{L}\p{N}])|daqui |(?:semana|mes) que vem|(?:proxim[ao]|outr[ao]) (?:semana|mes)|dia (?:\d|primeiro)|\d{1,2}\/\d{1,2}|(?:\d{1,2}º?|primeiro) (?:de )?(?:janeiro|fevereiro|marco|abril|maio|junho|julho|agosto|setembro|outubro|novembro|dezembro))/u;

/**
 * Próxima data (depois de hoje) do dia da semana citado na frase. O modelo erra essa conta.
 * Devolve null sem um único dia citado, ou se a frase já traz outra indicação de data.
 */
export function proximoDiaCitado(frase: string, agora: Date, fuso: string): string | null {
  const texto = frase.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase().replace(/\s+/g, " ").trim();
  // Dois dias na frase ("de quarta para quinta") são ambíguos: quem decide é o modelo
  if (OUTRA_DATA.test(texto) || new Set(texto.match(QUALQUER_DIA)).size !== 1) return null;
  const [citado] = texto.matchAll(DIA_CITADO);
  if (!citado) return null;
  const alvo = DIAS.indexOf(citado[1]!);
  const base = new Date(`${hoje(agora, fuso)}T12:00:00Z`);
  const faltam = (alvo - base.getUTCDay() + 7) % 7 || 7;
  return new Date(base.getTime() + faltam * 86_400_000).toISOString().slice(0, 10);
}

/** Soma minutos a um horário "de parede", sem converter fuso. */
export function calcularFim(inicio: string, minutos: number): string {
  return new Date(new Date(`${inicio}Z`).getTime() + minutos * 60_000).toISOString().slice(0, 19);
}
