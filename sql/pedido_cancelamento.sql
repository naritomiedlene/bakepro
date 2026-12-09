/* Pedido: dados do cancelamento e do reembolso (2026-12-08).
   - Não pago (Aguardando pagamento): cancela só com motivo.
   - Pago e não despachado: cancela com valor e data do reembolso.
   - Despachado: não cancela. */

ALTER TABLE pedido ADD COLUMN datacancelamento timestamp NULL;
ALTER TABLE pedido ADD COLUMN motivocancelamento varchar(300) NULL;
ALTER TABLE pedido ADD COLUMN valorreembolso decimal(12,2) NULL;
ALTER TABLE pedido ADD COLUMN datareembolso timestamp NULL;

ALTER TABLE pedido ADD CONSTRAINT ck_pedido_valorreembolso
  CHECK (valorreembolso IS NULL OR valorreembolso >= 0);

COMMENT ON COLUMN pedido.datacancelamento IS 'Data/hora em que o pedido foi cancelado (status C)';
COMMENT ON COLUMN pedido.motivocancelamento IS 'Motivo informado ao cancelar o pedido';
COMMENT ON COLUMN pedido.valorreembolso IS 'Valor devolvido ao cliente quando o pedido pago foi cancelado (nulo = sem reembolso)';
COMMENT ON COLUMN pedido.datareembolso IS 'Data do reembolso ao cliente';
