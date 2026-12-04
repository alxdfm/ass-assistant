import { carregarCredenciais, executarLogin } from "./autorizacao.js";
import { config } from "./config.js";

const porta = config.googleOauthPort;

try {
  // Falha cedo: sem credentials.json válido, não adianta pedir o túnel
  await carregarCredenciais();
  console.log(`First, in a terminal on the host, open the tunnel (keep it running):

  ssh -N -L ${porta}:127.0.0.1:${porta} <user>@<vm-ip>
`);
  await executarLogin(porta);
} catch (erro) {
  console.error(`Google login failed: ${erro instanceof Error ? erro.message : String(erro)}`);
  process.exitCode = 1;
}
