-- =============================================================================
-- Estoque, etapa 3: Pedidos e encomendas (2026-12-31)
-- -----------------------------------------------------------------------------
-- Cria o que os pedidos e as encomendas usam para mexer no estoque:
--   app_pedido_embalar     passa para "Aguardando despachar" e baixa produtos,
--                          revenda, embalagens e adicionais, dos lotes escolhidos;
--                          lote vencido só com autorização de um administrador
--   app_pedido_cancelar    cancela o que já estava embalado: o que não volta ao
--                          estoque entra como perda
--   gatilho em pedido      embalado que volta a etapa (ou é cancelado) devolve
--                          tudo aos mesmos lotes, por estorno
-- A reserva não precisa de nada novo: é a consulta estoquereserva (estoque.sql).
--
-- Não altera pedidos, encomendas nem saldos que já existem.
-- Rode DEPOIS de estoque.sql e estoque_producao.sql (já estão no banco), tudo de
-- uma vez, no SQL Editor do Supabase. Pode rodar mais de uma vez.
-- =============================================================================

BEGIN;

-- 1. O estoque é controlado? --------------------------------------------------------
-- Configurações > Controle de estoque. Sem controle, faltar saldo não impede embalar.

CREATE OR REPLACE FUNCTION public.app_estoque_controlado(p_empresaid bigint, p_produtos boolean)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
	SELECT EXISTS (
		SELECT 1 FROM configuracao c
		WHERE c.empresaid = p_empresaid
		  AND c.chave = CASE WHEN p_produtos THEN 'estoque.produtos_controle' ELSE 'estoque.itens_controle' END
		  AND lower(btrim(c.valor)) = 'true')
$$;
REVOKE ALL ON FUNCTION public.app_estoque_controlado(bigint, boolean) FROM PUBLIC, anon, authenticated;

-- 2. Embalar ------------------------------------------------------------------------
-- p_lotes: [{"id" (lote), "quantidade"}]. O banco confere com o que o pedido usa.
-- Lote vencido: o administrador logado autoriza sozinho; os demais usuários informam o
-- e-mail e a senha de um. Quem autorizou fica anotado na movimentação.

-- A primeira versão não tinha a autorização.
DROP FUNCTION IF EXISTS public.app_pedido_embalar(bigint, jsonb);

