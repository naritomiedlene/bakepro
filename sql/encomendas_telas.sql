-- =============================================================================
-- BakePro - Encomendas: menu do app, tipos da empresa nova e foto dos custos.
-- Rode DEPOIS de encomendas.sql, tudo de uma vez, no SQL Editor do Supabase.
-- Pode ser rodado mais de uma vez. Não altera nem apaga pedidos.
-- =============================================================================

BEGIN;

-- 1. Funções no menu ------------------------------------------------------------

-- Só na primeira vez elas são liberadas aos perfis; depois disso vale o que
-- foi marcado na tela "Funções do perfil".
WITH novas AS (
	INSERT INTO public.funcao (menuid, chave, nome, grupo, ordem)
	SELECT m.menuid, v.chave, v.nome, v.grupo, v.ordem
	FROM (VALUES
		('encomenda',     'Encomendas',        'operacional', NULL,                      15),
		('tipoencomenda', 'Tipo de Encomenda', 'cadastros',   'Cadastros operacionais', 265)
	) AS v(chave, nome, menu, grupo, ordem)
	JOIN public.menu m ON m.chave = v.menu
	ON CONFLICT (chave) DO NOTHING
	RETURNING funcaoid
)
INSERT INTO public.perfilfuncao (perfilid, funcaoid, empresaid)
SELECT p.perfilid, n.funcaoid, p.empresaid
FROM novas n
CROSS JOIN public.perfil p
-- Quem já usa Pedidos passa a usar Encomendas.
WHERE p.tipo = 'P'
   OR EXISTS (SELECT 1 FROM public.perfilfuncao pf
              JOIN public.funcao f ON f.funcaoid = pf.funcaoid
              WHERE pf.perfilid = p.perfilid AND f.chave = 'pedido')
ON CONFLICT DO NOTHING;

-- 2. Empresa nova já nasce com os quatro tipos --------------------------------------

CREATE OR REPLACE FUNCTION public.app_empresa_tipos_encomenda()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	INSERT INTO tipoencomenda
		(empresaid, nome, percentualsinalminimo, percentualsinalsugerido, antecedenciaminimadias,
		 diasquitacaosaldo, diascancelamento, percentualretencao)
	VALUES
		(NEW.empresaid, 'Encomenda pequena',     30, 50,  3,  0,  2, 50),
		(NEW.empresaid, 'Festa ou evento',       50, 50, 15,  3, 10, 50),
		(NEW.empresaid, 'Casamento',             30, 50, 60, 15, 30, 50),
		(NEW.empresaid, 'Produto personalizado', 50, 50,  7,  0,  5, 50)
	ON CONFLICT (empresaid, nome) DO NOTHING;
	RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.app_empresa_tipos_encomenda() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_empresa_tipos_encomenda ON public.empresa;
CREATE TRIGGER trg_empresa_tipos_encomenda
	AFTER INSERT ON public.empresa
	FOR EACH ROW EXECUTE FUNCTION public.app_empresa_tipos_encomenda();

-- 3. Foto dos custos (igual à de produto_revenda.sql, com os produtos avulsos) ---

CREATE OR REPLACE FUNCTION public.app_gravar_pedidofoto(p_pedidoid bigint)
RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_empresaid bigint;
	v_kits bigint[];
	v_avulsos bigint[];
	v_produtos bigint[];
	v_dados jsonb;
