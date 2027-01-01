-- Produção: editar a registrada (2027-01-01)
-- Rode DEPOIS de estoque_producao.sql. Pode rodar de novo.
--
-- Cria app_producao_editar: muda a data, a quantidade prevista e a observação de uma
-- produção ainda Registrada. Não mexe no estoque. O que será produzido não muda: a produção
-- que já foi desfeita continua no histórico do estoque com o nome de antes.

BEGIN;

CREATE OR REPLACE FUNCTION public.app_producao_editar(p_producaoid bigint, p_data date, p_quantidade numeric, p_observacao text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_producao producao%ROWTYPE;
BEGIN
	SELECT * INTO v_producao FROM producao WHERE producaoid = p_producaoid FOR UPDATE;
	IF NOT FOUND OR NOT app_pode_empresa(v_producao.empresaid) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Produção não encontrada.';
	END IF;
	IF v_producao.status <> 'R' THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001',
			MESSAGE = CASE v_producao.status WHEN 'C' THEN 'Esta produção foi cancelada e não pode ser editada.'
				ELSE 'Esta produção já foi produzida. Um administrador precisa voltar para registrada antes de editar.' END;
	END IF;
	IF p_data IS NULL THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Informe a data da produção.';
	END IF;
	IF coalesce(round(p_quantidade, 4), 0) <= 0 THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Informe uma quantidade válida.';
	END IF;
	UPDATE producao
	SET dataproducao = p_data, quantidadeprevista = round(p_quantidade, 4), observacao = nullif(btrim(p_observacao), '')
	WHERE producaoid = p_producaoid;
END;
$$;

REVOKE ALL ON FUNCTION public.app_producao_editar(bigint, date, numeric, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.app_producao_editar(bigint, date, numeric, text) TO authenticated;

COMMIT;

NOTIFY pgrst, 'reload schema';

-- Conferência: funcao_criada = 1.
SELECT count(*) AS funcao_criada
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.proname = 'app_producao_editar';
