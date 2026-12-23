-- =============================================================================
-- Pedido: frete cotado no app de entrega e margem de segurança (2026-12-23)
-- -----------------------------------------------------------------------------
-- Hoje só o frete cobrado do cliente (valorfrete) fica gravado. Estas colunas
-- guardam também o valor cotado na Lalamove/Uber Direct e a margem usada, para
-- a tela do pedido mostrar a conta do frete ao reabrir.
--
-- Pedidos antigos ficam com as duas colunas vazias (sem cotação gravada).
-- Não altera nenhum pedido. Pode rodar mais de uma vez.
-- A tabela pedido já tem RLS: as colunas novas seguem as mesmas políticas.
-- Rode tudo de uma vez no SQL Editor do Supabase.
-- =============================================================================

BEGIN;

ALTER TABLE public.pedido ADD COLUMN IF NOT EXISTS fretecotado decimal(12,2) NULL;
ALTER TABLE public.pedido ADD COLUMN IF NOT EXISTS fretemargem decimal(5,2) NULL;

ALTER TABLE public.pedido DROP CONSTRAINT IF EXISTS ck_pedido_fretecotado;
ALTER TABLE public.pedido ADD CONSTRAINT ck_pedido_fretecotado CHECK (fretecotado >= 0);

ALTER TABLE public.pedido DROP CONSTRAINT IF EXISTS ck_pedido_fretemargem;
ALTER TABLE public.pedido ADD CONSTRAINT ck_pedido_fretemargem CHECK (fretemargem BETWEEN 0 AND 100);

COMMENT ON COLUMN public.pedido.fretecotado IS 'Frete cotado no app de entrega (Lalamove, Uber Direct) ao montar o pedido, sem margem e sem imposto. O valor cobrado pelo app ao chamar o entregador fica em entregavalor.';
COMMENT ON COLUMN public.pedido.fretemargem IS 'Margem de segurança (%) somada ao frete cotado para chegar ao frete cobrado (valorfrete).';

COMMIT;

-- A API do Supabase passa a enxergar as colunas novas na hora.
NOTIFY pgrst, 'reload schema';

-- Conferência: deve listar as duas colunas.
SELECT column_name, data_type, numeric_precision, numeric_scale, is_nullable
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'pedido' AND column_name IN ('fretecotado', 'fretemargem')
ORDER BY column_name;
