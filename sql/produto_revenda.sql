-- Produto de revenda (2026-12-28): refrigerante, água, café pronto...
--
-- Cria:
--   * produto.tipo: F = fabricado (padrão, todos os atuais) ou R = revenda;
--   * produto.itemid: o item comprado que o produto de revenda vende. O custo
--     do produto é o custo de 1 unidade de uso do item;
--   * tipo de item 5 = Revenda, para separar esses itens dos ingredientes;
--   * regras: revenda exige item da mesma empresa e não tem receita; fabricado
--     não tem item;
--   * foto dos custos do pedido (lucro do Faturamento) com o custo da revenda.
--
-- Nenhum produto, pedido ou foto existente muda.
-- As tabelas já têm RLS; colunas novas não precisam de política.
-- Pode rodar mais de uma vez. Rode tudo de uma vez no SQL Editor do Supabase.

BEGIN;

-- 1. Tipo de item "Revenda" (o app usa o número 5) ---------------------------

DO $$
DECLARE
	v_nome text;
BEGIN
	SELECT nome INTO v_nome FROM public.tipoitem WHERE tipoitemid = 5;
	IF v_nome IS NULL THEN
		IF EXISTS (SELECT 1 FROM public.tipoitem WHERE lower(btrim(nome)) = 'revenda') THEN
			RAISE EXCEPTION 'Já existe um tipo de item "Revenda" com outro número. Nada foi alterado.';
		END IF;
		INSERT INTO public.tipoitem (tipoitemid, nome) VALUES (5, 'Revenda');
		-- O próximo tipo criado pelo app não pode repetir o número 5.
		PERFORM setval('public.tipoitem_tipoitemid_seq',
			greatest((SELECT max(tipoitemid) FROM public.tipoitem),
			         (SELECT last_value FROM public.tipoitem_tipoitemid_seq)));
	ELSIF lower(btrim(v_nome)) <> 'revenda' THEN
		RAISE EXCEPTION 'O tipo de item 5 já existe com o nome "%". Nada foi alterado.', v_nome;
	END IF;
END $$;

-- 2. Colunas -----------------------------------------------------------------

ALTER TABLE public.produto ADD COLUMN IF NOT EXISTS tipo char(1) NOT NULL DEFAULT 'F';
ALTER TABLE public.produto ADD COLUMN IF NOT EXISTS itemid bigint NULL;

COMMENT ON COLUMN public.produto.tipo IS 'F = fabricado (custo das receitas); R = revenda (custo do item comprado).';
COMMENT ON COLUMN public.produto.itemid IS 'Item comprado que o produto de revenda vende (1 unidade de uso). Vazio no fabricado.';

DO $$
BEGIN
	IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_produto_item') THEN
		ALTER TABLE public.produto ADD CONSTRAINT fk_produto_item
			FOREIGN KEY (itemid) REFERENCES public.item (itemid) ON DELETE RESTRICT;
	END IF;
	IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_produto_tipo_item') THEN
		ALTER TABLE public.produto ADD CONSTRAINT ck_produto_tipo_item
			CHECK ((tipo = 'F' AND itemid IS NULL) OR (tipo = 'R' AND itemid IS NOT NULL));
	END IF;
END $$;
CREATE INDEX IF NOT EXISTS ixfk_produto_item ON public.produto (itemid);

-- 3. Regras ------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.app_produto_revenda()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	IF NEW.tipo = 'F' THEN
		NEW.itemid := NULL;
		RETURN NEW;
	END IF;
	IF NEW.itemid IS NULL THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Produto de revenda: escolha o item comprado.';
	END IF;
	IF NOT EXISTS (SELECT 1 FROM item i WHERE i.itemid = NEW.itemid AND i.empresaid = NEW.empresaid) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'O item e o produto precisam ser da mesma empresa.';
	END IF;
	IF TG_OP = 'UPDATE' AND EXISTS (SELECT 1 FROM produtoreceita x WHERE x.produtoid = NEW.produtoid) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001',
			MESSAGE = 'Este produto tem receitas. Exclua as receitas dele antes de mudar para Revenda.';
	END IF;
	-- 1 produto = 1 unidade do item.
	NEW.qtdproduzida := 1;
	RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_produto_revenda ON public.produto;
CREATE TRIGGER trg_produto_revenda
	BEFORE INSERT OR UPDATE OF tipo, itemid, empresaid, qtdproduzida ON public.produto
	FOR EACH ROW EXECUTE FUNCTION public.app_produto_revenda();

CREATE OR REPLACE FUNCTION public.app_produtoreceita_so_fabricado()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	IF EXISTS (SELECT 1 FROM produto p WHERE p.produtoid = NEW.produtoid AND p.tipo = 'R') THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Produto de revenda não tem receita.';
	END IF;
	RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_produtoreceita_so_fabricado ON public.produtoreceita;
CREATE TRIGGER trg_produtoreceita_so_fabricado
	BEFORE INSERT OR UPDATE OF produtoid ON public.produtoreceita
	FOR EACH ROW EXECUTE FUNCTION public.app_produtoreceita_so_fabricado();

REVOKE ALL ON FUNCTION public.app_produto_revenda() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.app_produtoreceita_so_fabricado() FROM PUBLIC, anon, authenticated;

-- 4. Foto dos custos do pedido (igual à de pedido_foto_custos.sql, com a
--    revenda em 'produtoreceita') --------------------------------------------

CREATE OR REPLACE FUNCTION public.app_gravar_pedidofoto(p_pedidoid bigint)
RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_empresaid bigint;
	v_kits bigint[];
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
	-- Pedido novo: os kits entram logo depois, e cada um refaz a foto.
	IF v_kits IS NULL THEN
		RETURN;
	END IF;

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
			WHERE x.produtoid IN (SELECT kp.produtoid FROM kitproduto kp WHERE kp.kitid = ANY (v_kits))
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
			  AND pr.produtoid IN (SELECT kp.produtoid FROM kitproduto kp WHERE kp.kitid = ANY (v_kits))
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

COMMIT;

-- Faz a API enxergar as colunas novas na hora.
NOTIFY pgrst, 'reload schema';

-- Conferência: colunas = 2, gatilhos = 2, tipo_item = Revenda, revendas = 0.
SELECT
	(SELECT count(*) FROM information_schema.columns
	 WHERE table_schema = 'public' AND table_name = 'produto' AND column_name IN ('tipo', 'itemid')) AS colunas,
	(SELECT count(*) FROM pg_trigger
	 WHERE tgname IN ('trg_produto_revenda', 'trg_produtoreceita_so_fabricado')) AS gatilhos,
	(SELECT nome FROM public.tipoitem WHERE tipoitemid = 5) AS tipo_item,
	(SELECT count(*) FROM public.produto WHERE tipo = 'R') AS revendas;
