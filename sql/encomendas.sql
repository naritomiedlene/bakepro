-- =============================================================================
-- Encomendas: tipos, orçamento, sinal, saldo e agenda (2026-12-29)
-- -----------------------------------------------------------------------------
-- A encomenda é um PEDIDO do tipo E: cliente, entrega, frete, kits e
-- cancelamento continuam em pedido/pedidokit. As tabelas novas guardam o resto:
--   tipoencomenda     regras de cada tipo (sinal, prazos, cancelamento)
--   encomenda         dados do evento e regras combinadas (1 por pedido)
--   pedidoproduto     produtos avulsos do pedido
--   pedidoadicional   adicionais (topo, flores, decoração...)
--   pedidopagamento   sinal, parcelas e saldo
--   pedidoimagem      fotos de referência
--   agendaencomenda   dias com limite próprio ou bloqueados
-- e statusencomenda (já existia, sem uso) vira o histórico da encomenda.
--
-- Status do pedido na encomenda: O = Orçamento (novo), A = Aguardando sinal,
-- E = Confirmada / aguardando embalar, D, X e C como nos outros pedidos.
--
-- Rode DEPOIS de sql/pedido_comprovante.sql e sql/login_seguro_2_rls.sql (já
-- estão no banco). Roda numa transação só: se der erro, nada é gravado. Pode
-- rodar mais de uma vez. Rode tudo de uma vez no SQL Editor do Supabase.
-- =============================================================================

BEGIN;

-- 1. Tabelas ------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.tipoencomenda
(
	tipoencomendaid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	nome varchar(40) NOT NULL,
	percentualsinalminimo numeric(5,2) NOT NULL,
	percentualsinalsugerido numeric(5,2) NOT NULL,
	antecedenciaminimadias integer NOT NULL DEFAULT 0,
	validadeorcamentodias integer NOT NULL DEFAULT 7,
	diasquitacaosaldo integer NOT NULL DEFAULT 0,
	diascancelamento integer NOT NULL DEFAULT 0,
	percentualretencao numeric(5,2) NOT NULL DEFAULT 0,
	status char(1) NOT NULL DEFAULT 'A',
	CONSTRAINT pk_tipoencomenda PRIMARY KEY (tipoencomendaid),
	CONSTRAINT uk_tipoencomenda_empresa_nome UNIQUE (empresaid, nome),
	CONSTRAINT ck_tipoencomenda_sinal CHECK (percentualsinalminimo >= 0 AND percentualsinalsugerido >= percentualsinalminimo AND percentualsinalsugerido <= 100),
	CONSTRAINT ck_tipoencomenda_dias CHECK (antecedenciaminimadias >= 0 AND validadeorcamentodias >= 0 AND diasquitacaosaldo >= 0 AND diascancelamento >= 0),
	CONSTRAINT ck_tipoencomenda_retencao CHECK (percentualretencao BETWEEN 0 AND 100),
	CONSTRAINT ck_tipoencomenda_status CHECK (status IN ('A', 'I')),
	CONSTRAINT fk_tipoencomenda_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid)
);

CREATE TABLE IF NOT EXISTS public.encomenda
(
	encomendaid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	pedidoid bigint NOT NULL,
	tipoencomendaid bigint NOT NULL,
	nomeevento varchar(60) NULL,
	dataevento timestamp NULL,
	localevento varchar(150) NULL,
	qtdconvidados integer NULL,
	datavalidadeorcamento date NULL,
	dataaceite timestamp NULL,
	valordesconto numeric(12,2) NOT NULL DEFAULT 0,
	percentualsinal numeric(5,2) NOT NULL,
	usuarioautorizacaoid bigint NULL,
	datalimitesaldo date NULL,
	diascancelamento integer NOT NULL DEFAULT 0,
	percentualretencao numeric(5,2) NOT NULL DEFAULT 0,
	CONSTRAINT pk_encomenda PRIMARY KEY (encomendaid),
	CONSTRAINT uk_encomenda_pedido UNIQUE (pedidoid),
	CONSTRAINT ck_encomenda_convidados CHECK (qtdconvidados > 0),
	CONSTRAINT ck_encomenda_desconto CHECK (valordesconto >= 0),
	CONSTRAINT ck_encomenda_sinal CHECK (percentualsinal BETWEEN 0 AND 100),
	CONSTRAINT ck_encomenda_cancelamento CHECK (diascancelamento >= 0 AND percentualretencao BETWEEN 0 AND 100),
	CONSTRAINT fk_encomenda_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid),
	CONSTRAINT fk_encomenda_pedido FOREIGN KEY (pedidoid) REFERENCES public.pedido (pedidoid) ON DELETE CASCADE,
	CONSTRAINT fk_encomenda_tipoencomenda FOREIGN KEY (tipoencomendaid) REFERENCES public.tipoencomenda (tipoencomendaid),
	CONSTRAINT fk_encomenda_usuarioautorizacao FOREIGN KEY (usuarioautorizacaoid) REFERENCES public.usuario (usuarioid)
);

