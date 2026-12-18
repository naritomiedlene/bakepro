-- NCM no produto (8 dígitos), como já existe no kit (sql/nfce_focus.sql).
-- Opcional: só informativo por enquanto; o cupom fiscal continua usando o NCM do kit.
-- A tabela produto já tem RLS; coluna nova não precisa de política.
--
-- Rode no SQL Editor do Supabase.

alter table produto add column if not exists ncm varchar(8) null;
comment on column produto.ncm is 'NCM do produto (8 dígitos).';

-- Faz a API (PostgREST) enxergar a coluna nova na hora.
notify pgrst, 'reload schema';
