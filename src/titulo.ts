// Limpa o título de evento extraído pelo modelo, que às vezes repete o pedido ("Marca teste").

const VERBO =
  "marca|marque|marcar|agenda|agende|agendar|cria|crie|criar|coloca|coloque|colocar|adiciona|adicione|adicionar";

// Pontuação opcional e depois espaço ou fim: "Marcação" e "Marca-passo" não são o verbo
const SEP = "(?:\\s*[,.:;!?…–—-]+)?(?:\\s+|$)";

const VERBO_DA_FRASE = new RegExp(`^(?:${VERBO})(?=$|[\\s,.:;!?…])`, "iu");
// "Marca d’água", "Agenda de vacinação": o verbo é um substantivo
const COMPLEMENTO = /^(?:(?:de|da|do|das|dos)(?![\p{L}\p{N}])|d['’])/iu;

// Só sai do título o verbo que o usuário usou para abrir o pedido
function semPedido(titulo: string, frase: string): string {
  const verbo = VERBO_DA_FRASE.exec(frase)?.[0];
  if (!verbo) return titulo;

  const abertura = new RegExp(`^${verbo}${SEP}`, "iu").exec(titulo);
  if (!abertura) return titulo;

  const resto = titulo.slice(abertura[0].length);
  if (COMPLEMENTO.test(resto)) return titulo;

  const opcionais = new RegExp(
    `^(?:na\\s+(?:minha\\s+)?agenda${SEP})?(?:uma?${SEP})?(?:(?:evento|compromisso)\\s+(?:de|para)${SEP})?`,
    "iu",
  );
  return resto.replace(opcionais, "");
}

/** `frase` é o pedido original do usuário. `null` = sem título aproveitável. */
export function limparTitulo(titulo: string | null, frase: string): string | null {
  if (titulo === null) return null;
  const resto = semPedido(titulo.normalize("NFC").trim(), frase.normalize("NFC").trim());
  if (!/[\p{L}\p{N}]/u.test(resto)) return null;
  return resto.charAt(0).toUpperCase() + resto.slice(1);
}