CREATE TABLE IF NOT EXISTS public.pedidoproduto
(
	pedidoprodutoid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	pedidoid bigint NOT NULL,
	produtoid bigint NOT NULL,
	quantidade numeric(12,0) NOT NULL,
	precounitario numeric(12,2) NOT NULL,
	personalizacao varchar(500) NULL,
	CONSTRAINT pk_pedidoproduto PRIMARY KEY (pedidoprodutoid),
	CONSTRAINT ck_pedidoproduto_valores CHECK (quantidade > 0 AND precounitario >= 0),
	CONSTRAINT fk_pedidoproduto_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid),
	CONSTRAINT fk_pedidoproduto_pedido FOREIGN KEY (pedidoid) REFERENCES public.pedido (pedidoid) ON DELETE CASCADE,
	CONSTRAINT fk_pedidoproduto_produto FOREIGN KEY (produtoid) REFERENCES public.produto (produtoid)
);

CREATE TABLE IF NOT EXISTS public.pedidoadicional
(
	pedidoadicionalid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	pedidoid bigint NOT NULL,
	pedidoprodutoid bigint NULL,
	itemid bigint NULL,
	descricao varchar(100) NOT NULL,
	quantidade numeric(12,2) NOT NULL DEFAULT 1,
	custounitario numeric(12,2) NOT NULL DEFAULT 0,
	precounitario numeric(12,2) NOT NULL DEFAULT 0,
	CONSTRAINT pk_pedidoadicional PRIMARY KEY (pedidoadicionalid),
	CONSTRAINT ck_pedidoadicional_valores CHECK (quantidade > 0 AND custounitario >= 0 AND precounitario >= 0),
	CONSTRAINT fk_pedidoadicional_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid),
	CONSTRAINT fk_pedidoadicional_pedido FOREIGN KEY (pedidoid) REFERENCES public.pedido (pedidoid) ON DELETE CASCADE,
	CONSTRAINT fk_pedidoadicional_pedidoproduto FOREIGN KEY (pedidoprodutoid) REFERENCES public.pedidoproduto (pedidoprodutoid) ON DELETE CASCADE,
	CONSTRAINT fk_pedidoadicional_item FOREIGN KEY (itemid) REFERENCES public.item (itemid)
);

CREATE TABLE IF NOT EXISTS public.pedidopagamento
(
	pedidopagamentoid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	pedidoid bigint NOT NULL,
	tipo char(1) NOT NULL,
	valor numeric(12,2) NOT NULL,
	datavencimento date NOT NULL,
	datapagamento timestamp NULL,
	formapagamento char(1) NULL,
	usuarioid bigint NULL,
	observacao varchar(200) NULL,
	CONSTRAINT pk_pedidopagamento PRIMARY KEY (pedidopagamentoid),
	CONSTRAINT ck_pedidopagamento_tipo CHECK (tipo IN ('S', 'P', 'Q')),
	CONSTRAINT ck_pedidopagamento_valor CHECK (valor > 0),
	CONSTRAINT ck_pedidopagamento_forma CHECK (formapagamento IN ('P', 'C', 'D')),
	CONSTRAINT ck_pedidopagamento_recebido CHECK (datapagamento IS NULL OR formapagamento IS NOT NULL),
	CONSTRAINT fk_pedidopagamento_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid),
	CONSTRAINT fk_pedidopagamento_pedido FOREIGN KEY (pedidoid) REFERENCES public.pedido (pedidoid),
	CONSTRAINT fk_pedidopagamento_usuario FOREIGN KEY (usuarioid) REFERENCES public.usuario (usuarioid)
);

