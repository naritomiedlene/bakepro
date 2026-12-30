-- =============================================================================
-- Estoque: saldos, lotes, produção e histórico de movimentações (2026-12-29)
-- -----------------------------------------------------------------------------
--   localestoque  onde se guarda: Freezer 1, Geladeira, Adega...
--   estoque       1 linha por item ou por produto fabricado: mínimo, conservação
--                 padrão e prazos de validade
--   producao      registro de cada produção de base ou de produto
--   estoquelote   quanto há de cada lote, onde está guardado e quando vence
--   estoquemov    histórico: toda entrada e saída, com motivo e usuário
--   estoquereserva, estoquesaldo   consultas prontas (views)
--
-- O que muda nas tabelas antigas, que nunca foram usadas: estoque e estoquelote
-- são refeitas; estoqueprod e loteprod saem, porque item e produto passam a usar
-- as mesmas tabelas. Se alguma delas tiver linhas, o script PARA sem mudar nada.
--
-- Inclui o que a primeira etapa das telas usa: contagem, perda, correção de lote,
-- entrada pelas compras e o cadastro "Local de Estoque" no menu.
--
-- Não altera compras, pedidos, itens nem produtos, e não lança saldo nenhum.
-- Rode DEPOIS de encomendas.sql e produto_revenda.sql (já estão no banco), tudo
-- de uma vez, no SQL Editor do Supabase. Pode rodar mais de uma vez.
-- =============================================================================

BEGIN;

-- 1. Tabelas antigas: só saem se estiverem vazias ---------------------------------

DO $$
DECLARE
	t text;
	v_tem boolean;
BEGIN
	-- Já no modelo novo: nada a fazer.
	IF EXISTS (SELECT 1 FROM information_schema.columns
	           WHERE table_schema = 'public' AND table_name = 'estoque' AND column_name = 'produtoid') THEN
		RETURN;
	END IF;
	FOREACH t IN ARRAY ARRAY['loteprod', 'estoqueprod', 'estoquelote', 'estoque'] LOOP
		IF to_regclass('public.' || t) IS NOT NULL THEN
			EXECUTE format('SELECT EXISTS (SELECT 1 FROM public.%I)', t) INTO v_tem;
			IF v_tem THEN
				RAISE EXCEPTION 'A tabela % tem linhas. Nada foi alterado.', t;
			END IF;
		END IF;
	END LOOP;
	FOREACH t IN ARRAY ARRAY['loteprod', 'estoqueprod', 'estoquelote', 'estoque'] LOOP
		EXECUTE format('DROP TABLE IF EXISTS public.%I', t);
	END LOOP;
END $$;

-- 2. Tabelas ------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.localestoque
(
	localestoqueid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	nome varchar(40) NOT NULL,
	conservacao char(1) NOT NULL,
	status char(1) NOT NULL DEFAULT 'A',
	CONSTRAINT pk_localestoque PRIMARY KEY (localestoqueid),
	CONSTRAINT uk_localestoque_empresa_nome UNIQUE (empresaid, nome),
	CONSTRAINT uk_localestoque_id_empresa UNIQUE (localestoqueid, empresaid),
	CONSTRAINT ck_localestoque_conservacao CHECK (conservacao IN ('A', 'D', 'G', 'F')),
	CONSTRAINT ck_localestoque_status CHECK (status IN ('A', 'I')),
	CONSTRAINT fk_localestoque_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid)
);

CREATE TABLE IF NOT EXISTS public.estoque
(
	estoqueid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	itemid bigint NULL,
	produtoid bigint NULL,
	controlavalidade boolean NOT NULL DEFAULT false,
	conservacao char(1) NOT NULL DEFAULT 'A',
	diasambiente integer NULL,
	diasadega integer NULL,
	diasgeladeira integer NULL,
	diasfreezer integer NULL,
	estoqueminimo numeric(16,4) NOT NULL DEFAULT 0,
	estoqueseguranca numeric(16,4) NOT NULL DEFAULT 0,
	CONSTRAINT pk_estoque PRIMARY KEY (estoqueid),
	CONSTRAINT uk_estoque_item UNIQUE (itemid),
	CONSTRAINT uk_estoque_produto UNIQUE (produtoid),
	CONSTRAINT ck_estoque_item_ou_produto CHECK (num_nonnulls(itemid, produtoid) = 1),
	CONSTRAINT ck_estoque_conservacao CHECK (conservacao IN ('A', 'D', 'G', 'F')),
	CONSTRAINT ck_estoque_dias CHECK (diasambiente > 0 AND diasadega > 0 AND diasgeladeira > 0 AND diasfreezer > 0),
	CONSTRAINT ck_estoque_minimos CHECK (estoqueminimo >= 0 AND estoqueseguranca >= 0),
	CONSTRAINT fk_estoque_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid),
	CONSTRAINT fk_estoque_item FOREIGN KEY (itemid) REFERENCES public.item (itemid) ON DELETE CASCADE,
	CONSTRAINT fk_estoque_produto FOREIGN KEY (produtoid) REFERENCES public.produto (produtoid) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS public.producao
(
	producaoid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	estoqueid bigint NOT NULL,
	dataproducao date NOT NULL,
	quantidadeprevista numeric(16,4) NOT NULL,
	quantidadeproduzida numeric(16,4) NOT NULL,
	status char(1) NOT NULL DEFAULT 'F',
	observacao varchar(200) NULL,
	usuarioid bigint NULL,
	datacriacao timestamptz NOT NULL DEFAULT now(),
	CONSTRAINT pk_producao PRIMARY KEY (producaoid),
	CONSTRAINT ck_producao_quantidades CHECK (quantidadeprevista > 0 AND quantidadeproduzida >= 0),
	CONSTRAINT ck_producao_status CHECK (status IN ('F', 'C')),
	CONSTRAINT fk_producao_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid),
	CONSTRAINT fk_producao_estoque FOREIGN KEY (estoqueid) REFERENCES public.estoque (estoqueid),
	CONSTRAINT fk_producao_usuario FOREIGN KEY (usuarioid) REFERENCES public.usuario (usuarioid) ON DELETE SET NULL
);

