import { describe, it, before, beforeEach, afterEach } from "node:test";
import type { TestContext } from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { chmod, mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import type { AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { OAuth2Client } from "google-auth-library";
import { CREDENCIAIS_FALSAS, emPasta } from "./pasta-temporaria.js";

// Cada suite carrega o seu módulo com import dinâmico em before():
// um módulo ainda não escrito derruba só a própria suite.

// ---------------------------------------------------------------- parseConfig

describe("parseConfig (src/config-schema.ts)", () => {
  let m: typeof import("../config-schema.js");
  before(async () => {
    m = await import("../config-schema.js");
  });

  const base = (): Record<string, string | undefined> => ({
    DATABASE_URL: "postgres://assistente:x@127.0.0.1:5433/assistente",
    OLLAMA_URL: "http://192.168.122.1:11434/",
    CHAT_MODEL: "qwen3.5:4b",
    EMBED_MODEL: "bge-m3",
    TIMEZONE: "America/Sao_Paulo",
    MAX_DISTANCE: "0.55",
    PATH: "/usr/bin",
  });

  const rejects = (env: Record<string, string | undefined>, key: string, extra?: RegExp) => {
    assert.throws(
      () => m.parseConfig(env),
      (erro: unknown) => {
        assert.ok(erro instanceof Error, "expected an Error instance");
        assert.match(erro.message, /^Invalid environment configuration/);
        assert.ok(erro.message.includes(key), `message should mention ${key}: ${erro.message}`);
        if (extra) assert.match(erro.message, extra);
        return true;
      },
    );
  };

  it("maps env keys to camelCase fields and applies defaults", () => {
    const c = m.parseConfig(base());
    assert.equal(c.databaseUrl, "postgres://assistente:x@127.0.0.1:5433/assistente");
    assert.equal(c.ollamaUrl, "http://192.168.122.1:11434");
    assert.equal(c.chatModel, "qwen3.5:4b");
    assert.equal(c.embedModel, "bge-m3");
    assert.equal(c.timezone, "America/Sao_Paulo");
    assert.equal(c.maxDistance, 0.55);
    assert.equal(c.llmTimeoutMs, 180000);
    assert.equal(c.googleOauthPort, 8085);
    assert.equal(c.whisperBin, undefined);
    assert.equal(c.whisperModel, undefined);
  });

  it("strips every trailing slash from OLLAMA_URL", () => {
    const c = m.parseConfig({ ...base(), OLLAMA_URL: "http://192.168.122.1:11434///" });
    assert.equal(c.ollamaUrl, "http://192.168.122.1:11434");
  });

  it("accepts the postgresql:// protocol", () => {
    const c = m.parseConfig({ ...base(), DATABASE_URL: "postgresql://u:p@db:5432/x" });
    assert.equal(c.databaseUrl, "postgresql://u:p@db:5432/x");
  });

  it("treats empty strings as unset", () => {
    const c = m.parseConfig({
      ...base(),
      LLM_TIMEOUT_MS: "",
      GOOGLE_OAUTH_PORT: "",
      WHISPER_BIN: "",
      WHISPER_MODEL: "",
    });
    assert.equal(c.llmTimeoutMs, 180000);
    assert.equal(c.googleOauthPort, 8085);
    assert.equal(c.whisperBin, undefined);
    assert.equal(c.whisperModel, undefined);
  });

  it("reads optional values when present", () => {
    const c = m.parseConfig({
      ...base(),
      LLM_TIMEOUT_MS: "5000",
      GOOGLE_OAUTH_PORT: "9090",
      WHISPER_BIN: "/opt/whisper-cli",
      WHISPER_MODEL: "/opt/ggml-small.bin",
    });
    assert.equal(c.llmTimeoutMs, 5000);
    assert.equal(c.googleOauthPort, 9090);
    assert.equal(c.whisperBin, "/opt/whisper-cli");
    assert.equal(c.whisperModel, "/opt/ggml-small.bin");
  });

  it("reports every missing required key at once", () => {
    assert.throws(
      () => m.parseConfig({}),
      (erro: unknown) => {
        assert.ok(erro instanceof Error);
        assert.match(erro.message, /^Invalid environment configuration/);
        for (const chave of [
          "DATABASE_URL",
          "OLLAMA_URL",
          "CHAT_MODEL",
          "EMBED_MODEL",
          "TIMEZONE",
          "MAX_DISTANCE",
        ]) {
          assert.ok(erro.message.includes(chave), `message should mention ${chave}`);
        }
        return true;
      },
    );
  });

  for (const valor of ["abc", "0", "3"]) {
    it(`rejects MAX_DISTANCE=${valor}`, () => {
      rejects({ ...base(), MAX_DISTANCE: valor }, "MAX_DISTANCE");
    });
  }

  it("accepts MAX_DISTANCE=2 (upper bound)", () => {
    assert.equal(m.parseConfig({ ...base(), MAX_DISTANCE: "2" }).maxDistance, 2);
  });

  it("rejects an unknown time zone", () => {
    rejects({ ...base(), TIMEZONE: "Mars/Base" }, "TIMEZONE");
  });

  it("rejects a non-postgres DATABASE_URL", () => {
    rejects({ ...base(), DATABASE_URL: "http://x" }, "DATABASE_URL");
  });

  it("rejects a non-http OLLAMA_URL", () => {
    rejects({ ...base(), OLLAMA_URL: "ftp://x" }, "OLLAMA_URL");
  });

  for (const valor of ["80", "1023", "65536", "abc"]) {
    it(`rejects GOOGLE_OAUTH_PORT=${valor}`, () => {
      rejects({ ...base(), GOOGLE_OAUTH_PORT: valor }, "GOOGLE_OAUTH_PORT");
    });
  }

  for (const valor of ["1024", "65535"]) {
    it(`accepts GOOGLE_OAUTH_PORT=${valor} (bound)`, () => {
      assert.equal(m.parseConfig({ ...base(), GOOGLE_OAUTH_PORT: valor }).googleOauthPort, Number(valor));
    });
  }

  for (const valor of ["0", "abc", "-1", "1.5"]) {
    it(`rejects LLM_TIMEOUT_MS=${valor}`, () => {
      rejects({ ...base(), LLM_TIMEOUT_MS: valor }, "LLM_TIMEOUT_MS");
    });
  }

  for (const chave of ["DATABASE_URL", "OLLAMA_URL", "CHAT_MODEL", "EMBED_MODEL", "TIMEZONE", "MAX_DISTANCE"]) {
    it(`treats an empty ${chave} as unset and names it as missing`, () => {
      rejects({ ...base(), [chave]: "" }, chave);
    });
  }

  it("rejects cloud model tags", () => {
    rejects({ ...base(), CHAT_MODEL: "gpt-oss:120b-cloud" }, "CHAT_MODEL", /cloud model/);
    rejects({ ...base(), EMBED_MODEL: "foo-cloud" }, "EMBED_MODEL", /cloud model/);
  });
});

// -------------------------------------------------------------------- schemas

describe("schemas (src/schemas.ts)", () => {
  let m: typeof import("../schemas.js");
  before(async () => {
    m = await import("../schemas.js");
  });

  const anotacaoValida = {
    data: "2026-11-26",
    empresa: null,
    tarefa: null,
    status: "nota",
    resumo: "x",
  };

  it("Intencao accepts known intents and rejects others", () => {
    assert.ok(m.Intencao.safeParse({ intencao: "anotar" }).success);
    assert.ok(!m.Intencao.safeParse({ intencao: "outra" }).success);
    assert.ok(!m.Intencao.safeParse({}).success);
  });

  it("Extracao accepts a valid single item", () => {
    assert.ok(m.Extracao.safeParse({ anotacoes: [anotacaoValida] }).success);
  });

  it("Extracao rejects invalid payloads", () => {
    assert.ok(!m.Extracao.safeParse({ anotacoes: [] }).success, "empty list");
    assert.ok(
      !m.Extracao.safeParse({ anotacoes: [{ ...anotacaoValida, data: "2026-02-30" }] }).success,
      "impossible date",
    );
    assert.ok(
      !m.Extracao.safeParse({ anotacoes: [{ ...anotacaoValida, status: "invalido" }] }).success,
      "unknown status",
    );
    assert.ok(
      !m.Extracao.safeParse({ anotacoes: [{ ...anotacaoValida, resumo: "" }] }).success,
      "empty summary",
    );
    const { empresa: _empresa, ...semEmpresa } = anotacaoValida;
    assert.ok(
      !m.Extracao.safeParse({ anotacoes: [semEmpresa] }).success,
      "nullable is not optional",
    );
  });

  it("Periodo validates dates and requires empresa", () => {
    assert.ok(m.Periodo.safeParse({ de: "2026-11-01", ate: "2026-11-30", empresa: null }).success);
    assert.ok(!m.Periodo.safeParse({ de: "2026-13-01", ate: "2026-11-30", empresa: null }).success);
    assert.ok(!m.Periodo.safeParse({ de: "2026-11-01", ate: "2026-11-30" }).success);
  });

  it("Evento accepts all-null and validates hora and duracaoMinutos", () => {
    const nulo = { titulo: null, data: null, hora: null, duracaoMinutos: null };
    assert.ok(m.Evento.safeParse(nulo).success);
    for (const hora of ["09:00", "23:59"]) {
      assert.ok(m.Evento.safeParse({ ...nulo, hora }).success, `hora ${hora} should pass`);
    }
    for (const hora of ["24:00", "9:00", "12:60"]) {
      assert.ok(!m.Evento.safeParse({ ...nulo, hora }).success, `hora ${hora} should fail`);
    }
    for (const duracaoMinutos of [5, 1440]) {
      assert.ok(
        m.Evento.safeParse({ ...nulo, duracaoMinutos }).success,
        `duracao ${duracaoMinutos} should pass`,
      );
    }
    for (const duracaoMinutos of [4, 1441, 30.5]) {
      assert.ok(
        !m.Evento.safeParse({ ...nulo, duracaoMinutos }).success,
        `duracao ${duracaoMinutos} should fail`,
      );
    }
  });

  it("STATUS_ANOTACAO matches the CHECK constraint in sql/001_init.sql", () => {
    const sql = readFileSync(new URL("../../sql/001_init.sql", import.meta.url), "utf8");
    const achado = /CHECK \(status IN \(([^)]*)\)\)/.exec(sql);
    assert.ok(achado, "CHECK (status IN (...)) not found in sql/001_init.sql");
    const lista = achado[1]!
      .split(",")
      .map((s) => s.replace(/['"\s]/g, ""))
      .filter(Boolean);
    assert.deepEqual([...m.STATUS_ANOTACAO], lista);
  });
});

// --------------------------------------------------------------------- datas

describe("datas (src/datas.ts)", () => {
  let m: typeof import("../datas.js");
  before(async () => {
    m = await import("../datas.js");
  });

  it("hoje uses the given time zone, not UTC", () => {
    assert.equal(m.hoje(new Date("2026-11-27T02:59:00Z"), "America/Sao_Paulo"), "2026-11-26");
    assert.equal(m.hoje(new Date("2026-11-27T03:00:00Z"), "America/Sao_Paulo"), "2026-11-27");
    assert.equal(m.hoje(new Date("2026-11-27T02:59:00Z"), "UTC"), "2026-11-27");
    assert.equal(m.hoje(new Date("2026-11-26T15:00:00Z"), "Asia/Tokyo"), "2026-11-27");
  });

  it("proximoDiaCitado returns the next date of the weekday in the sentence", () => {
    // 2026-12-07 é uma segunda-feira
    const agora = new Date("2026-12-07T15:00:00Z");
    const casos: [string, string | null][] = [
      ["marca dentista terça às 14", "2026-12-08"],
      ["marca dentista quarta às 14", "2026-12-09"],
      ["marca dentista quinta-feira 14h", "2026-12-10"],
      ["reunião sexta que vem", "2026-12-11"],
      ["almoço sábado", "2026-12-12"],
      ["almoço no Domingo, ao meio-dia", "2026-12-13"],
      ["marca dentista segunda às 14", "2026-12-14"],
      ["marca dentista sexta feira de manhã", "2026-12-11"],
      ["marca dentista quarta 14h30", "2026-12-09"],
      ["marca dentista quarta 14 horas", "2026-12-09"],
      ["marca dentista quarta das 14 às 15", "2026-12-09"],
      ["marca dentista quarta pela manhã", "2026-12-09"],
      ["marca amanhã às 10 a retro da sexta", null],
      ["marca entrega da quinta às 10 hoje", null],
      ["marca dentista hoje, segunda, às 14", null],
      ["marca dentista quarta, 23 de dezembro, às 14", null],
      ["23 de dezembro, quarta, às 14", null],
      ["dia primeiro, sexta", null],
      ["daqui a duas semanas na quarta", null],
      ["semana que vem na quarta às 14", null],
      ["na quarta, semana que vem", null],
      ["na próxima semana, quarta às 14", null],
      ["mês que vem, na sexta às 10", null],
      ["daqui duas semanas na quarta", null],
      ["1º de maio, sexta", null],
      ["buscar a segunda via amanhã", null],
      ["pagar a quarta parcela hoje às 10", null],
      ["marca de quarta para quinta às 10", null],
      ["marca sexta dia 18 às 10", null],
      ["marca sexta 18/12", null],
      ["marca dentista amanhã às 14", null],
    ];
    for (const [frase, esperado] of casos) {
      assert.equal(m.proximoDiaCitado(frase, agora, "America/Sao_Paulo"), esperado, frase);
    }
  });

  it("calendario returns 15 lines around today", () => {
    const linhas = m.calendario(new Date("2026-11-26T15:00:00Z"), "America/Sao_Paulo").split("\n");
    assert.equal(linhas.length, 15);
    assert.equal(linhas[0], "2026-11-19 quinta-feira");
    assert.equal(linhas[6], "2026-11-25 quarta-feira (ontem)");
    assert.equal(linhas[7], "2026-11-26 quinta-feira (hoje)");
    assert.equal(linhas[8], "2026-11-27 sexta-feira (amanhã)");
    assert.equal(linhas[14], "2026-12-03 quinta-feira");
    assert.equal(linhas.filter((l: string) => l.includes("(hoje)")).length, 1);
  });

  it("calendario respects the time zone", () => {
    const linhas = m.calendario(new Date("2026-11-27T02:00:00Z"), "America/Sao_Paulo").split("\n");
    const hojeLinha = linhas.find((l: string) => l.includes("(hoje)"));
    assert.ok(hojeLinha?.startsWith("2026-11-26"), `unexpected today line: ${hojeLinha}`);
  });

  it("calendario rolls over the year", () => {
    const linhas = m.calendario(new Date("2026-12-31T15:00:00Z"), "America/Sao_Paulo").split("\n");
    assert.equal(linhas.at(-1), "2027-01-07 quinta-feira");
  });

  it("calendario includes the leap day", () => {
    const linhas = m.calendario(new Date("2028-02-28T15:00:00Z"), "America/Sao_Paulo").split("\n");
    assert.ok(linhas.some((l: string) => l.startsWith("2028-02-29")), "missing 2028-02-29");
    assert.ok(linhas.some((l: string) => l.startsWith("2028-03-01")), "missing 2028-03-01");
  });

  it("calcularFim adds minutes to wall-clock time", () => {
    assert.equal(m.calcularFim("2026-11-26T23:30:00", 60), "2026-11-27T00:30:00");
    assert.equal(m.calcularFim("2026-12-31T23:00:00", 90), "2027-01-01T00:30:00");
    assert.equal(m.calcularFim("2026-11-26T10:00:00", 1440), "2026-11-27T10:00:00");
    assert.equal(m.calcularFim("2026-11-26T10:00:00", 5), "2026-11-26T10:05:00");
  });

  it("calcularFim output has no time-zone suffix", () => {
    assert.match(m.calcularFim("2026-11-26T10:00:00", 30), /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$/);
  });
});

// --------------------------------------------------------------------- chunk

describe("dividir (src/chunk.ts)", () => {
  let m: typeof import("../chunk.js");
  before(async () => {
    m = await import("../chunk.js");
  });

  it("returns [] for empty or blank input", () => {
    assert.deepEqual(m.dividir(""), []);
    assert.deepEqual(m.dividir("  \n\n  "), []);
  });

  it("splits by headings (levels 1 to 3)", () => {
    assert.deepEqual(m.dividir("intro\n# A\ntexto\n## B\nmais"), ["intro", "# A\ntexto", "## B\nmais"]);
  });

  it("does not split on level-4 headings", () => {
    assert.equal(m.dividir("# A\nx\n#### D\ny").length, 1);
  });

  it("does not treat #hashtag as a heading", () => {
    assert.deepEqual(m.dividir("#hashtag\ntexto\n# A\ny"), ["#hashtag\ntexto", "# A\ny"]);
  });

  it("keeps a section that is exactly at the limit", () => {
    const s = "# T\n\n" + "a".repeat(10);
    assert.equal(s.length, 15);
    assert.deepEqual(m.dividir(s, 15), [s]);
  });

  it("repeats the title when a section is split", () => {
    const entrada = "# T\n\n" + "a".repeat(10) + "\n\n" + "b".repeat(10);
    assert.deepEqual(m.dividir(entrada, 15), ["# T\n\naaaaaaaaaa", "# T\n\nbbbbbbbbbb"]);
  });

  it("never emits a title-only chunk (regression)", () => {
    const entrada = "# T\n\n" + "a".repeat(30);
    assert.deepEqual(m.dividir(entrada, 15), [entrada.trim()]);
  });

  it("splits untitled text by paragraph", () => {
    assert.deepEqual(m.dividir("x".repeat(10) + "\n\n" + "y".repeat(10), 15), [
      "xxxxxxxxxx",
      "yyyyyyyyyy",
    ]);
  });

  it("keeps a giant paragraph whole", () => {
    assert.deepEqual(m.dividir("a".repeat(40), 15), ["a".repeat(40)]);
  });
});

// --------------------------------------------------------------- autorizacao

describe("autorizacao (src/autorizacao.ts)", () => {
  let m: typeof import("../autorizacao.js");
  before(async () => {
    m = await import("../autorizacao.js");
  });

  const SEGREDO = "SEGREDO-NAO-VAZA";
  const credenciais = {
    installed: {
      client_id: "id.apps.googleusercontent.com",
      client_secret: SEGREDO,
      redirect_uris: ["http://localhost"],
    },
  };

  it("lerCredenciais reads a Desktop app client", () => {
    assert.deepEqual(m.lerCredenciais(credenciais), {
      clientId: "id.apps.googleusercontent.com",
      clientSecret: SEGREDO,
    });
  });

  it("lerCredenciais rejects anything that is not a Desktop app client", () => {
    assert.throws(() => m.lerCredenciais({ web: credenciais.installed }), /Desktop app/);
    assert.throws(() => m.lerCredenciais({}), /Desktop app/);
    assert.throws(() => m.lerCredenciais("lixo"), /Desktop app/);
  });

  it("montarUrlAutorizacao builds a PKCE authorization URL without the secret", () => {
    const cred = m.lerCredenciais(credenciais);
    const texto = m.montarUrlAutorizacao(cred, 8085, "estado123", "desafio456");
    const url = new URL(texto);
    assert.equal(url.protocol, "https:");
    assert.equal(url.host, "accounts.google.com");
    const p = url.searchParams;
    assert.equal(p.get("client_id"), "id.apps.googleusercontent.com");
    assert.equal(p.get("redirect_uri"), "http://127.0.0.1:8085");
    assert.equal(p.get("response_type"), "code");
    assert.equal(p.get("access_type"), "offline");
    assert.equal(p.get("prompt"), "consent");
    assert.equal(p.get("code_challenge"), "desafio456");
    assert.equal(p.get("code_challenge_method"), "S256");
    assert.equal(p.get("state"), "estado123");
    assert.ok(
      p.get("scope")?.includes("https://www.googleapis.com/auth/calendar.events"),
      "scope should include calendar.events",
    );
    assert.ok(!texto.includes(SEGREDO), "client secret must not appear in the URL");
  });

  it("montarUrlAutorizacao uses the given port in redirect_uri", () => {
    const cred = m.lerCredenciais(credenciais);
    const url = new URL(m.montarUrlAutorizacao(cred, 9090, "s", "d"));
    assert.equal(url.searchParams.get("redirect_uri"), "http://127.0.0.1:9090");
  });

  it("exposes the expected scopes and file names", () => {
    assert.ok(m.ESCOPOS.includes("https://www.googleapis.com/auth/calendar.events"));
    assert.equal(m.CAMINHO_CREDENCIAIS, "credentials.json");
    assert.equal(m.CAMINHO_TOKEN, "token.json");
  });

  it("validarCallback returns the code on success", () => {
    assert.equal(m.validarCallback(new URL("http://127.0.0.1:8085/?code=abc&state=s"), "s"), "abc");
  });

  it("validarCallback reports an error from Google first", () => {
    assert.throws(
      () => m.validarCallback(new URL("http://127.0.0.1:8085/?error=access_denied&state=s"), "s"),
      /Authorization rejected by Google: access_denied/,
    );
    // the error wins even when the state is wrong
    assert.throws(
      () => m.validarCallback(new URL("http://127.0.0.1:8085/?error=access_denied&state=x"), "s"),
      /Authorization rejected by Google: access_denied/,
    );
  });

  it("validarCallback rejects a state mismatch", () => {
    assert.throws(
      () => m.validarCallback(new URL("http://127.0.0.1:8085/?code=abc&state=outro"), "s"),
      /OAuth state mismatch/,
    );
  });

  it("validarCallback rejects a missing code", () => {
    assert.throws(
      () => m.validarCallback(new URL("http://127.0.0.1:8085/?state=s"), "s"),
      /without authorization code/,
    );
  });
});

// Porta efêmera do SO, liberada logo antes do uso. Há uma janela de corrida teórica (outro processo
// pegar a porta nesse intervalo), aceitável: só loopback, o SO não reatribui portas efêmeras em
// sequência imediata e o teste de "porta ocupada" usa a própria porta, sem depender disto.
async function portaLivre(): Promise<number> {
  const servidor = createServer();
  await new Promise<void>((resolve) => servidor.listen(0, "127.0.0.1", resolve));
  const { port } = servidor.address() as AddressInfo;
  await new Promise<void>((resolve) => servidor.close(() => resolve()));
  return port;
}

describe("executarLogin (src/autorizacao.ts)", () => {
  let m: typeof import("../autorizacao.js");
  let pasta: string;
  before(async () => {
    m = await import("../autorizacao.js");
  });
  beforeEach(async () => {
    pasta = await mkdtemp(join(tmpdir(), "ass-login-"));
  });
  afterEach(async () => {
    await rm(pasta, { recursive: true, force: true });
  });

  const gravarCredenciais = () => writeFile(join(pasta, "credentials.json"), JSON.stringify(CREDENCIAIS_FALSAS));

  /** Inicia o login e devolve o desfecho (sem rejeição solta), a URL impressa e o log. */
  function iniciar(t: TestContext, porta: number) {
    const logs: string[] = [];
    let achou: (url: string) => void = () => {};
    const url = new Promise<string>((resolve) => {
      achou = resolve;
    });
    t.mock.method(console, "log", (...args: unknown[]) => {
      const texto = args.join(" ");
      logs.push(texto);
      const encontrada = /https:\/\/accounts\.google\.com\S+/.exec(texto);
      if (encontrada) achou(encontrada[0]);
    });
    assert.equal(process.cwd(), pasta, "login must run in the temporary folder");
    const desfecho = m.executarLogin(porta).then(
      () => undefined,
      (erro: unknown) => erro,
    );
    return { desfecho, url, logs };
  }

  const base = (porta: number) => `http://127.0.0.1:${porta}`;

  it("completes the PKCE flow, writes token.json with mode 600 and closes the server", async (t) => {
    await gravarCredenciais();
    await writeFile(join(pasta, "token.json"), "{}");
    await chmod(join(pasta, "token.json"), 0o644); // o umask pode ter reduzido o modo na criação
    assert.equal((await stat(join(pasta, "token.json"))).mode & 0o777, 0o644);
    const tokens = { access_token: "fake-access", refresh_token: "fake-refresh" };
    const getToken = t.mock.method(OAuth2Client.prototype, "getToken", async () => ({ tokens, res: null }) as never);
    assert.equal(getToken.mock.callCount(), 0);
    const porta = await portaLivre();

    await emPasta(pasta, async () => {
      const { desfecho, url, logs } = iniciar(t, porta);
      const autorizacao = new URL(await url);
      const estado = autorizacao.searchParams.get("state")!;
      assert.match(estado, /^[0-9a-f]{32}$/);

      const favicon = await fetch(`${base(porta)}/favicon.ico`);
      assert.equal(favicon.status, 404);
      assert.equal((await favicon.text()).trim(), "Not found");
      const post = await fetch(`${base(porta)}/?code=x&state=${estado}`, { method: "POST" });
      assert.equal(post.status, 404);
      assert.equal(getToken.mock.callCount(), 0);

      const ok = await fetch(`${base(porta)}/?code=abc&state=${estado}`);
      assert.equal(ok.status, 200);
      assert.equal((await ok.text()).trim(), "Authorization complete. You can close this tab.");
      assert.equal(await desfecho, undefined);

      assert.equal(getToken.mock.callCount(), 1);
      const argumento = getToken.mock.calls[0]!.arguments[0] as unknown as {
        code: string;
        codeVerifier: string;
        redirect_uri: string;
      };
      assert.equal(argumento.code, "abc");
      assert.equal(argumento.redirect_uri, base(porta));
      const desafio = createHash("sha256").update(argumento.codeVerifier).digest("base64url");
      assert.equal(autorizacao.searchParams.get("code_challenge"), desafio);

      assert.deepEqual(JSON.parse(await readFile("token.json", "utf8")), tokens);
      assert.equal((await stat("token.json")).mode & 0o777, 0o600);
      assert.ok(logs.includes("Saved token.json (mode 600)."), `logs: ${logs.join(" | ")}`);
      await assert.rejects(fetch(`${base(porta)}/`), (erro: any) => erro.cause?.code === "ECONNREFUSED");
    });
  });

  it("rejects a callback with a different state without exchanging the code", async (t) => {
    await gravarCredenciais();
    const getToken = t.mock.method(OAuth2Client.prototype, "getToken", async () => ({ tokens: {}, res: null }) as never);
    const porta = await portaLivre();

    await emPasta(pasta, async () => {
      const { desfecho, url } = iniciar(t, porta);
      await url;
      const r = await fetch(`${base(porta)}/?state=errado&code=abc`);
      assert.equal(r.status, 400);
      assert.equal((await r.text()).trim(), "Authorization failed. See the terminal for details.");
      const erro = await desfecho;
      assert.ok(erro instanceof Error);
      assert.match(erro.message, /OAuth state mismatch/);
      assert.equal(getToken.mock.callCount(), 0);
      await assert.rejects(stat("token.json"), { code: "ENOENT" });
    });
  });

  it("rejects when Google reports an error", async (t) => {
    await gravarCredenciais();
    t.mock.method(OAuth2Client.prototype, "getToken", async () => ({ tokens: {}, res: null }) as never);
    const porta = await portaLivre();

    await emPasta(pasta, async () => {
      const { desfecho, url } = iniciar(t, porta);
      const estado = new URL(await url).searchParams.get("state")!;
      const r = await fetch(`${base(porta)}/?error=access_denied&state=${estado}`);
      assert.equal(r.status, 400);
      const erro = await desfecho;
      assert.ok(erro instanceof Error);
      assert.match(erro.message, /Authorization rejected by Google: access_denied/);
    });
  });

  it("fails with a clear message when the port is in use, without printing the URL", async (t) => {
    await gravarCredenciais();
    const ocupante = createServer();
    await new Promise<void>((resolve) => ocupante.listen(0, "127.0.0.1", resolve));
    try {
      const porta = (ocupante.address() as AddressInfo).port;
      await emPasta(pasta, async () => {
        const { desfecho, logs } = iniciar(t, porta);
        const erro = await desfecho;
        assert.ok(erro instanceof Error);
        assert.match(erro.message, /Port \d+ on 127\.0\.0\.1 is already in use/);
        assert.equal(logs.length, 0);
      });
    } finally {
      await new Promise<void>((resolve) => ocupante.close(() => resolve()));
    }
  });

  it("fails before listening when credentials.json is missing", async (t) => {
    const porta = await portaLivre();
    await emPasta(pasta, async () => {
      const { desfecho } = iniciar(t, porta);
      const erro = await desfecho;
      assert.ok(erro instanceof Error);
      assert.equal(erro.message, "credentials.json not found. See docs/runbooks/google-calendar.md");
    });
    // a porta continua livre
    const teste = createServer();
    await new Promise<void>((resolve) => teste.listen(porta, "127.0.0.1", resolve));
    await new Promise<void>((resolve) => teste.close(() => resolve()));
  });

  it("times out after five minutes without a callback and closes the server", async (t) => {
    await gravarCredenciais();
    const porta = await portaLivre();
    await emPasta(pasta, async () => {
      t.mock.timers.enable({ apis: ["setTimeout"] });
      const { desfecho, url } = iniciar(t, porta);
      await url;
      t.mock.timers.tick(300_000);
      const erro = await desfecho;
      assert.ok(erro instanceof Error);
      assert.match(erro.message, /Timed out waiting for the Google callback/);
      t.mock.timers.reset();
    });
    const teste = createServer();
    await new Promise<void>((resolve) => teste.listen(porta, "127.0.0.1", resolve));
    await new Promise<void>((resolve) => teste.close(() => resolve()));
  });

  it("warns when Google returns no refresh_token", async (t) => {
    await gravarCredenciais();
    t.mock.method(OAuth2Client.prototype, "getToken", async () => ({ tokens: { access_token: "fake-access" }, res: null }) as never);
    const aviso = t.mock.method(console, "warn", () => {});
    const porta = await portaLivre();
    await emPasta(pasta, async () => {
      const { desfecho, url } = iniciar(t, porta);
      const estado = new URL(await url).searchParams.get("state")!;
      const r = await fetch(`${base(porta)}/?code=abc&state=${estado}`);
      assert.equal(r.status, 200);
      assert.equal(await desfecho, undefined);
    });
    assert.equal(aviso.mock.callCount(), 1);
    assert.match(String(aviso.mock.calls[0]!.arguments[0]), /no refresh_token/);
  });
});

describe("carregarCliente (src/autorizacao.ts)", () => {
  let m: typeof import("../autorizacao.js");
  let pasta: string;
  before(async () => {
    m = await import("../autorizacao.js");
  });
  beforeEach(async () => {
    pasta = await mkdtemp(join(tmpdir(), "ass-cliente-"));
  });
  afterEach(async () => {
    await rm(pasta, { recursive: true, force: true });
  });

  it("loads the token from token.json into an OAuth2Client", async () => {
    await writeFile(join(pasta, "credentials.json"), JSON.stringify(CREDENCIAIS_FALSAS));
    await writeFile(join(pasta, "token.json"), JSON.stringify({ access_token: "fake-access", refresh_token: "fake-refresh" }));
    const cliente = await emPasta(pasta, () => m.carregarCliente());
    assert.equal(cliente.credentials.access_token, "fake-access");
    assert.equal(cliente.credentials.refresh_token, "fake-refresh");
  });

  it("explains how to log in when token.json is missing", async () => {
    await writeFile(join(pasta, "credentials.json"), JSON.stringify(CREDENCIAIS_FALSAS));
    await assert.rejects(
      emPasta(pasta, () => m.carregarCliente()),
      { message: "Google token not found. Run: npm run auth:google" },
    );
  });

  it("points to the runbook when credentials.json is missing", async () => {
    await assert.rejects(
      emPasta(pasta, () => m.carregarCliente()),
      { message: "credentials.json not found. See docs/runbooks/google-calendar.md" },
    );
  });

  it("reports invalid JSON in token.json without echoing its content", async () => {
    await writeFile(join(pasta, "credentials.json"), JSON.stringify(CREDENCIAIS_FALSAS));
    await writeFile(join(pasta, "token.json"), "{bad SEGREDO-NO-ARQUIVO");
    await assert.rejects(
      emPasta(pasta, () => m.carregarCliente()),
      (erro: unknown) => {
        assert.ok(erro instanceof Error);
        assert.match(erro.message, /token\.json is not valid JSON/);
        assert.ok(!erro.message.includes("SEGREDO-NO-ARQUIVO"));
        return true;
      },
    );
  });
});

// ------------------------------------------------------------------- comandos

describe("comandos (src/comandos.ts)", () => {
  let m: typeof import("../comandos.js");
  before(async () => {
    m = await import("../comandos.js");
  });

  const aceitas: [string, number][] = [
    ["apagar 12", 12],
    ["apagar #12", 12],
    ["Apagar a anotação 12", 12],
    ["apaga a anotação #12", 12],
    ["apague anotação nº 12", 12],
    ["excluir a anotação número 12", 12],
    ["Apagar a anotação 12.", 12],
    ["Apagar a anotação 12?", 12],
    ["  APAGAR   #12  ", 12],
    ["remover 12!", 12],
    ["/apagar 12", 12],
    ["apagar anotacao 12", 12],
    ["apaga a 12", 12],
    ["apagar a nota 12", 12],
    ["apagar nº12", 12],
    ["apagar #012", 12],
    ["deletar #7", 7],
    ["exclui 12", 12],
    ["exclui #12", 12],
    ["exclui a anotação 12", 12],
    ["apagar número12", 12],
  ];
  for (const [frase, id] of aceitas) {
    it(`reads the id from ${JSON.stringify(frase)}`, () => {
      const pedido = m.lerPedidoApagar(frase);
      assert.deepEqual(pedido, { tipo: "apagar", id });
      assert.ok(pedido?.tipo === "apagar");
      assert.equal(typeof pedido.id, "number");
    });
  }

  it("accepts decomposed (NFD) accents", () => {
    const frase = "apagar a anotação 12".normalize("NFD");
    assert.notEqual(frase, frase.normalize("NFC"), "the input must really be decomposed");
    assert.deepEqual(m.lerPedidoApagar(frase), { tipo: "apagar", id: 12 });
  });

  const invalidas = [
    "apagar",
    "apagar a anotação de ontem",
    "apagar a última anotação",
    "apagar #12 e #13",
    "apagar 12, 13",
    "apagar 12 13",
    "apagar anotações 12 e 13",
    "apagar #",
    "apagar #abc",
    "apagar a anotação doze",
    "apagar 1234567890123456",
    "apagar 12 da Alfa",
    "apagar a anotação 12 da Alfa",
    "Apague a nota 12, por favor",
    "apagar a nota 12 da Alfa",
    "apagar notas 12 e 13",
    "apagar as notas 12 e 13",
    "exclui a nota 12 da Alfa",
    "exclui #12 e #13",
    "exclui 12, 13",
    "Remover 2 usuários na Beta",
    "apagar número 12 da Alfa",
  ];
  for (const frase of invalidas) {
    it(`rejects ${JSON.stringify(frase)} as an invalid delete request`, () => {
      assert.deepEqual(m.lerPedidoApagar(frase), { tipo: "invalido" });
    });
  }

  const outras = [
    "",
    "Apaguei os logs antigos da Alfa",
    "Hoje terminei o relatório da Alfa",
    "O que eu fiz ontem?",
    "Como apagar o cache do servidor?",
    "Na Alfa apagar 12 registros",
    "Marca dentista amanhã às 15",
    "apagar o cache",
    "Exclui o usuário de teste na Beta",
    "apagar a nota de ontem",
    "apagar a nota fiscal 12",
    "apaga o 12",
    "Remover números duplicados da planilha da Alfa",
    "exclui 12 usuários de teste",
    "Exclui 2.000 registros antigos",
    "apagar12",
    "sair",
    "/voz",
    // formas no passado que começam como um verbo da lista
    "Deletei as anotações antigas",
    "Removeu a anotação do mural",
    "Excluiu 12 usuários de teste",
  ];
  for (const frase of outras) {
    it(`ignores ${JSON.stringify(frase)}`, () => {
      assert.equal(m.lerPedidoApagar(frase), null);
    });
  }
});

// --------------------------------------------------------------------- titulo

describe("limparTitulo (src/titulo.ts)", () => {
  let m: typeof import("../titulo.js");
  before(async () => {
    m = await import("../titulo.js");
  });

  // [título do modelo, frase do usuário, esperado]
  const casos: [string | null, string, string | null][] = [
    ["Marca teste", "Marca teste para hoje às 23", "Teste"],
    ["marca um teste do assistente", "marca um teste do assistente amanhã", "Teste do assistente"],
    ["reunião com a Alfa", "marca reunião com a Alfa amanhã", "Reunião com a Alfa"],
    ["Almoço com a equipe", "Almoço com a equipe amanhã", "Almoço com a equipe"],
    ["MARCAR UMA Reunião", "marcar uma reunião amanhã", "Reunião"],
    ["  Agende   dentista  ", "  Agende dentista amanhã", "Dentista"],
    ["coloca na agenda revisão do carro", "coloca na agenda revisão do carro sexta", "Revisão do carro"],
    [
      "Adicione na minha agenda um compromisso para revisar o contrato",
      "Adicione na minha agenda um compromisso para revisar o contrato amanhã",
      "Revisar o contrato",
    ],
    ["cria um evento de lançamento", "cria um evento de lançamento sexta", "Lançamento"],
    ["marcar compromisso de família", "marcar compromisso de família sábado", "Família"],
    ["marca evento anual", "marca evento anual sexta", "Evento anual"],
    ["marca umidade do solo", "marca umidade do solo amanhã", "Umidade do solo"],
    ["Marcação de exame", "marca marcação de exame amanhã", "Marcação de exame"],
    ["Marca-passo: revisão", "Marca-passo: revisão amanhã", "Marca-passo: revisão"],
    ["Marca-passo: revisão", "marca marca-passo: revisão amanhã", "Marca-passo: revisão"],
    ["Agendamento da vistoria", "agenda agendamento da vistoria amanhã", "Agendamento da vistoria"],
    ["Revisar e marcar exames", "marca revisar e marcar exames amanhã", "Revisar e marcar exames"],
    // só o primeiro pedido é removido
    ["marcar criar protótipo", "marcar criar protótipo amanhã", "Criar protótipo"],
    ["marca 1:1 com a Beta", "marca 1:1 com a Beta amanhã", "1:1 com a Beta"],

    // pontuação depois do verbo
    ["Marca, dentista", "Marca, dentista amanhã às 15.", "Dentista"],
    ["Marca. Dentista", "Marca. Dentista amanhã.", "Dentista"],
    ["marca na minha agenda: dentista", "marca na minha agenda: dentista amanhã às 15", "Dentista"],
    ["Marca - dentista", "Marca - dentista amanhã", "Dentista"],

    // títulos que começam com uma palavra da lista, mas não repetem o pedido
    ["Criar conta no banco", "Marca criar conta no banco amanhã às 10", "Criar conta no banco"],
    ["Agenda de vacinação", "Marca agenda de vacinação amanhã", "Agenda de vacinação"],
    ["Criar protótipo", "marcar criar protótipo amanhã", "Criar protótipo"],
    ["Agenda de vacinação", "Agenda de vacinação amanhã às 10", "Agenda de vacinação"],
    ["Marca d’água: revisão", "Marca d’água: revisão amanhã", "Marca d’água: revisão"],
    ["Marca d'água", "Marca d'água amanhã", "Marca d'água"],
    ["Marca da Alfa: lançamento", "marca da Alfa: lançamento amanhã", "Marca da Alfa: lançamento"],
    ["Marcar dentista", "Marca dentista amanhã às 15", "Marcar dentista"],
    ["Marca dentista", "Por favor, marca dentista amanhã", "Marca dentista"],
    ["marca", "Dentista amanhã", "Marca"],
    // limitação conhecida: o título é igual a um pedido feito com o mesmo verbo
    ["Criar conta no banco", "Criar conta no banco amanhã às 10", "Conta no banco"],

    // acentos decompostos (NFD)
    ["marca reunião".normalize("NFD"), "marca reunião amanhã".normalize("NFD"), "Reunião"],

    // nada aproveitável
    [null, "marca dentista amanhã", null],
    ["", "marca amanhã", null],
    ["   ", "marca amanhã", null],
    ["marca", "marca amanhã às 10", null],
    [" Agendar ", "Agendar amanhã", null],
    ["marca um", "marca um amanhã", null],
    ["marca na agenda", "marca na agenda amanhã", null],
    ["cria um evento para", "cria um evento para amanhã", null],
    ["marca -", "marca - amanhã", null],
    ["Marca.", "Marca. Amanhã às 10.", null],
  ];
  for (const [titulo, frase, esperado] of casos) {
    it(`turns ${JSON.stringify(titulo)} from ${JSON.stringify(frase)} into ${JSON.stringify(esperado)}`, () => {
      assert.equal(m.limparTitulo(titulo, frase), esperado);
    });
  }
});
