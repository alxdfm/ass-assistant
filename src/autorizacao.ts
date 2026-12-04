import { randomBytes } from "node:crypto";
import { chmod, readFile, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import type { IncomingMessage, Server, ServerResponse } from "node:http";
import { finished } from "node:stream";
import { CodeChallengeMethod, OAuth2Client } from "google-auth-library";
import { z } from "zod";

// Não importa config: quem chama passa a porta.

export const ESCOPOS: readonly string[] = ["https://www.googleapis.com/auth/calendar.events"];
export const CAMINHO_CREDENCIAIS = "credentials.json";
export const CAMINHO_TOKEN = "token.json";

const ESPERA_CALLBACK_MS = 5 * 60_000;

export type Credenciais = { clientId: string; clientSecret: string };

const ArquivoCredenciais = z.object({
  installed: z.object({ client_id: z.string().min(1), client_secret: z.string().min(1) }),
});

export function lerCredenciais(json: unknown): Credenciais {
  const resultado = ArquivoCredenciais.safeParse(json);
  if (!resultado.success) {
    throw new Error(
      "Invalid credentials.json: expected an OAuth client of type Desktop app ({ installed: { client_id, client_secret } })",
    );
  }
  const { client_id, client_secret } = resultado.data.installed;
  return { clientId: client_id, clientSecret: client_secret };
}

const uriDeRetorno = (porta: number) => `http://127.0.0.1:${porta}`;

const criarCliente = (cred: Credenciais, porta: number) =>
  new OAuth2Client({ clientId: cred.clientId, clientSecret: cred.clientSecret, redirectUri: uriDeRetorno(porta) });

export function montarUrlAutorizacao(cred: Credenciais, porta: number, estado: string, desafioPkce: string): string {
  return criarCliente(cred, porta).generateAuthUrl({
    access_type: "offline",
    prompt: "consent",
    scope: [...ESCOPOS],
    state: estado,
    code_challenge: desafioPkce,
    code_challenge_method: CodeChallengeMethod.S256,
  });
}

export function validarCallback(url: URL, estadoEsperado: string): string {
  const erro = url.searchParams.get("error");
  if (erro !== null) throw new Error(`Authorization rejected by Google: ${erro}`);
  if (url.searchParams.get("state") !== estadoEsperado) {
    throw new Error("OAuth state mismatch: the callback does not belong to this login attempt");
  }
  const codigo = url.searchParams.get("code");
  if (!codigo) throw new Error("Google redirected back without authorization code");
  return codigo;
}

/** Lê um arquivo JSON; a mensagem de erro não repete o conteúdo (pode ter segredos). */
async function lerJson(caminho: string, mensagemAusente: string): Promise<unknown> {
  let texto: string;
  try {
    texto = await readFile(caminho, "utf8");
  } catch (erro) {
    if ((erro as NodeJS.ErrnoException).code === "ENOENT") throw new Error(mensagemAusente, { cause: erro });
    throw erro;
  }
  try {
    return JSON.parse(texto) as unknown;
  } catch {
    throw new Error(`${caminho} is not valid JSON`);
  }
}

export async function carregarCredenciais(): Promise<Credenciais> {
  return lerCredenciais(
    await lerJson(CAMINHO_CREDENCIAIS, "credentials.json not found. See docs/runbooks/google-calendar.md"),
  );
}

export async function carregarCliente(): Promise<OAuth2Client> {
  const { clientId, clientSecret } = await carregarCredenciais();
  const token = await lerJson(CAMINHO_TOKEN, "Google token not found. Run: npm run auth:google");
  const cliente = new OAuth2Client({ clientId, clientSecret });
  cliente.setCredentials(token as Parameters<OAuth2Client["setCredentials"]>[0]);
  return cliente;
}

function responder(res: ServerResponse, status: number, texto: string): void {
  res.writeHead(status, { "Content-Type": "text/plain; charset=utf-8", Connection: "close" });
  res.end(`${texto}\n`);
}

/** Só aceita GET / com code, error ou state; devolve undefined para o resto. */
function urlDoCallback(req: IncomingMessage, base: string): URL | undefined {
  const url = URL.parse(req.url ?? "/", base);
  if (!url || req.method !== "GET" || url.pathname !== "/") return undefined;
  return ["code", "error", "state"].some((p) => url.searchParams.has(p)) ? url : undefined;
}

async function escutar(servidor: Server, porta: number): Promise<void> {
  try {
    await new Promise<void>((resolve, reject) => {
      servidor.once("error", reject);
      servidor.listen(porta, "127.0.0.1", () => {
        servidor.off("error", reject);
        resolve();
      });
    });
  } catch (erro) {
    if ((erro as NodeJS.ErrnoException).code === "EADDRINUSE") {
      throw new Error(`Port ${porta} on 127.0.0.1 is already in use. Free it or change GOOGLE_OAUTH_PORT`, {
        cause: erro,
      });
    }
    throw erro;
  }
}

async function salvarToken(cliente: OAuth2Client, codigo: string, verificador: string, porta: number): Promise<void> {
  const { tokens } = await cliente.getToken({ code: codigo, codeVerifier: verificador, redirect_uri: uriDeRetorno(porta) });
  await writeFile(CAMINHO_TOKEN, JSON.stringify(tokens), { mode: 0o600 });
  // mode só vale na criação: um token.json antigo manteria a permissão anterior
  await chmod(CAMINHO_TOKEN, 0o600);
  console.log(`Saved ${CAMINHO_TOKEN} (mode 600).`);
  if (!tokens.refresh_token) {
    console.warn(
      "Warning: Google returned no refresh_token. Revoke the app in your Google account permissions and log in again.",
    );
  }
}

export async function executarLogin(porta: number): Promise<void> {
  const cred = await carregarCredenciais();
  const cliente = criarCliente(cred, porta);
  const estado = randomBytes(16).toString("hex");
  const { codeVerifier, codeChallenge } = await cliente.generateCodeVerifierAsync();
  if (!codeChallenge) throw new Error("Could not generate the PKCE code challenge");

  const servidor = createServer();
  let temporizador: NodeJS.Timeout | undefined;
  try {
    await escutar(servidor, porta);
    const concluido = new Promise<void>((resolve, reject) => {
      temporizador = setTimeout(() => reject(new Error("Timed out waiting for the Google callback")), ESPERA_CALLBACK_MS);
      let recebido = false;
      servidor.on("error", reject);
      servidor.on("request", (req, res) => {
        const url = urlDoCallback(req, uriDeRetorno(porta));
        if (!url || recebido) {
          responder(res, 404, "Not found");
          return;
        }
        recebido = true;
        clearTimeout(temporizador);
        // Só encerra depois que a resposta saiu (o finally derruba as conexões)
        const encerrar = (status: number, texto: string, fim: () => void) => {
          finished(res, () => fim());
          responder(res, status, texto);
        };
        void (async () => {
          try {
            await salvarToken(cliente, validarCallback(url, estado), codeVerifier, porta);
            encerrar(200, "Authorization complete. You can close this tab.", resolve);
          } catch (erro) {
            encerrar(400, "Authorization failed. See the terminal for details.", () => reject(erro));
          }
        })();
      });
    });
    console.log(
      `Open this URL in your browser:\n\n${montarUrlAutorizacao(cred, porta, estado, codeChallenge)}\n\nWaiting for the Google callback...`,
    );
    await concluido;
  } finally {
    clearTimeout(temporizador);
    servidor.close();
    servidor.closeAllConnections();
  }
}