CREATE TABLE IF NOT EXISTS public.pedidoimagem
(
	pedidoimagemid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	pedidoid bigint NOT NULL,
	pedidoprodutoid bigint NULL,
	caminho text NOT NULL,
	nomearquivo text NULL,
	datacriacao timestamptz NOT NULL DEFAULT now(),
	CONSTRAINT pk_pedidoimagem PRIMARY KEY (pedidoimagemid),
	CONSTRAINT fk_pedidoimagem_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid),
	CONSTRAINT fk_pedidoimagem_pedido FOREIGN KEY (pedidoid) REFERENCES public.pedido (pedidoid) ON DELETE CASCADE,
	CONSTRAINT fk_pedidoimagem_pedidoproduto FOREIGN KEY (pedidoprodutoid) REFERENCES public.pedidoproduto (pedidoprodutoid) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS public.agendaencomenda
(
	agendaencomendaid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	data date NOT NULL,
	limite integer NOT NULL DEFAULT 0,
	motivo varchar(100) NULL,
	CONSTRAINT pk_agendaencomenda PRIMARY KEY (agendaencomendaid),
	CONSTRAINT uk_agendaencomenda_empresa_data UNIQUE (empresaid, data),
	CONSTRAINT ck_agendaencomenda_limite CHECK (limite >= 0),
	CONSTRAINT fk_agendaencomenda_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid)
);

-- Índices (as restrições UNIQUE acima já criam os delas).
CREATE INDEX IF NOT EXISTS ixfk_encomenda_empresa ON public.encomenda (empresaid);
CREATE INDEX IF NOT EXISTS ixfk_encomenda_tipoencomenda ON public.encomenda (tipoencomendaid);
CREATE INDEX IF NOT EXISTS ixfk_pedidoproduto_empresa ON public.pedidoproduto (empresaid);
CREATE INDEX IF NOT EXISTS ixfk_pedidoproduto_pedido ON public.pedidoproduto (pedidoid);
CREATE INDEX IF NOT EXISTS ixfk_pedidoproduto_produto ON public.pedidoproduto (produtoid);
CREATE INDEX IF NOT EXISTS ixfk_pedidoadicional_empresa ON public.pedidoadicional (empresaid);
CREATE INDEX IF NOT EXISTS ixfk_pedidoadicional_pedido ON public.pedidoadicional (pedidoid);
CREATE INDEX IF NOT EXISTS ixfk_pedidoadicional_pedidoproduto ON public.pedidoadicional (pedidoprodutoid);
CREATE INDEX IF NOT EXISTS ixfk_pedidoadicional_item ON public.pedidoadicional (itemid);
CREATE INDEX IF NOT EXISTS ixfk_pedidopagamento_empresa ON public.pedidopagamento (empresaid);
CREATE INDEX IF NOT EXISTS ixfk_pedidopagamento_pedido ON public.pedidopagamento (pedidoid);
CREATE INDEX IF NOT EXISTS ixfk_pedidoimagem_empresa ON public.pedidoimagem (empresaid);
CREATE INDEX IF NOT EXISTS ixfk_pedidoimagem_pedido ON public.pedidoimagem (pedidoid);

-- 2. Tabelas que já existem -----------------------------------------------------

-- Histórico de status: aponta para encomenda e guarda quem mudou.
DO $$
BEGIN
	IF NOT EXISTS (SELECT 1 FROM pg_constraint
	               WHERE conrelid = 'public.statusencomenda'::regclass
	                 AND conname = 'fk_statusencomenda_encomenda') THEN
		IF EXISTS (SELECT 1 FROM public.statusencomenda) THEN
			RAISE EXCEPTION 'statusencomenda já tem linhas, e elas não apontam para nenhuma encomenda. Nada foi alterado.';
		END IF;
		ALTER TABLE public.statusencomenda
			ADD CONSTRAINT fk_statusencomenda_encomenda
			FOREIGN KEY (encomendaid) REFERENCES public.encomenda (encomendaid) ON DELETE CASCADE;
	END IF;
END $$;
ALTER TABLE public.statusencomenda ADD COLUMN IF NOT EXISTS usuarioid bigint NULL;
ALTER TABLE public.statusencomenda DROP CONSTRAINT IF EXISTS fk_statusencomenda_usuario;
ALTER TABLE public.statusencomenda ADD CONSTRAINT fk_statusencomenda_usuario
	FOREIGN KEY (usuarioid) REFERENCES public.usuario (usuarioid) ON DELETE SET NULL;

