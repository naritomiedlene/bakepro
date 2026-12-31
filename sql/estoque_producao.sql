-- =============================================================================
-- Estoque, etapa 2: Produção (2026-12-30)
-- -----------------------------------------------------------------------------
-- Cria as funções que a tela "Produção" usa e coloca a tela no menu Operacional:
--   app_producao_receita    o que 1 unidade da base ou do produto usa
--   app_producao_registrar  guarda o que vai ser feito; não mexe no estoque
--   app_producao_produzir   baixa os ingredientes e cria os lotes do que foi feito
--   app_producao_voltar     volta de Produzida para Registrada, por estorno (só administrador)
--   app_producao_cancelar   cancela uma produção registrada
--
-- Não lança saldo nenhum e não altera itens, receitas, produtos nem lotes. As produções
-- feitas antes dos status continuam como Produzidas.
-- Rode DEPOIS de estoque.sql (já está no banco), tudo de uma vez, no SQL Editor
-- do Supabase. Pode rodar mais de uma vez.
-- =============================================================================

BEGIN;

-- 1. Status e base feita junto com outra produção --------------------------------------

ALTER TABLE public.producao ADD COLUMN IF NOT EXISTS producaopaiid bigint NULL;
DO $$
BEGIN
	IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_producao_producaopai') THEN
		ALTER TABLE public.producao ADD CONSTRAINT fk_producao_producaopai
			FOREIGN KEY (producaopaiid) REFERENCES public.producao (producaoid);
	END IF;
END $$;
CREATE INDEX IF NOT EXISTS ixfk_producao_producaopai ON public.producao (producaopaiid);
COMMENT ON COLUMN public.producao.producaopaiid IS 'Produção principal, quando a base foi feita junto com ela. As duas são desfeitas juntas.';

ALTER TABLE public.producao DROP CONSTRAINT IF EXISTS ck_producao_status;
ALTER TABLE public.producao ADD CONSTRAINT ck_producao_status CHECK (status IN ('R', 'F', 'C'));
ALTER TABLE public.producao ALTER COLUMN status SET DEFAULT 'R';
COMMENT ON COLUMN public.producao.status IS 'Status da produção. R - Registrada (não mexe no estoque); F - Produzida (ingredientes baixados e lotes criados); C - Cancelada';
COMMENT ON COLUMN public.producao.quantidadeproduzida IS 'Quanto rendeu de verdade. Zero enquanto está só registrada.';
COMMENT ON COLUMN public.producao.dataproducao IS 'Dia previsto e, depois de produzida, dia da produção. Vira a data de fabricação dos lotes.';

-- 2. O que 1 unidade usa ---------------------------------------------------------------
-- Receita do produto que virou item: sai a base pronta. Receita que não virou item não
-- tem saldo: saem direto os ingredientes e materiais dela.
-- Quantidade vazia = falta o rendimento da receita ou a quantidade produzida do produto.