CREATE TABLE IF NOT EXISTS public.estoquelote
(
	estoqueloteid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	estoqueid bigint NOT NULL,
	compraitemid bigint NULL,
	producaoid bigint NULL,
	localestoqueid bigint NOT NULL,
	datafabricacao date NULL,
	datavalidade date NULL,
	custounitario numeric(14,4) NOT NULL DEFAULT 0,
	saldo numeric(16,4) NOT NULL DEFAULT 0,
	datacriacao timestamptz NOT NULL DEFAULT now(),
	CONSTRAINT pk_estoquelote PRIMARY KEY (estoqueloteid),
	CONSTRAINT uk_estoquelote_compraitem UNIQUE (compraitemid, estoqueid),
	CONSTRAINT ck_estoquelote_origem CHECK (num_nonnulls(compraitemid, producaoid) <= 1),
	CONSTRAINT ck_estoquelote_datas CHECK (datavalidade >= datafabricacao),
	CONSTRAINT ck_estoquelote_valores CHECK (saldo >= 0 AND custounitario >= 0),
	CONSTRAINT fk_estoquelote_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid),
	CONSTRAINT fk_estoquelote_estoque FOREIGN KEY (estoqueid) REFERENCES public.estoque (estoqueid),
	CONSTRAINT fk_estoquelote_compraitem FOREIGN KEY (compraitemid) REFERENCES public.compraitem (compraitemid) ON DELETE SET NULL,
	-- Junto com a empresa: o lote não pode ir para o local de outra empresa.
	CONSTRAINT fk_estoquelote_localestoque FOREIGN KEY (localestoqueid, empresaid) REFERENCES public.localestoque (localestoqueid, empresaid),
	CONSTRAINT fk_estoquelote_producao FOREIGN KEY (producaoid) REFERENCES public.producao (producaoid)
);

CREATE TABLE IF NOT EXISTS public.estoquemov
(
	estoquemovid bigint GENERATED ALWAYS AS IDENTITY,
	empresaid bigint NOT NULL,
	estoqueloteid bigint NOT NULL,
	tipo char(1) NOT NULL,
	quantidade numeric(16,4) NOT NULL,
	saldolote numeric(16,4) NOT NULL,
	custounitario numeric(14,4) NOT NULL,
	motivo char(1) NULL,
	observacao varchar(200) NULL,
	pedidoid bigint NULL,
	producaoid bigint NULL,
	estornodeid bigint NULL,
	usuarioid bigint NULL,
	datamov timestamptz NOT NULL DEFAULT now(),
	CONSTRAINT pk_estoquemov PRIMARY KEY (estoquemovid),
	CONSTRAINT uk_estoquemov_estornode UNIQUE (estornodeid),
	CONSTRAINT ck_estoquemov_tipo CHECK (
		(tipo IN ('I', 'P') AND quantidade > 0)
		OR (tipo IN ('U', 'V', 'D') AND quantidade < 0)
		OR (tipo IN ('C', 'A', 'E') AND quantidade <> 0)
		OR (tipo = 'L' AND quantidade = 0)),
	CONSTRAINT ck_estoquemov_estorno CHECK ((tipo = 'E') = (estornodeid IS NOT NULL)),
	CONSTRAINT ck_estoquemov_motivo CHECK ((tipo = 'D' AND motivo IS NOT NULL AND motivo IN ('V', 'S', 'Q', 'O')) OR (tipo <> 'D' AND motivo IS NULL)),
	CONSTRAINT ck_estoquemov_observacao CHECK (btrim(coalesce(observacao, '')) <> '' OR NOT (tipo IN ('A', 'L') OR coalesce(motivo, '') = 'O')),
	CONSTRAINT fk_estoquemov_empresa FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid),
	CONSTRAINT fk_estoquemov_estoquelote FOREIGN KEY (estoqueloteid) REFERENCES public.estoquelote (estoqueloteid),
	CONSTRAINT fk_estoquemov_pedido FOREIGN KEY (pedidoid) REFERENCES public.pedido (pedidoid) ON DELETE SET NULL,
	CONSTRAINT fk_estoquemov_producao FOREIGN KEY (producaoid) REFERENCES public.producao (producaoid),
	CONSTRAINT fk_estoquemov_estornode FOREIGN KEY (estornodeid) REFERENCES public.estoquemov (estoquemovid),
	CONSTRAINT fk_estoquemov_usuario FOREIGN KEY (usuarioid) REFERENCES public.usuario (usuarioid) ON DELETE SET NULL
);

-- Índices (as restrições UNIQUE acima já criam os delas).
CREATE INDEX IF NOT EXISTS ixfk_estoque_empresa ON public.estoque (empresaid);
CREATE INDEX IF NOT EXISTS ix_producao_empresa_data ON public.producao (empresaid, dataproducao DESC);
CREATE INDEX IF NOT EXISTS ixfk_producao_estoque ON public.producao (estoqueid);
CREATE INDEX IF NOT EXISTS ixfk_estoquelote_empresa ON public.estoquelote (empresaid);
CREATE INDEX IF NOT EXISTS ix_estoquelote_estoque_validade ON public.estoquelote (estoqueid, datavalidade);
CREATE INDEX IF NOT EXISTS ixfk_estoquelote_localestoque ON public.estoquelote (localestoqueid);
CREATE INDEX IF NOT EXISTS ixfk_estoquelote_producao ON public.estoquelote (producaoid);
CREATE INDEX IF NOT EXISTS ix_estoquemov_empresa_data ON public.estoquemov (empresaid, datamov DESC);
CREATE INDEX IF NOT EXISTS ixfk_estoquemov_estoquelote ON public.estoquemov (estoqueloteid);
CREATE INDEX IF NOT EXISTS ixfk_estoquemov_pedido ON public.estoquemov (pedidoid);
CREATE INDEX IF NOT EXISTS ixfk_estoquemov_producao ON public.estoquemov (producaoid);

-- 3. Locais: quatro iniciais por empresa (ajuste depois na tela) --------------------------

CREATE OR REPLACE FUNCTION public.app_empresa_locais_estoque()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	INSERT INTO localestoque (empresaid, nome, conservacao)
	VALUES (NEW.empresaid, 'Prateleira', 'A'), (NEW.empresaid, 'Adega', 'D'),
	       (NEW.empresaid, 'Geladeira', 'G'), (NEW.empresaid, 'Freezer', 'F')
	ON CONFLICT (empresaid, nome) DO NOTHING;
	RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.app_empresa_locais_estoque() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_empresa_locais_estoque ON public.empresa;
