-- =============================================================================
-- Produto: códigos fiscais do cupom (NFC-e), conforme a contabilidade (2026-12-29)
-- -----------------------------------------------------------------------------
-- O cupom passa a sair com os kits abertos em produtos. Cada produto tem NCM
-- (já existia, sql/produto_ncm.sql), CEST, CFOP, CSOSN e origem.
-- CFOP e CSOSN vazios = os da empresa (Configurações > Cupom fiscal).
--
-- A parte 2 preenche os produtos da C'est Magnifique. Só mexe em produto SEM
-- NCM: o que já foi preenchido na tela não muda. Pode rodar mais de uma vez.
-- Rode tudo de uma vez no SQL Editor do Supabase.
-- =============================================================================

BEGIN;

-- 1. Colunas (a tabela produto já tem RLS) ------------------------------------

ALTER TABLE public.produto ADD COLUMN IF NOT EXISTS ncm varchar(8) NULL;
ALTER TABLE public.produto ADD COLUMN IF NOT EXISTS cest varchar(7) NULL;
ALTER TABLE public.produto ADD COLUMN IF NOT EXISTS cfop varchar(4) NULL;
ALTER TABLE public.produto ADD COLUMN IF NOT EXISTS csosn varchar(3) NULL;
ALTER TABLE public.produto ADD COLUMN IF NOT EXISTS origemfiscal varchar(1) NOT NULL DEFAULT '0';

ALTER TABLE public.produto DROP CONSTRAINT IF EXISTS ck_produto_fiscal;
ALTER TABLE public.produto ADD CONSTRAINT ck_produto_fiscal CHECK (
	(cest IS NULL OR cest ~ '^[0-9]{7}$')
	AND (cfop IS NULL OR cfop ~ '^[0-9]{4}$')
	AND (csosn IS NULL OR csosn ~ '^[0-9]{3}$')
	AND origemfiscal ~ '^[0-8]$');

COMMENT ON COLUMN public.produto.ncm IS 'NCM do produto (8 dígitos). Obrigatório para emitir o cupom fiscal.';
COMMENT ON COLUMN public.produto.cest IS 'CEST do produto (7 dígitos), quando houver.';
COMMENT ON COLUMN public.produto.cfop IS 'CFOP do produto no cupom. Vazio = o da empresa.';
COMMENT ON COLUMN public.produto.csosn IS 'CSOSN do produto no cupom. Vazio = o da empresa.';
COMMENT ON COLUMN public.produto.origemfiscal IS 'Origem da mercadoria no cupom: 0 = nacional; 1 a 8 conforme a nota do fornecedor.';
COMMENT ON COLUMN public.kit.ncm IS 'Legado: o cupom fiscal sai com os produtos do kit e usa o NCM de cada um.';

-- 2. Códigos dos produtos da C'est Magnifique ---------------------------------

WITH regra (ordem, padrao, ncm, cest, cfop, csosn) AS (VALUES
	-- Casca de chocolate branco
	(1,  'bombo_ de lim_o siciliano%',     '17049090', '1700800', '5101', '102'),
	(1,  'bombo_ de maracuj_%',            '17049090', '1700800', '5101', '102'),
	(1,  'bombo_ de pistache%framboesa%',  '17049090', '1700800', '5101', '102'),
	-- Casca de chocolate ao leite ou amargo (caixa de até 1 kg)
	(1,  'bombo_ de caramelo%',            '18069000', '1700700', '5101', '102'),
	(1,  'bombo_ de cereja%',              '18069000', '1700700', '5101', '102'),
	(1,  'bombo_ de creme de avel_%',      '18069000', '1700700', '5101', '102'),
	-- Sem farinha de trigo
	(1,  'macaron%',                       '19053100', '1705400', '5101', '102'),
	(1,  'croquant%amaretti%',             '19053100', '1705400', '5101', '102'),
	-- Biscoitos amanteigados e recheados
	(1,  'biscoito crinkle%',              '19053100', '1705300', '5101', '102'),
	(1,  'cannes de saint nicolas%',       '19053100', '1705300', '5101', '102'),
	(1,  'diamant ca%',                    '19053100', '1705300', '5101', '102'),
	(1,  'diamant ci%',                    '19053100', '1705300', '5101', '102'),
	(1,  'fleur %',                        '19053100', '1705300', '5101', '102'),
	(1,  'sabl_ intense%',                 '19053100', '1705300', '5101', '102'),
	-- Bûches
	(1,  'b_che de no_l%',                 '19059090', '1706201', '5101', '102'),
	-- Coca-Cola em LATA, revenda. PROVISÓRIO: sem a nota do fornecedor.
	(1,  'coca%cola%',                     '22021000', '0301002', '5405', '500')
)
UPDATE public.produto p
SET ncm = r.ncm, cest = r.cest, cfop = r.cfop, csosn = r.csosn
FROM regra r
WHERE lower(trim(p.nome)) LIKE r.padrao
	AND coalesce(trim(p.ncm), '') = ''
	AND p.empresaid = (
		SELECT e.empresaid FROM public.empresa e
		WHERE coalesce(e.nomefantasia, '') ILIKE '%magnifique%' OR coalesce(e.razaosocial, '') ILIKE '%magnifique%'
	);

COMMIT;

NOTIFY pgrst, 'reload schema';

-- 3. Conferência: confira linha a linha. Sem NCM = ainda falta preencher. ------
SELECT p.nome, p.ncm, p.cest, p.cfop, p.csosn, p.origemfiscal AS origem
FROM public.produto p
JOIN public.empresa e ON e.empresaid = p.empresaid
WHERE coalesce(e.nomefantasia, '') ILIKE '%magnifique%' OR coalesce(e.razaosocial, '') ILIKE '%magnifique%'
ORDER BY (p.ncm IS NOT NULL), p.nome;
