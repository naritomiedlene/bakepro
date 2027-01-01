-- Menu Estoque (2027-01-01)
-- Rode DEPOIS de menu_fixo.sql e estoque.sql.
--
-- Cria o menu "Estoque", entre Operacional e Relatórios, e leva para ele as
-- telas Estoque de Produção e Estoque de Produtos. O que cada perfil pode
-- acessar NÃO muda e o estoque não é tocado: só muda o menu onde elas aparecem.
--
-- Pode rodar de novo: só move o que ainda está em Operacional, então o que já
-- foi mudado na tela "Funcionalidades e menus" é mantido.

BEGIN;

INSERT INTO public.menu (chave, nome, ordem) VALUES ('estoque', 'Estoque', 35)
ON CONFLICT (chave) DO NOTHING;

UPDATE public.funcao f
SET menuid = novo.menuid, grupo = NULL, ordem = v.ordem
FROM (VALUES
	('estoque_producao', 10),
	('estoque_produtos', 20)
) AS v(chave, ordem),
public.menu novo, public.menu antigo
WHERE f.chave = v.chave
  AND novo.chave = 'estoque'
  AND antigo.chave = 'operacional'
  AND f.menuid = antigo.menuid;

COMMIT;

-- Conferência: 5 menus; o Estoque com "Estoque de Produção, Estoque de Produtos".
SELECT m.ordem, m.nome AS menu, count(f.funcaoid) AS funcoes,
       string_agg(f.nome, ', ' ORDER BY f.ordem) AS lista
FROM public.menu m
LEFT JOIN public.funcao f ON f.menuid = m.menuid
GROUP BY m.menuid, m.ordem, m.nome
ORDER BY m.ordem;
