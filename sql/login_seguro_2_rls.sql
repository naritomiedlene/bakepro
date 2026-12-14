-- =============================================================================
-- ATENÇÃO: JÁ APLICADO NO BANCO EM 2026-12-10. NÃO RODE DE NOVO.
-- Este arquivo fica só como registro. Rodar de novo dá erro (a coluna
-- usuario.senha não existe mais) e, se passasse, a parte 6 obrigaria TODOS os
-- usuários a trocar a senha. Para ligar RLS numa tabela nova, coloque as regras
-- no próprio SQL que cria a tabela (ex.: sql/compras_2_cartao_e_pagamento.sql).
-- =============================================================================
--
-- Login seguro — fase 2: regras de acesso (RLS) (2026-12-10).
--
-- Rode SÓ depois da fase 1 (sql/login_seguro_1_contas.sql), das funções
-- publicadas e de ter entrado no app novo com sucesso.
--
-- Depois deste script:
--   * sem login (chave anon) ninguém lê nem grava nada;
--   * cada usuário só vê e grava dados da própria empresa; o tipo A, todas;
--   * tabelas filhas sem empresaid (compraitem, ingrediente...) seguem a
--     empresa da tabela mãe;
--   * tabelas gerais (uf, unidade, tipoitem, delivery, adquirente...) são
--     lidas por todos os logados e alteradas só pelo administrador geral (A),
--     porque valem para todas as empresas;
--   * usuario: cada um vê os da própria empresa; só administradores
--     cadastram/alteram/excluem, e o tipo E nunca mexe em administrador geral;
--   * empresa: cadastrar/excluir só o tipo A; alterar, o A ou o E da empresa;
--   * todos terão que trocar a senha no próximo login, e as senhas antigas
--     (em texto) são apagadas da tabela usuario.
--
-- Funções SECURITY DEFINER e Edge Functions (chave de serviço) não passam
-- pelas regras. Gatilhos comuns passam, mas só mexem na mesma empresa.
--
-- TABELA NOVA criada depois disto nasce SEM RLS (aberta): ligue o RLS e
-- crie a política no mesmo script que cria a tabela.
--
-- Rode tudo de uma vez no SQL Editor do Supabase.

-- Pode acessar a empresa? (linha sem empresa = dado geral, só leitura)
CREATE OR REPLACE FUNCTION public.app_pode_empresa(p_empresaid bigint)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
	SELECT public.app_is_super_admin()
	    OR (p_empresaid IS NOT NULL AND p_empresaid = public.app_empresa_id())
$$;