CREATE OR REPLACE FUNCTION public.app_pedido_embalar(p_pedidoid bigint, p_lotes jsonb DEFAULT '[]', p_email text DEFAULT NULL, p_senha text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_pedido pedido%ROWTYPE;
	v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
	v_vencido boolean := false;
	v_aut jsonb;
	v_autor text;
	r record;
BEGIN
	SELECT * INTO v_pedido FROM pedido WHERE pedidoid = p_pedidoid FOR UPDATE;
	IF NOT FOUND OR NOT app_pode_empresa(v_pedido.empresaid) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Pedido não encontrado.';
	END IF;
	IF v_pedido.status <> 'E' THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Este pedido não está mais aguardando embalar. Atualize a tela.';
	END IF;

	-- Cada lote precisa ser da empresa e de algo que o pedido usa.
	FOR r IN
		SELECT t.id, t.quantidade, lo.datavalidade, coalesce(i.nome, p.nome) AS nome,
		       EXISTS (SELECT 1 FROM estoquereserva re WHERE re.pedidoid = p_pedidoid AND re.estoqueid = lo.estoqueid) AS usa
		FROM jsonb_to_recordset(p_lotes) AS t(id bigint, quantidade numeric)
		LEFT JOIN estoquelote lo ON lo.estoqueloteid = t.id AND lo.empresaid = v_pedido.empresaid
		LEFT JOIN estoque e ON e.estoqueid = lo.estoqueid
		LEFT JOIN item i ON i.itemid = e.itemid
		LEFT JOIN produto p ON p.produtoid = e.produtoid
	LOOP
		IF NOT r.usa THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'O pedido ou o estoque mudou enquanto a tela estava aberta. Abra de novo para embalar.';
		END IF;
		IF r.quantidade IS NULL OR round(r.quantidade, 4) <= 0 THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = format('Informe uma quantidade válida para "%s".', r.nome);
		END IF;
		v_vencido := v_vencido OR coalesce(r.datavalidade < v_hoje, false);
	END LOOP;

	-- O que sai de cada um, comparado com o que o pedido usa.
	FOR r IN
		SELECT n.quantidade AS usa, coalesce(s.quantidade, 0) AS sai, coalesce(i.nome, p.nome) AS nome,
		       app_estoque_controlado(v_pedido.empresaid, e.produtoid IS NOT NULL) AS controla
		FROM (SELECT re.estoqueid, round(re.quantidade, 4) AS quantidade FROM estoquereserva re WHERE re.pedidoid = p_pedidoid) n
		JOIN estoque e ON e.estoqueid = n.estoqueid
		LEFT JOIN item i ON i.itemid = e.itemid
		LEFT JOIN produto p ON p.produtoid = e.produtoid
		LEFT JOIN (
			SELECT lo.estoqueid, sum(round(t.quantidade, 4)) AS quantidade
			FROM jsonb_to_recordset(p_lotes) AS t(id bigint, quantidade numeric)
			JOIN estoquelote lo ON lo.estoqueloteid = t.id
			GROUP BY lo.estoqueid
		) s ON s.estoqueid = n.estoqueid
		ORDER BY 3
	LOOP
		IF r.sai > r.usa THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001',
				MESSAGE = format('Os lotes de "%s" somam %s, e o pedido usa %s.', r.nome,
					replace(trim_scale(r.sai)::text, '.', ','), replace(trim_scale(r.usa)::text, '.', ','));
		END IF;
		IF r.sai < r.usa AND r.controla THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001',
				MESSAGE = format('Estoque insuficiente de "%s": o pedido usa %s e os lotes somam %s.', r.nome,
					replace(trim_scale(r.usa)::text, '.', ','), replace(trim_scale(r.sai)::text, '.', ','));
		END IF;
	END LOOP;

	IF v_vencido THEN
		IF app_is_admin() THEN
			SELECT coalesce(nullif(btrim(concat_ws(' ', u.nome, u.sobrenome)), ''), u.email) INTO v_autor
			FROM usuario u WHERE u.authid = auth.uid() LIMIT 1;
		ELSIF coalesce(p_senha, '') = '' THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Há lote vencido. Um administrador da empresa precisa autorizar.';
		ELSE
			v_aut := app_conferir_senha_admin(p_email, p_senha, v_pedido.empresaid);
			IF NOT coalesce((v_aut ->> 'ok')::boolean, false) THEN
				RAISE EXCEPTION USING ERRCODE = 'BK001',
					MESSAGE = CASE WHEN v_aut ->> 'motivo' = 'nao_admin' THEN 'Este usuário não é administrador da empresa: não pode autorizar.'
					               ELSE 'E-mail ou senha do administrador inválidos.' END;
			END IF;
			v_autor := v_aut ->> 'nome';
		END IF;
	END IF;

	INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, pedidoid, observacao)
	SELECT t.id, 'V', -sum(round(t.quantidade, 4)), p_pedidoid,
	       CASE WHEN lo.datavalidade < v_hoje THEN
	         left(format('Lote vencido em %s, uso autorizado por %s', to_char(lo.datavalidade, 'DD/MM/YYYY'), coalesce(v_autor, 'administrador')), 200) END
	FROM jsonb_to_recordset(p_lotes) AS t(id bigint, quantidade numeric)
	JOIN estoquelote lo ON lo.estoqueloteid = t.id
	GROUP BY t.id, lo.datavalidade
	ORDER BY t.id;

	UPDATE pedido SET status = 'D' WHERE pedidoid = p_pedidoid;
END;
$$;

-- 3. Deixou de estar embalado: devolve aos mesmos lotes ---------------------------------
-- Vale para voltar a etapa e para cancelar, por onde quer que o status mude. Pedido
-- embalado antes desta etapa não baixou nada e não devolve nada.

