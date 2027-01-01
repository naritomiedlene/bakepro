-- Relatórios de estoque por lote (2027-01-01)
-- NÃO RODE MAIS: substituído por estoque_lote_na_lista.sql (o relatório virou PDF na lista).
-- Rode DEPOIS de menu_fixo.sql e estoque.sql.
--
-- Inclui as duas funções no menu Relatórios e libera cada uma para os perfis que
-- já têm a tela de estoque correspondente. Não cria tabela nem mexe no estoque.
-- Pode rodar de novo: o que já foi mudado nas telas de acesso é mantido.

BEGIN;

WITH novas AS (
	INSERT INTO public.funcao (menuid, chave, nome, ordem)
	SELECT m.menuid, v.chave, v.nome, v.ordem
	FROM (VALUES
		('rel_estoque_produtos', 'Estoque de Produtos por lote', 70),
		('rel_estoque_producao', 'Estoque de Produção por lote', 80)
	) AS v(chave, nome, ordem)
	JOIN public.menu m ON m.chave = 'relatorios'
	ON CONFLICT (chave) DO NOTHING
	RETURNING funcaoid, chave
)
INSERT INTO public.perfilfuncao (perfilid, funcaoid, empresaid)
SELECT pf.perfilid, n.funcaoid, pf.empresaid
FROM novas n
JOIN public.funcao tela ON tela.chave = replace(n.chave, 'rel_', '')
JOIN public.perfilfuncao pf ON pf.funcaoid = tela.funcaoid
ON CONFLICT DO NOTHING;

COMMIT;

-- Conferência: 2 linhas, com os perfis que podem usar cada relatório.
SELECT f.nome AS relatorio, count(pf.perfilid) AS perfis, string_agg(p.nome, ', ' ORDER BY p.nome) AS lista
FROM public.funcao f
LEFT JOIN public.perfilfuncao pf ON pf.funcaoid = f.funcaoid
LEFT JOIN public.perfil p ON p.perfilid = pf.perfilid
WHERE f.chave IN ('rel_estoque_produtos', 'rel_estoque_producao')
GROUP BY f.funcaoid, f.nome, f.ordem
ORDER BY f.ordem;
