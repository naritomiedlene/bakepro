-- =============================================================================
-- Compras 13: só o administrador reabre uma compra concluída
-- -----------------------------------------------------------------------------
-- Compra "Processado" (P) voltando para "Em elaboração" (E): só administrador
-- (tipo A ou E, app_is_admin()). A tela já esconde o botão; este gatilho
-- garante o mesmo no banco. Reativar compra excluída (X → E) e as demais
-- mudanças continuam liberadas.
-- Pode rodar mais de uma vez. Rodar no SQL Editor do Supabase.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.app_compra_reabrir_so_admin()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
	IF OLD.status = 'P' AND NEW.status = 'E' AND NOT public.app_is_admin() THEN
		RAISE EXCEPTION 'Só o administrador da empresa pode reabrir uma compra concluída.'
			USING ERRCODE = '42501';
	END IF;
	RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_compra_reabrir_so_admin ON public.compra;
CREATE TRIGGER trg_compra_reabrir_so_admin
	BEFORE UPDATE OF status ON public.compra
	FOR EACH ROW EXECUTE FUNCTION public.app_compra_reabrir_so_admin();
