-- =============================================================================
-- Compras 12: desconto por embalagem no item da compra
-- -----------------------------------------------------------------------------
-- compraitem.descontoembalagem: desconto em R$ por embalagem.
-- compraitem.valorunitario CONTINUA sendo o valor pago por embalagem (já com
-- o desconto) — é o que os gatilhos de custo usam; nada muda neles.
--   valor por embalagem (nota) = valorunitario + descontoembalagem
--   valortotalitem             = quantidade × valorunitario
-- Itens já lançados ficam com desconto 0 (a importação já gravava o valor
-- pago, sem guardar o desconto separado).
-- RLS: coluna nova em tabela que já tem; nada novo.
-- Pode rodar mais de uma vez. Rodar no SQL Editor do Supabase.
-- =============================================================================

ALTER TABLE public.compraitem ADD COLUMN IF NOT EXISTS descontoembalagem numeric(14,4) NOT NULL DEFAULT 0;

DO $$
BEGIN
	IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_compraitem_descontoembalagem') THEN
		ALTER TABLE public.compraitem ADD CONSTRAINT ck_compraitem_descontoembalagem CHECK (descontoembalagem >= 0);
	END IF;
END $$;

-- Conferência:
-- SELECT compraitemid, quantidade, valorunitario, descontoembalagem, valortotalitem
--   FROM public.compraitem ORDER BY compraitemid DESC LIMIT 20;
