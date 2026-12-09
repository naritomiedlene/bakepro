-- Delivery com preço único por app (2026-12-09).
--
-- Nos apps de delivery (iFood, Keeta, 99) o cliente paga na plataforma e o
-- cardápio tem um preço só. Por isso:
--   * forma de pagamento nova 'A' = "Pago no app" (kitpreco e pedido);
--   * o preço praticado do kit em cada app passa a ser um só (forma 'A');
--   * empresadelivery.taxadelivery passa a ser a taxa TOTAL que o app desconta
--     (comissão + taxa de pagamento online), sem mudança de coluna.
--
-- Rode tudo de uma vez no SQL Editor do Supabase.

/* 1. Libera o código 'A' nas regras de forma de pagamento */

-- Apaga as regras (CHECK) atuais de formapagamento de kitpreco e pedido,
-- seja qual for o nome delas.
DO $$
DECLARE r record;
BEGIN
	FOR r IN
		SELECT c.conrelid::regclass AS tabela, c.conname
		FROM pg_constraint c
		WHERE c.contype = 'c'
		  AND c.conrelid IN ('kitpreco'::regclass, 'pedido'::regclass)
		  AND pg_get_constraintdef(c.oid) ILIKE '%formapagamento%'
	LOOP
		EXECUTE format('ALTER TABLE %s DROP CONSTRAINT %I', r.tabela, r.conname);
	END LOOP;
END $$;

/* 2. Preços praticados: um por app (o maior entre PIX e cartão de antes) */

INSERT INTO kitpreco (empresaid, kitid, deliveryid, formapagamento, valorpraticado, dataatualizacao)
SELECT empresaid, kitid, deliveryid, 'A', max(valorpraticado), max(dataatualizacao)
FROM kitpreco
WHERE deliveryid IS NOT NULL
  AND formapagamento IN ('P', 'C')
GROUP BY empresaid, kitid, deliveryid;

DELETE FROM kitpreco
WHERE deliveryid IS NOT NULL
  AND formapagamento IN ('P', 'C');

/* 3. Pedidos de delivery já registrados: pagos no app */

UPDATE pedido SET formapagamento = 'A' WHERE tipopedido = 'D';

/* 4. Regras novas */

-- Site: PIX ou cartão. App de delivery: só "Pago no app".
ALTER TABLE kitpreco ADD CONSTRAINT ck_kitpreco_formapagamento
	CHECK ((deliveryid IS NULL AND formapagamento IN ('P', 'C'))
	    OR (deliveryid IS NOT NULL AND formapagamento = 'A'));

-- Pedido: vazio, PIX ou cartão; delivery sempre "Pago no app".
ALTER TABLE pedido ADD CONSTRAINT ck_pedido_formapagamento
	CHECK (formapagamento IS NULL OR formapagamento IN ('P', 'C', 'A'));
ALTER TABLE pedido ADD CONSTRAINT ck_pedido_pagamentoapp
	CHECK ((tipopedido = 'D') = (formapagamento IS NOT DISTINCT FROM 'A'));

COMMENT ON COLUMN kitpreco.formapagamento IS 'Forma de pagamento do preço: P - PIX, C - Cartão de crédito (site); A - Pago no app (delivery)';
COMMENT ON COLUMN pedido.formapagamento IS 'Forma de pagamento: P - PIX, C - Cartão de crédito, A - Pago no app (delivery)';
COMMENT ON COLUMN empresadelivery.taxadelivery IS 'Taxa total (%) que o app desconta: comissão + taxa de pagamento online';

-- Conferência: preços por app depois da troca.
SELECT k.kitid, k.deliveryid, d.nome AS app, k.formapagamento, k.valorpraticado
FROM kitpreco k
LEFT JOIN delivery d ON d.deliveryid = k.deliveryid
WHERE k.deliveryid IS NOT NULL
ORDER BY k.kitid, d.nome;
