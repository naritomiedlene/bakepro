-- Compras 1 - Remover a tabela pagamentoparcelado
-- Rodar no SQL Editor do Supabase.

-- PASSO 1 (opcional): conferir antes o que existe e o que depende dela.
SELECT count(*) AS linhas FROM public.pagamentoparcelado;

SELECT DISTINCT dependente.relname AS objeto_dependente, dependente.relkind AS tipo
FROM pg_depend d
JOIN pg_rewrite rw ON rw.oid = d.objid
JOIN pg_class dependente ON dependente.oid = rw.ev_class
WHERE d.refobjid = 'public.pagamentoparcelado'::regclass
  AND dependente.oid <> 'public.pagamentoparcelado'::regclass;

-- PASSO 2: apagar a tabela.
-- Sem CASCADE de propósito: se alguma view/tabela depender dela, o Postgres
-- recusa e mostra qual é, em vez de apagar outra coisa junto.
-- Políticas de RLS, gatilhos, índices e FKs da própria tabela somem com ela.
DROP TABLE IF EXISTS public.pagamentoparcelado;
