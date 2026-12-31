-- Estoque: mover parte de um lote para outro local (ex.: descongelar 2 de 6).
-- Rode depois de estoque.sql. Pode rodar mais de uma vez.
--
-- O que sai de um lote entra em um lote novo, no outro local e com a validade nova.
-- São duas movimentações do tipo T: uma negativa no lote de origem e uma positiva no novo.
-- Custo, fabricação e produção de origem são os mesmos.

BEGIN;

-- 1. De qual lote este saiu ------------------------------------------------------------------

ALTER TABLE public.estoquelote ADD COLUMN IF NOT EXISTS loteorigemid bigint NULL;
ALTER TABLE public.estoquelote DROP CONSTRAINT IF EXISTS fk_estoquelote_loteorigem;
ALTER TABLE public.estoquelote ADD CONSTRAINT fk_estoquelote_loteorigem
	FOREIGN KEY (loteorigemid) REFERENCES public.estoquelote (estoqueloteid);
CREATE INDEX IF NOT EXISTS ixfk_estoquelote_loteorigem ON public.estoquelote (loteorigemid);
COMMENT ON COLUMN public.estoquelote.loteorigemid IS 'Lote de onde este saiu, quando parte dele mudou de local. Vazio nos demais.';

-- 2. Tipo novo de movimentação: T - Mudança de local --------------------------------------------

ALTER TABLE public.estoquemov DROP CONSTRAINT IF EXISTS ck_estoquemov_tipo;
ALTER TABLE public.estoquemov ADD CONSTRAINT ck_estoquemov_tipo CHECK (
	(tipo IN ('I', 'P') AND quantidade > 0)
	OR (tipo IN ('U', 'V', 'D') AND quantidade < 0)
	OR (tipo IN ('C', 'A', 'E', 'T') AND quantidade <> 0)
	OR (tipo = 'L' AND quantidade = 0));
COMMENT ON COLUMN public.estoquemov.tipo IS 'Tipo: I - Contagem inicial; C - Compra (negativa quando a compra é corrigida ou excluída); P - Produção (entrada); U - Uso na produção; V - Pedido embalado; D - Perda; A - Ajuste de contagem; E - Estorno; L - Correção dos dados do lote (sem quantidade); T - Mudança de local (sai de um lote e entra em outro)';

-- 3. Mover ----------------------------------------------------------------------------------------

-- Devolve o número do lote novo. Mudar a conservação aqui é rotina (descongelar) e qualquer
-- usuário faz; lote vencido, que ganharia validade nova, só administrador.
CREATE OR REPLACE FUNCTION public.app_estoque_mover(p_loteid bigint, p_quantidade numeric, p_localid bigint, p_validade date)
RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_lote estoquelote%ROWTYPE;
	v_de localestoque%ROWTYPE;
	v_para localestoque%ROWTYPE;
	v_quantidade numeric := round(p_quantidade, 4);
	v_novo bigint;
BEGIN
	SELECT * INTO v_lote FROM estoquelote WHERE estoqueloteid = p_loteid FOR UPDATE;
	IF NOT FOUND OR NOT app_pode_empresa(v_lote.empresaid) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Lote de estoque não encontrado.';
	END IF;
	IF v_quantidade IS NULL OR v_quantidade <= 0 THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Informe uma quantidade válida.';
	END IF;
	SELECT * INTO v_de FROM localestoque WHERE localestoqueid = v_lote.localestoqueid;
	SELECT * INTO v_para FROM localestoque WHERE localestoqueid = p_localid AND empresaid = v_lote.empresaid AND status = 'A';
	IF NOT FOUND THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Escolha para onde vai.';
	END IF;
	IF v_para.localestoqueid = v_de.localestoqueid THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'O lote já está neste local. Escolha outro.';
	END IF;
	IF v_lote.datavalidade < (now() AT TIME ZONE 'America/Sao_Paulo')::date AND NOT app_is_admin() THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'O lote está vencido: só um administrador pode mover.';
	END IF;
	IF p_validade IS NULL AND v_lote.datavalidade IS NOT NULL THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Informe a validade no novo local.';
	END IF;
	IF p_validade < v_lote.datafabricacao THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'A validade não pode ser antes da fabricação.';
	END IF;

	INSERT INTO estoquelote (empresaid, estoqueid, producaoid, loteorigemid, localestoqueid, datafabricacao, datavalidade, custounitario)
	VALUES (v_lote.empresaid, v_lote.estoqueid, v_lote.producaoid, p_loteid, p_localid, v_lote.datafabricacao, p_validade, v_lote.custounitario)
	RETURNING estoqueloteid INTO v_novo;
	-- O gatilho confere o saldo; se faltar, nada fica gravado.
	INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, observacao)
	VALUES (p_loteid, 'T', -v_quantidade, left(format('Foi para o lote %s, em %s', v_novo, v_para.nome), 200));
	INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, observacao)
	VALUES (v_novo, 'T', v_quantidade, left(format('Veio do lote %s, em %s', p_loteid, v_de.nome), 200));
	RETURN v_novo;
END;
$$;
REVOKE ALL ON FUNCTION public.app_estoque_mover(bigint, numeric, bigint, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.app_estoque_mover(bigint, numeric, bigint, date) TO authenticated;

COMMIT;

-- Faz a API enxergar a função nova na hora.
NOTIFY pgrst, 'reload schema';

-- Conferência: funcao_mover = 1, coluna_origem = 1, tipo_novo = 1.
SELECT
	(SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'app_estoque_mover') AS funcao_mover,
	(SELECT count(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'estoquelote' AND column_name = 'loteorigemid') AS coluna_origem,
	(SELECT count(*) FROM pg_constraint WHERE conname = 'ck_estoquemov_tipo' AND pg_get_constraintdef(oid) LIKE '%''T''%') AS tipo_novo;
