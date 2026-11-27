CREATE EXTENSION IF NOT EXISTS vector;

CREATE TABLE anotacoes (
  id            bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  data          date        NOT NULL,
  empresa       text,
  tarefa        text,
  status        text        NOT NULL CHECK (status IN ('em_andamento','avancou','concluida','bloqueada','nota')),
  resumo        text        NOT NULL,
  texto_original text       NOT NULL,
  embedding     vector(1024) NOT NULL,
  modelo_embedding text     NOT NULL,
  criado_em     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON anotacoes (data);

CREATE TABLE trechos (
  id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  origem    text NOT NULL,
  conteudo  text NOT NULL,
  embedding vector(1024) NOT NULL,
  modelo_embedding text NOT NULL
);
CREATE INDEX ON trechos (origem);