CREATE OR REPLACE FUNCTION public.app_pedido_estoque_devolver()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, estornodeid, pedidoid, observacao)
	SELECT mo.estoqueloteid, 'E', -mo.quantidade, mo.estoquemovid, NEW.pedidoid,
	       CASE WHEN NEW.status = 'C' THEN 'Cancelado depois de embalado' ELSE 'Voltou para antes de embalar' END
	FROM estoquemov mo
	WHERE mo.pedidoid = NEW.pedidoid AND mo.tipo = 'V'
	  AND NOT EXISTS (SELECT 1 FROM estoquemov es WHERE es.estornodeid = mo.estoquemovid)
	ORDER BY mo.estoqueloteid;
	-- Os lotes foram devolvidos: se o pedido for reativado, precisa ser embalado de novo.
	IF FOUND AND NEW.status = 'C' AND NEW.statuscancelamento = 'D' THEN
		NEW.statuscancelamento := 'E';
	END IF;
	RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.app_pedido_estoque_devolver() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pedido_estoque_devolver ON public.pedido;
CREATE TRIGGER trg_pedido_estoque_devolver
	BEFORE UPDATE OF status ON public.pedido
	FOR EACH ROW
	WHEN (OLD.status IN ('D', 'X') AND NEW.status NOT IN ('D', 'X'))
	EXECUTE FUNCTION public.app_pedido_estoque_devolver();

-- 4. Cancelar o que já estava embalado ------------------------------------------------------
-- p_dados: motivocancelamento, datacancelamento, valorreembolso e datareembolso.
-- p_perdas: os estoques (estoqueid) que não voltam. Volta tudo aos lotes e, em seguida,
-- o que se perdeu sai de novo como perda, pelo custo do lote.

CREATE OR REPLACE FUNCTION public.app_pedido_cancelar(p_pedidoid bigint, p_dados jsonb, p_perdas bigint[] DEFAULT '{}')
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_pedido pedido%ROWTYPE;
	v_dados pedido%ROWTYPE;
	v_saidas bigint[];
BEGIN
	SELECT * INTO v_pedido FROM pedido WHERE pedidoid = p_pedidoid FOR UPDATE;
	IF NOT FOUND OR NOT app_pode_empresa(v_pedido.empresaid) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Pedido não encontrado.';
	END IF;
	IF v_pedido.status <> 'D' THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Este pedido não está mais aguardando despachar. Atualize a tela.';
	END IF;
	v_saidas := ARRAY(
		SELECT mo.estoquemovid FROM estoquemov mo
		WHERE mo.pedidoid = p_pedidoid AND mo.tipo = 'V'
		  AND NOT EXISTS (SELECT 1 FROM estoquemov es WHERE es.estornodeid = mo.estoquemovid));
	v_dados := jsonb_populate_record(NULL::pedido, p_dados);

	UPDATE pedido
	SET status = 'C', statuscancelamento = 'D', motivocancelamento = v_dados.motivocancelamento,
	    datacancelamento = v_dados.datacancelamento, valorreembolso = v_dados.valorreembolso, datareembolso = v_dados.datareembolso
	WHERE pedidoid = p_pedidoid;

	INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, motivo, observacao, pedidoid)
	SELECT mo.estoqueloteid, 'D', sum(mo.quantidade), 'O', 'Cancelado depois de embalado', p_pedidoid
	FROM estoquemov mo
	JOIN estoquelote lo ON lo.estoqueloteid = mo.estoqueloteid
	WHERE mo.estoquemovid = ANY (v_saidas) AND lo.estoqueid = ANY (p_perdas)
	GROUP BY mo.estoqueloteid
	ORDER BY mo.estoqueloteid;
END;
$$;

DO $$
DECLARE
	f text;
BEGIN
	FOREACH f IN ARRAY ARRAY['app_pedido_embalar(bigint, jsonb, text, text)', 'app_pedido_cancelar(bigint, jsonb, bigint[])'] LOOP
		EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
		EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
	END LOOP;
END $$;

COMMIT;

-- Faz a API enxergar as funções novas na hora.
NOTIFY pgrst, 'reload schema';

-- Conferência: funcoes_do_banco = 4, gatilho_no_pedido = 1.
SELECT
	(SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
	 WHERE n.nspname = 'public' AND p.proname IN ('app_estoque_controlado', 'app_pedido_embalar', 'app_pedido_estoque_devolver', 'app_pedido_cancelar')) AS funcoes_do_banco,
	(SELECT count(*) FROM pg_trigger WHERE tgname = 'trg_pedido_estoque_devolver') AS gatilho_no_pedido;