CREATE OR REPLACE FUNCTION public.app_producao_receita(p_estoqueid bigint)
RETURNS TABLE (estoqueid bigint, quantidade numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
	WITH alvo AS (
		SELECT i.receitaid, e.produtoid
		FROM estoque e
		LEFT JOIN item i ON i.itemid = e.itemid
		WHERE e.estoqueid = p_estoqueid AND app_pode_empresa(e.empresaid)
	), receitas AS (
		SELECT a.receitaid, 1::numeric AS q, NULL::bigint AS baseid
		FROM alvo a WHERE a.receitaid IS NOT NULL
		UNION ALL
		SELECT x.receitaid, x.quantidadereceita::numeric / nullif(p.qtdproduzida, 0),
		       (SELECT b.itemid FROM item b WHERE b.receitaid = x.receitaid LIMIT 1)
		FROM alvo a
		JOIN produto p ON p.produtoid = a.produtoid
		JOIN produtoreceita x ON x.produtoid = p.produtoid
	), usos AS (
		SELECT r.baseid AS itemid, r.q FROM receitas r WHERE r.baseid IS NOT NULL
		UNION ALL
		SELECT u.itemid, r.q * u.quantidade / nullif(rc.qtdreceita, 0)
		FROM receitas r
		JOIN receita rc ON rc.receitaid = r.receitaid
		JOIN (SELECT g.receitaid, g.itemid, g.quantidadegrama::numeric AS quantidade FROM ingrediente g
		      UNION ALL
		      SELECT m.receitaid, m.itemid, m.quantidade::numeric FROM material m) u ON u.receitaid = r.receitaid
		WHERE r.baseid IS NULL
	)
	SELECT e.estoqueid, CASE WHEN bool_or(u.q IS NULL) THEN NULL ELSE sum(u.q) END
	FROM usos u
	JOIN estoque e ON e.itemid = u.itemid
	GROUP BY e.estoqueid
	HAVING bool_or(u.q IS NULL) OR sum(u.q) > 0
$$;

-- 3. Registrar ----------------------------------------------------------------------------
-- Só guarda o que vai ser feito. Faltar ingrediente não barra: nada sai do estoque aqui.

DROP FUNCTION IF EXISTS public.app_producao_registrar(date, text, jsonb);

CREATE OR REPLACE FUNCTION public.app_producao_registrar(p_estoqueid bigint, p_data date, p_quantidade numeric, p_observacao text)
RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_empresa bigint;
	v_nome text;
	v_producao bigint;
BEGIN
	SELECT e.empresaid, coalesce(it.nome, p.nome) INTO v_empresa, v_nome
	FROM estoque e
	LEFT JOIN item it ON it.itemid = e.itemid AND it.receitaid IS NOT NULL
	LEFT JOIN produto p ON p.produtoid = e.produtoid
	WHERE e.estoqueid = p_estoqueid;
	IF v_empresa IS NULL OR NOT app_pode_empresa(v_empresa) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Estoque não encontrado.';
	END IF;
	IF v_nome IS NULL THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Só bases prontas e produtos fabricados podem ser produzidos.';
	END IF;
	IF p_data IS NULL THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Informe a data da produção.';
	END IF;
	IF coalesce(round(p_quantidade, 4), 0) <= 0 THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = format('Informe uma quantidade válida para "%s".', v_nome);
	END IF;
	IF NOT EXISTS (SELECT 1 FROM app_producao_receita(p_estoqueid)) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001',
			MESSAGE = format('"%s" está sem receita ou sem ingredientes. Complete o cadastro antes de produzir.', v_nome);
	END IF;
	INSERT INTO producao (empresaid, estoqueid, dataproducao, quantidadeprevista, quantidadeproduzida, status, observacao, usuarioid)
	VALUES (v_empresa, p_estoqueid, p_data, round(p_quantidade, 4), 0, 'R', nullif(btrim(p_observacao), ''),
	        (SELECT us.usuarioid FROM usuario us WHERE us.authid = auth.uid() LIMIT 1))
	RETURNING producaoid INTO v_producao;
	RETURN v_producao;
END;
$$;

-- 4. Marcar como produzida -------------------------------------------------------------------
-- p_producaoid: a produção registrada. p_producoes: lista na ordem em que foram feitas; a última é a principal, e as
-- anteriores são bases feitas junto com ela. Cada uma:
--   {"estoqueid", "prevista", "produzida",
--    "usos":     [{"estoqueid", "quantidade", "lotes": [{"id", "quantidade", "descarte"}]}],
--    "entradas": [{"local", "quantidade", "validade"}]}
-- "id" vazio no lote = a base que acabou de ser feita junto. "descarte" = sobra
-- descongelada que vai para o lixo (entra no histórico como perda).
-- Com "Estoque de itens" COM CONTROLE, faltar saldo barra. SEM CONTROLE, baixa o que há.
-- Ou grava tudo, ou nada.

CREATE OR REPLACE FUNCTION public.app_producao_produzir(p_producaoid bigint, p_data date, p_observacao text, p_producoes jsonb)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_total integer := CASE WHEN jsonb_typeof(p_producoes) = 'array' THEN jsonb_array_length(p_producoes) ELSE 0 END;
	v_empresa bigint;
	v_controla boolean;
	v_principal producao%ROWTYPE;
	v_producao bigint;
	v_ids bigint[] := '{}';
	v_nome text;
	v_dado jsonb;
	v_prevista numeric;
	v_produzida numeric;
	v_custo numeric;
	v_usa numeric;
	v_saiu numeric;
	v_resta numeric;
	v_parte numeric;
	v_obs text;
	v_lote bigint;
	i integer;
	u record;
	x record;
	l record;
BEGIN
	IF p_data IS NULL OR p_data > (now() AT TIME ZONE 'America/Sao_Paulo')::date THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'A data da produção não pode ser no futuro.';
	END IF;
	IF v_total = 0 THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Escolha o que foi produzido.';
	END IF;
	SELECT * INTO v_principal FROM producao WHERE producaoid = p_producaoid FOR UPDATE;
	IF NOT FOUND OR NOT app_pode_empresa(v_principal.empresaid) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Produção não encontrada.';
	END IF;
	IF v_principal.status <> 'R' THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001',
			MESSAGE = CASE v_principal.status WHEN 'F' THEN 'Esta produção já foi marcada como produzida.' ELSE 'Esta produção foi cancelada.' END;
	END IF;
	IF (p_producoes -> (v_total - 1) ->> 'estoqueid')::bigint IS DISTINCT FROM v_principal.estoqueid THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'O que foi produzido não é o que está registrado.';
	END IF;
	v_empresa := v_principal.empresaid;
	v_controla := app_estoque_itens_desde(v_empresa) IS NOT NULL;

	-- A principal já existe; as bases feitas junto ganham número agora e apontam para ela.
	FOR i IN 0 .. v_total - 1 LOOP
		v_dado := p_producoes -> i;
		v_prevista := round((v_dado ->> 'prevista')::numeric, 4);
		v_produzida := round((v_dado ->> 'produzida')::numeric, 4);
		SELECT coalesce(it.nome, p.nome) INTO v_nome
		FROM estoque e
		LEFT JOIN item it ON it.itemid = e.itemid AND it.receitaid IS NOT NULL
		LEFT JOIN produto p ON p.produtoid = e.produtoid
		WHERE e.estoqueid = (v_dado ->> 'estoqueid')::bigint AND e.empresaid = v_empresa;
		IF v_nome IS NULL THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Só bases prontas e produtos fabricados podem ser produzidos.';
		END IF;
		IF coalesce(v_prevista, 0) <= 0 OR coalesce(v_produzida, -1) < 0 THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = format('Informe uma quantidade válida para "%s".', v_nome);
		END IF;
		IF i = v_total - 1 THEN
			v_producao := p_producaoid;
			UPDATE producao SET status = 'F', dataproducao = p_data, quantidadeprevista = v_prevista, quantidadeproduzida = v_produzida,
				observacao = nullif(btrim(p_observacao), '')
			WHERE producaoid = p_producaoid;
		ELSE
			INSERT INTO producao (empresaid, estoqueid, producaopaiid, dataproducao, quantidadeprevista, quantidadeproduzida, status, usuarioid)
			VALUES (v_empresa, (v_dado ->> 'estoqueid')::bigint, p_producaoid, p_data, v_prevista, v_produzida, 'F',
			        (SELECT us.usuarioid FROM usuario us WHERE us.authid = auth.uid() LIMIT 1))
			RETURNING producaoid INTO v_producao;
		END IF;
		v_ids := v_ids || v_producao;
	END LOOP;

	FOR i IN 0 .. v_total - 1 LOOP
		v_dado := p_producoes -> i;
		v_producao := v_ids[i + 1];
		SELECT pr.quantidadeprevista, pr.quantidadeproduzida, coalesce(it.nome, p.nome)
		INTO v_prevista, v_produzida, v_nome
		FROM producao pr
		JOIN estoque e ON e.estoqueid = pr.estoqueid
		LEFT JOIN item it ON it.itemid = e.itemid
		LEFT JOIN produto p ON p.produtoid = e.produtoid
		WHERE pr.producaoid = v_producao;
		v_custo := 0;

		-- Saídas: ingredientes, materiais e bases.
		IF NOT EXISTS (SELECT 1 FROM app_producao_receita((v_dado ->> 'estoqueid')::bigint)) THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001',
				MESSAGE = format('"%s" está sem receita ou sem ingredientes. Complete o cadastro antes de produzir.', v_nome);
		END IF;
		FOR u IN
			SELECT coalesce(n.estoqueid, t.estoqueid) AS estoqueid, n.quantidade * v_prevista AS pede,
			       round(t.quantidade, 4) AS quantidade, coalesce(t.lotes, '[]') AS lotes, it.nome
			FROM app_producao_receita((v_dado ->> 'estoqueid')::bigint) n
			FULL JOIN jsonb_to_recordset(coalesce(v_dado -> 'usos', '[]')) AS t(estoqueid bigint, quantidade numeric, lotes jsonb)
				ON t.estoqueid = n.estoqueid
			LEFT JOIN estoque e ON e.estoqueid = coalesce(n.estoqueid, t.estoqueid)
			LEFT JOIN item it ON it.itemid = e.itemid
			ORDER BY 1
		LOOP
			IF u.pede IS NULL OR u.quantidade IS NULL THEN
				RAISE EXCEPTION USING ERRCODE = 'BK001',
					MESSAGE = format('A receita de "%s" mudou ou está incompleta. Confira o cadastro e abra a produção de novo.', v_nome);
			END IF;
			v_usa := u.quantidade;
			IF v_usa < 0 THEN
				RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = format('Informe uma quantidade válida para "%s".', u.nome);
			END IF;
			v_obs := CASE WHEN abs(v_usa - u.pede) > 0.001
				THEN format('A receita pede %s', replace(trim_scale(round(u.pede, 4))::text, '.', ',')) END;
			v_saiu := 0;
			FOR x IN SELECT t.id, round(coalesce(t.quantidade, 0), 4) AS quantidade, round(coalesce(t.descarte, 0), 4) AS descarte
			         FROM jsonb_to_recordset(u.lotes) AS t(id bigint, quantidade numeric, descarte numeric) LOOP
				IF x.quantidade < 0 OR x.descarte < 0 OR (x.id IS NULL AND x.descarte > 0) THEN
					RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = format('Informe uma quantidade válida para "%s".', u.nome);
				END IF;
				v_resta := x.quantidade;
				-- Um lote só ou, sem id, os lotes que esta mesma chamada acabou de criar.
				FOR l IN
					SELECT lo.estoqueloteid, lo.saldo, lo.custounitario FROM estoquelote lo
					WHERE lo.empresaid = v_empresa AND lo.estoqueid = u.estoqueid
					  AND CASE WHEN x.id IS NULL THEN lo.producaoid = ANY (v_ids) ELSE lo.estoqueloteid = x.id END
					ORDER BY lo.datavalidade, lo.estoqueloteid
				LOOP
					v_parte := CASE WHEN x.id IS NULL THEN least(l.saldo, v_resta) ELSE v_resta END;
					IF v_parte > 0 THEN
						INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, producaoid, observacao)
						VALUES (l.estoqueloteid, 'U', -v_parte, v_producao, v_obs);
						v_custo := v_custo + v_parte * l.custounitario;
						v_resta := v_resta - v_parte;
					END IF;
					IF x.descarte > 0 THEN
						INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, motivo, producaoid)
						VALUES (l.estoqueloteid, 'D', -x.descarte, 'S', v_producao);
					END IF;
				END LOOP;
				IF NOT FOUND THEN
					RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Lote de estoque não encontrado.';
				END IF;
				IF v_resta > 0 THEN
					RAISE EXCEPTION USING ERRCODE = 'BK001',
						MESSAGE = format('A quantidade de "%s" feita junto não chega: faltam %s.', u.nome, trim_scale(v_resta));
				END IF;
				v_saiu := v_saiu + x.quantidade;
			END LOOP;
			IF v_saiu > v_usa THEN
				RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = format('Os lotes de "%s" somam mais do que foi usado.', u.nome);
			END IF;
			IF v_saiu < v_usa THEN
				IF v_controla THEN
					RAISE EXCEPTION USING ERRCODE = 'BK001',
						MESSAGE = format('Estoque insuficiente de "%s": são necessários %s e os lotes somam %s.',
							u.nome, trim_scale(v_usa), trim_scale(v_saiu));
				END IF;
				-- O que não tinha saldo entra no custo pelo preço de hoje.
				v_custo := v_custo + (v_usa - v_saiu) * app_estoque_custo(u.estoqueid);
			END IF;
		END LOOP;

		-- Entradas: os lotes do que foi feito.
		IF (SELECT coalesce(sum(round(t.quantidade, 4)), 0) FROM jsonb_to_recordset(coalesce(v_dado -> 'entradas', '[]')) AS t(quantidade numeric)) <> v_produzida THEN
			RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = format('Os lotes de "%s" precisam somar o que rendeu.', v_nome);
		END IF;
		FOR x IN SELECT t.local, round(t.quantidade, 4) AS quantidade, t.validade
		         FROM jsonb_to_recordset(coalesce(v_dado -> 'entradas', '[]')) AS t(local bigint, quantidade numeric, validade date) LOOP
			IF x.quantidade IS NULL OR x.quantidade <= 0 THEN
				RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = format('Informe uma quantidade válida para "%s".', v_nome);
			END IF;
			IF NOT EXISTS (SELECT 1 FROM localestoque WHERE localestoqueid = x.local AND empresaid = v_empresa AND status = 'A') THEN
				RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = format('Escolha onde guardar "%s".', v_nome);
			END IF;
			IF x.validade < p_data THEN
				RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'A validade não pode ser antes da fabricação.';
			END IF;
			INSERT INTO estoquelote (empresaid, estoqueid, producaoid, localestoqueid, datafabricacao, datavalidade, custounitario)
			VALUES (v_empresa, (v_dado ->> 'estoqueid')::bigint, v_producao, x.local, p_data, x.validade, round(v_custo / v_produzida, 4))
			RETURNING estoqueloteid INTO v_lote;
			INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, producaoid) VALUES (v_lote, 'P', x.quantidade, v_producao);
		END LOOP;
	END LOOP;
