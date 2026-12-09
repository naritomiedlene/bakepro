/* ---------------------------------------------------------------------- */
/*  Pedido.sql ajustado (base: Enterprise Architect 12.1, 08-dez-2026)      */
/*  Ajustes:                                                                */
/*   - Tabelas apagadas antes das sequências, da filha para a mãe, sem      */
/*     CASCADE (se outra tabela depender delas, o Postgres recusa e nada    */
/*     é alterado).                                                         */
/*   - Sequências criadas antes das tabelas e vinculadas à coluna (OWNED BY)*/
/*   - pedidokit.pedidokitid passa a ter sequência/default.                 */
/*   - Removido índice duplicado IXFK_Cliente_Empresa_02.                   */
/*   - Restrição "UK_ Nome_Empresa" renomeada para UK_TipoEndereco_Nome_Empresa */
/*   - Arquivo em UTF-8 (acentos dos comentários corretos).                 */
/*   - Pedido: novos campos clienteEnderecoId (FK), dataEntrega, observacao */
/*     e FK de usuarioId para Usuario.                                      */
/*   - Pedido: forma de entrega (formaEntrega, valorFrete, empresaDeliveryId,*/
/*     codigoExterno, taxaDelivery), formaPagamento e entregador de app (A)*/
/*     - já aplicados no banco via ALTER TABLE.                            */
/*   - Cliente: coluna cep removida (CEP só em ClienteEndereco).         */
/*  Tudo roda numa transação: se der erro, nada é gravado.                  */
/* ---------------------------------------------------------------------- */

/* PASSO 0 (rodar antes, separado): ver se outras tabelas apontam para estas.
   Se aparecer alguma tabela que NÃO seja cliente, clienteendereco, pedido,
   pedidokit ou tipoendereco, me avise antes de rodar o resto.

select conrelid::regclass  as tabela_que_aponta,
       conname             as restricao,
       confrelid::regclass as tabela_apontada
from pg_constraint
where contype = 'f'
  and confrelid::regclass::text in ('cliente','clienteendereco','pedido','pedidokit','tipoendereco');
*/

BEGIN;

/* Tabelas antigas que dependiam de pedido (vazias, sem uso no app;
   apagadas a pedido do usuário em 2026-12-08) */

DROP TABLE IF EXISTS movloteprod;     -- aponta para movestoqueprod
DROP TABLE IF EXISTS movestoqueprod;
DROP TABLE IF EXISTS pcp;

/* Drop Tables (filhas primeiro) */

DROP TABLE IF EXISTS pedidokit;
DROP TABLE IF EXISTS pedido;
DROP TABLE IF EXISTS clienteendereco;
DROP TABLE IF EXISTS cliente;
DROP TABLE IF EXISTS tipoendereco;

/* Drop Sequences */

DROP SEQUENCE IF EXISTS cliente_clienteid_seq;
DROP SEQUENCE IF EXISTS clienteendereco_clienteenderecoid_seq;
DROP SEQUENCE IF EXISTS pedido_pedidoid_seq;
DROP SEQUENCE IF EXISTS pedidokit_pedidokitid_seq;
DROP SEQUENCE IF EXISTS tipoendereco_tipoenderecoid_seq;

/* Create Sequences */

CREATE SEQUENCE cliente_clienteid_seq INCREMENT 1 START 1;
CREATE SEQUENCE clienteendereco_clienteenderecoid_seq INCREMENT 1 START 1;
CREATE SEQUENCE pedido_pedidoid_seq INCREMENT 1 START 1;
CREATE SEQUENCE pedidokit_pedidokitid_seq INCREMENT 1 START 1;
CREATE SEQUENCE tipoendereco_tipoenderecoid_seq INCREMENT 1 START 1;

/* Create Tables */

CREATE TABLE Cliente
(
	clienteId bigint NOT NULL DEFAULT NEXTVAL('cliente_clienteid_seq'),
	empresaId bigint NOT NULL,
	nome varchar(50) NOT NULL,
	tipo char(1) NOT NULL,
	cpf varchar(15) NULL,
	cnpj varchar(25) NULL,
	email varchar(50) NULL,
	dddCel char(2) NOT NULL,
	cel varchar(12) NOT NULL
);

