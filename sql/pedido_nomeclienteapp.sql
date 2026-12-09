-- Nome do cliente no app de delivery (2026-12-09).
--
-- Pedidos do iFood/Keeta/99 usam o cliente genérico "Cliente de aplicativo".
-- O nome real do cliente (como aparece no app) fica nesta coluna, para a
-- lista de pedidos e a comanda de embalagem. O número do pedido no app já
-- fica em `codigoexterno`.
--
-- O app exige o nome em pedidos Delivery novos ou editados; o banco só
-- garante que ele não seja usado nos outros tipos (pedidos Delivery antigos
-- continuam válidos sem nome).
--
-- Rode tudo de uma vez no SQL Editor do Supabase.

ALTER TABLE pedido ADD COLUMN nomeclienteapp varchar(100) NULL;

ALTER TABLE pedido ADD CONSTRAINT ck_pedido_nomeclienteapp
	CHECK (tipopedido = 'D' OR nomeclienteapp IS NULL);

COMMENT ON COLUMN pedido.nomeclienteapp IS
	'Nome do cliente como aparece no app de delivery (só em pedido tipo D, que usa o cliente genérico "Cliente de aplicativo").';