END;
$$;

-- 5. Voltar para Registrada --------------------------------------------------------------------
-- Só administrador. Devolve o que foi usado aos mesmos lotes e retira o que foi feito, junto
-- com as bases feitas na mesma produção (que ficam canceladas: podem não ser refeitas).
-- Se parte do que foi feito já saiu, não volta.

CREATE OR REPLACE FUNCTION public.app_producao_voltar(p_producaoid bigint)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	v_producao producao%ROWTYPE;
	v_saldo numeric;
	v_nome text;
	v_desfez boolean := false;
	m record;
BEGIN
	SELECT * INTO v_producao FROM producao WHERE producaoid = p_producaoid FOR UPDATE;
	IF NOT FOUND OR NOT app_pode_empresa(v_producao.empresaid) THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Produção não encontrada.';
	END IF;
	IF NOT app_is_admin() THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Só um administrador pode voltar uma produção para registrada.';
	END IF;
	IF v_producao.producaopaiid IS NOT NULL THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001',
			MESSAGE = format('Esta base foi feita junto com a produção nº %s. Volte aquela.', v_producao.producaopaiid);
	END IF;
	IF v_producao.status <> 'F' THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'Esta produção não está marcada como produzida.';
	END IF;
	FOR m IN
		SELECT mo.estoquemovid, mo.estoqueloteid, mo.quantidade, mo.producaoid, lo.estoqueid
		FROM estoquemov mo
		JOIN estoquelote lo ON lo.estoqueloteid = mo.estoqueloteid
		WHERE mo.tipo <> 'E'
		  -- Já desfeito numa volta anterior.
		  AND NOT EXISTS (SELECT 1 FROM estoquemov es WHERE es.estornodeid = mo.estoquemovid)
		  AND mo.producaoid IN (SELECT pr.producaoid FROM producao pr WHERE p_producaoid IN (pr.producaoid, pr.producaopaiid))
		ORDER BY mo.estoquemovid DESC
	LOOP
		SELECT lo.saldo INTO v_saldo FROM estoquelote lo WHERE lo.estoqueloteid = m.estoqueloteid FOR UPDATE;
		IF v_saldo < m.quantidade THEN
			SELECT coalesce(it.nome, p.nome) INTO v_nome
			FROM estoque e
			LEFT JOIN item it ON it.itemid = e.itemid
			LEFT JOIN produto p ON p.produtoid = e.produtoid
			WHERE e.estoqueid = m.estoqueid;
			-- T: parte do lote foi para outro local (estoque_mover_lote.sql). O app reconhece
			-- "foi movida para outro local" e abre uma janela com o que pode ser feito.
			RAISE EXCEPTION USING ERRCODE = 'BK001',
				MESSAGE = format(CASE WHEN EXISTS (SELECT 1 FROM estoquemov t WHERE t.estoqueloteid = m.estoqueloteid AND t.tipo = 'T' AND t.quantidade < 0)
					THEN 'Parte de "%s" desta produção foi movida para outro local. Por isso ela não volta para Registrada. Para corrigir a quantidade, faça uma contagem.'
					ELSE 'Parte de "%s" desta produção já saiu do estoque. Para acertar o saldo, faça uma contagem.' END, v_nome);
		END IF;
		INSERT INTO estoquemov (estoqueloteid, tipo, quantidade, estornodeid, producaoid, observacao)
		VALUES (m.estoqueloteid, 'E', -m.quantidade, m.estoquemovid, m.producaoid, 'Produção voltou para registrada');
		v_desfez := true;
	END LOOP;
	-- Zerar o estoque (estoque_zerar.sql) apaga o que ela movimentou: não há o que desfazer.
	IF NOT v_desfez AND v_producao.quantidadeproduzida > 0 THEN
		RAISE EXCEPTION USING ERRCODE = 'BK001', MESSAGE = 'O estoque foi zerado depois desta produção. Por isso ela não volta para Registrada.';
	END IF;
	UPDATE producao SET status = 'C' WHERE producaopaiid = p_producaoid;
	UPDATE producao SET status = 'R', quantidadeproduzida = 0 WHERE producaoid = p_producaoid;
