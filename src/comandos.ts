// Comandos do chat lidos pelo código, antes da classificação: o modelo nunca é chamado aqui.

export type PedidoApagar = { tipo: "apagar"; id: number } | { tipo: "invalido" };

// Formas no passado ficam de fora de propósito: "apaguei os logs" é um relato
const VERBO = "apagar|apaga|apague|excluir|exclui|exclua|remover|remove|remova|deletar|deleta|delete";

const EXATO = new RegExp(
  `^\\/?(?:${VERBO}) (?:a )?(?:(?:anota[çc][ãa]o|nota) )?(?:(?:n[º°]|n[úu]mero) ?)?#?(\\d{1,15})$`,
);
const SO_O_VERBO = new RegExp(`^\\/?(?:${VERBO})$`);
// O verbo precisa terminar ali: "deletei" e "removeu" não são o comando
const COMECA_COM_VERBO = new RegExp(`^\\/?(?:${VERBO})(?![\\p{L}\\p{N}])`, "u");
// "número" só como palavra inteira: "remover números duplicados" é outra coisa
const MIRA_UM_NUMERO = new RegExp(`^\\/?(?:${VERBO}) (?:as? )?(?:notas? )?(?:#|n[º°]|n[úu]mero(?!\\p{L})|\\d)`, "u");
// "exclui" também é passado digitado sem acento (excluí): "exclui 12 usuários de teste" é um relato
const RELATO_COM_EXCLUI = /^\/?exclui (?:as? )?\d.*\p{L}/u;
const CITA_ANOTACAO = /anota[çc]/;

/** `null` = não é um pedido para apagar; "invalido" = é, mas sem um único número válido. */
export function lerPedidoApagar(frase: string): PedidoApagar | null {
  const texto = frase
    .normalize("NFC")
    .toLowerCase()
    .replace(/\s+/g, " ")
    .trim()
    .replace(/[.!?]+$/, "")
    .trimEnd();

  const exato = EXATO.exec(texto);
  if (exato) return { tipo: "apagar", id: Number(exato[1]) };

  const miraUmNumero = MIRA_UM_NUMERO.test(texto) && !RELATO_COM_EXCLUI.test(texto);
  const quase = SO_O_VERBO.test(texto) || (COMECA_COM_VERBO.test(texto) && (miraUmNumero || CITA_ANOTACAO.test(texto)));
  return quase ? { tipo: "invalido" } : null;
}
