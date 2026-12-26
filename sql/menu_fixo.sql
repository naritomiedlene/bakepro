-- Menu fixo com quatro itens (2026-12-26)
-- Rode DEPOIS de controle_acesso.sql.
--
--   1. Controle de Acesso: perfil, funções do perfil, usuário e a tela que
--      define onde cada funcionalidade aparece
--   2. Cadastros: os antigos Cadastros básicos e Cadastros operacionais
--   3. Operacional: pedidos, compras, vendas, PCP, estoques e listas
--   4. Relatórios
--
-- O que cada perfil pode acessar NÃO muda: só muda o menu onde a função
-- aparece. Os nove menus antigos são apagados depois de esvaziados.
--
-- Pode rodar de novo: o que já foi mudado pela tela "Funcionalidades e menus"
-- é mantido. Está em transação: se der erro, nada é gravado.

BEGIN;

-- 1. Colunas novas -----------------------------------------------------------

ALTER TABLE public.funcao ADD COLUMN IF NOT EXISTS grupo varchar(40) NULL;
ALTER TABLE public.funcao ADD COLUMN IF NOT EXISTS exibirmenu boolean NOT NULL DEFAULT true;

COMMENT ON COLUMN public.funcao.grupo      IS 'Subtítulo que agrupa as funções dentro do menu (opcional).';
COMMENT ON COLUMN public.funcao.exibirmenu IS 'false = a função não aparece no menu (o acesso continua sendo o do perfil).';

-- 2. Os quatro menus ---------------------------------------------------------

INSERT INTO public.menu (chave, nome, ordem) VALUES
	('controle_acesso', 'Controle de Acesso', 10),
	('cadastros',       'Cadastros',          20),
	('operacional',     'Operacional',        30),
	('relatorios',      'Relatórios',         40)
ON CONFLICT (chave) DO UPDATE SET nome = EXCLUDED.nome, ordem = EXCLUDED.ordem;

-- 3. Funções que ainda estão nos menus antigos vão para os novos -------------

UPDATE public.funcao f
SET menuid = novo.menuid, grupo = v.grupo, ordem = v.ordem
FROM (VALUES
	('perfil',                'controle_acesso', NULL, 10),
	('usuario',               'controle_acesso', NULL, 30),
	('empresa',               'cadastros', 'Cadastros básicos', 10),
	('marca',                 'cadastros', 'Cadastros básicos', 20),
	('fornecedor',            'cadastros', 'Cadastros básicos', 30),
	('cartaopagamento',       'cadastros', 'Cadastros básicos', 40),
	('unidade',               'cadastros', 'Cadastros básicos', 50),
	('rateiodespesa',         'cadastros', 'Cadastros básicos', 60),
	('despesavariavel',       'cadastros', 'Cadastros básicos', 70),
	('categoria',             'cadastros', 'Cadastros básicos', 80),
	('tipoendereco',          'cadastros', 'Cadastros básicos', 90),
	('delivery',              'cadastros', 'Cadastros básicos', 100),
	('empresataxas',          'cadastros', 'Cadastros básicos', 110),
	('item',                  'cadastros', 'Cadastros operacionais', 210),
	('receita',               'cadastros', 'Cadastros operacionais', 220),
	('produto',               'cadastros', 'Cadastros operacionais', 230),
	('kit',                   'cadastros', 'Cadastros operacionais', 240),
	('classificacaokit',      'cadastros', 'Cadastros operacionais', 250),
	('cliente',               'cadastros', 'Cadastros operacionais', 260),
	('empresadelivery',       'cadastros', 'Cadastros operacionais', 270),
	('entregarapida',         'cadastros', 'Cadastros operacionais', 280),
	('configuracoes',         'cadastros', 'Cadastros operacionais', 290),
	('pedido',                'operacional', NULL, 10),
	('compra',                'operacional', NULL, 20),
	('vendas',                'operacional', NULL, 30),
	('pcp',                   'operacional', NULL, 40),
	('estoque_producao',      'operacional', NULL, 50),
	('estoque_produtos',      'operacional', NULL, 60),
	('lista_itens',           'operacional', 'Listas', 110),
	('precificacao_produtos', 'operacional', 'Listas', 120)
) AS v(chave, menu, grupo, ordem)
JOIN public.menu novo ON novo.chave = v.menu,
public.menu antigo
WHERE f.chave = v.chave
  AND antigo.menuid = f.menuid
  AND antigo.chave IN ('cadastros_basicos', 'cadastros_operacionais', 'listas', 'compras',
                       'estoque_producao', 'estoque_produtos', 'pedidos', 'pcp', 'vendas');

