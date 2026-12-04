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

/** Soma minutos a um horário "de parede", sem converter fuso. */
export function calcularFim(inicio: string, minutos: number): string {
  return new Date(new Date(`${inicio}Z`).getTime() + minutos * 60_000).toISOString().slice(0, 19);
}