CREATE TABLE TipoEndereco
(
	tipoEnderecoId bigint NOT NULL DEFAULT NEXTVAL('tipoendereco_tipoenderecoid_seq'),
	nome varchar(20) NOT NULL,
	empresaId bigint NOT NULL,
	status char(1) NOT NULL
);

CREATE TABLE ClienteEndereco
(
	clienteEnderecoId bigint NOT NULL DEFAULT NEXTVAL('clienteendereco_clienteenderecoid_seq'),
	empresaId bigint NOT NULL,
	clienteId bigint NOT NULL,
	tipoEnderecoId bigint NOT NULL,
	logradouro varchar(60) NOT NULL,
	numero varchar(20) NOT NULL,
	complemento varchar(30) NOT NULL,
	cidade varchar(50) NOT NULL,
	bairro varchar(50) NOT NULL,
	ufId bigint NOT NULL,
	cep varchar(10) NOT NULL,
	nomeContato varchar(30) NULL,
	status char(1) NULL,
	latitude varchar(50) NULL,
	longitude varchar(50) NULL
);

CREATE TABLE Pedido
(
	pedidoId bigint NOT NULL DEFAULT NEXTVAL('pedido_pedidoid_seq'),
	empresaId bigint NOT NULL,
	clienteId bigint NOT NULL,
	tipoPedido char(1) NOT NULL,
	dataPedido timestamp NOT NULL,
	usuarioId bigint NOT NULL,
	dataEnvio timestamp NULL,
	status char(1) NOT NULL,
	clienteEnderecoId bigint NULL,
	dataEntrega timestamp NULL,
	observacao varchar(500) NULL,
	formaEntrega char(1) NOT NULL DEFAULT 'R',
	valorFrete decimal(12,2) NULL,
	empresaDeliveryId bigint NULL,
	codigoExterno varchar(30) NULL,
	taxaDelivery decimal(5,2) NULL,
	formaPagamento char(1) NULL,
	dataCancelamento timestamp NULL,
	motivoCancelamento varchar(300) NULL,
	valorReembolso decimal(12,2) NULL,
	dataReembolso timestamp NULL,
	statusCancelamento char(1) NULL,
	entregaServico varchar(30) NULL,
	entregaValor decimal(12,2) NULL,
	entregaStatus varchar(30) NULL,
	entregaLink varchar(500) NULL
);

CREATE TABLE PedidoKit
(
	pedidoKitId bigint NOT NULL DEFAULT NEXTVAL('pedidokit_pedidokitid_seq'),
	empresaId bigint NOT NULL,
	pedidoId bigint NOT NULL,
	kitId bigint NOT NULL,
	quantidade decimal(12) NOT NULL,
	precoUnitario decimal(12,2) NOT NULL
);

/* Sequências pertencem às colunas (somem junto se a tabela for apagada) */

ALTER SEQUENCE cliente_clienteid_seq OWNED BY Cliente.clienteId;
ALTER SEQUENCE tipoendereco_tipoenderecoid_seq OWNED BY TipoEndereco.tipoEnderecoId;
ALTER SEQUENCE clienteendereco_clienteenderecoid_seq OWNED BY ClienteEndereco.clienteEnderecoId;
ALTER SEQUENCE pedido_pedidoid_seq OWNED BY Pedido.pedidoId;
ALTER SEQUENCE pedidokit_pedidokitid_seq OWNED BY PedidoKit.pedidoKitId;

/* Primary Keys, Uniques, Indexes */

ALTER TABLE Cliente ADD CONSTRAINT PK_Cliente PRIMARY KEY (clienteId);
ALTER TABLE Cliente ADD CONSTRAINT UK_Empresa_Cnpj UNIQUE (empresaId, cnpj);
ALTER TABLE Cliente ADD CONSTRAINT UK_Empresa_Cpf UNIQUE (empresaId, cpf);
CREATE INDEX IXFK_Cliente_Empresa ON Cliente (empresaId ASC);

ALTER TABLE TipoEndereco ADD CONSTRAINT PK_TipoEndereco PRIMARY KEY (tipoEnderecoId);
ALTER TABLE TipoEndereco ADD CONSTRAINT UK_TipoEndereco_Nome_Empresa UNIQUE (nome, empresaId);
CREATE INDEX IXFK_TipoEndereco_Empresa ON TipoEndereco (empresaId ASC);

