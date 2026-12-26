-- Estoque — correções de estrutura antes de criar as telas (2026-12-26).
--
-- O app ainda não usa estas tabelas. O que muda:
--   1. estoqueprod: sai a regra uk_estoqueprod_empresa_receita, que só deixava
--      cada empresa ter UM produto em estoque. Continua valendo
--      uk_estoqueprod_empresa_produto (um registro por empresa e produto).
--   2. estoque: empresaid passa a ter ligação (FK) com empresa.
--   3. estoque: a coluna "estoqueSegurança" passa a se chamar estoqueseguranca.
--   4. statusencomenda: datastatus passa de hora (time) para data e hora.
--
-- Não apaga nenhuma linha. Se algo impedir uma correção, o script para com uma
-- mensagem e NADA é alterado (tudo roda numa transação só). Pode ser rodado de
-- novo sem problema.
--
-- Fora deste script: statusencomenda.encomendaid não aponta para nenhuma
-- tabela. Decidir quando as encomendas forem implementadas.
--
-- Rode tudo de uma vez no SQL Editor do Supabase.

BEGIN;

-- 1. estoqueprod: vários produtos por empresa --------------------------------

ALTER TABLE public.estoqueprod
	DROP CONSTRAINT IF EXISTS uk_estoqueprod_empresa_receita;

-- 2. estoque.empresaid -> empresa --------------------------------------------

DO $$
DECLARE
	v_orfas bigint;
BEGIN
	IF NOT EXISTS (
		SELECT 1 FROM pg_constraint
		WHERE conrelid = 'public.estoque'::regclass AND conname = 'fk_estoque_empresa'
	) THEN
		SELECT count(*) INTO v_orfas
		FROM public.estoque e
		WHERE NOT EXISTS (SELECT 1 FROM public.empresa m WHERE m.empresaid = e.empresaid);

		IF v_orfas > 0 THEN
			RAISE EXCEPTION 'estoque tem % linha(s) com empresa inexistente. Nada foi alterado.', v_orfas;
		END IF;

		ALTER TABLE public.estoque
			ADD CONSTRAINT fk_estoque_empresa
			FOREIGN KEY (empresaid) REFERENCES public.empresa (empresaid);
	END IF;
END $$;
-- Sem índice novo: uk_estoque_empresa_item já começa por empresaid.

-- 3. "estoqueSegurança" -> estoqueseguranca ----------------------------------

DO $$
DECLARE
	v_coluna  text;
	v_funcoes text;
BEGIN
	SELECT attname INTO v_coluna
	FROM pg_attribute
	WHERE attrelid = 'public.estoque'::regclass
	  AND attnum > 0 AND NOT attisdropped
	  AND attname LIKE 'estoqueSeguran%';

	IF v_coluna IS NOT NULL THEN
		-- Função que cite o nome antigo pararia de funcionar.
		SELECT string_agg(p.proname, ', ') INTO v_funcoes
		FROM pg_proc p
		JOIN pg_namespace n ON n.oid = p.pronamespace
		WHERE n.nspname = 'public' AND p.prosrc LIKE '%estoqueSeguran%';

		IF v_funcoes IS NOT NULL THEN
			RAISE EXCEPTION 'Função(ões) usam o nome antigo da coluna: %. Nada foi alterado.', v_funcoes;
		END IF;

		EXECUTE format('ALTER TABLE public.estoque RENAME COLUMN %I TO estoqueseguranca', v_coluna);
	END IF;
END $$;

-- 4. statusencomenda.datastatus: data e hora ---------------------------------

DO $$
BEGIN
	IF (SELECT atttypid FROM pg_attribute
	    WHERE attrelid = 'public.statusencomenda'::regclass
	      AND attname = 'datastatus') = 'time'::regtype THEN

		-- Só a hora foi guardada: não dá para adivinhar a data de linhas antigas.
		IF EXISTS (SELECT 1 FROM public.statusencomenda) THEN
			RAISE EXCEPTION 'statusencomenda já tem linhas, e a data delas não foi guardada. Nada foi alterado.';
		END IF;

		-- Tabela vazia: a data fixa abaixo só serve para o banco aceitar a conversão.
		ALTER TABLE public.statusencomenda
			ALTER COLUMN datastatus TYPE timestamp without time zone
			USING (DATE '2000-01-01' + datastatus);
	END IF;
END $$;

COMMIT;

-- Conferência: as quatro linhas devem mostrar ok = true.
SELECT '1. estoqueprod sem a regra antiga' AS correcao,
       NOT EXISTS (SELECT 1 FROM pg_constraint
                   WHERE conrelid = 'public.estoqueprod'::regclass
                     AND conname = 'uk_estoqueprod_empresa_receita') AS ok
UNION ALL
SELECT '2. estoque ligado a empresa',
       EXISTS (SELECT 1 FROM pg_constraint
               WHERE conrelid = 'public.estoque'::regclass
                 AND conname = 'fk_estoque_empresa')
UNION ALL
SELECT '3. coluna estoqueseguranca',
       EXISTS (SELECT 1 FROM pg_attribute
               WHERE attrelid = 'public.estoque'::regclass
                 AND attname = 'estoqueseguranca' AND NOT attisdropped)
UNION ALL
SELECT '4. datastatus com data e hora',
       (SELECT atttypid FROM pg_attribute
        WHERE attrelid = 'public.statusencomenda'::regclass
          AND attname = 'datastatus') = 'timestamp'::regtype
ORDER BY 1;
