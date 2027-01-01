-- Relatórios de estoque por lote viram um PDF na lista de Estoque (2027-01-01)
--
-- Tira do menu Relatórios as duas funções criadas por relatorios_estoque_lote.sql e
-- a liberação delas nos perfis (perfilfuncao sai junto, em cascata). O PDF fica no
-- botão da lista, para quem já tem a tela de estoque. Não mexe no estoque.
-- Pode rodar de novo. Não rode mais relatorios_estoque_lote.sql.

DELETE FROM public.funcao
WHERE chave IN ('rel_estoque_produtos', 'rel_estoque_producao');

-- Conferência: 0 em restantes.
SELECT count(*) AS restantes
FROM public.funcao
WHERE chave IN ('rel_estoque_produtos', 'rel_estoque_producao');
