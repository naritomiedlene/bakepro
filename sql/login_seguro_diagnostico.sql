-- Login seguro — consulta de diagnóstico (só lê, não altera nada).
--
-- Lista as tabelas/views do schema public (se têm empresaid, se já têm RLS,
-- políticas existentes e chaves estrangeiras) e as funções que usam a coluna
-- `senha` ou rodam como SECURITY DEFINER. Serve para escrever as regras de
-- acesso (fase 2) sob medida.
--
-- Rode no SQL Editor do Supabase e exporte o resultado (botão "Export" >
-- "Copy as CSV" ou "Download CSV").

SELECT
	CASE c.relkind WHEN 'r' THEN 'tabela' WHEN 'p' THEN 'tabela' WHEN 'v' THEN 'view' ELSE 'mview' END AS tipo,
	c.relname AS nome,
	EXISTS (
		SELECT 1 FROM pg_attribute a
		WHERE a.attrelid = c.oid AND a.attname = 'empresaid' AND NOT a.attisdropped
	) AS tem_empresaid,
	c.relrowsecurity AS rls_ligado,
	(SELECT string_agg(p.policyname || ' [' || p.cmd || ' ' || array_to_string(p.roles, ',') || ']', ' | ')
	   FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = c.relname) AS politicas,
	(SELECT string_agg(a.attname || '->' || cf.relname, ', ' ORDER BY a.attname)
	   FROM pg_constraint fk
	   JOIN pg_class cf ON cf.oid = fk.confrelid
	   JOIN pg_attribute a ON a.attrelid = fk.conrelid AND a.attnum = fk.conkey[1]
	   WHERE fk.conrelid = c.oid AND fk.contype = 'f') AS chaves_estrangeiras
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p', 'v', 'm')

UNION ALL

SELECT
	'funcao',
	p.proname,
	NULL,
	NULL,
	CASE WHEN p.prosecdef THEN 'SECURITY DEFINER' ELSE 'invoker' END,
	CASE WHEN p.prosrc ILIKE '%senha%' THEN 'USA senha' ELSE '' END
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.prokind IN ('f', 'p')
  AND (p.prosecdef OR p.prosrc ILIKE '%senha%')

ORDER BY 1, 2;