ALTER TABLE ClienteEndereco ADD CONSTRAINT PK_ClienteEndereco PRIMARY KEY (clienteEnderecoId);
CREATE INDEX IXFK_ClienteEndereco_Cliente ON ClienteEndereco (clienteId ASC);
CREATE INDEX IXFK_ClienteEndereco_Empresa ON ClienteEndereco (empresaId ASC);
CREATE INDEX IXFK_ClienteEndereco_TipoEndereco ON ClienteEndereco (tipoEnderecoId ASC);
CREATE INDEX IXFK_ClienteEndereco_Uf ON ClienteEndereco (ufId ASC);

ALTER TABLE Pedido ADD CONSTRAINT PK_Pedido PRIMARY KEY (pedidoId);
CREATE INDEX IXFK_Pedido_Cliente ON Pedido (clienteId ASC);
CREATE INDEX IXFK_Pedido_Empresa ON Pedido (empresaId ASC);
CREATE INDEX IXFK_Pedido_ClienteEndereco ON Pedido (clienteEnderecoId ASC);
CREATE INDEX IXFK_Pedido_Usuario ON Pedido (usuarioId ASC);
ALTER TABLE Pedido ADD CONSTRAINT ck_pedido_formaentrega CHECK (formaEntrega IN ('R','P','A','D'));
ALTER TABLE Pedido ADD CONSTRAINT ck_pedido_delivery
	CHECK ((formaEntrega IN ('A','D')) = (empresaDeliveryId IS NOT NULL));
ALTER TABLE Pedido ADD CONSTRAINT ck_pedido_formapagamento
	CHECK (formaPagamento IS NULL OR formaPagamento IN ('P','C'));

ALTER TABLE PedidoKit ADD CONSTRAINT PK_PedidoKit PRIMARY KEY (pedidoKitId);
CREATE INDEX IXFK_PedidoKit_Empresa ON PedidoKit (empresaId ASC);
CREATE INDEX IXFK_PedidoKit_Kit ON PedidoKit (kitId ASC);
CREATE INDEX IXFK_PedidoKit_Pedido ON PedidoKit (pedidoId ASC);

/* Foreign Keys */

ALTER TABLE Cliente ADD CONSTRAINT FK_Cliente_Empresa
	FOREIGN KEY (empresaId) REFERENCES Empresa (empresaId) ON DELETE NO ACTION ON UPDATE NO ACTION;

ALTER TABLE TipoEndereco ADD CONSTRAINT FK_TipoEndereco_Empresa
	FOREIGN KEY (empresaId) REFERENCES Empresa (empresaId) ON DELETE NO ACTION ON UPDATE NO ACTION;

ALTER TABLE ClienteEndereco ADD CONSTRAINT FK_ClienteEndereco_Cliente
	FOREIGN KEY (clienteId) REFERENCES Cliente (clienteId) ON DELETE NO ACTION ON UPDATE NO ACTION;
ALTER TABLE ClienteEndereco ADD CONSTRAINT FK_ClienteEndereco_Empresa
	FOREIGN KEY (empresaId) REFERENCES Empresa (empresaId) ON DELETE NO ACTION ON UPDATE NO ACTION;
ALTER TABLE ClienteEndereco ADD CONSTRAINT FK_ClienteEndereco_TipoEndereco
	FOREIGN KEY (tipoEnderecoId) REFERENCES TipoEndereco (tipoEnderecoId) ON DELETE NO ACTION ON UPDATE NO ACTION;
ALTER TABLE ClienteEndereco ADD CONSTRAINT FK_ClienteEndereco_Uf
	FOREIGN KEY (ufId) REFERENCES Uf (ufId) ON DELETE NO ACTION ON UPDATE NO ACTION;

ALTER TABLE Pedido ADD CONSTRAINT FK_Pedido_Cliente
	FOREIGN KEY (clienteId) REFERENCES Cliente (clienteId) ON DELETE NO ACTION ON UPDATE NO ACTION;
ALTER TABLE Pedido ADD CONSTRAINT FK_Pedido_Empresa
	FOREIGN KEY (empresaId) REFERENCES Empresa (empresaId) ON DELETE NO ACTION ON UPDATE NO ACTION;
