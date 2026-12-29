-- =============================================================================
-- BakePro - Encomendas: endereço do local do evento (CEP, cidade, localização).
-- Rode DEPOIS de encomendas.sql, tudo de uma vez, no SQL Editor do Supabase.
-- Pode ser rodado mais de uma vez. Só cria colunas vazias em encomenda; não
-- altera nem apaga encomendas. As regras de acesso (RLS) continuam as mesmas.
-- =============================================================================

BEGIN;

ALTER TABLE public.encomenda
	ADD COLUMN IF NOT EXISTS cep varchar(10) NULL,
	ADD COLUMN IF NOT EXISTS logradouro varchar(60) NULL,
	ADD COLUMN IF NOT EXISTS numero varchar(20) NULL,
	ADD COLUMN IF NOT EXISTS complemento varchar(30) NULL,
	ADD COLUMN IF NOT EXISTS bairro varchar(50) NULL,
	ADD COLUMN IF NOT EXISTS cidade varchar(50) NULL,
	ADD COLUMN IF NOT EXISTS ufid bigint NULL,
	ADD COLUMN IF NOT EXISTS latitude varchar(50) NULL,
	ADD COLUMN IF NOT EXISTS longitude varchar(50) NULL,
	ADD COLUMN IF NOT EXISTS precisaolocalizacao char(1) NULL,
	ADD COLUMN IF NOT EXISTS observacaolocal varchar(500) NULL;

ALTER TABLE public.encomenda DROP CONSTRAINT IF EXISTS fk_encomenda_uf;
ALTER TABLE public.encomenda ADD CONSTRAINT fk_encomenda_uf
	FOREIGN KEY (ufid) REFERENCES public.uf (ufid);
ALTER TABLE public.encomenda DROP CONSTRAINT IF EXISTS ck_encomenda_precisaolocalizacao;
ALTER TABLE public.encomenda ADD CONSTRAINT ck_encomenda_precisaolocalizacao
	CHECK (precisaolocalizacao IN ('E', 'R', 'C', 'M'));

COMMENT ON COLUMN public.encomenda.localevento IS 'Nome do local do evento (ex.: Salão Jardim).';
COMMENT ON COLUMN public.encomenda.cep IS 'CEP do local do evento.';
COMMENT ON COLUMN public.encomenda.logradouro IS 'Rua, avenida ou estrada do local do evento.';
COMMENT ON COLUMN public.encomenda.numero IS 'Número do local do evento.';
COMMENT ON COLUMN public.encomenda.complemento IS 'Complemento do local do evento.';
COMMENT ON COLUMN public.encomenda.bairro IS 'Bairro do local do evento.';
COMMENT ON COLUMN public.encomenda.cidade IS 'Cidade do local do evento.';
COMMENT ON COLUMN public.encomenda.ufid IS 'Id para identificar a UF do local do evento.';
COMMENT ON COLUMN public.encomenda.latitude IS 'Latitude do local do evento.';
COMMENT ON COLUMN public.encomenda.longitude IS 'Longitude do local do evento.';
COMMENT ON COLUMN public.encomenda.precisaolocalizacao IS 'Precisão da localização: E = rua e número, R = só a rua, C = centro do CEP, M = centro da cidade.';
COMMENT ON COLUMN public.encomenda.observacaolocal IS 'Observação do local do evento: ponto de referência, portão, horário de montagem...';

COMMIT;

NOTIFY pgrst, 'reload schema';

-- Conferência: 11 linhas.
SELECT column_name AS coluna, data_type AS tipo, character_maximum_length AS tamanho
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'encomenda'
  AND column_name IN ('cep', 'logradouro', 'numero', 'complemento', 'bairro', 'cidade', 'ufid', 'latitude', 'longitude', 'precisaolocalizacao', 'observacaolocal')
ORDER BY ordinal_position;
