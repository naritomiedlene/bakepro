/* Pedido: status em que o pedido estava quando foi cancelado (2026-12-08).
   Serve para mostrar de onde veio o cancelamento, reativar o pedido
   (volta para esse status) e saber se há reembolso a fazer (pedido já pago:
   E - Aguardando embalar ou D - Aguardando despachar). */

ALTER TABLE pedido ADD COLUMN statuscancelamento char(1) NULL;

ALTER TABLE pedido ADD CONSTRAINT ck_pedido_statuscancelamento
  CHECK (statuscancelamento IS NULL OR statuscancelamento IN ('A','E','D'));

COMMENT ON COLUMN pedido.statuscancelamento IS 'Status do pedido no momento do cancelamento: A - Aguardando pagamento; E - Aguardando embalar; D - Aguardando despachar';
