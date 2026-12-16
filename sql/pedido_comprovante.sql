-- =============================================================================
-- Pedido: comprovantes de pagamento (2026-12-15)
-- -----------------------------------------------------------------------------
-- O arquivo (imagem ou PDF) fica no Supabase Storage, no bucket PRIVADO
-- `pedido-comprovantes`, pasta empresa<id>/pedido<id>/... A tabela guarda o
-- caminho e o nome original. Diferente das imagens do catálogo, o comprovante
-- tem dados do cliente: só usuário logado da própria empresa consegue abrir.
--
-- Pode rodar mais de uma vez. Rodar no SQL Editor do Supabase.
-- =============================================================================

-- 1. Tabela ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.pedidocomprovante
(
	pedidocomprovanteid bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	empresaid           bigint      NOT NULL REFERENCES public.empresa (empresaid),
	pedidoid            bigint      NOT NULL REFERENCES public.pedido (pedidoid) ON DELETE CASCADE,
	caminho             text        NOT NULL,
	nomearquivo         text        NULL,
	datacriacao         timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS ix_pedidocomprovante_pedidoid ON public.pedidocomprovante (pedidoid);

COMMENT ON TABLE  public.pedidocomprovante             IS 'Comprovantes de pagamento do pedido (arquivo no Storage, bucket privado pedido-comprovantes)';
COMMENT ON COLUMN public.pedidocomprovante.caminho     IS 'Caminho do arquivo no bucket pedido-comprovantes';
COMMENT ON COLUMN public.pedidocomprovante.nomearquivo IS 'Nome original do arquivo carregado';

-- 2. RLS ------------------------------------------------------------------------
ALTER TABLE public.pedidocomprovante ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS empresa_ler    ON public.pedidocomprovante;
DROP POLICY IF EXISTS empresa_gravar ON public.pedidocomprovante;
CREATE POLICY empresa_ler ON public.pedidocomprovante FOR SELECT TO authenticated
	USING (public.app_pode_empresa(empresaid));
CREATE POLICY empresa_gravar ON public.pedidocomprovante FOR ALL TO authenticated
	USING (public.app_pode_empresa(empresaid))
	WITH CHECK (public.app_pode_empresa(empresaid));

-- 3. Bucket do Storage (privado; até 10 MB; imagem ou PDF) ------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('pedido-comprovantes', 'pedido-comprovantes', false, 10485760,
	ARRAY['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
ON CONFLICT (id) DO UPDATE SET
	public = false,
	file_size_limit = EXCLUDED.file_size_limit,
	allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Ler/gravar/excluir arquivos: só usuário logado e só na pasta da própria
-- empresa (1ª pasta do caminho = 'empresa<id>'); o administrador geral, todas.
DROP POLICY IF EXISTS pedido_comprovantes_ler     ON storage.objects;
DROP POLICY IF EXISTS pedido_comprovantes_incluir ON storage.objects;
DROP POLICY IF EXISTS pedido_comprovantes_excluir ON storage.objects;

CREATE POLICY pedido_comprovantes_ler ON storage.objects FOR SELECT TO authenticated
	USING (
		bucket_id = 'pedido-comprovantes'
		AND (public.app_is_super_admin() OR (storage.foldername(name))[1] = 'empresa' || public.app_empresa_id()::text)
	);

CREATE POLICY pedido_comprovantes_incluir ON storage.objects FOR INSERT TO authenticated
	WITH CHECK (
		bucket_id = 'pedido-comprovantes'
		AND (public.app_is_super_admin() OR (storage.foldername(name))[1] = 'empresa' || public.app_empresa_id()::text)
	);

CREATE POLICY pedido_comprovantes_excluir ON storage.objects FOR DELETE TO authenticated
	USING (
		bucket_id = 'pedido-comprovantes'
		AND (public.app_is_super_admin() OR (storage.foldername(name))[1] = 'empresa' || public.app_empresa_id()::text)
	);

-- 4. Recarrega o schema da API (para o app enxergar a tabela na hora) -------------
NOTIFY pgrst, 'reload schema';

-- Conferência: deve voltar uma linha com public = false.
SELECT id, public, file_size_limit FROM storage.buckets WHERE id = 'pedido-comprovantes';
