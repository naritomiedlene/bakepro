/* Pedido: "Pagar depois" e pagamento em dinheiro (2026-12-18).

   Pagar depois: pedido de Balcão/WhatsApp (Retirada ou Entrega própria) que
   segue para embalar e despachar antes de o cliente pagar (pedidos de amigos).
   Fica "A receber" (informação à parte do status) até o recebimento ser
   registrado em datarecebimento.

   Dinheiro: nova forma de pagamento D (usa o preço praticado de PIX e não
   tem taxa de pagamento). */

ALTER TABLE pedido ADD COLUMN IF NOT EXISTS pagardepois boolean NOT NULL DEFAULT false;
ALTER TABLE pedido ADD COLUMN IF NOT EXISTS datarecebimento timestamp NULL;

-- Pagar depois só no Balcão/WhatsApp, com Retirada ou Entrega própria.
ALTER TABLE pedido DROP CONSTRAINT IF EXISTS ck_pedido_pagardepois;
ALTER TABLE pedido ADD CONSTRAINT ck_pedido_pagardepois
  CHECK (NOT pagardepois OR (tipopedido = 'B' AND formaentrega IN ('R', 'P')));

-- Data de recebimento só existe no Pagar depois.
ALTER TABLE pedido DROP CONSTRAINT IF EXISTS ck_pedido_datarecebimento;
ALTER TABLE pedido ADD CONSTRAINT ck_pedido_datarecebimento
  CHECK (datarecebimento IS NULL OR pagardepois);

-- Forma de pagamento: vazio, PIX, cartão, dinheiro; delivery sempre "Pago no app".
ALTER TABLE pedido DROP CONSTRAINT IF EXISTS ck_pedido_formapagamento;
ALTER TABLE pedido ADD CONSTRAINT ck_pedido_formapagamento
  CHECK (formapagamento IS NULL OR formapagamento IN ('P', 'C', 'D', 'A'));

COMMENT ON COLUMN pedido.pagardepois IS 'Pagar depois: o pedido segue para embalar/despachar antes do pagamento (só Balcão com Retirada ou Entrega própria). Fica "A receber" enquanto datarecebimento estiver vazia.';
COMMENT ON COLUMN pedido.datarecebimento IS 'Pagar depois: data/hora em que o pagamento foi recebido (vazia = a receber).';
COMMENT ON COLUMN pedido.formapagamento IS 'Forma de pagamento: P - PIX, C - Cartão de crédito, D - Dinheiro, A - Pago no app (delivery)';

NOTIFY pgrst, 'reload schema';