BEGIN
	SELECT p.empresaid INTO v_empresaid FROM pedido p WHERE p.pedidoid = p_pedidoid;
	IF NOT FOUND THEN
		RETURN;
	END IF;

	-- Só kits da própria empresa do pedido.
	SELECT array_agg(DISTINCT k.kitid) INTO v_kits
	FROM pedidokit pk
	JOIN kit k ON k.kitid = pk.kitid AND k.empresaid = v_empresaid
	WHERE pk.pedidoid = p_pedidoid;
	-- Encomenda: produtos vendidos avulsos.
	SELECT array_agg(DISTINCT x.produtoid) INTO v_avulsos
	FROM pedidoproduto x
	JOIN produto pr ON pr.produtoid = x.produtoid AND pr.empresaid = v_empresaid
	WHERE x.pedidoid = p_pedidoid;
	-- Pedido novo: os itens entram logo depois, e cada um refaz a foto.
	IF v_kits IS NULL AND v_avulsos IS NULL
	   AND NOT EXISTS (SELECT 1 FROM pedidoadicional a WHERE a.pedidoid = p_pedidoid) THEN
		RETURN;
	END IF;
	v_kits := coalesce(v_kits, '{}');
	v_avulsos := coalesce(v_avulsos, '{}');
	-- Todos os produtos da foto: os dos kits e os avulsos.
	SELECT coalesce(array_agg(DISTINCT t.produtoid), '{}') INTO v_produtos
	FROM (
		SELECT kp.produtoid FROM kitproduto kp WHERE kp.kitid = ANY (v_kits)
		UNION
		SELECT unnest(v_avulsos)
	) t;

	v_dados := jsonb_build_object(
		'kitproduto', (
			SELECT coalesce(jsonb_agg(jsonb_build_object(
				'kitid', kp.kitid,
				'produtoid', kp.produtoid,
				'quantidade', kp.quantidade,
				'produto', jsonb_build_object(
					'nome', pr.nome,
					'qtdproduzida', pr.qtdproduzida,
					'categoria', CASE WHEN c.categoriaid IS NULL THEN NULL ELSE jsonb_build_object(
						'categoriaid', c.categoriaid,
						'nome', c.nome,
						'percentualrateiodespesa', c.percentualrateiodespesa,
						'quantidadeproducaomes', c.quantidadeproducaomes
					) END
				)) ORDER BY kp.kitprodutoid), '[]'::jsonb)
			FROM kitproduto kp
			JOIN produto pr ON pr.produtoid = kp.produtoid
			LEFT JOIN categoria c ON c.categoriaid = pr.categoriaid
			WHERE kp.kitid = ANY (v_kits)
		) || (
			-- Produto avulso: um "kit" de número negativo com 1 unidade dele
			-- (VendasReport.kitDoProdutoAvulso, no app).
			SELECT coalesce(jsonb_agg(jsonb_build_object(
				'kitid', -pr.produtoid,
				'produtoid', pr.produtoid,
				'quantidade', 1,
				'produto', jsonb_build_object(
					'nome', pr.nome,
					'qtdproduzida', pr.qtdproduzida,
					'categoria', CASE WHEN c.categoriaid IS NULL THEN NULL ELSE jsonb_build_object(
						'categoriaid', c.categoriaid,
						'nome', c.nome,
						'percentualrateiodespesa', c.percentualrateiodespesa,
						'quantidadeproducaomes', c.quantidadeproducaomes
					) END
				)) ORDER BY pr.produtoid), '[]'::jsonb)
			FROM produto pr
			LEFT JOIN categoria c ON c.categoriaid = pr.categoriaid
			WHERE pr.produtoid = ANY (v_avulsos)
		),
		'kitembalagem', (
			SELECT coalesce(jsonb_agg(jsonb_build_object(
				'kitid', ke.kitid,
				'itemid', ke.itemid,
				'quantidade', ke.quantidade,
				'item', jsonb_build_object('nome', i.nome, 'custounitario', i.custounitario)
			) ORDER BY ke.kitembalagemid), '[]'::jsonb)
			FROM kitembalagem ke
			JOIN item i ON i.itemid = ke.itemid
			WHERE ke.kitid = ANY (v_kits)
		),
		'produtoreceita', (
			SELECT coalesce(jsonb_agg(jsonb_build_object(
				'produtoid', x.produtoid,
				'receitaid', x.receitaid,
				'quantidadereceita', x.quantidadereceita,
				'receita', jsonb_build_object(
					'nome', r.nome,
					'custoreceita', r.custoreceita,
					'qtdreceita', r.qtdreceita,
					'unidade', jsonb_build_object('unidade', u.unidade)
				)) ORDER BY x.produtoreceitaid), '[]'::jsonb)
			FROM produtoreceita x
			JOIN receita r ON r.receitaid = x.receitaid
			LEFT JOIN unidade u ON u.unidadeid = r.unidadeid
			WHERE x.produtoid = ANY (v_produtos)
		) || (
			-- Revenda: o item comprado entra como uma "receita" de 1 unidade
			-- (receitaid negativo), no mesmo formato que o app usa.
			SELECT coalesce(jsonb_agg(jsonb_build_object(
				'produtoid', pr.produtoid,
				'receitaid', -i.itemid,
				'quantidadereceita', 1,
				'receita', jsonb_build_object(
					'nome', i.nome,
					'custoreceita', i.custounitario,
					'qtdreceita', 1,
					'unidade', jsonb_build_object('unidade', u.unidade)
				)) ORDER BY pr.produtoid), '[]'::jsonb)
			FROM produto pr
			JOIN item i ON i.itemid = pr.itemid
			LEFT JOIN unidade u ON u.unidadeid = i.unidadeid
			WHERE pr.tipo = 'R'
			  AND pr.produtoid = ANY (v_produtos)
		),
		'empresasetup', (
			SELECT jsonb_build_object(
				'imposto', s.imposto,
				'taxaadm', s.taxaadm,
				'taxamotoboy', s.taxamotoboy,
				'taxapix', s.taxapix,
				'taxacartaocredito', s.taxacartaocredito)
			FROM empresasetup s
			WHERE s.empresaid = v_empresaid
			LIMIT 1
		),
		'despesafixa', (
			SELECT coalesce(jsonb_agg(jsonb_build_object(
				'despesafixaid', d.despesafixaid,
				'nome', d.nome,
				'valormensal', d.valormensal
			) ORDER BY d.despesafixaid), '[]'::jsonb)
			FROM despesafixa d
			WHERE d.empresaid = v_empresaid AND d.status = 'A'
		),
		'despesavariavel', (
			SELECT coalesce(jsonb_agg(jsonb_build_object(
				'despesavariavelid', d.despesavariavelid,
				'valormensal', d.valormensal,
				'item', jsonb_build_object('nome', i.nome)
			) ORDER BY d.despesavariavelid), '[]'::jsonb)
			FROM despesavariavel d
			LEFT JOIN item i ON i.itemid = d.itemid
			WHERE d.empresaid = v_empresaid AND d.status = 'A'
		)
	);

	INSERT INTO pedidofoto (pedidoid, empresaid, datafoto, dados)
	VALUES (p_pedidoid, v_empresaid, now() AT TIME ZONE 'America/Sao_Paulo', v_dados)
	ON CONFLICT (pedidoid) DO UPDATE
	SET empresaid = excluded.empresaid, datafoto = excluded.datafoto, dados = excluded.dados;
