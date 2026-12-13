-- =============================================================================
-- Compras 8: grupo e fator das unidades (fator de conversão calculado)
-- -----------------------------------------------------------------------------
-- Cada unidade passa a saber a que grupo pertence e quanto vale em relação à
-- unidade base do grupo:
--   M = massa       (base g:  g = 1, kg = 1000)
--   V = volume      (base ml: ml = 1, L = 1000)
--   C = comprimento (base cm: cm = 1, m = 100)
--   sem grupo = unidade de contagem (unid, caixa, rolo...): só converte para ela mesma.
--
-- Com isso o app calcula o fator de conversão da embalagem (e do item):
--   mesma unidade             -> 1
--   mesmo grupo               -> fatorbase(conteúdo) / fatorbase(uso)   (kg -> g = 1000)
--   grupos diferentes (unid -> g, L -> g) -> o app sugere o fator já usado no
--   item e o usuário confirma (ex.: 1 ovo = 50 g).
-- O fator continua editável: há itens em que ele é RENDIMENTO (ex.: 1 kg de
-- limão rende 42 g de zeste); o app só avisa quando difere da conversão padrão.
--
-- Pode rodar mais de uma vez. Rodar no SQL Editor do Supabase.
-- =============================================================================

ALTER TABLE public.unidade ADD COLUMN IF NOT EXISTS grupo char(1) NULL;
ALTER TABLE public.unidade ADD COLUMN IF NOT EXISTS fatorbase numeric(14,6) NULL;

DO $$
BEGIN
	IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_unidade_grupo') THEN
		ALTER TABLE public.unidade ADD CONSTRAINT ck_unidade_grupo CHECK (grupo IS NULL OR grupo IN ('M', 'V', 'C'));
	END IF;
	IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_unidade_fatorbase') THEN
		ALTER TABLE public.unidade ADD CONSTRAINT ck_unidade_fatorbase
			CHECK ((grupo IS NULL AND fatorbase IS NULL) OR (grupo IS NOT NULL AND fatorbase > 0));
	END IF;
END $$;

COMMENT ON COLUMN public.unidade.grupo     IS 'M = massa, V = volume, C = comprimento; nulo = contagem (só converte para ela mesma)';
COMMENT ON COLUMN public.unidade.fatorbase IS 'Quanto 1 desta unidade vale na unidade base do grupo (g, ml, cm). Ex.: kg = 1000';

-- Unidades conhecidas (pelo nome, sem diferenciar maiúsculas). Só preenche quem ainda não tem grupo.
UPDATE public.unidade u
SET grupo = v.grupo, fatorbase = v.fatorbase
FROM (VALUES
	('mg', 'M', 0.001), ('g', 'M', 1), ('kg', 'M', 1000),
	('ml', 'V', 1), ('l', 'V', 1000),
	('mm', 'C', 0.1), ('cm', 'C', 1), ('m', 'C', 100)
) AS v (nome, grupo, fatorbase)
WHERE lower(btrim(u.unidade)) = v.nome
  AND u.grupo IS NULL;

-- Fator padrão entre duas unidades (nulo quando não dá para calcular: grupos
-- diferentes ou unidade de contagem diferente).
CREATE OR REPLACE FUNCTION public.app_fator_unidades(p_de bigint, p_para bigint)
RETURNS numeric
LANGUAGE sql
STABLE
SET search_path = public
AS $$
	SELECT CASE
		WHEN p_de IS NULL OR p_para IS NULL THEN NULL
		WHEN p_de = p_para THEN 1
		ELSE (SELECT round(d.fatorbase / p.fatorbase, 6)
		      FROM unidade d, unidade p
		      WHERE d.unidadeid = p_de AND p.unidadeid = p_para
		        AND d.grupo IS NOT NULL AND d.grupo = p.grupo)
	END
$$;

GRANT EXECUTE ON FUNCTION public.app_fator_unidades(bigint, bigint) TO authenticated;

-- Conferência:
-- SELECT unidadeid, unidade, grupo, fatorbase FROM public.unidade ORDER BY grupo NULLS LAST, fatorbase;
--
-- Embalagens cujo fator difere da conversão padrão (rendimento ou erro de digitação):
-- SELECT i.nome, uc.unidade AS conteudo, uu.unidade AS uso, e.fatorconversao,
--        public.app_fator_unidades(e.conteudounidadeid, i.unidadeid) AS padrao
-- FROM public.embalagemcompra e
-- JOIN public.item i USING (itemid)
-- LEFT JOIN public.unidade uc ON uc.unidadeid = e.conteudounidadeid
-- LEFT JOIN public.unidade uu ON uu.unidadeid = i.unidadeid
-- WHERE public.app_fator_unidades(e.conteudounidadeid, i.unidadeid) IS DISTINCT FROM e.fatorconversao
-- ORDER BY i.nome;
