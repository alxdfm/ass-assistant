/** Divide Markdown por título; seções grandes são divididas por parágrafo. */
export function dividir(markdown: string, maximo = 1500): string[] {
  const trechos: string[] = [];
  for (const secao of markdown.split(/^(?=#{1,3} )/m)) {
    const texto = secao.trim();
    if (!texto) continue;
    if (texto.length <= maximo) {
      trechos.push(texto);
      continue;
    }
    const titulo = texto.startsWith("#") ? texto.split("\n")[0]! : "";
    let atual = "";
    for (const paragrafo of texto.split(/\n\s*\n/)) {
      // atual !== titulo: nunca emitir um trecho só com o título
      if (atual && atual !== titulo && atual.length + paragrafo.length > maximo) {
        trechos.push(atual);
        atual = titulo; // repete o título para não perder o contexto
      }
      atual = atual ? `${atual}\n\n${paragrafo}` : paragrafo;
    }
    if (atual) trechos.push(atual);
  }
  return trechos;
}