CREATE TRIGGER trg_empresa_locais_estoque
	AFTER INSERT ON public.empresa
	FOR EACH ROW EXECUTE FUNCTION public.app_empresa_locais_estoque();

-- Só para empresa ainda sem nenhum local: rodar de novo não traz de volta o que foi apagado.
INSERT INTO public.localestoque (empresaid, nome, conservacao)
SELECT e.empresaid, v.nome, v.conservacao
FROM public.empresa e
CROSS JOIN (VALUES ('Prateleira', 'A'), ('Adega', 'D'), ('Geladeira', 'G'), ('Freezer', 'F')) AS v(nome, conservacao)
WHERE NOT EXISTS (SELECT 1 FROM public.localestoque l WHERE l.empresaid = e.empresaid);

-- A validade dos lotes foi calculada pela conservação do local: com lotes, ela não muda.
CREATE OR REPLACE FUNCTION public.app_localestoque_proteger()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	IF EXISTS (SELECT 1 FROM estoquelote l WHERE l.localestoqueid = NEW.localestoqueid) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001',
			MESSAGE = format('O local "%s" já tem lotes: a conservação não pode mudar. Cadastre outro local.', OLD.nome);
	END IF;
	RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.app_localestoque_proteger() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_localestoque_proteger ON public.localestoque;
CREATE TRIGGER trg_localestoque_proteger
	BEFORE UPDATE OF conservacao ON public.localestoque
	FOR EACH ROW WHEN (NEW.conservacao IS DISTINCT FROM OLD.conservacao)
	EXECUTE FUNCTION public.app_localestoque_proteger();

-- 4. Item e produto ganham a linha de estoque sozinhos ----------------------------------

CREATE OR REPLACE FUNCTION public.app_estoque_do_item()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_base boolean := NEW.receitaid IS NOT NULL;
BEGIN
	INSERT INTO estoque (empresaid, itemid, controlavalidade, conservacao)
	VALUES (NEW.empresaid, NEW.itemid, v_base OR NEW.tipoitemid IN (1, 5), CASE WHEN v_base THEN 'G' ELSE 'A' END)
	ON CONFLICT (itemid) DO NOTHING;
	-- O item virou base pronta: passa a controlar validade.
	IF TG_OP = 'UPDATE' AND v_base AND OLD.receitaid IS NULL THEN
		UPDATE estoque SET controlavalidade = true, conservacao = 'G' WHERE itemid = NEW.itemid;
	END IF;
	RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.app_estoque_do_item() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_item_estoque ON public.item;
CREATE TRIGGER trg_item_estoque
	AFTER INSERT OR UPDATE OF receitaid ON public.item
	FOR EACH ROW EXECUTE FUNCTION public.app_estoque_do_item();

-- Só produto fabricado: o de revenda usa o estoque do item comprado.
CREATE OR REPLACE FUNCTION public.app_estoque_do_produto()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	IF NEW.tipo = 'F' THEN
		INSERT INTO estoque (empresaid, produtoid, controlavalidade, conservacao, estoqueminimo)
		VALUES (NEW.empresaid, NEW.produtoid, true, 'G', greatest(coalesce(NEW.estoqueminimo, 0), 0))
		ON CONFLICT (produtoid) DO NOTHING;
	ELSIF TG_OP = 'UPDATE' AND OLD.tipo = 'F' THEN
		IF EXISTS (SELECT 1 FROM estoquelote l JOIN estoque e USING (estoqueid) WHERE e.produtoid = NEW.produtoid) THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001',
				MESSAGE = 'Este produto já teve estoque como fabricado. Cadastre outro produto para a revenda.';
		END IF;
		DELETE FROM estoque WHERE produtoid = NEW.produtoid;
	END IF;
	RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.app_estoque_do_produto() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_produto_estoque ON public.produto;
CREATE TRIGGER trg_produto_estoque
	AFTER INSERT OR UPDATE OF tipo ON public.produto
	FOR EACH ROW EXECUTE FUNCTION public.app_estoque_do_produto();

-- Os que já existem.
INSERT INTO public.estoque (empresaid, itemid, controlavalidade, conservacao)
SELECT i.empresaid, i.itemid, i.receitaid IS NOT NULL OR i.tipoitemid IN (1, 5),
       CASE WHEN i.receitaid IS NOT NULL THEN 'G' ELSE 'A' END
FROM public.item i
ON CONFLICT (itemid) DO NOTHING;

INSERT INTO public.estoque (empresaid, produtoid, controlavalidade, conservacao, estoqueminimo)
SELECT p.empresaid, p.produtoid, true, 'G', greatest(coalesce(p.estoqueminimo, 0), 0)
FROM public.produto p
WHERE p.tipo = 'F'
ON CONFLICT (produtoid) DO NOTHING;

-- 5. Movimentação atualiza o saldo do lote -------------------------------------------------

CREATE OR REPLACE FUNCTION public.app_estoquemov_aplicar()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_lote estoquelote%ROWTYPE;
	v_original estoquemov%ROWTYPE;
	v_nome text;
BEGIN
	-- Trava o lote: duas saídas ao mesmo tempo não usam o mesmo saldo.
	SELECT * INTO v_lote FROM estoquelote WHERE estoqueloteid = NEW.estoqueloteid FOR UPDATE;
	IF NOT FOUND THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Lote de estoque não encontrado.';
	END IF;

	IF NEW.tipo = 'E' THEN
		SELECT * INTO v_original FROM estoquemov WHERE estoquemovid = NEW.estornodeid;
		IF NOT FOUND OR v_original.tipo IN ('E', 'L')
		   OR v_original.estoqueloteid <> NEW.estoqueloteid
		   OR v_original.quantidade <> -NEW.quantidade THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'O estorno precisa desfazer exatamente a movimentação original.';
		END IF;
		NEW.custounitario := v_original.custounitario;
	END IF;

	IF v_lote.saldo + NEW.quantidade < 0 THEN
		SELECT coalesce(i.nome, p.nome) INTO v_nome
		FROM estoque e
		LEFT JOIN item i ON i.itemid = e.itemid
		LEFT JOIN produto p ON p.produtoid = e.produtoid
		WHERE e.estoqueid = v_lote.estoqueid;
		RAISE EXCEPTION USING ERRCODE = 'BK001',
			MESSAGE = format('Estoque insuficiente de "%s": o lote tem %s e a saída é de %s.',
				v_nome, trim_scale(v_lote.saldo), trim_scale(-NEW.quantidade));
	END IF;

	NEW.empresaid := v_lote.empresaid;
	NEW.custounitario := coalesce(NEW.custounitario, v_lote.custounitario);
	NEW.saldolote := v_lote.saldo + NEW.quantidade;
	NEW.datamov := now();
	NEW.usuarioid := (SELECT u.usuarioid FROM usuario u WHERE u.authid = auth.uid() LIMIT 1);

	UPDATE estoquelote SET saldo = NEW.saldolote WHERE estoqueloteid = NEW.estoqueloteid;
	RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.app_estoquemov_aplicar() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_estoquemov_aplicar ON public.estoquemov;