REVOKE ALL ON FUNCTION public.app_pode_empresa(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.app_pode_empresa(bigint) TO authenticated;

-- 1. Tabelas com empresaid ---------------------------------------------------

DO $$
DECLARE
	t text;
BEGIN
	FOREACH t IN ARRAY ARRAY[
		'cartaopagamento', 'categoria', 'classificacaokit', 'cliente', 'clienteendereco', 'compra',
		'configuracao', 'despesafixa', 'despesavariavel', 'empresadelivery',
		'empresasetup', 'entregarapida', 'estoque', 'estoqueprod', 'fornecedor',
		'item', 'itemimagem', 'kit', 'kitimagem', 'kitpreco', 'marca', 'pedido', 'pedidokit',
		'produto', 'produtoimagem', 'receita', 'tipoendereco', 'totaldespesas',
		'vendadireta'
	] LOOP
		EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
		EXECUTE format('DROP POLICY IF EXISTS empresa_ler ON public.%I', t);
		EXECUTE format('DROP POLICY IF EXISTS empresa_gravar ON public.%I', t);
		EXECUTE format(
			'CREATE POLICY empresa_ler ON public.%I FOR SELECT TO authenticated
			 USING (empresaid IS NULL OR public.app_pode_empresa(empresaid))', t);
		EXECUTE format(
			'CREATE POLICY empresa_gravar ON public.%I FOR ALL TO authenticated
			 USING (public.app_pode_empresa(empresaid))
			 WITH CHECK (public.app_pode_empresa(empresaid))', t);
	END LOOP;
END $$;

-- 2. Tabelas filhas (sem empresaid): seguem a tabela mãe ---------------------
-- O EXISTS na mãe já passa pela regra da mãe (só enxerga a própria empresa).

DO $$
DECLARE
	r record;
BEGIN
	FOR r IN
		SELECT * FROM (VALUES
			-- filha,             coluna,          mãe,           id da mãe
			('compraitem',         'compraid',      'compra',      'compraid'),
			('pagamentoparcelado', 'compraid',      'compra',      'compraid'),
			('embalagemcompra',    'itemid',        'item',        'itemid'),
			('itemcustohistorico', 'itemid',        'item',        'itemid'),
			('itemapelido',        'itemid',        'item',        'itemid'),
			('embalagemdescricao', 'embalagemcompraid', 'embalagemcompra', 'embalagemcompraid'),
			('estoquelote',        'estoqueid',     'estoque',     'estoqueid'),
			('ingrediente',        'receitaid',     'receita',     'receitaid'),
			('material',           'receitaid',     'receita',     'receitaid'),
			('kitembalagem',       'kitid',         'kit',         'kitid'),
			('kitproduto',         'kitid',         'kit',         'kitid'),
			('loteprod',           'estoqueprodid', 'estoqueprod', 'estoqueprodid'),
			('produtoreceita',     'produtoid',     'produto',     'produtoid'),
			('vendadiretakit',     'vendadiretaid', 'vendadireta', 'vendadiretaid')
		) AS v(filha, coluna, mae, idmae)
	LOOP
		EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', r.filha);
		EXECUTE format('DROP POLICY IF EXISTS empresa_pela_mae ON public.%I', r.filha);
		EXECUTE format(
			'CREATE POLICY empresa_pela_mae ON public.%1$I FOR ALL TO authenticated
			 USING (EXISTS (SELECT 1 FROM public.%3$I m WHERE m.%4$I = %1$I.%2$I))
			 WITH CHECK (EXISTS (SELECT 1 FROM public.%3$I m WHERE m.%4$I = %1$I.%2$I))',
			r.filha, r.coluna, r.mae, r.idmae);
	END LOOP;
END $$;

-- 3. Tabelas gerais (valem para todas as empresas) ---------------------------

DO $$
DECLARE
	t text;
BEGIN
	FOREACH t IN ARRAY ARRAY[
		'adquirente', 'taxaadquirente', 'delivery', 'parcela', 'statusencomenda',
		'tipoitem', 'uf', 'unidade'
	] LOOP
		EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
		EXECUTE format('DROP POLICY IF EXISTS geral_ler ON public.%I', t);
		EXECUTE format('DROP POLICY IF EXISTS geral_gravar ON public.%I', t);
		EXECUTE format(
			'CREATE POLICY geral_ler ON public.%I FOR SELECT TO authenticated USING (true)', t);
		EXECUTE format(
			'CREATE POLICY geral_gravar ON public.%I FOR ALL TO authenticated
			 USING (public.app_is_super_admin()) WITH CHECK (public.app_is_super_admin())', t);
	END LOOP;
END $$;

-- 4. empresa -----------------------------------------------------------------

ALTER TABLE public.empresa ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS empresa_ler ON public.empresa;
DROP POLICY IF EXISTS empresa_incluir ON public.empresa;
DROP POLICY IF EXISTS empresa_alterar ON public.empresa;
DROP POLICY IF EXISTS empresa_excluir ON public.empresa;

CREATE POLICY empresa_ler ON public.empresa FOR SELECT TO authenticated
	USING (public.app_pode_empresa(empresaid));
CREATE POLICY empresa_incluir ON public.empresa FOR INSERT TO authenticated
	WITH CHECK (public.app_is_super_admin());
CREATE POLICY empresa_alterar ON public.empresa FOR UPDATE TO authenticated
	USING (public.app_is_admin() AND public.app_pode_empresa(empresaid))
	WITH CHECK (public.app_is_admin() AND public.app_pode_empresa(empresaid));
CREATE POLICY empresa_excluir ON public.empresa FOR DELETE TO authenticated
	USING (public.app_is_super_admin());

-- 5. usuario -----------------------------------------------------------------

ALTER TABLE public.usuario ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS usuario_ler ON public.usuario;
DROP POLICY IF EXISTS usuario_gravar ON public.usuario;

CREATE POLICY usuario_ler ON public.usuario FOR SELECT TO authenticated
	USING (authid = auth.uid() OR public.app_pode_empresa(empresaid));

-- Administrador: A em qualquer empresa; E só na própria e nunca com tipo A.
CREATE POLICY usuario_gravar ON public.usuario FOR ALL TO authenticated
	USING (
		public.app_is_super_admin()
		OR (public.app_is_admin() AND empresaid = public.app_empresa_id()
		    AND upper(trim(coalesce(tipousuario, ''))) <> 'A')
	)
	WITH CHECK (
		public.app_is_super_admin()
		OR (public.app_is_admin() AND empresaid = public.app_empresa_id()
		    AND upper(trim(coalesce(tipousuario, ''))) <> 'A')
	);

-- 6. Senhas antigas: apaga o texto e força a troca no próximo login ----------

UPDATE public.usuario SET senha = NULL, dataprimeiroacesso = NULL;

-- Conferência: toda tabela do schema public deve estar com RLS ligado.
SELECT c.relname AS tabela_sem_rls
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') AND NOT c.relrowsecurity
ORDER BY 1;