-- Comprovante pode ser de um pagamento específico (sinal, parcela, saldo).
ALTER TABLE public.pedidocomprovante ADD COLUMN IF NOT EXISTS pedidopagamentoid bigint NULL;
ALTER TABLE public.pedidocomprovante DROP CONSTRAINT IF EXISTS fk_pedidocomprovante_pedidopagamento;
ALTER TABLE public.pedidocomprovante ADD CONSTRAINT fk_pedidocomprovante_pedidopagamento
	FOREIGN KEY (pedidopagamentoid) REFERENCES public.pedidopagamento (pedidopagamentoid) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS ixfk_pedidocomprovante_pedidopagamento ON public.pedidocomprovante (pedidopagamentoid);

-- Orçamento (O) só na encomenda; também pode ser cancelado.
ALTER TABLE public.pedido DROP CONSTRAINT IF EXISTS ck_pedido_orcamento;
ALTER TABLE public.pedido ADD CONSTRAINT ck_pedido_orcamento
	CHECK (tipopedido = 'E' OR (status <> 'O' AND statuscancelamento IS DISTINCT FROM 'O'));
ALTER TABLE public.pedido DROP CONSTRAINT IF EXISTS ck_pedido_statuscancelamento;
ALTER TABLE public.pedido ADD CONSTRAINT ck_pedido_statuscancelamento
	CHECK (statuscancelamento IS NULL OR statuscancelamento IN ('O', 'A', 'E', 'D'));

-- 3. Histórico gravado pelo banco -------------------------------------------------

CREATE OR REPLACE FUNCTION public.app_encomenda_historico()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	-- Chamada pela encomenda nova ou pela mudança de status do pedido dela.
	INSERT INTO statusencomenda (encomendaid, datastatus, status, usuarioid)
	SELECT e.encomendaid, now() AT TIME ZONE 'America/Sao_Paulo', p.status,
	       (SELECT u.usuarioid FROM usuario u WHERE u.authid = auth.uid() LIMIT 1)
	FROM encomenda e
	JOIN pedido p ON p.pedidoid = e.pedidoid
	WHERE e.pedidoid = NEW.pedidoid;
	RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.app_encomenda_historico() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_encomenda_historico ON public.encomenda;
CREATE TRIGGER trg_encomenda_historico
	AFTER INSERT ON public.encomenda
	FOR EACH ROW EXECUTE FUNCTION public.app_encomenda_historico();

DROP TRIGGER IF EXISTS trg_pedido_encomenda_historico ON public.pedido;
CREATE TRIGGER trg_pedido_encomenda_historico
	AFTER UPDATE OF status ON public.pedido
	FOR EACH ROW
	WHEN (NEW.tipopedido = 'E' AND OLD.status IS DISTINCT FROM NEW.status)
	EXECUTE FUNCTION public.app_encomenda_historico();

-- 4. Regras de acesso (RLS) ---------------------------------------------------------

DO $$
DECLARE
	t text;
