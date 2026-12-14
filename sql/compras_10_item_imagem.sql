-- =============================================================================
-- Compras 10: imagens do item
-- -----------------------------------------------------------------------------
-- Mesma estrutura das imagens de kit e produto (kitimagem / produtoimagem):
-- o arquivo fica no Supabase Storage (bucket público `item-imagens`, pasta
-- empresa<id>/item<id>/...) e a tabela guarda o caminho, o nome original e a ordem.
--
-- Pode rodar mais de uma vez. Rodar no SQL Editor do Supabase.
-- =============================================================================

-- 1. Tabela ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.itemimagem
(
	itemimagemid  bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	empresaid     bigint      NOT NULL REFERENCES public.empresa (empresaid),
	itemid        bigint      NOT NULL REFERENCES public.item (itemid) ON DELETE CASCADE,
	caminho       text        NOT NULL,
	nomearquivo   text        NULL,
	ordem         integer     NOT NULL DEFAULT 0,
	datacriacao   timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS ix_itemimagem_itemid ON public.itemimagem (itemid);

COMMENT ON TABLE  public.itemimagem         IS 'Imagens do item (arquivo no Storage, bucket item-imagens)';
COMMENT ON COLUMN public.itemimagem.caminho IS 'Caminho do arquivo no bucket item-imagens';

-- 2. RLS (tabela com empresaid, igual a kitimagem/produtoimagem) ------------------
ALTER TABLE public.itemimagem ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS empresa_ler    ON public.itemimagem;
DROP POLICY IF EXISTS empresa_gravar ON public.itemimagem;
CREATE POLICY empresa_ler ON public.itemimagem FOR SELECT TO authenticated
	USING (empresaid IS NULL OR public.app_pode_empresa(empresaid));
CREATE POLICY empresa_gravar ON public.itemimagem FOR ALL TO authenticated
	USING (public.app_pode_empresa(empresaid))
	WITH CHECK (public.app_pode_empresa(empresaid));

-- 3. Bucket do Storage (público para leitura) ------------------------------------
INSERT INTO storage.buckets (id, name, public)
VALUES ('item-imagens', 'item-imagens', true)
ON CONFLICT (id) DO UPDATE SET public = true;

-- Gravar/excluir arquivos: só usuário logado e só na pasta da própria empresa
-- (1ª pasta do caminho = 'empresa<id>'); o administrador geral pode todas.
DROP POLICY IF EXISTS item_imagens_ler     ON storage.objects;
DROP POLICY IF EXISTS item_imagens_incluir ON storage.objects;
DROP POLICY IF EXISTS item_imagens_alterar ON storage.objects;
DROP POLICY IF EXISTS item_imagens_excluir ON storage.objects;

CREATE POLICY item_imagens_ler ON storage.objects FOR SELECT
	USING (bucket_id = 'item-imagens');

CREATE POLICY item_imagens_incluir ON storage.objects FOR INSERT TO authenticated
	WITH CHECK (
		bucket_id = 'item-imagens'
		AND (public.app_is_super_admin() OR (storage.foldername(name))[1] = 'empresa' || public.app_empresa_id()::text)
	);

CREATE POLICY item_imagens_alterar ON storage.objects FOR UPDATE TO authenticated
	USING (
		bucket_id = 'item-imagens'
		AND (public.app_is_super_admin() OR (storage.foldername(name))[1] = 'empresa' || public.app_empresa_id()::text)
	);

CREATE POLICY item_imagens_excluir ON storage.objects FOR DELETE TO authenticated
	USING (
		bucket_id = 'item-imagens'
		AND (public.app_is_super_admin() OR (storage.foldername(name))[1] = 'empresa' || public.app_empresa_id()::text)
	);

-- Conferência (rodar à parte):
-- SELECT id, public FROM storage.buckets WHERE id = 'item-imagens';
-- SELECT count(*) FROM public.itemimagem;
