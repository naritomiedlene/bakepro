-- Estrutura do banco para gerar o diagrama (só lê, não altera nada).
--
-- Devolve UMA linha com UMA coluna (estrutura, em JSON) descrevendo as tabelas
-- do schema public: colunas, tipos, obrigatoriedade, PK, FK, unique, check e
-- índices. Não traz nenhum dado das tabelas.
--
-- Rode no SQL Editor do Supabase e use "Export" > "Download CSV".

SELECT jsonb_agg(
	jsonb_build_object(
		'tabela', c.relname,
		'descricao', obj_description(c.oid, 'pg_class'),
		'rls', c.relrowsecurity,
		'colunas', (
			SELECT jsonb_agg(jsonb_build_object(
				'nome', a.attname,
				'tipo', format_type(a.atttypid, a.atttypmod),
				'obrigatoria', a.attnotnull,
				'identity', a.attidentity <> '',
				'padrao', pg_get_expr(d.adbin, d.adrelid),
				'descricao', col_description(c.oid, a.attnum)
			) ORDER BY a.attnum)
			FROM pg_attribute a
			LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
			WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
		),
		'restricoes', (
			SELECT jsonb_agg(jsonb_build_object(
				'nome', k.conname,
				'tipo', k.contype,
				'colunas', (
					SELECT jsonb_agg(a.attname ORDER BY x.ord)
					FROM unnest(k.conkey) WITH ORDINALITY AS x(num, ord)
					JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = x.num
				),
				'tabela_ref', cf.relname,
				'schema_ref', nf.nspname,
				'definicao', pg_get_constraintdef(k.oid)
			) ORDER BY k.contype, k.conname)
			FROM pg_constraint k
			LEFT JOIN pg_class cf ON cf.oid = k.confrelid
			LEFT JOIN pg_namespace nf ON nf.oid = cf.relnamespace
			WHERE k.conrelid = c.oid AND k.contype IN ('p', 'f', 'u', 'c')
		),
		'indices', (
			SELECT jsonb_agg(jsonb_build_object(
				'nome', ci.relname,
				'unico', i.indisunique,
				'pk', i.indisprimary,
				'definicao', pg_get_indexdef(i.indexrelid)
			) ORDER BY ci.relname)
			FROM pg_index i
			JOIN pg_class ci ON ci.oid = i.indexrelid
			WHERE i.indrelid = c.oid
		)
	) ORDER BY c.relname
) AS estrutura
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p');
