import { execFile, spawn } from "node:child_process";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { Interface } from "node:readline/promises";
import { promisify } from "node:util";
import { config } from "./config.js";

const executar = promisify(execFile);

export async function ouvir(terminal: Interface): Promise<string> {
  const binario = config.whisperBin;
  const modelo = config.whisperModel;
  if (!binario || !modelo) throw new Error("Set WHISPER_BIN and WHISPER_MODEL in .env (run scripts/install-whisper.sh)");

  const pasta = await mkdtemp(join(tmpdir(), "voz-"));
  const audio = join(pasta, "fala.wav");
  // Se o terminal fechar (Ctrl+C, EOF), a pergunta é cancelada e a gravação para
  const fechamento = new AbortController();
  const aoFechar = () => fechamento.abort();
  terminal.once("close", aoFechar);
  try {
    // 16 kHz, mono, 16 bits: o formato que o whisper-cli espera.
    const gravador = spawn("arecord", ["-q", "-f", "S16_LE", "-r", "16000", "-c", "1", audio]);
    const fim = once(gravador, "close");
    fim.catch(() => {});
    let diagnostico = "";
    gravador.stderr.setEncoding("utf8").on("data", (parte: string) => {
      diagnostico = (diagnostico + parte).slice(-500);
    });
    await once(gravador, "spawn");
    let saiuSozinho = false;
    try {
      await terminal.question("Gravando... aperte Enter para parar.", { signal: fechamento.signal });
    } finally {
      saiuSozinho = gravador.exitCode !== null || gravador.signalCode !== null;
      gravador.kill("SIGINT");
      await fim;
    }
    // Só vale para quem saiu antes do SIGINT: o código de saída depois dele não importa
    if (saiuSozinho) {
      const status = gravador.exitCode ?? gravador.signalCode;
      throw new Error(`arecord stopped before the recording was ended (exit ${status}): ${diagnostico.trim()}`);
    }

    // -ng: sem GPU (deixa a VRAM para o LLM) | -nt: sem timestamps | -np: sem logs
    const { stdout } = await executar(binario, ["-m", modelo, "-f", audio, "-l", "pt", "-ng", "-nt", "-np"]);
    return stdout.trim();
  } finally {
    terminal.off("close", aoFechar);
    await rm(pasta, { recursive: true, force: true }); // não guarda o áudio
  }
}