END;
$$;

-- 6. Cancelar --------------------------------------------------------------------------------
-- Só a registrada, que não mexeu no estoque. A produzida precisa voltar antes.

CREATE OR REPLACE FUNCTION public.app_producao_cancelar(p_producaoid bigint)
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
			MESSAGE = CASE v_producao.status WHEN 'C' THEN 'Esta produção já foi cancelada.'
				ELSE 'Esta produção já foi produzida. Um administrador precisa voltar para registrada antes de cancelar.' END;
	END IF;
	UPDATE producao SET status = 'C' WHERE producaoid = p_producaoid;
END;
$$;

DO $$
DECLARE
	f text;
BEGIN
	FOREACH f IN ARRAY ARRAY[
		'app_producao_receita(bigint)',
		'app_producao_registrar(bigint, date, numeric, text)',
		'app_producao_produzir(bigint, date, text, jsonb)',
		'app_producao_voltar(bigint)',
		'app_producao_cancelar(bigint)'
	] LOOP
		EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
		EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
	END LOOP;
END $$;

-- 7. Tela "Produção" no menu Operacional ----------------------------------------------------------
-- Só na primeira vez ela é liberada aos perfis; depois vale o que foi marcado na tela
-- "Funções do perfil".

WITH nova AS (
	INSERT INTO public.funcao (menuid, chave, nome, grupo, ordem)
	SELECT m.menuid, 'producao', 'Produção', NULL, 45
	FROM public.menu m WHERE m.chave = 'operacional'
	ON CONFLICT (chave) DO NOTHING
	RETURNING funcaoid
)
INSERT INTO public.perfilfuncao (perfilid, funcaoid, empresaid)
SELECT p.perfilid, n.funcaoid, p.empresaid
FROM nova n
CROSS JOIN public.perfil p
WHERE p.tipo = 'P'
   OR EXISTS (SELECT 1 FROM public.perfilfuncao pf
              JOIN public.funcao f ON f.funcaoid = pf.funcaoid
              WHERE pf.perfilid = p.perfilid AND f.chave = 'estoque_producao')
ON CONFLICT DO NOTHING;

COMMIT;

-- Faz a API enxergar as funções novas na hora.
NOTIFY pgrst, 'reload schema';

-- Conferência: funcao_no_menu = 1, funcoes_do_banco = 5, perfis_liberados = 1 ou mais.
SELECT
	(SELECT count(*) FROM public.funcao WHERE chave = 'producao') AS funcao_no_menu,
	(SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
	 WHERE n.nspname = 'public' AND p.proname IN ('app_producao_receita', 'app_producao_registrar', 'app_producao_produzir', 'app_producao_voltar', 'app_producao_cancelar')) AS funcoes_do_banco,
	(SELECT count(*) FROM public.perfilfuncao pf JOIN public.funcao f ON f.funcaoid = pf.funcaoid WHERE f.chave = 'producao') AS perfis_liberados;
