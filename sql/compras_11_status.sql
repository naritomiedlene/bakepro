-- =============================================================================
-- Compras 11: status da compra (Em elaboração, Processado, Excluído)
-- -----------------------------------------------------------------------------
--   E = Em elaboração (padrão da compra nova): pode lançar e alterar itens;
--   P = Processado: botão "Concluir compra"; fica só para consulta até "Reabrir";
--   X = Excluído: a lixeira só marca (não apaga); a compra e os itens ficam
--       gravados, mas NÃO entram no último/médio dos itens. "Reativar" volta
--       para Em elaboração.
--
-- Partes:
--   1. coluna status (as compras que já têm itens ficam Processado; sem
--      itens, Em elaboração) — só na primeira vez;
--   2. último/médio passam a ignorar as compras excluídas;
--   3. o gatilho da compra também recalcula quando o status muda.
-- RLS: a tabela compra já tem; nada novo.
-- Pode rodar mais de uma vez. Rodar no SQL Editor do Supabase.
-- =============================================================================

-- 1. Coluna status --------------------------------------------------------------
DO $$
BEGIN
	IF NOT EXISTS (
		SELECT 1 FROM information_schema.columns
		 WHERE table_schema = 'public' AND table_name = 'compra' AND column_name = 'status'
	) THEN
		ALTER TABLE public.compra ADD COLUMN status char(1) NOT NULL DEFAULT 'E';
		UPDATE public.compra c SET status = 'P'
		 WHERE EXISTS (SELECT 1 FROM public.compraitem ci WHERE ci.compraid = c.compraid);
	END IF;
	IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_compra_status') THEN
		ALTER TABLE public.compra ADD CONSTRAINT ck_compra_status CHECK (status IN ('E', 'P', 'X'));
	END IF;
END $$;

CREATE INDEX IF NOT EXISTS ix_compra_empresa_status ON public.compra (empresaid, status, datacompra DESC);

-- 2. Último e médio sem as compras excluídas ------------------------------------
-- (mesma função de compras_6_tres_custos.sql, com co.status <> 'X')
CREATE OR REPLACE FUNCTION public.app_item_recalcular_custo_compra(p_itemid bigint, p_marcar_revisar boolean DEFAULT true)
RETURNS void
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
	v_empresa bigint;
	v_ult_antes numeric;
	v_med_antes numeric;
	v_origem char(1);
	v_dias integer;
	v_data date;
	v_ult numeric;
	v_med numeric;
BEGIN
	SELECT empresaid, custoultimo, customedio, custoorigem
	  INTO v_empresa, v_ult_antes, v_med_antes, v_origem
	  FROM item WHERE itemid = p_itemid;
	IF NOT FOUND THEN RETURN; END IF;

	-- Período do médio (Configurações); inválido ou vazio = 90 dias.
	SELECT CASE WHEN c.valor ~ '^\s*\d{1,4}\s*$' THEN trim(c.valor)::integer END
	  INTO v_dias
	  FROM configuracao c
	 WHERE c.empresaid = v_empresa AND c.chave = 'item.custo_medio_dias';
	IF v_dias IS NULL OR v_dias < 1 THEN v_dias := 90; END IF;

	-- Último: a compra mais recente (data da compra; empate = último lançado).
	SELECT co.datacompra, ci.valorunitario / e.qtdusoporembalagem
	  INTO v_data, v_ult
	  FROM compraitem ci
	  JOIN compra co ON co.compraid = ci.compraid
	  JOIN embalagemcompra e ON e.embalagemcompraid = ci.embalagemcompraid
	 WHERE ci.itemid = p_itemid AND ci.quantidade > 0 AND e.qtdusoporembalagem > 0
	   AND co.status <> 'X'
	 ORDER BY co.datacompra DESC, ci.compraitemid DESC
	 LIMIT 1;

	-- Médio ponderado pela quantidade: Σ valor pago ÷ Σ quantidade na unidade de uso.
	IF v_data IS NOT NULL THEN
		SELECT sum(ci.quantidade * ci.valorunitario) / nullif(sum(ci.quantidade * e.qtdusoporembalagem), 0)
		  INTO v_med
		  FROM compraitem ci
		  JOIN compra co ON co.compraid = ci.compraid
		  JOIN embalagemcompra e ON e.embalagemcompraid = ci.embalagemcompraid
		 WHERE ci.itemid = p_itemid AND ci.quantidade > 0 AND e.qtdusoporembalagem > 0
		   AND co.status <> 'X'
		   AND co.datacompra > v_data - v_dias;
	END IF;

	v_ult := round(v_ult, 4);
	v_med := round(v_med, 4);

	UPDATE item SET
		custoultimo = v_ult,
		customedio = v_med,
		dataultimacompra = v_data,
		custorevisar = CASE
			WHEN NOT p_marcar_revisar THEN custorevisar
			WHEN v_ult IS NOT DISTINCT FROM v_ult_antes AND v_med IS NOT DISTINCT FROM v_med_antes THEN custorevisar
			-- Sem compras e custo do cadastro: nada a decidir.
			WHEN v_ult IS NULL AND v_origem = 'C' THEN false
			ELSE true
		END
	 WHERE itemid = p_itemid;
END;
$$;

-- 3. Gatilho da compra: data ou status mudou -> recalcula os itens dela ---------
DROP TRIGGER IF EXISTS trg_compra_recalcular_custo ON public.compra;
CREATE TRIGGER trg_compra_recalcular_custo
	AFTER UPDATE OF datacompra, status ON public.compra
	FOR EACH ROW WHEN (NEW.datacompra IS DISTINCT FROM OLD.datacompra OR NEW.status IS DISTINCT FROM OLD.status)
	EXECUTE FUNCTION public.compra_recalcular_custo();

-- Conferência:
-- SELECT status, count(*) FROM public.compra GROUP BY status;
