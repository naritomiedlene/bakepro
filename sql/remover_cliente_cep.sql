-- Remove a coluna cep da tabela cliente: o CEP fica só no endereço de entrega
-- (clienteendereco.cep). O app já não lê nem grava esta coluna.
ALTER TABLE cliente DROP COLUMN cep;