END;
$$;

REVOKE ALL ON FUNCTION public.app_gravar_pedidofoto(bigint) FROM PUBLIC, anon, authenticated;

-- Produto incluído em encomenda já confirmada: refaz a foto, como nos kits.
CREATE OR REPLACE FUNCTION public.app_pedidoproduto_foto()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	IF TG_OP = 'UPDATE' THEN
		IF NEW.produtoid IS NOT DISTINCT FROM OLD.produtoid THEN
			RETURN NULL;
		END IF;
	END IF;
	BEGIN
		IF EXISTS (SELECT 1 FROM pedido p WHERE p.pedidoid = NEW.pedidoid AND p.status IN ('E', 'D', 'X')) THEN
			PERFORM public.app_gravar_pedidofoto(NEW.pedidoid);
		END IF;
	EXCEPTION WHEN OTHERS THEN
		RAISE WARNING 'Foto dos custos do pedido % falhou: %', NEW.pedidoid, SQLERRM;
	END;
	RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.app_pedidoproduto_foto() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pedidoproduto_foto ON public.pedidoproduto;
CREATE TRIGGER trg_pedidoproduto_foto
	AFTER INSERT OR UPDATE OF produtoid ON public.pedidoproduto
	FOR EACH ROW EXECUTE FUNCTION public.app_pedidoproduto_foto();

COMMIT;

NOTIFY pgrst, 'reload schema';

-- Conferência: 2 linhas, com os perfis que enxergam cada tela.
SELECT f.nome AS tela, m.nome AS menu, f.ordem,
       (SELECT count(*) FROM public.perfilfuncao pf WHERE pf.funcaoid = f.funcaoid) AS perfis
FROM public.funcao f
JOIN public.menu m ON m.menuid = f.menuid
WHERE f.chave IN ('encomenda', 'tipoencomenda')
ORDER BY f.ordem;
