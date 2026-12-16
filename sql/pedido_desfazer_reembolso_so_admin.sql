-- =============================================================================
-- Pedido: só o administrador desfaz (ou altera) um reembolso já registrado
-- -----------------------------------------------------------------------------
-- A tela já pede a autorização; isto garante o mesmo no banco.
--   1. Gatilho: com reembolso registrado, o usuário comum não muda o valor, a
--      data nem o status do pedido. Administrador (tipo A ou E) muda.
--   2. Função app_desfazer_reembolso: o usuário comum informa o e-mail e a
--      senha de um administrador; o banco confere e desfaz na mesma operação.
-- Registrar o primeiro reembolso continua liberado para todos.
-- Não altera nenhum pedido existente. Pode rodar mais de uma vez.
-- Rodar no SQL Editor do Supabase.
-- =============================================================================

-- 1. Gatilho ------------------------------------------------------------------
-- Sem SECURITY DEFINER de propósito: current_user diz por onde veio a mudança
-- ('authenticated' = direto do app). Dentro de app_desfazer_reembolso, nas Edge
-- Functions e no SQL Editor o current_user é outro, e a mudança passa.

CREATE OR REPLACE FUNCTION public.app_pedido_reembolso_so_admin()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
	IF current_user IN ('anon', 'authenticated')
	   AND OLD.valorreembolso IS NOT NULL
	   AND (NEW.valorreembolso IS DISTINCT FROM OLD.valorreembolso
	        OR NEW.datareembolso IS DISTINCT FROM OLD.datareembolso
	        OR NEW.status IS DISTINCT FROM OLD.status)
	   AND NOT public.app_is_admin() THEN
		RAISE EXCEPTION 'Só o administrador da empresa pode desfazer um reembolso registrado.'
			USING ERRCODE = '42501';
	END IF;
	RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_pedido_reembolso_so_admin ON public.pedido;
CREATE TRIGGER trg_pedido_reembolso_so_admin
	BEFORE UPDATE ON public.pedido
	FOR EACH ROW EXECUTE FUNCTION public.app_pedido_reembolso_so_admin();

-- 2. Desfazer com a senha de um administrador ---------------------------------
-- Retorna {"ok": true, "nome": "..."} ou
-- {"ok": false, "motivo": "senha" | "nao_admin" | "sem_reembolso"}.

CREATE OR REPLACE FUNCTION public.app_desfazer_reembolso(p_pedidoid bigint, p_email text, p_senha text)
RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_empresaid bigint;
	v_valor numeric;
	v_motivo text;
	v_status text;
	v_aut jsonb;
	v_nota text;
BEGIN
	IF auth.uid() IS NULL OR public.app_tipo_usuario() IS NULL THEN
		RAISE EXCEPTION 'Sem permissão.' USING ERRCODE = '42501';
	END IF;

	SELECT p.empresaid, p.valorreembolso, trim(coalesce(p.motivocancelamento, '')), p.status
	INTO v_empresaid, v_valor, v_motivo, v_status
	FROM pedido p
	WHERE p.pedidoid = p_pedidoid
	FOR UPDATE;

	-- Pedido que não existe ou é de outra empresa: mesma resposta.
	IF NOT FOUND OR NOT coalesce(public.app_pode_empresa(v_empresaid), false) THEN
		RAISE EXCEPTION 'Sem permissão.' USING ERRCODE = '42501';
	END IF;
	IF v_status IS DISTINCT FROM 'C' OR v_valor IS NULL THEN
		RETURN jsonb_build_object('ok', false, 'motivo', 'sem_reembolso');
	END IF;

	v_aut := public.app_conferir_senha_admin(p_email, p_senha, v_empresaid);
	IF NOT coalesce((v_aut ->> 'ok')::boolean, false) THEN
		RETURN v_aut;
	END IF;

	-- Anotação junto do motivo (limite da coluna: 300).
	v_nota := left(' (reembolso de R$ ' || translate(to_char(v_valor, 'FM999,999,999,990.00'), ',.', '.,')
		|| ' desfeito em ' || to_char(now() AT TIME ZONE 'America/Sao_Paulo', 'DD/MM/YYYY')
		|| ' por ' || coalesce(v_aut ->> 'nome', 'administrador') || ')', 300);

	UPDATE pedido
	SET valorreembolso = NULL,
	    datareembolso = NULL,
	    motivocancelamento = trim(left(v_motivo, 300 - length(v_nota)) || v_nota)
	WHERE pedidoid = p_pedidoid;

	RETURN v_aut;
END;
$$;

REVOKE ALL ON FUNCTION public.app_desfazer_reembolso(bigint, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.app_desfazer_reembolso(bigint, text, text) TO authenticated;

-- Faz a API enxergar a função nova na hora.
NOTIFY pgrst, 'reload schema';

-- Conferência: deve mostrar uma linha com true / true.
SELECT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_pedido_reembolso_so_admin') AS gatilho_ok,
       to_regprocedure('public.app_desfazer_reembolso(bigint, text, text)') IS NOT NULL AS funcao_ok;
