-- =============================================================================
-- ATENÇÃO: app_gravar_pedidofoto foi atualizada em sql/produto_revenda.sql.
-- Se rodar este script de novo, rode aquele em seguida.
-- Pedido: foto dos custos e das taxas quando o pedido é pago (2026-12-19)
-- -----------------------------------------------------------------------------
-- O Faturamento calculava o lucro com os cadastros de HOJE: mudar o aluguel, o
-- preço de um ingrediente ou a produção da categoria mudava o lucro dos pedidos
-- antigos. Agora o banco guarda, em cada pedido pago, os dados usados na conta:
-- composição dos kits, receitas, embalagens, taxas da empresa, despesas do mês
-- e rateio/produção de cada categoria.
--
-- Quando a foto é tirada:
--   * pedido sai de "Aguardando pagamento" (pago ou "pagar depois");
--   * pedido já nasce pago (delivery);
--   * kit incluído ou trocado em um pedido já pago: a foto é refeita;
--   * administrador usa "Recalcular custos" no Faturamento.
-- Pedido cancelado e reativado mantém a foto que tinha.
--
-- Os pedidos já pagos ganham a foto com os cadastros do momento em que este
-- script rodar (os valores antigos não ficaram guardados).
-- Não altera nenhum pedido. Pode rodar mais de uma vez.
-- Rode tudo de uma vez no SQL Editor do Supabase.
-- =============================================================================

BEGIN;

-- 1. Tabela -------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.pedidofoto
(
	pedidoid bigint NOT NULL,
	empresaid bigint NOT NULL,
	datafoto timestamp NOT NULL,
	dados jsonb NOT NULL,
	CONSTRAINT pk_pedidofoto PRIMARY KEY (pedidoid),
	CONSTRAINT fk_pedidofoto_pedido FOREIGN KEY (pedidoid) REFERENCES public.pedido (pedidoid) ON DELETE CASCADE,
	CONSTRAINT fk_pedidofoto_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid)
);
CREATE INDEX IF NOT EXISTS ixfk_pedidofoto_empresa ON public.pedidofoto (empresaid);

COMMENT ON TABLE public.pedidofoto IS 'Custos, taxas e despesas usados no lucro do pedido, como estavam quando ele foi pago.';
COMMENT ON COLUMN public.pedidofoto.datafoto IS 'Quando a foto foi tirada ou refeita (hora de Brasília).';
COMMENT ON COLUMN public.pedidofoto.dados IS 'Linhas dos cadastros (kitproduto, kitembalagem, produtoreceita, empresasetup, despesas) no mesmo formato que o relatório de Faturamento consulta.';

-- Só administradores leem; quem grava é o próprio banco (funções abaixo).
ALTER TABLE public.pedidofoto ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS pedidofoto_ler ON public.pedidofoto;
CREATE POLICY pedidofoto_ler ON public.pedidofoto FOR SELECT TO authenticated
	USING (public.app_is_admin() AND public.app_pode_empresa(empresaid));
REVOKE ALL ON public.pedidofoto FROM anon, authenticated;
GRANT SELECT ON public.pedidofoto TO authenticated;

-- 2. Tirar (ou refazer) a foto de um pedido -----------------------------------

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

-- Uso interno: o app não chama direto.
REVOKE ALL ON FUNCTION public.app_gravar_pedidofoto(bigint) FROM PUBLIC, anon, authenticated;

-- 3. Gatilhos -----------------------------------------------------------------
-- Se a foto falhar, o pedido é salvo assim mesmo: o Faturamento avisa que ele
-- está sem os custos gravados e usa os cadastros de hoje.

CREATE OR REPLACE FUNCTION public.app_pedido_foto_status()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	BEGIN
		-- Saiu de Aguardando pagamento: foto nova. Nos outros casos (ex.:
		-- cancelado que foi reativado) só tira se ainda não houver.
		IF OLD.status = 'A'
		   OR NOT EXISTS (SELECT 1 FROM pedidofoto f WHERE f.pedidoid = NEW.pedidoid) THEN
			PERFORM public.app_gravar_pedidofoto(NEW.pedidoid);
		END IF;
	EXCEPTION WHEN OTHERS THEN
		RAISE WARNING 'Foto dos custos do pedido % falhou: %', NEW.pedidoid, SQLERRM;
	END;
	RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_pedido_foto_status ON public.pedido;