CREATE TRIGGER trg_estoquemov_aplicar
	BEFORE INSERT ON public.estoquemov
	FOR EACH ROW EXECUTE FUNCTION public.app_estoquemov_aplicar();

-- 6. Consultas prontas -------------------------------------------------------------------------

-- O que os pedidos confirmados e ainda não embalados (status E) vão usar.
CREATE OR REPLACE VIEW public.estoquereserva WITH (security_invoker = true) AS
WITH produtos AS (
	SELECT pk.pedidoid, kp.produtoid, pk.quantidade * kp.quantidade AS quantidade
	FROM public.pedidokit pk
	JOIN public.kitproduto kp ON kp.kitid = pk.kitid
	UNION ALL
	SELECT pp.pedidoid, pp.produtoid, pp.quantidade
	FROM public.pedidoproduto pp
), usos AS (
	-- Fabricado sai do estoque do produto; revenda, do estoque do item.
	SELECT x.pedidoid, CASE WHEN p.tipo = 'R' THEN p.itemid END AS itemid,
	       CASE WHEN p.tipo = 'F' THEN p.produtoid END AS produtoid, x.quantidade
	FROM produtos x
	JOIN public.produto p ON p.produtoid = x.produtoid
	UNION ALL
	SELECT pk.pedidoid, ke.itemid, NULL, pk.quantidade * ke.quantidade
	FROM public.pedidokit pk
	JOIN public.kitembalagem ke ON ke.kitid = pk.kitid
	UNION ALL
	SELECT a.pedidoid, a.itemid, NULL, a.quantidade
	FROM public.pedidoadicional a
	WHERE a.itemid IS NOT NULL
)
SELECT e.estoqueid, e.empresaid, pe.pedidoid, pe.tipopedido, pe.dataentrega,
       sum(u.quantidade) AS quantidade
FROM usos u
JOIN public.pedido pe ON pe.pedidoid = u.pedidoid AND pe.status = 'E'
JOIN public.estoque e ON e.itemid = u.itemid OR e.produtoid = u.produtoid
GROUP BY e.estoqueid, e.empresaid, pe.pedidoid, pe.tipopedido, pe.dataentrega;

-- Saldo por item ou produto. Vencido fica separado: não conta como disponível.
CREATE OR REPLACE VIEW public.estoquesaldo WITH (security_invoker = true) AS
SELECT e.estoqueid, e.empresaid, e.itemid, e.produtoid,
       coalesce(l.saldo, 0) AS saldo,
       coalesce(l.vencido, 0) AS vencido,
       coalesce(r.reservado, 0) AS reservado,
       coalesce(l.saldo, 0) - coalesce(r.reservado, 0) AS disponivel,
       l.proximavalidade
FROM public.estoque e
LEFT JOIN (
	SELECT x.estoqueid,
	       sum(x.saldo) FILTER (WHERE NOT x.venceu) AS saldo,
	       sum(x.saldo) FILTER (WHERE x.venceu) AS vencido,
	       min(x.datavalidade) FILTER (WHERE NOT x.venceu) AS proximavalidade
	FROM (
		SELECT lo.estoqueid, lo.saldo, lo.datavalidade,
		       coalesce(lo.datavalidade < (now() AT TIME ZONE 'America/Sao_Paulo')::date, false) AS venceu
		FROM public.estoquelote lo
		WHERE lo.saldo > 0
	) x
	GROUP BY x.estoqueid
) l ON l.estoqueid = e.estoqueid
LEFT JOIN (
	SELECT estoqueid, sum(quantidade) AS reservado FROM public.estoquereserva GROUP BY estoqueid
) r ON r.estoqueid = e.estoqueid;

-- 7. Regras de acesso (RLS) -------------------------------------------------------------------------
-- Pelo app só se lê: quem grava produção, lote e movimentação são as funções do
-- banco de cada etapa. Os locais são um cadastro comum. Em estoque, o app altera apenas mínimos, conservação e prazos.

DO $$
DECLARE
	t text;