ALTER TABLE Pedido ADD CONSTRAINT FK_Pedido_ClienteEndereco
	FOREIGN KEY (clienteEnderecoId) REFERENCES ClienteEndereco (clienteEnderecoId) ON DELETE NO ACTION ON UPDATE NO ACTION;
ALTER TABLE Pedido ADD CONSTRAINT FK_Pedido_Usuario
	FOREIGN KEY (usuarioId) REFERENCES Usuario (usuarioId) ON DELETE NO ACTION ON UPDATE NO ACTION;
ALTER TABLE Pedido ADD CONSTRAINT fk_pedido_empresadelivery
	FOREIGN KEY (empresaDeliveryId) REFERENCES EmpresaDelivery (empresaDeliveryId);

ALTER TABLE PedidoKit ADD CONSTRAINT FK_PedidoKit_Empresa
	FOREIGN KEY (empresaId) REFERENCES Empresa (empresaId) ON DELETE NO ACTION ON UPDATE NO ACTION;
ALTER TABLE PedidoKit ADD CONSTRAINT FK_PedidoKit_Kit
	FOREIGN KEY (kitId) REFERENCES Kit (kitId) ON DELETE NO ACTION ON UPDATE NO ACTION;
ALTER TABLE PedidoKit ADD CONSTRAINT FK_PedidoKit_Pedido
	FOREIGN KEY (pedidoId) REFERENCES Pedido (pedidoId) ON DELETE NO ACTION ON UPDATE NO ACTION;

/* Comentários */

COMMENT ON TABLE Cliente IS 'Cadastro de clientes da empresa';
COMMENT ON COLUMN Cliente.clienteId IS 'Id do sistema para identificar um cliente da empresa';
COMMENT ON COLUMN Cliente.empresaId IS 'Id do sistema para identificar a empresa';
COMMENT ON COLUMN Cliente.nome IS 'Nome do cliente';
COMMENT ON COLUMN Cliente.tipo IS 'Tipo de cliente; "F" - pessoa física "J" - pessoa jurídica';
COMMENT ON COLUMN Cliente.cpf IS 'CPF do cliente se for pessoa física';
COMMENT ON COLUMN Cliente.cnpj IS 'CNPJ do cliente se for pessoa jurídica';
COMMENT ON COLUMN Cliente.email IS 'Email da pessoa de contato';
COMMENT ON COLUMN Cliente.dddCel IS 'Código de área do celular da pessoa de contato';
COMMENT ON COLUMN Cliente.cel IS 'Número do celular da pessoa de contato';

COMMENT ON TABLE ClienteEndereco IS 'Os endereços de entrega que um cliente pode ter: Endereço da casa, Endereço do trabalho, Endereço dos avós, etc.';
COMMENT ON COLUMN ClienteEndereco.clienteEnderecoId IS 'Id do sistema para identificar um endereço de entrega do cliente.';
COMMENT ON COLUMN ClienteEndereco.empresaId IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN ClienteEndereco.clienteId IS 'Id do sistema para identificar o cliente.';
COMMENT ON COLUMN ClienteEndereco.tipoEnderecoId IS 'Id do sistema para identificar o tipo de endereço';
COMMENT ON COLUMN ClienteEndereco.logradouro IS 'Nome da Rua, Avenida, etc...';
COMMENT ON COLUMN ClienteEndereco.numero IS 'Número da rua. Pode ser descrição também.';
COMMENT ON COLUMN ClienteEndereco.complemento IS 'Complemento do logradouro';
COMMENT ON COLUMN ClienteEndereco.cidade IS 'Nome da cidade.';
COMMENT ON COLUMN ClienteEndereco.bairro IS 'Nome do bairro.';
COMMENT ON COLUMN ClienteEndereco.ufId IS 'Id do sistema para identificar o estado.';
COMMENT ON COLUMN ClienteEndereco.cep IS 'CEP do logradouro.';
COMMENT ON COLUMN ClienteEndereco.nomeContato IS 'Nome do contato';
COMMENT ON COLUMN ClienteEndereco.status IS 'Status do endereço do cliente. A - Ativo I - Inativo';
COMMENT ON COLUMN ClienteEndereco.latitude IS 'Latitude do endereço.';
COMMENT ON COLUMN ClienteEndereco.longitude IS 'Longitude do endereço';