BEGIN
	FOREACH t IN ARRAY ARRAY[
		'tipoencomenda', 'encomenda', 'pedidoproduto', 'pedidoadicional',
		'pedidopagamento', 'pedidoimagem', 'agendaencomenda'
	] LOOP
		EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
		EXECUTE format('DROP POLICY IF EXISTS empresa_acesso ON public.%I', t);
		EXECUTE format(
			'CREATE POLICY empresa_acesso ON public.%I FOR ALL TO authenticated
			 USING (public.app_pode_empresa(empresaid))
			 WITH CHECK (public.app_pode_empresa(empresaid))', t);
		EXECUTE format('REVOKE ALL ON public.%I FROM anon', t);
		EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated', t);
	END LOOP;
END $$;

-- Histórico: antes qualquer logado lia; agora só a empresa da encomenda, e
-- ninguém grava direto (quem grava é o gatilho acima).
ALTER TABLE public.statusencomenda ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS geral_ler ON public.statusencomenda;
DROP POLICY IF EXISTS geral_gravar ON public.statusencomenda;
DROP POLICY IF EXISTS empresa_pela_mae ON public.statusencomenda;
CREATE POLICY empresa_pela_mae ON public.statusencomenda FOR SELECT TO authenticated
	USING (EXISTS (SELECT 1 FROM public.encomenda m WHERE m.encomendaid = statusencomenda.encomendaid));

-- 5. Fotos de referência (bucket privado, até 10 MB) -----------------------------------

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('pedido-imagens', 'pedido-imagens', false, 10485760,
	ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO UPDATE SET
	public = false,
	file_size_limit = EXCLUDED.file_size_limit,
	allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS pedido_imagens_ler ON storage.objects;
DROP POLICY IF EXISTS pedido_imagens_incluir ON storage.objects;
DROP POLICY IF EXISTS pedido_imagens_excluir ON storage.objects;
CREATE POLICY pedido_imagens_ler ON storage.objects FOR SELECT TO authenticated
	USING (bucket_id = 'pedido-imagens'
		AND (public.app_is_super_admin() OR (storage.foldername(name))[1] = 'empresa' || public.app_empresa_id()::text));
CREATE POLICY pedido_imagens_incluir ON storage.objects FOR INSERT TO authenticated
	WITH CHECK (bucket_id = 'pedido-imagens'
		AND (public.app_is_super_admin() OR (storage.foldername(name))[1] = 'empresa' || public.app_empresa_id()::text));
CREATE POLICY pedido_imagens_excluir ON storage.objects FOR DELETE TO authenticated
	USING (bucket_id = 'pedido-imagens'
		AND (public.app_is_super_admin() OR (storage.foldername(name))[1] = 'empresa' || public.app_empresa_id()::text));

-- 6. Tipos iniciais, um conjunto por empresa (ajuste depois na tela) ---------------------

INSERT INTO public.tipoencomenda
	(empresaid, nome, percentualsinalminimo, percentualsinalsugerido, antecedenciaminimadias,
	 diasquitacaosaldo, diascancelamento, percentualretencao)
SELECT e.empresaid, v.nome, v.minimo, v.sugerido, v.antecedencia, v.quitacao, v.cancelamento, v.retencao
FROM public.empresa e
CROSS JOIN (VALUES
	('Encomenda pequena',     30, 50,  3,  0,  2, 50),
	('Festa ou evento',       50, 50, 15,  3, 10, 50),
	('Casamento',             30, 50, 60, 15, 30, 50),
	('Produto personalizado', 50, 50,  7,  0,  5, 50)
) AS v(nome, minimo, sugerido, antecedencia, quitacao, cancelamento, retencao)
ON CONFLICT (empresaid, nome) DO NOTHING;

-- 7. Comentários --------------------------------------------------------------------------

COMMENT ON TABLE public.tipoencomenda IS 'Tipos de encomenda da empresa e as regras sugeridas para cada um.';
COMMENT ON COLUMN public.tipoencomenda.tipoencomendaid IS 'Id do sistema para identificar o tipo de encomenda.';
COMMENT ON COLUMN public.tipoencomenda.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.tipoencomenda.nome IS 'Nome do tipo: Encomenda pequena, Festa ou evento, Casamento, Produto personalizado...';
COMMENT ON COLUMN public.tipoencomenda.percentualsinalminimo IS 'Sinal mínimo (%). Abaixo dele, só com autorização do administrador.';
COMMENT ON COLUMN public.tipoencomenda.percentualsinalsugerido IS 'Sinal (%) que já vem preenchido na encomenda.';
COMMENT ON COLUMN public.tipoencomenda.antecedenciaminimadias IS 'Dias mínimos entre o pedido e a entrega.';
COMMENT ON COLUMN public.tipoencomenda.validadeorcamentodias IS 'Dias de validade do orçamento.';
COMMENT ON COLUMN public.tipoencomenda.diasquitacaosaldo IS 'Dias antes da entrega em que tudo deve estar pago (0 = no dia).';
COMMENT ON COLUMN public.tipoencomenda.diascancelamento IS 'Cancelando até esses dias antes da entrega, o sinal é devolvido inteiro.';
COMMENT ON COLUMN public.tipoencomenda.percentualretencao IS 'Parte do sinal (%) que fica com a empresa no cancelamento fora do prazo.';
COMMENT ON COLUMN public.tipoencomenda.status IS 'Status do tipo. A - Ativo; I - Inativo';

COMMENT ON TABLE public.encomenda IS 'Dados próprios da encomenda (pedido tipo E). Uma linha por pedido.';
COMMENT ON COLUMN public.encomenda.encomendaid IS 'Id do sistema para identificar a encomenda.';
COMMENT ON COLUMN public.encomenda.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.encomenda.pedidoid IS 'Pedido da encomenda (tipo E).';
COMMENT ON COLUMN public.encomenda.tipoencomendaid IS 'Tipo da encomenda.';
COMMENT ON COLUMN public.encomenda.nomeevento IS 'Nome do evento (ex.: Aniversário da Ana).';
COMMENT ON COLUMN public.encomenda.dataevento IS 'Data e hora do evento. A data da entrega fica em pedido.dataentrega.';
COMMENT ON COLUMN public.encomenda.localevento IS 'Nome do local (ex.: Salão Jardim). O endereço fica no pedido.';
COMMENT ON COLUMN public.encomenda.qtdconvidados IS 'Número de convidados.';
COMMENT ON COLUMN public.encomenda.datavalidadeorcamento IS 'Até quando o orçamento vale.';
COMMENT ON COLUMN public.encomenda.dataaceite IS 'Quando o cliente aceitou o orçamento.';
COMMENT ON COLUMN public.encomenda.valordesconto IS 'Desconto (R$) no total da encomenda.';
COMMENT ON COLUMN public.encomenda.percentualsinal IS 'Sinal (%) combinado com o cliente.';
COMMENT ON COLUMN public.encomenda.usuarioautorizacaoid IS 'Administrador que autorizou sinal abaixo do mínimo.';
COMMENT ON COLUMN public.encomenda.datalimitesaldo IS 'Data em que tudo deve estar pago.';
COMMENT ON COLUMN public.encomenda.diascancelamento IS 'Prazo de cancelamento combinado (copiado do tipo).';
COMMENT ON COLUMN public.encomenda.percentualretencao IS 'Retenção do sinal (%) combinada (copiada do tipo).';

COMMENT ON TABLE public.pedidoproduto IS 'Produtos avulsos do pedido (encomendas).';
COMMENT ON COLUMN public.pedidoproduto.pedidoprodutoid IS 'Id do sistema para identificar o produto do pedido.';
COMMENT ON COLUMN public.pedidoproduto.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.pedidoproduto.pedidoid IS 'Id para identificar o pedido.';
COMMENT ON COLUMN public.pedidoproduto.produtoid IS 'Id para identificar o produto.';
COMMENT ON COLUMN public.pedidoproduto.quantidade IS 'Quantidade do produto no pedido.';
COMMENT ON COLUMN public.pedidoproduto.precounitario IS 'Preço combinado, no momento do pedido.';
COMMENT ON COLUMN public.pedidoproduto.personalizacao IS 'Personalização pedida: tema, cores, nome, idade...';

COMMENT ON TABLE public.pedidoadicional IS 'Adicionais do pedido: topo, flores, decoração, montagem...';
COMMENT ON COLUMN public.pedidoadicional.pedidoadicionalid IS 'Id do sistema para identificar o adicional.';
COMMENT ON COLUMN public.pedidoadicional.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.pedidoadicional.pedidoid IS 'Id para identificar o pedido.';
COMMENT ON COLUMN public.pedidoadicional.pedidoprodutoid IS 'Produto que recebe o adicional. Vazio = vale para a encomenda toda.';
COMMENT ON COLUMN public.pedidoadicional.itemid IS 'Item do cadastro a comprar para o adicional, se houver.';
COMMENT ON COLUMN public.pedidoadicional.descricao IS 'Descrição do adicional.';
COMMENT ON COLUMN public.pedidoadicional.quantidade IS 'Quantidade do adicional.';
COMMENT ON COLUMN public.pedidoadicional.custounitario IS 'Custo de 1 unidade para a empresa.';
COMMENT ON COLUMN public.pedidoadicional.precounitario IS 'Preço de 1 unidade para o cliente.';

COMMENT ON TABLE public.pedidopagamento IS 'Pagamentos previstos e recebidos do pedido: sinal, parcelas e saldo.';
COMMENT ON COLUMN public.pedidopagamento.pedidopagamentoid IS 'Id do sistema para identificar o pagamento.';
COMMENT ON COLUMN public.pedidopagamento.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.pedidopagamento.pedidoid IS 'Id para identificar o pedido.';
COMMENT ON COLUMN public.pedidopagamento.tipo IS 'Tipo do pagamento. S - Sinal; P - Parcela; Q - Quitação do saldo';
COMMENT ON COLUMN public.pedidopagamento.valor IS 'Valor do pagamento.';
COMMENT ON COLUMN public.pedidopagamento.datavencimento IS 'Data combinada para o pagamento.';
COMMENT ON COLUMN public.pedidopagamento.datapagamento IS 'Quando foi recebido. Vazio = a receber.';
COMMENT ON COLUMN public.pedidopagamento.formapagamento IS 'Forma de pagamento. P - PIX; C - Cartão de crédito; D - Dinheiro';
COMMENT ON COLUMN public.pedidopagamento.usuarioid IS 'Usuário que registrou o recebimento.';
COMMENT ON COLUMN public.pedidopagamento.observacao IS 'Observação do pagamento.';

COMMENT ON TABLE public.pedidoimagem IS 'Fotos de referência do pedido (arquivo no Storage, bucket privado pedido-imagens).';
COMMENT ON COLUMN public.pedidoimagem.pedidoimagemid IS 'Id do sistema para identificar a imagem.';
COMMENT ON COLUMN public.pedidoimagem.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.pedidoimagem.pedidoid IS 'Id para identificar o pedido.';
COMMENT ON COLUMN public.pedidoimagem.pedidoprodutoid IS 'Produto da foto. Vazio = vale para a encomenda toda.';
COMMENT ON COLUMN public.pedidoimagem.caminho IS 'Caminho do arquivo no bucket pedido-imagens.';
COMMENT ON COLUMN public.pedidoimagem.nomearquivo IS 'Nome original do arquivo carregado.';
COMMENT ON COLUMN public.pedidoimagem.datacriacao IS 'Data e hora do envio.';

COMMENT ON TABLE public.agendaencomenda IS 'Dias com limite próprio de encomendas ou bloqueados. Os outros dias usam o limite padrão das Configurações.';
COMMENT ON COLUMN public.agendaencomenda.agendaencomendaid IS 'Id do sistema para identificar o dia.';
COMMENT ON COLUMN public.agendaencomenda.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.agendaencomenda.data IS 'Dia da entrega.';
COMMENT ON COLUMN public.agendaencomenda.limite IS 'Máximo de encomendas no dia (0 = dia bloqueado).';
COMMENT ON COLUMN public.agendaencomenda.motivo IS 'Motivo (ex.: férias, feriado).';

COMMENT ON TABLE public.statusencomenda IS 'Histórico de status da encomenda, gravado pelo banco.';
COMMENT ON COLUMN public.statusencomenda.encomendaid IS 'Id para identificar a encomenda.';
COMMENT ON COLUMN public.statusencomenda.datastatus IS 'Data e hora da mudança (hora de Brasília).';
COMMENT ON COLUMN public.statusencomenda.status IS 'Status para o qual o pedido mudou.';
COMMENT ON COLUMN public.statusencomenda.usuarioid IS 'Usuário que fez a mudança.';
COMMENT ON COLUMN public.pedidocomprovante.pedidopagamentoid IS 'Pagamento do comprovante (sinal, parcela ou saldo), se houver.';
COMMENT ON COLUMN public.pedido.tipopedido IS 'Tipo de pedido: E - Encomenda (produtos e kits); D - Delivery (somente kits); B - Balcão via Whatsapp (somente kits)';
COMMENT ON COLUMN public.pedido.status IS 'Status do pedido: O - Orçamento (só encomenda); A - Aguardando pagamento (na encomenda, o sinal); E - Aguardando embalar (na encomenda, confirmada); D - Aguardando despachar; X - Despachado; C - Cancelado';

COMMIT;

-- Faz a API enxergar as tabelas novas na hora.
NOTIFY pgrst, 'reload schema';

-- Conferência: tabelas_com_rls = 7, gatilhos = 2, tipos = 4 por empresa.
SELECT
	(SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
	 WHERE n.nspname = 'public' AND c.relrowsecurity AND c.relname IN
	 ('tipoencomenda', 'encomenda', 'pedidoproduto', 'pedidoadicional', 'pedidopagamento', 'pedidoimagem', 'agendaencomenda')) AS tabelas_com_rls,
	(SELECT count(*) FROM pg_trigger WHERE tgname IN ('trg_encomenda_historico', 'trg_pedido_encomenda_historico')) AS gatilhos,
	(SELECT count(*) FROM public.tipoencomenda) AS tipos,
	(SELECT count(*) FROM public.empresa) AS empresas;
