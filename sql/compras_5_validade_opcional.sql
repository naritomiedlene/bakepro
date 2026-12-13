-- =============================================================================
-- Compras 5: data de validade opcional no item da compra
-- -----------------------------------------------------------------------------
-- Itens como detergente, papel toalha e embalagens não têm validade, e a
-- importação de itens (foto/CSV da nota) não traz a data. Antes, o banco
-- recusava o item sem validade (compraitem.datavalidade NOT NULL).
--
-- Só tira a obrigatoriedade; nenhum dado é alterado. Pode rodar mais de uma vez.
-- =============================================================================

ALTER TABLE public.compraitem ALTER COLUMN datavalidade DROP NOT NULL;

-- Conferência (deve mostrar is_nullable = YES):
-- SELECT column_name, is_nullable
--   FROM information_schema.columns
--  WHERE table_schema = 'public' AND table_name = 'compraitem' AND column_name = 'datavalidade';
