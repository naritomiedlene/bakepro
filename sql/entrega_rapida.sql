-- Entrega Rápida (2026-12-09): empresas de entrega expressa chamadas por API
-- (motoboy/carro), ex.: Lalamove. Separa esses serviços do cadastro Delivery,
-- que fica só para os aplicativos de venda (iFood etc.).
--
-- Pedido "Entregador de app" (formaentrega = 'A') passa a apontar para
-- entregarapida (pedido.entregarapidaid) em vez de empresadelivery.
--
-- Rode tudo de uma vez no SQL Editor do Supabase.

/* 1. Tabela EntregaRapida (script do Enterprise Architect, sem o DROP) */

CREATE SEQUENCE IF NOT EXISTS entregarapida_entregarapidaid_seq INCREMENT 1 START 1;

CREATE TABLE EntregaRapida
(
	entregaRapidaId bigint NOT NULL DEFAULT NEXTVAL(('"entregarapida_entregarapidaid_seq"'::text)::regclass),
	empresaId bigint NOT NULL,
	nome varchar(20) NOT NULL,
	status char(1) NOT NULL
);

ALTER TABLE EntregaRapida ADD CONSTRAINT PK_EntregaRapida PRIMARY KEY (entregaRapidaId);
ALTER TABLE EntregaRapida ADD CONSTRAINT UK_Nome_Empresa UNIQUE (nome, empresaId);
CREATE INDEX IXFK_EntregaRapida_Empresa ON EntregaRapida (empresaId ASC);
ALTER TABLE EntregaRapida ADD CONSTRAINT FK_EntregaRapida_Empresa
	FOREIGN KEY (empresaId) REFERENCES Empresa (empresaId) ON DELETE No Action ON UPDATE No Action;

COMMENT ON TABLE EntregaRapida IS 'Cadastro de empresas de entregas rápidas- Lalamove';
COMMENT ON COLUMN EntregaRapida.entregaRapidaId IS 'Id do sistema para identificar uma empresa de entregas expressas que utilizam API para chamada de serviço de motoboy ou carro.';
COMMENT ON COLUMN EntregaRapida.empresaId IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN EntregaRapida.nome IS 'Nome da empresa de entrega rápida.';
COMMENT ON COLUMN EntregaRapida.status IS 'Status: A - Ativo I - inativo';

/* 2. Pedido aponta para a entrega rápida */

ALTER TABLE pedido ADD COLUMN entregarapidaid bigint NULL;
ALTER TABLE pedido ADD CONSTRAINT FK_Pedido_EntregaRapida
	FOREIGN KEY (entregarapidaid) REFERENCES EntregaRapida (entregaRapidaId) ON DELETE No Action ON UPDATE No Action;
CREATE INDEX IXFK_Pedido_EntregaRapida ON pedido (entregarapidaid ASC);
COMMENT ON COLUMN pedido.entregarapidaid IS 'Empresa de entrega rápida (ex.: Lalamove) quando formaentrega = A (entregador de app)';

-- A regra antiga exigia empresadeliveryid em A e D; agora só em D (recriada no fim).
ALTER TABLE pedido DROP CONSTRAINT ck_pedido_delivery;

/* 3. Migração: Lalamove (e outros apps já usados como entregador) saem do Delivery */

-- Cria a entrega rápida para cada empresa que tem o Lalamove em "Delivery da Empresa"
-- ou que já usou um app como "Entregador de app" em algum pedido.
INSERT INTO EntregaRapida (empresaId, nome, status)
SELECT DISTINCT x.empresaid, left(trim(x.nome), 20), 'A'
FROM (
	SELECT ed.empresaid, d.nome
	FROM empresadelivery ed
	JOIN delivery d ON d.deliveryid = ed.deliveryid
	WHERE d.nome ILIKE '%lalamove%'
	UNION
	SELECT p.empresaid, d.nome
	FROM pedido p
	JOIN empresadelivery ed ON ed.empresadeliveryid = p.empresadeliveryid
	JOIN delivery d ON d.deliveryid = ed.deliveryid
	WHERE p.formaentrega = 'A'
) x
ON CONFLICT (nome, empresaId) DO NOTHING;

-- Pedidos "Entregador de app": troca empresadelivery pela entrega rápida.
UPDATE pedido p
SET entregarapidaid = er.entregaRapidaId,
    empresadeliveryid = NULL
FROM empresadelivery ed
JOIN delivery d ON d.deliveryid = ed.deliveryid
JOIN EntregaRapida er ON er.nome = left(trim(d.nome), 20)
WHERE p.formaentrega = 'A'
  AND p.empresadeliveryid = ed.empresadeliveryid
  AND er.empresaId = p.empresaid;

/* 4. Regras: app de delivery só em D; entrega rápida só em A */

ALTER TABLE pedido ADD CONSTRAINT ck_pedido_delivery
	CHECK ((formaentrega = 'D') = (empresadeliveryid IS NOT NULL));
ALTER TABLE pedido ADD CONSTRAINT ck_pedido_entregarapida
	CHECK ((formaentrega = 'A') = (entregarapidaid IS NOT NULL));

-- Conferência: as entregas rápidas criadas.
SELECT er.entregaRapidaId, er.empresaId, er.nome, er.status,
       (SELECT count(*) FROM pedido p WHERE p.entregarapidaid = er.entregaRapidaId) AS pedidos
FROM EntregaRapida er
ORDER BY er.empresaId, er.nome;