CREATE TRIGGER trg_pedido_foto_status
	AFTER UPDATE OF status ON public.pedido
	FOR EACH ROW
	WHEN (OLD.status IS DISTINCT FROM NEW.status AND NEW.status IN ('E', 'D', 'X'))
	EXECUTE FUNCTION public.app_pedido_foto_status();

-- Pedido que já nasce pago recebe os kits depois de gravado; aqui a foto sai.
CREATE OR REPLACE FUNCTION public.app_pedidokit_foto()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	-- O app regrava todas as linhas ao salvar: sem troca de kit, nada muda.
	IF TG_OP = 'UPDATE' THEN
		IF NEW.kitid IS NOT DISTINCT FROM OLD.kitid THEN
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

DROP TRIGGER IF EXISTS trg_pedidokit_foto ON public.pedidokit;
CREATE TRIGGER trg_pedidokit_foto
	AFTER INSERT OR UPDATE OF kitid ON public.pedidokit
	FOR EACH ROW EXECUTE FUNCTION public.app_pedidokit_foto();

REVOKE ALL ON FUNCTION public.app_pedido_foto_status() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.app_pedidokit_foto() FROM PUBLIC, anon, authenticated;

-- 4. "Recalcular custos" do Faturamento (só administradores) -------------------

CREATE OR REPLACE FUNCTION public.app_pedido_recalcular_custos(p_pedidoid bigint)
RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_empresaid bigint;
	v_status text;
BEGIN
	SELECT p.empresaid, p.status INTO v_empresaid, v_status
	FROM pedido p WHERE p.pedidoid = p_pedidoid;

	-- Pedido que não existe ou é de outra empresa: mesma resposta.
	IF NOT FOUND
	   OR NOT coalesce(public.app_is_admin(), false)
	   OR NOT coalesce(public.app_pode_empresa(v_empresaid), false) THEN
		RAISE EXCEPTION 'Sem permissão.' USING ERRCODE = '42501';
	END IF;
	IF v_status NOT IN ('E', 'D', 'X') THEN
		RAISE EXCEPTION 'Só pedidos pagos têm os custos gravados.';
	END IF;
	PERFORM public.app_gravar_pedidofoto(p_pedidoid);
END;
$$;

REVOKE ALL ON FUNCTION public.app_pedido_recalcular_custos(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.app_pedido_recalcular_custos(bigint) TO authenticated;

-- 5. Pedidos que já estão pagos e ainda não têm foto --------------------------

DO $$
DECLARE
	r record;
BEGIN
	FOR r IN
		SELECT p.pedidoid FROM public.pedido p
		WHERE p.status IN ('E', 'D', 'X')
		  AND NOT EXISTS (SELECT 1 FROM public.pedidofoto f WHERE f.pedidoid = p.pedidoid)
	LOOP
		PERFORM public.app_gravar_pedidofoto(r.pedidoid);
	END LOOP;
END $$;

COMMIT;

-- Faz a API enxergar a tabela e a função novas na hora.
NOTIFY pgrst, 'reload schema';

-- Conferência: pedidos_pagos e com_foto devem ser iguais; gatilhos = 2.
SELECT
	(SELECT count(*) FROM public.pedido WHERE status IN ('E', 'D', 'X')) AS pedidos_pagos,
	(SELECT count(*) FROM public.pedidofoto f JOIN public.pedido p USING (pedidoid) WHERE p.status IN ('E', 'D', 'X')) AS com_foto,
	(SELECT count(*) FROM pg_trigger WHERE tgname IN ('trg_pedido_foto_status', 'trg_pedidokit_foto')) AS gatilhos;
