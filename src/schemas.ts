import { z } from "zod";

// Deve ser igual à lista do CHECK em sql/001_init.sql
export const STATUS_ANOTACAO = ["em_andamento", "avancou", "concluida", "bloqueada", "nota"] as const;

export const Intencao = z.object({
  intencao: z.enum(["anotar", "listar_periodo", "perguntar", "agendar", "desconhecida"]),
});

export const Extracao = z.object({
  anotacoes: z
    .array(
      z.object({
        data: z.iso.date(),
        empresa: z.string().nullable(),
        tarefa: z.string().nullable(),
        status: z.enum(STATUS_ANOTACAO),
        resumo: z.string().min(1),
      }),
    )
    .min(1),
});
export type Anotacao = z.infer<typeof Extracao>["anotacoes"][number];

export const Periodo = z.object({
  de: z.iso.date(),
  ate: z.iso.date(),
  empresa: z.string().nullable(),
});

export const Evento = z.object({
  titulo: z.string().nullable(),
  data: z.iso.date().nullable(),
  hora: z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/).nullable(),
  duracaoMinutos: z.number().int().min(5).max(1440).nullable(),
});