BEGIN
	FOREACH t IN ARRAY ARRAY['localestoque', 'estoque', 'producao', 'estoquelote', 'estoquemov'] LOOP
		EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
		EXECUTE format('DROP POLICY IF EXISTS empresa_acesso ON public.%I', t);
		EXECUTE format(
			'CREATE POLICY empresa_acesso ON public.%I FOR ALL TO authenticated
			 USING (public.app_pode_empresa(empresaid))
			 WITH CHECK (public.app_pode_empresa(empresaid))', t);
	END LOOP;
	FOREACH t IN ARRAY ARRAY['localestoque', 'estoque', 'producao', 'estoquelote', 'estoquemov', 'estoquereserva', 'estoquesaldo'] LOOP
		EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
		EXECUTE format('GRANT SELECT ON public.%I TO authenticated', t);
	END LOOP;
END $$;
GRANT INSERT, UPDATE, DELETE ON public.localestoque TO authenticated;
GRANT UPDATE (controlavalidade, conservacao, diasambiente, diasadega, diasgeladeira, diasfreezer, estoqueminimo, estoqueseguranca)
	ON public.estoque TO authenticated;

-- 8. Comentários ------------------------------------------------------------------------------------------

COMMENT ON TABLE public.localestoque IS 'Locais e equipamentos onde o estoque fica guardado: prateleira, adega, geladeiras e freezers.';
COMMENT ON COLUMN public.localestoque.localestoqueid IS 'Id do sistema para identificar o local.';
COMMENT ON COLUMN public.localestoque.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.localestoque.nome IS 'Nome do local (ex.: Freezer 1).';
COMMENT ON COLUMN public.localestoque.conservacao IS 'Conservação, que define o prazo de validade. A - Ambiente; D - Adega; G - Geladeira; F - Freezer';
COMMENT ON COLUMN public.localestoque.status IS 'Status do local. A - Ativo; I - Inativo';

COMMENT ON TABLE public.estoque IS 'Controle de estoque de cada item ou produto fabricado: mínimos, conservação padrão e prazos de validade. O saldo fica nos lotes.';
COMMENT ON COLUMN public.estoque.estoqueid IS 'Id do sistema para identificar um controle de estoque.';
COMMENT ON COLUMN public.estoque.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.estoque.itemid IS 'Item controlado (comprado, revenda ou base pronta). Vazio quando é produto.';
COMMENT ON COLUMN public.estoque.produtoid IS 'Produto fabricado controlado. Vazio quando é item.';
COMMENT ON COLUMN public.estoque.controlavalidade IS 'Se cada entrada vira um lote com validade. Falso = os lotes não têm validade.';
COMMENT ON COLUMN public.estoque.conservacao IS 'Conservação que já vem preenchida no lote novo. A - Ambiente; D - Adega; G - Geladeira; F - Freezer';
COMMENT ON COLUMN public.estoque.diasambiente IS 'Dias de validade em temperatura ambiente. Vazio = não se guarda assim.';
COMMENT ON COLUMN public.estoque.diasadega IS 'Dias de validade na adega. Vazio = não se guarda assim.';
COMMENT ON COLUMN public.estoque.diasgeladeira IS 'Dias de validade na geladeira. Vazio = não se guarda assim.';
COMMENT ON COLUMN public.estoque.diasfreezer IS 'Dias de validade no freezer. Vazio = não se guarda assim.';
COMMENT ON COLUMN public.estoque.estoqueminimo IS 'Abaixo desta quantidade o app avisa que é hora de comprar ou produzir (unidade de uso do item, ou unidades do produto).';
COMMENT ON COLUMN public.estoque.estoqueseguranca IS 'Reserva para atrasos de compra ou consumo acima do previsto, na mesma unidade do mínimo.';

COMMENT ON TABLE public.producao IS 'Produções registradas de bases prontas e de produtos.';
COMMENT ON COLUMN public.producao.producaoid IS 'Id do sistema para identificar a produção.';
COMMENT ON COLUMN public.producao.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.producao.estoqueid IS 'O que foi produzido: a base pronta ou o produto.';
COMMENT ON COLUMN public.producao.dataproducao IS 'Dia da produção. Vira a data de fabricação dos lotes.';
COMMENT ON COLUMN public.producao.quantidadeprevista IS 'Quanto deveria render, pela receita.';
COMMENT ON COLUMN public.producao.quantidadeproduzida IS 'Quanto rendeu de verdade.';
COMMENT ON COLUMN public.producao.status IS 'Status da produção. F - Finalizada; C - Cancelada (movimentações estornadas)';
COMMENT ON COLUMN public.producao.observacao IS 'Observação da produção.';
COMMENT ON COLUMN public.producao.usuarioid IS 'Usuário que registrou.';
COMMENT ON COLUMN public.producao.datacriacao IS 'Data e hora do registro.';

COMMENT ON TABLE public.estoquelote IS 'Lotes do estoque: nascem de uma compra, de uma produção ou da contagem inicial.';
COMMENT ON COLUMN public.estoquelote.estoqueloteid IS 'Id do sistema para identificar o lote.';
COMMENT ON COLUMN public.estoquelote.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.estoquelote.estoqueid IS 'Item ou produto do lote.';
COMMENT ON COLUMN public.estoquelote.compraitemid IS 'Compra que gerou o lote, se veio de compra.';
COMMENT ON COLUMN public.estoquelote.producaoid IS 'Produção que gerou o lote, se foi produzido. Uma produção pode gerar dois lotes: geladeira e freezer.';
COMMENT ON COLUMN public.estoquelote.localestoqueid IS 'Onde o lote está guardado. A conservação vem do local.';
COMMENT ON COLUMN public.estoquelote.datafabricacao IS 'Data de fabricação, quando produzido na empresa.';
COMMENT ON COLUMN public.estoquelote.datavalidade IS 'Data de validade. Vazio = sem validade informada.';
COMMENT ON COLUMN public.estoquelote.custounitario IS 'Custo de 1 unidade na entrada do lote.';
COMMENT ON COLUMN public.estoquelote.saldo IS 'Quanto resta do lote. Atualizado pelo banco a cada movimentação.';
COMMENT ON COLUMN public.estoquelote.datacriacao IS 'Data e hora da entrada do lote.';

COMMENT ON TABLE public.estoquemov IS 'Histórico do estoque: toda entrada, saída, perda e ajuste. Não se altera nem se apaga; erro se corrige com estorno ou ajuste.';
COMMENT ON COLUMN public.estoquemov.estoquemovid IS 'Id do sistema para identificar a movimentação.';
COMMENT ON COLUMN public.estoquemov.empresaid IS 'Id do sistema para identificar a empresa.';
COMMENT ON COLUMN public.estoquemov.estoqueloteid IS 'Lote movimentado.';
COMMENT ON COLUMN public.estoquemov.tipo IS 'Tipo: I - Contagem inicial; C - Compra (negativa quando a compra é corrigida ou excluída); P - Produção (entrada); U - Uso na produção; V - Pedido embalado; D - Perda; A - Ajuste de contagem; E - Estorno; L - Correção dos dados do lote (sem quantidade)';
COMMENT ON COLUMN public.estoquemov.quantidade IS 'Quantidade: positiva entra, negativa sai.';
COMMENT ON COLUMN public.estoquemov.saldolote IS 'Saldo do lote depois da movimentação.';
COMMENT ON COLUMN public.estoquemov.custounitario IS 'Custo de 1 unidade na hora da movimentação.';
COMMENT ON COLUMN public.estoquemov.motivo IS 'Motivo da perda. V - Vencido; S - Sobra descongelada; Q - Quebra ou estrago; O - Outro (explicar na observação)';
COMMENT ON COLUMN public.estoquemov.observacao IS 'Observação. Obrigatória no ajuste, na correção do lote e na perda por outro motivo.';
COMMENT ON COLUMN public.estoquemov.pedidoid IS 'Pedido ou encomenda que usou o estoque.';
COMMENT ON COLUMN public.estoquemov.producaoid IS 'Produção que gerou ou consumiu.';
COMMENT ON COLUMN public.estoquemov.estornodeid IS 'Movimentação desfeita por este estorno.';
COMMENT ON COLUMN public.estoquemov.usuarioid IS 'Usuário que fez a movimentação.';
COMMENT ON COLUMN public.estoquemov.datamov IS 'Data e hora da movimentação.';

COMMENT ON VIEW public.estoquereserva IS 'Quanto cada pedido confirmado e ainda não embalado vai usar de cada item ou produto.';
COMMENT ON VIEW public.estoquesaldo IS 'Saldo, vencido, reservado e disponível de cada item ou produto.';

-- 9. Contagem, perda e correção de lote (chamadas pelo app) --------------------------------------------------

-- Custo de 1 unidade hoje: o do item, ou o das receitas do produto.
CREATE OR REPLACE FUNCTION public.app_estoque_custo(p_estoqueid bigint)
RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
	SELECT round(coalesce(CASE
		WHEN e.itemid IS NOT NULL THEN (SELECT i.custounitario::numeric FROM item i WHERE i.itemid = e.itemid)
		ELSE (SELECT sum(x.quantidadereceita * rc.custoreceita / nullif(rc.qtdreceita, 0)) / nullif(max(p.qtdproduzida), 0)
		      FROM produto p
		      JOIN produtoreceita x ON x.produtoid = p.produtoid
		      JOIN receita rc ON rc.receitaid = x.receitaid
		      WHERE p.produtoid = e.produtoid)
	END, 0), 4)
	FROM estoque e WHERE e.estoqueid = p_estoqueid
$$;
REVOKE ALL ON FUNCTION public.app_estoque_custo(bigint) FROM PUBLIC, anon, authenticated;

-- p_lotes: [{"id", "saldo" (o que a tela mostrava), "contado"}]
-- p_novos: [{"quantidade", "local", "fabricacao", "validade"}]
-- A primeira contagem do item ou produto entra como "Contagem inicial".
CREATE OR REPLACE FUNCTION public.app_estoque_contar(p_estoqueid bigint, p_lotes jsonb DEFAULT '[]', p_novos jsonb DEFAULT '[]')
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_empresa bigint;
	v_primeira boolean;
	v_saldo numeric;
	v_lote bigint;
	r record;
BEGIN
	SELECT empresaid INTO v_empresa FROM estoque WHERE estoqueid = p_estoqueid FOR UPDATE;
	IF v_empresa IS NULL OR NOT app_pode_empresa(v_empresa) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Estoque não encontrado.';
	END IF;
	v_primeira := NOT EXISTS (SELECT 1 FROM estoquelote WHERE estoqueid = p_estoqueid);

	FOR r IN SELECT * FROM jsonb_to_recordset(p_lotes) AS t(id bigint, saldo numeric, contado numeric) LOOP
		SELECT saldo INTO v_saldo FROM estoquelote WHERE estoqueloteid = r.id AND estoqueid = p_estoqueid FOR UPDATE;
		IF NOT FOUND OR v_saldo IS DISTINCT FROM r.saldo THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'O saldo mudou enquanto você contava. Atualize a tela e conte de novo.';
		END IF;
		IF r.contado IS NULL OR r.contado < 0 THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Informe uma quantidade válida.';
		END IF;
		IF r.contado <> v_saldo THEN
			INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, observacao)
			VALUES (r.id, 'A', r.contado - v_saldo, 'Contagem');
		END IF;
	END LOOP;

	FOR r IN SELECT * FROM jsonb_to_recordset(p_novos) AS t(quantidade numeric, local bigint, fabricacao date, validade date) LOOP
		IF r.quantidade IS NULL OR r.quantidade <= 0 THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Informe uma quantidade válida.';
		END IF;
		IF NOT EXISTS (SELECT 1 FROM localestoque WHERE localestoqueid = r.local AND empresaid = v_empresa) THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Escolha o local do lote.';
		END IF;
		IF r.validade < r.fabricacao THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'A validade não pode ser antes da fabricação.';
		END IF;
		INSERT INTO estoquelote (empresaid, estoqueid, localestoqueid, datafabricacao, datavalidade, custounitario)
		VALUES (v_empresa, p_estoqueid, r.local, r.fabricacao, r.validade, app_estoque_custo(p_estoqueid))
		RETURNING estoqueloteid INTO v_lote;
		INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, observacao)
		VALUES (v_lote, CASE WHEN v_primeira THEN 'I' ELSE 'A' END, r.quantidade, CASE WHEN v_primeira THEN NULL ELSE 'Contagem: lote que não estava no estoque' END);
	END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION public.app_estoque_perda(p_loteid bigint, p_quantidade numeric, p_motivo text, p_observacao text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	IF NOT EXISTS (SELECT 1 FROM estoquelote l WHERE l.estoqueloteid = p_loteid AND app_pode_empresa(l.empresaid)) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Lote de estoque não encontrado.';
	END IF;
	IF p_quantidade IS NULL OR p_quantidade <= 0 THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Informe uma quantidade válida.';
	END IF;
	IF p_motivo = 'O' AND btrim(coalesce(p_observacao, '')) = '' THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Explique o motivo na observação.';
	END IF;
	INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, motivo, observacao)
	VALUES (p_loteid, 'D', -p_quantidade, p_motivo, nullif(btrim(p_observacao), ''));
