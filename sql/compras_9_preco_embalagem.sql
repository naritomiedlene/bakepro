-- =============================================================================
-- Compras 9: preço na embalagem de compra (custo do cadastro vem da embalagem)
-- -----------------------------------------------------------------------------
-- O cadastro de Item deixa de repetir os dados da embalagem (fornecedor, marca,
-- unidade de compra, tamanho, fator, valor da compra). Eles ficam só em
-- Embalagens de compra, que ganham o PREÇO de uma embalagem.
--
-- Custo do cadastro (item.custoorigem = 'C', item comprado e sem receita):
--   custounitario = precoembalagem / qtdusoporembalagem
-- da embalagem ATIVA com preço atualizado por último. Um gatilho recalcula ao
-- incluir, alterar ou excluir embalagem; os gatilhos que já existem levam o
-- custo para ingredientes, materiais e receitas.
-- Depois da 1ª compra valem os três custos (último/médio/anterior), como antes.
--
-- As colunas antigas do item (valorcompra, qtdecomprada, marcaid...) continuam
-- no banco com os dados de hoje; só deixam de ser obrigatórias, porque o
-- formulário não as envia mais para item comprado.
--
-- Pode rodar mais de uma vez. Rodar no SQL Editor do Supabase.
-- =============================================================================

-- 1. Preço na embalagem ----------------------------------------------------------
ALTER TABLE public.embalagemcompra ADD COLUMN IF NOT EXISTS precoembalagem numeric(14,4) NULL;
ALTER TABLE public.embalagemcompra ADD COLUMN IF NOT EXISTS precoatualizadoem timestamptz NULL;

DO $$
BEGIN
	IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_embalagemcompra_preco') THEN
		ALTER TABLE public.embalagemcompra ADD CONSTRAINT ck_embalagemcompra_preco CHECK (precoembalagem IS NULL OR precoembalagem >= 0);
	END IF;
END $$;

COMMENT ON COLUMN public.embalagemcompra.precoembalagem    IS 'Preço de 1 embalagem (R$). Base do custo do cadastro do item';
COMMENT ON COLUMN public.embalagemcompra.precoatualizadoem IS 'Quando o preço mudou por último (a mais recente define o custo do cadastro)';

-- 2. Migração: preço da embalagem pelo cadastro do item ------------------------
-- Só para item com UMA embalagem (a criada na migração do compras_4) e ainda
-- sem preço. Preço = valor da compra / qtde de embalagens. Roda ANTES do
-- gatilho: não altera nenhum custo de hoje.
UPDATE public.embalagemcompra e
   SET precoembalagem = round((i.valorcompra / i.qtdembalagem)::numeric, 4),
       precoatualizadoem = now()
  FROM public.item i
 WHERE i.itemid = e.itemid
   AND e.precoembalagem IS NULL
   AND COALESCE(i.valorcompra, 0) > 0
   AND COALESCE(i.qtdembalagem, 0) > 0
   AND (SELECT count(*) FROM public.embalagemcompra x WHERE x.itemid = e.itemid) = 1;

-- 3. Campos antigos do item deixam de ser obrigatórios --------------------------
ALTER TABLE public.item ALTER COLUMN marcaid             DROP NOT NULL;
ALTER TABLE public.item ALTER COLUMN conteudounidadeid   DROP NOT NULL;
ALTER TABLE public.item ALTER COLUMN qtdembalagem        DROP NOT NULL;
ALTER TABLE public.item ALTER COLUMN qtditemporembalagem DROP NOT NULL;
ALTER TABLE public.item ALTER COLUMN conteudoitem        DROP NOT NULL;
ALTER TABLE public.item ALTER COLUMN qtdecomprada        DROP NOT NULL;
ALTER TABLE public.item ALTER COLUMN fatorconversao      DROP NOT NULL;
ALTER TABLE public.item ALTER COLUMN valorcompra         DROP NOT NULL;
-- Item novo sem embalagem com preço: custo 0 até cadastrar o preço.
ALTER TABLE public.item ALTER COLUMN custounitario SET DEFAULT 0;

-- Regras (CHECK) antigas sobre esses campos (ex.: valor da compra > 0).
DO $$
DECLARE
	r record;