DELETE FROM public.menu m
WHERE m.chave IN ('cadastros_basicos', 'cadastros_operacionais', 'listas', 'compras',
                  'estoque_producao', 'estoque_produtos', 'pedidos', 'pcp', 'vendas')
  AND NOT EXISTS (SELECT 1 FROM public.funcao f WHERE f.menuid = m.menuid);

-- 4. Funções novas -----------------------------------------------------------
-- "Funções do perfil" vai para quem já tem "Perfil de acesso"; "Funcionalidades
-- e menus" vale para todas as empresas, então é só da plataforma (perfil P).

WITH novas AS (
	INSERT INTO public.funcao (menuid, chave, nome, ordem)
	SELECT m.menuid, v.chave, v.nome, v.ordem
	FROM (VALUES
		('perfilfuncao', 'Funções do perfil',       20),
		('funcao',       'Funcionalidades e menus', 40)
	) AS v(chave, nome, ordem)
	JOIN public.menu m ON m.chave = 'controle_acesso'
	ON CONFLICT (chave) DO NOTHING
	RETURNING funcaoid, chave
)
INSERT INTO public.perfilfuncao (perfilid, funcaoid, empresaid)
SELECT p.perfilid, n.funcaoid, p.empresaid
FROM novas n
JOIN public.perfil p
  ON p.tipo = 'P'
  OR (p.tipo = 'A' AND n.chave = 'perfilfuncao'
      AND EXISTS (SELECT 1 FROM public.perfilfuncao pf
                  JOIN public.funcao f ON f.funcaoid = pf.funcaoid
                  WHERE pf.perfilid = p.perfilid AND f.chave = 'perfil'))
ON CONFLICT DO NOTHING;

-- 5. Perfis de empresa nova: mesma regra, com as funções novas ---------------

CREATE OR REPLACE FUNCTION public.app_criar_perfis_padrao(p_empresaid bigint, p_plataforma boolean)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	r record;
	v_id bigint;
BEGIN
	FOR r IN
		SELECT * FROM (VALUES
			('P', 'Administrador da Plataforma'),
			('A', 'Administrador da Empresa'),
			('U', 'Usuário')
		) AS v(tipo, nome)
		WHERE v.tipo <> 'P' OR p_plataforma
	LOOP
		v_id := NULL;
		INSERT INTO perfil (empresaid, nome, tipo) VALUES (p_empresaid, r.nome, r.tipo)
		ON CONFLICT (empresaid, nome) DO NOTHING
		RETURNING perfilid INTO v_id;

		IF v_id IS NOT NULL THEN
			INSERT INTO perfilfuncao (perfilid, funcaoid, empresaid)
			SELECT v_id, f.funcaoid, p_empresaid
			FROM funcao f
			WHERE r.tipo = 'P'
			   OR (r.tipo = 'A' AND f.chave NOT IN ('delivery', 'funcao'))
			   OR (r.tipo = 'U' AND f.chave NOT IN (
			        'empresa', 'usuario', 'perfil', 'perfilfuncao', 'funcao', 'delivery', 'empresataxas',
			        'empresadelivery', 'entregarapida', 'configuracoes', 'rel_faturamento_lucro',
			        'rel_custo_preco_produtos', 'rel_variacao_frete'));
		END IF;
	END LOOP;
END $$;

REVOKE ALL ON FUNCTION public.app_criar_perfis_padrao(bigint, boolean) FROM PUBLIC, anon, authenticated;

COMMIT;

NOTIFY pgrst, 'reload schema';

-- Conferência: 4 menus, com 4, 20, 8 e 6 funções.
SELECT m.ordem, m.nome AS menu, count(f.funcaoid) AS funcoes,
       string_agg(f.nome, ', ' ORDER BY f.ordem) AS lista
FROM public.menu m
LEFT JOIN public.funcao f ON f.menuid = m.menuid
GROUP BY m.menuid, m.ordem, m.nome
ORDER BY m.ordem;