END;
$$;

-- Muda a validade ou o local. Trocar para um local de outra conservação corrige um
-- engano na entrada do lote: só administrador.
CREATE OR REPLACE FUNCTION public.app_estoque_corrigir_lote(p_loteid bigint, p_validade date, p_localid bigint)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_lote estoquelote%ROWTYPE;
	v_de localestoque%ROWTYPE;
	v_para localestoque%ROWTYPE;
	v_texto text[] := '{}';
BEGIN
	SELECT * INTO v_lote FROM estoquelote WHERE estoqueloteid = p_loteid FOR UPDATE;
	IF NOT FOUND OR NOT app_pode_empresa(v_lote.empresaid) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Lote de estoque não encontrado.';
	END IF;
	SELECT * INTO v_de FROM localestoque WHERE localestoqueid = v_lote.localestoqueid;
	SELECT * INTO v_para FROM localestoque WHERE localestoqueid = p_localid AND empresaid = v_lote.empresaid;
	IF NOT FOUND THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Escolha o local do lote.';
	END IF;
	IF v_para.conservacao <> v_de.conservacao AND NOT app_is_admin() THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Só um administrador pode mudar a conservação do lote.';
	END IF;
	IF p_validade < v_lote.datafabricacao THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'A validade não pode ser antes da fabricação.';
	END IF;
	IF p_validade IS DISTINCT FROM v_lote.datavalidade THEN
		v_texto := v_texto || format('Validade: %s para %s', coalesce(to_char(v_lote.datavalidade, 'DD/MM/YYYY'), 'sem data'), coalesce(to_char(p_validade, 'DD/MM/YYYY'), 'sem data'));
	END IF;
	IF v_para.localestoqueid <> v_de.localestoqueid THEN
		v_texto := v_texto || format('Local: %s para %s', v_de.nome, v_para.nome);
	END IF;
	IF cardinality(v_texto) = 0 THEN
		RETURN;
	END IF;
	UPDATE estoquelote SET datavalidade = p_validade, localestoqueid = p_localid WHERE estoqueloteid = p_loteid;
	INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, observacao)
	VALUES (p_loteid, 'L', 0, array_to_string(v_texto, '. '));
