import { gerarJson } from "./llm.js";
import { Intencao } from "./schemas.js";

const SISTEMA = `Você classifica a frase do usuário de um assistente pessoal.
- anotar: relata algo que ele fez, está fazendo ou quer registrar.
- listar_periodo: pede o que fez em uma data ou período.
- perguntar: faz uma pergunta sobre um assunto das anotações ou documentos.
- agendar: pede para marcar um compromisso.
- desconhecida: qualquer outra coisa, ou se houver dúvida.`;

export async function classificar(frase: string) {
  return (await gerarJson(Intencao, SISTEMA, frase)).intencao;
}
