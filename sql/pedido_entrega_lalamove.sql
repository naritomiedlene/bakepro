-- Pedido: entrega feita por app integrado (Lalamove) - 2026-12-08.
-- O número da entrega no app continua em pedido.codigoexterno.

ALTER TABLE pedido ADD COLUMN entregaservico varchar(30) NULL;
ALTER TABLE pedido ADD COLUMN entregavalor decimal(12,2) NULL;
ALTER TABLE pedido ADD COLUMN entregastatus varchar(30) NULL;
ALTER TABLE pedido ADD COLUMN entregalink varchar(500) NULL;

COMMENT ON COLUMN pedido.entregaservico IS 'Tipo de veículo da entrega no app integrado (ex.: LALAGO, CAR)';
COMMENT ON COLUMN pedido.entregavalor IS 'Valor cobrado pelo app integrado pela entrega (custo da confeitaria)';
COMMENT ON COLUMN pedido.entregastatus IS 'Situação da entrega no app integrado (ex.: ASSIGNING_DRIVER, ON_GOING, PICKED_UP, COMPLETED, CANCELED)';
COMMENT ON COLUMN pedido.entregalink IS 'Link de acompanhamento da entrega para o cliente';