END;
$$;

DO $$
DECLARE
	f text;
BEGIN
	FOREACH f IN ARRAY ARRAY[
		'app_estoque_contar(bigint, jsonb, jsonb)',
		'app_estoque_perda(bigint, numeric, text, text)',
		'app_estoque_corrigir_lote(bigint, date, bigint)'
	] LOOP
		EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
		EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
	END LOOP;
END $$;

-- 10. Entrada pelas compras ------------------------------------------------------------------------------------
-- Só com "Estoque de itens" COM CONTROLE, e só para compras feitas a partir do dia
-- em que ele foi ligado: as anteriores já estão na contagem inicial.

-- Desde quando o estoque de itens é controlado (nulo = sem controle).
CREATE OR REPLACE FUNCTION public.app_estoque_itens_desde(p_empresaid bigint)
RETURNS date
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
	SELECT coalesce((c.dataatualizacao AT TIME ZONE 'America/Sao_Paulo')::date, '-infinity'::date)
	FROM configuracao c
	WHERE c.empresaid = p_empresaid AND c.chave = 'estoque.itens_controle' AND lower(btrim(c.valor)) = 'true'
	LIMIT 1
$$;
REVOKE ALL ON FUNCTION public.app_estoque_itens_desde(bigint) FROM PUBLIC, anon, authenticated;

-- Deixa no estoque o que o item da compra diz: cria o lote na primeira vez e depois
-- lança só a diferença. p_zerar = a compra (ou o item dela) foi excluída.
CREATE OR REPLACE FUNCTION public.app_estoque_compraitem(p_compraitemid bigint, p_zerar boolean)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	c record;
	l record;
	v_desde date;
	v_quantidade numeric;
	v_diferenca numeric;
	v_custo numeric;
	v_lote bigint;
	v_local bigint;
	v_validade date;
BEGIN
	SELECT ci.itemid, ci.quantidade, ci.valorunitario, ci.datavalidade, co.empresaid, co.datacompra,
	       em.qtdusoporembalagem AS uso, i.nome, e.estoqueid, e.controlavalidade, e.conservacao
	INTO c
	FROM compraitem ci
	JOIN compra co ON co.compraid = ci.compraid
	JOIN item i ON i.itemid = ci.itemid
	JOIN estoque e ON e.itemid = ci.itemid
	LEFT JOIN embalagemcompra em ON em.embalagemcompraid = ci.embalagemcompraid
	WHERE ci.compraitemid = p_compraitemid;
	v_desde := app_estoque_itens_desde(c.empresaid);
	IF c.estoqueid IS NULL OR v_desde IS NULL THEN
		RETURN;
	END IF;

	v_quantidade := CASE WHEN p_zerar THEN 0 ELSE round(coalesce(c.quantidade * c.uso, 0), 4) END;
	v_custo := round(coalesce(c.valorunitario / nullif(c.uso, 0), 0), 4);
	v_validade := CASE WHEN c.controlavalidade THEN c.datavalidade END;

	-- Lotes que este item da compra já criou (mais de um, se o item foi trocado).
	FOR l IN
		SELECT lo.*, i.nome,
		       (SELECT coalesce(sum(m.quantidade), 0) FROM estoquemov m WHERE m.estoqueloteid = lo.estoqueloteid AND m.tipo = 'C') AS entrou,
		       EXISTS (SELECT 1 FROM estoquemov m WHERE m.estoqueloteid = lo.estoqueloteid AND m.tipo = 'L') AS corrigido
		FROM estoquelote lo
		JOIN estoque e ON e.estoqueid = lo.estoqueid
		JOIN item i ON i.itemid = e.itemid
		WHERE lo.compraitemid = p_compraitemid
		ORDER BY lo.estoqueloteid
		FOR UPDATE OF lo
	LOOP
		v_diferenca := CASE WHEN l.estoqueid = c.estoqueid THEN v_quantidade ELSE 0 END - l.entrou;
		IF l.saldo + v_diferenca < 0 THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001',
				MESSAGE = format('Parte de "%s" desta compra já saiu do estoque. Restam %s, e a mudança tiraria %s.',
					l.nome, trim_scale(l.saldo), trim_scale(-v_diferenca));
		END IF;
		IF l.estoqueid = c.estoqueid THEN
			v_lote := l.estoqueloteid;
			-- Validade corrigida à mão no lote não é desfeita pela compra.
			UPDATE estoquelote
			SET custounitario = CASE WHEN p_zerar THEN custounitario ELSE v_custo END,
			    datavalidade = CASE WHEN p_zerar OR l.corrigido THEN datavalidade ELSE v_validade END
			WHERE estoqueloteid = l.estoqueloteid;
		END IF;
		IF v_diferenca <> 0 THEN
			INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, observacao)
			VALUES (l.estoqueloteid, 'C', v_diferenca,
				CASE WHEN p_zerar THEN 'Compra excluída' WHEN l.entrou <> 0 THEN 'Compra corrigida' END);
		END IF;
	END LOOP;

	IF v_lote IS NOT NULL OR v_quantidade <= 0 OR c.datacompra < v_desde THEN
		RETURN;
	END IF;
	SELECT lo.localestoqueid INTO v_local
	FROM localestoque lo
	WHERE lo.empresaid = c.empresaid AND lo.conservacao = c.conservacao AND lo.status = 'A'
	ORDER BY lo.localestoqueid LIMIT 1;
	IF v_local IS NULL THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001',
			MESSAGE = format('Cadastre um Local de Estoque do tipo %s para guardar "%s".',
				CASE c.conservacao WHEN 'A' THEN 'Ambiente' WHEN 'D' THEN 'Adega' WHEN 'G' THEN 'Geladeira' ELSE 'Freezer' END, c.nome);
	END IF;
	INSERT INTO estoquelote (empresaid, estoqueid, compraitemid, localestoqueid, datavalidade, custounitario)
	VALUES (c.empresaid, c.estoqueid, p_compraitemid, v_local, v_validade, v_custo)
	RETURNING estoqueloteid INTO v_lote;
	INSERT INTO estoquemov (estoqueloteid, tipo, quantidade) VALUES (v_lote, 'C', v_quantidade);
