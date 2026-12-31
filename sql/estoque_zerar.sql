-- Estoque: zerar tudo e começar de novo (Configurações > Controle de estoque > Zerar estoque).
-- Rode depois de estoque.sql e estoque_mover_lote.sql. Pode rodar mais de uma vez.
--
-- Este script só CRIA a função; não apaga nada. Quem apaga é o botão do app, depois de
-- mostrar o que vai acontecer e de um administrador informar e-mail e senha.
--
-- A função apaga, de UMA empresa, todos os lotes e todo o histórico de movimentações, de
-- itens e de produtos. Não mexe em cadastros, mínimos, prazos, locais, compras, pedidos,
-- encomendas nem produções.

BEGIN;

CREATE OR REPLACE FUNCTION public.app_estoque_zerar(p_email text, p_senha text, p_empresaid bigint)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_aut jsonb;
	v_lotes bigint[];
	v_movs bigint;
BEGIN
	IF p_empresaid IS NULL OR app_pode_empresa(p_empresaid) IS NOT TRUE THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Empresa não encontrada.';
	END IF;
	v_aut := app_conferir_senha_admin(p_email, p_senha, p_empresaid);
	IF (v_aut ->> 'ok')::boolean IS NOT TRUE THEN
		RETURN v_aut;
	END IF;

	-- Trava os lotes: quem estiver embalando ou produzindo termina antes, ou espera.
	v_lotes := ARRAY(SELECT estoqueloteid FROM estoquelote WHERE empresaid = p_empresaid ORDER BY estoqueloteid FOR UPDATE);
	DELETE FROM estoquemov WHERE estoqueloteid = ANY (v_lotes);
	GET DIAGNOSTICS v_movs = ROW_COUNT;
	DELETE FROM estoquelote WHERE estoqueloteid = ANY (v_lotes);

	-- Com o estoque de itens controlado, ele recomeça hoje: compra de dia anterior que for
	-- reaberta e concluída de novo não volta a entrar (app_estoque_itens_desde).
	UPDATE configuracao SET dataatualizacao = now()
	WHERE empresaid = p_empresaid AND chave = 'estoque.itens_controle' AND lower(btrim(valor)) = 'true';

	-- O histórico foi embora: guarda quando foi e quem autorizou.
	INSERT INTO configuracao (empresaid, chave, valor, dataatualizacao)
	VALUES (p_empresaid, 'estoque.zerado',
	        to_char(now() AT TIME ZONE 'America/Sao_Paulo', 'DD/MM/YYYY "às" HH24:MI') || ', por ' || (v_aut ->> 'nome'), now())
	ON CONFLICT (empresaid, chave) DO UPDATE SET valor = EXCLUDED.valor, dataatualizacao = EXCLUDED.dataatualizacao;

	RETURN v_aut || jsonb_build_object('lotes', cardinality(v_lotes), 'movimentacoes', v_movs);
END;
$$;
REVOKE ALL ON FUNCTION public.app_estoque_zerar(text, text, bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.app_estoque_zerar(text, text, bigint) TO authenticated;

COMMIT;

-- Faz a API enxergar a função nova na hora.
NOTIFY pgrst, 'reload schema';

-- Conferência: funcao_zerar = 1. Os lotes continuam todos aí.
SELECT
	(SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace WHERE n.nspname = 'public' AND p.proname = 'app_estoque_zerar') AS funcao_zerar,
	(SELECT count(*) FROM public.estoquelote) AS lotes_no_estoque;