COMMENT ON TABLE Pedido IS 'Registro de pedidos. Tipos: E - Encomenda de cliente; D - Pedido feito via Delivery; B - Pedido feito no balcão via Whatsapp';
COMMENT ON COLUMN Pedido.pedidoId IS 'Id do sistema para identificar um pedido.';
COMMENT ON COLUMN Pedido.empresaId IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN Pedido.clienteId IS 'Id do sistema para identificar o cliente que fez o pedido.';
COMMENT ON COLUMN Pedido.tipoPedido IS 'Tipo de pedido: E - Encomenda (somente produtos); D - Delivery (somente kits); B - Balcão via Whatsapp (somente kits)';
COMMENT ON COLUMN Pedido.dataPedido IS 'Data e hora de registro do pedido.';
COMMENT ON COLUMN Pedido.usuarioId IS 'Id do usuário que registrou o pedido';
COMMENT ON COLUMN Pedido.dataEnvio IS 'Data e hora em que o pedido foi despachado.';
COMMENT ON COLUMN Pedido.status IS 'Status do pedido, na sequência do fluxo desde o registro até o despacho: A - Aguardando pagamento; E - Aguardando embalar; D - Aguardando despachar; X - Despachado; C - Cancelado';
COMMENT ON COLUMN Pedido.clienteEnderecoId IS 'Endereço de entrega do pedido. Vazio quando o cliente retira no balcão.';
COMMENT ON COLUMN Pedido.dataEntrega IS 'Data e hora combinadas para a entrega ou retirada do pedido.';
COMMENT ON COLUMN Pedido.observacao IS 'Observações do pedido (ex.: recado no cartão, instruções de entrega).';
COMMENT ON COLUMN Pedido.formaEntrega IS 'Forma de entrega: R = Retirada pelo cliente, P = Entrega própria (carro da empresa), A = Entregador de aplicativo em pedido do balcão (ex.: entrega avulsa do iFood), D = Delivery por aplicativo (iFood, 99, Keeta...).';
COMMENT ON COLUMN Pedido.valorFrete IS 'Frete cobrado do cliente. Usado na entrega própria (P) e no entregador de aplicativo (A).';
COMMENT ON COLUMN Pedido.empresaDeliveryId IS 'Aplicativo de delivery da empresa usado no pedido. Obrigatório quando formaEntrega = A ou D.';
COMMENT ON COLUMN Pedido.codigoExterno IS 'Número do pedido (D) ou da entrega (A) no aplicativo, para conferência.';
COMMENT ON COLUMN Pedido.formaPagamento IS 'Forma de pagamento do pedido: P = PIX, C = Cartão de crédito. Define o preço praticado sugerido para os kits.';
COMMENT ON COLUMN Pedido.taxaDelivery IS 'Taxa (%) do aplicativo copiada de EmpresaDelivery no momento do pedido.';

COMMENT ON TABLE PedidoKit IS 'Registra os kits que devem ser produzidos para atender o pedido.';
COMMENT ON COLUMN PedidoKit.pedidoKitId IS 'Id do sistema para identificar um kit do pedido';
COMMENT ON COLUMN PedidoKit.empresaId IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN PedidoKit.pedidoId IS 'Id para identificar o pedido';
COMMENT ON COLUMN PedidoKit.kitId IS 'Id para identificar o kit';
COMMENT ON COLUMN PedidoKit.quantidade IS 'Quantidade de kits constantes no pedido';
COMMENT ON COLUMN PedidoKit.precoUnitario IS 'Preço do kit no momento do pedido.';

COMMENT ON TABLE TipoEndereco IS 'Cadastro de tipos de endereço do cliente: Residencial, Comercial, De Parente, De Amigo, etc.';
COMMENT ON COLUMN TipoEndereco.tipoEnderecoId IS 'Id do sistema para identificar o tipo de endereço do cliente para entrega de pedidos.';
COMMENT ON COLUMN TipoEndereco.nome IS 'Nome do tipo de endereço: Residencial, Comercial, De Parente, etc...';
COMMENT ON COLUMN TipoEndereco.empresaId IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN TipoEndereco.status IS 'Status do tipo de endereço. A - ativo I - inativo';

COMMIT;
