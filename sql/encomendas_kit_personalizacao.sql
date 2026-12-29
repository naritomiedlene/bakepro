-- =============================================================================
-- BakePro - Encomendas: personalização também no kit.
-- Rode DEPOIS de encomendas.sql, no SQL Editor do Supabase.
-- Pode ser rodado mais de uma vez. Não altera nem apaga pedidos: só cria uma
-- coluna vazia. As regras de acesso (RLS) da tabela continuam as mesmas.
-- =============================================================================

ALTER TABLE public.pedidokit ADD COLUMN IF NOT EXISTS personalizacao varchar(500) NULL;

COMMENT ON COLUMN public.pedidokit.personalizacao IS 'Personalização pedida na encomenda: cor da caixa, nome na etiqueta, tema... Vazia nos pedidos comuns.';

NOTIFY pgrst, 'reload schema';

-- Conferência: 1 linha.
SELECT table_name AS tabela, column_name AS coluna, character_maximum_length AS tamanho
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'pedidokit' AND column_name = 'personalizacao';