END;
$$;
REVOKE ALL ON FUNCTION public.app_estoque_compraitem(bigint, boolean) FROM PUBLIC, anon, authenticated;

-- Compra concluída (P) entra; excluída (X) sai. Reaberta (E) espera a conclusão.
CREATE OR REPLACE FUNCTION public.app_compra_estoque()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	PERFORM app_estoque_compraitem(ci.compraitemid, NEW.status = 'X')
	FROM (SELECT compraitemid FROM compraitem WHERE compraid = NEW.compraid ORDER BY compraitemid) ci;
	RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.app_compra_estoque() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_compra_estoque ON public.compra;
CREATE TRIGGER trg_compra_estoque
	AFTER UPDATE OF status ON public.compra
	FOR EACH ROW WHEN (NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('P', 'X'))
	EXECUTE FUNCTION public.app_compra_estoque();

CREATE OR REPLACE FUNCTION public.app_compraitem_estoque_excluir()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	PERFORM app_estoque_compraitem(OLD.compraitemid, true);
	RETURN OLD;
END;
$$;
REVOKE ALL ON FUNCTION public.app_compraitem_estoque_excluir() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_compraitem_estoque_excluir ON public.compraitem;
CREATE TRIGGER trg_compraitem_estoque_excluir
	BEFORE DELETE ON public.compraitem
	FOR EACH ROW EXECUTE FUNCTION public.app_compraitem_estoque_excluir();

-- 11. Cadastros --------------------------------------------------------------------------------------------------

-- O estoque mínimo passou para a tela de estoque, e a quantidade inicial virou a
-- contagem: o cadastro de produto não pede mais os dois.
ALTER TABLE public.produto ALTER COLUMN estoqueminimo SET DEFAULT 0;
ALTER TABLE public.produto ALTER COLUMN qtdestoqueinicial SET DEFAULT 0;

-- Só na primeira vez a função é liberada aos perfis; depois vale o que foi marcado
-- na tela "Funções do perfil".
WITH nova AS (
	INSERT INTO public.funcao (menuid, chave, nome, grupo, ordem)
	SELECT m.menuid, 'localestoque', 'Local de Estoque', 'Cadastros operacionais', 267
	FROM public.menu m WHERE m.chave = 'cadastros'
	ON CONFLICT (chave) DO NOTHING
	RETURNING funcaoid
)
INSERT INTO public.perfilfuncao (perfilid, funcaoid, empresaid)
SELECT p.perfilid, n.funcaoid, p.empresaid
FROM nova n
CROSS JOIN public.perfil p
-- Quem já tem o Estoque de Produção liberado cuida também dos locais.
WHERE p.tipo = 'P'
   OR EXISTS (SELECT 1 FROM public.perfilfuncao pf
              JOIN public.funcao f ON f.funcaoid = pf.funcaoid
              WHERE pf.perfilid = p.perfilid AND f.chave = 'estoque_producao')
ON CONFLICT DO NOTHING;

COMMIT;

-- Faz a API enxergar as tabelas novas na hora.
NOTIFY pgrst, 'reload schema';

-- Conferência: funcao_no_menu = 1, tabelas_com_rls = 5, gatilhos = 7, locais = 4 por empresa e os dois "sem_estoque" = 0.
SELECT
	(SELECT count(*) FROM public.funcao WHERE chave = 'localestoque') AS funcao_no_menu,
	(SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
	 WHERE n.nspname = 'public' AND c.relrowsecurity
	   AND c.relname IN ('localestoque', 'estoque', 'producao', 'estoquelote', 'estoquemov')) AS tabelas_com_rls,
	(SELECT count(*) FROM pg_trigger
	 WHERE tgname IN ('trg_item_estoque', 'trg_produto_estoque', 'trg_estoquemov_aplicar', 'trg_empresa_locais_estoque', 'trg_localestoque_proteger', 'trg_compra_estoque', 'trg_compraitem_estoque_excluir')) AS gatilhos,
	(SELECT count(*) FROM public.localestoque) AS locais,
	(SELECT count(*) FROM public.empresa) AS empresas,
	(SELECT count(*) FROM public.item i
	 WHERE NOT EXISTS (SELECT 1 FROM public.estoque e WHERE e.itemid = i.itemid)) AS itens_sem_estoque,
	(SELECT count(*) FROM public.produto p
	 WHERE p.tipo = 'F' AND NOT EXISTS (SELECT 1 FROM public.estoque e WHERE e.produtoid = p.produtoid)) AS produtos_sem_estoque;