BEGIN
	FOR r IN
		SELECT conname
		  FROM pg_constraint
		 WHERE conrelid = 'public.item'::regclass
		   AND contype = 'c'
		   AND conname <> 'ck_item_custoorigem'
		   AND pg_get_constraintdef(oid) ~* '(valorcompra|qtdecomprada|qtdembalagem|qtditemporembalagem|conteudoitem|fatorconversao|custounitario)'
	LOOP
		EXECUTE format('ALTER TABLE public.item DROP CONSTRAINT %I', r.conname);
		RAISE NOTICE 'Removida a regra % do item', r.conname;
	END LOOP;
END $$;

-- 4. Custo do cadastro pela embalagem ---------------------------------------------
CREATE OR REPLACE FUNCTION public.app_item_custo_cadastro(p_itemid bigint)
RETURNS void
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
	v_item record;
	v_custo numeric;
BEGIN
	SELECT itemid, origem, receitaid, custoorigem, custounitario
	  INTO v_item
	  FROM item WHERE itemid = p_itemid;
	-- Só item comprado, sem receita e com custo vindo do cadastro.
	IF NOT FOUND OR COALESCE(v_item.origem, 'C') = 'P' OR v_item.receitaid IS NOT NULL
	   OR COALESCE(v_item.custoorigem, 'C') <> 'C' THEN
		RETURN;
	END IF;

	-- ::numeric: tamanho/fator podem ser real; round(x, 4) só existe para numeric.
	SELECT round((e.precoembalagem / e.qtdusoporembalagem)::numeric, 4)
	  INTO v_custo
	  FROM embalagemcompra e
	 WHERE e.itemid = p_itemid
	   AND e.status = 'A'
	   AND COALESCE(e.precoembalagem, 0) > 0
	   AND COALESCE(e.qtdusoporembalagem, 0) > 0
	 ORDER BY e.precoatualizadoem DESC NULLS LAST, e.embalagemcompraid DESC
	 LIMIT 1;

	-- Sem embalagem com preço: mantém o custo que já está no item.
	IF v_custo IS NULL OR v_custo IS NOT DISTINCT FROM round(v_item.custounitario::numeric, 4) THEN
		RETURN;
	END IF;

	UPDATE item SET custounitario = v_custo WHERE itemid = p_itemid;
END;
$$;

-- Marca quando o preço mudou (a embalagem com preço mais recente vale).
CREATE OR REPLACE FUNCTION public.embalagemcompra_marcar_preco()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
	IF TG_OP = 'INSERT' OR NEW.precoembalagem IS DISTINCT FROM OLD.precoembalagem THEN
		NEW.precoatualizadoem := now();
	END IF;
	RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_embalagemcompra_marcar_preco ON public.embalagemcompra;
CREATE TRIGGER trg_embalagemcompra_marcar_preco
	BEFORE INSERT OR UPDATE ON public.embalagemcompra
	FOR EACH ROW EXECUTE FUNCTION public.embalagemcompra_marcar_preco();

CREATE OR REPLACE FUNCTION public.embalagemcompra_custo_cadastro()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
	IF TG_OP <> 'INSERT' AND OLD.itemid IS NOT NULL THEN
		PERFORM app_item_custo_cadastro(OLD.itemid);
	END IF;
	IF TG_OP <> 'DELETE' AND NEW.itemid IS NOT NULL
	   AND (TG_OP = 'INSERT' OR NEW.itemid IS DISTINCT FROM OLD.itemid) THEN
		PERFORM app_item_custo_cadastro(NEW.itemid);
	END IF;
	RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_embalagemcompra_custo_cadastro ON public.embalagemcompra;
CREATE TRIGGER trg_embalagemcompra_custo_cadastro
	AFTER INSERT OR UPDATE OR DELETE ON public.embalagemcompra
	FOR EACH ROW EXECUTE FUNCTION public.embalagemcompra_custo_cadastro();

-- Conferência (rodar à parte):
-- SELECT i.nome, e.precoembalagem, e.qtdusoporembalagem,
--        round(e.precoembalagem / NULLIF(e.qtdusoporembalagem, 0), 4) AS custo_embalagem,
--        i.custounitario
--   FROM public.embalagemcompra e JOIN public.item i ON i.itemid = e.itemid
--  ORDER BY i.nome;
--
-- Embalagens ainda sem preço:
-- SELECT i.nome FROM public.embalagemcompra e JOIN public.item i ON i.itemid = e.itemid
--  WHERE e.precoembalagem IS NULL ORDER BY i.nome;
