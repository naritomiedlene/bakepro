-- Login seguro — fase 1: contas no Supabase Auth e funções de apoio (2026-12-10).
--
-- Só ACRESCENTA coisas: o app atual continua funcionando depois deste script.
--
-- 1. Coluna usuario.authid (liga o usuário à conta do Supabase Auth).
-- 2. Cria uma conta no Supabase Auth para cada usuário, com a senha atual
--    (gravada criptografada com bcrypt pelo próprio Supabase).
-- 3. Funções usadas pelas regras de acesso (RLS) da fase 2 e pelo app:
--    empresa do usuário logado, se é administrador, conferência de senha de
--    administrador (cancelar/excluir pedido Delivery) e "senha já trocada".
-- 4. Ao excluir um usuário, a conta dele no Supabase Auth é apagada junto.
--
-- Pode rodar de novo sem problema: cria conta só para quem ainda não tem
-- (útil se alguém for cadastrado pelo app antigo antes da troca).
--
-- Rode tudo de uma vez no SQL Editor do Supabase.

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- 1. Ligação usuario -> auth.users ------------------------------------------

ALTER TABLE usuario ADD COLUMN IF NOT EXISTS authid uuid NULL
	REFERENCES auth.users (id) ON DELETE SET NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uk_usuario_authid ON usuario (authid);

COMMENT ON COLUMN usuario.authid IS
	'Conta do usuário no Supabase Auth (login). A senha fica só lá, criptografada.';

-- O app novo não grava mais a senha aqui (a coluna será apagada na fase 3).
ALTER TABLE usuario ALTER COLUMN senha DROP NOT NULL;

-- 2. Contas no Supabase Auth com a senha atual ------------------------------

DO $$
DECLARE
	r record;
	v_id uuid;
BEGIN
	FOR r IN
		SELECT usuarioid, lower(trim(email)) AS email, senha
		FROM usuario
		WHERE authid IS NULL AND coalesce(trim(email), '') <> ''
	LOOP
		SELECT id INTO v_id FROM auth.users WHERE lower(email) = r.email;

		IF v_id IS NULL THEN
			v_id := gen_random_uuid();

			INSERT INTO auth.users (
				instance_id, id, aud, role, email, encrypted_password,
				email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
				created_at, updated_at,
				confirmation_token, email_change, email_change_token_new, recovery_token
			) VALUES (
				'00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated',
				r.email, extensions.crypt(coalesce(r.senha, ''), extensions.gen_salt('bf')),
				now(), '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb,
				now(), now(),
				'', '', '', ''
			);

			INSERT INTO auth.identities (
				id, user_id, provider_id, identity_data, provider,
				last_sign_in_at, created_at, updated_at
			) VALUES (
				gen_random_uuid(), v_id, v_id::text,
				jsonb_build_object('sub', v_id::text, 'email', r.email, 'email_verified', true),
				'email', now(), now(), now()
			);
		ELSE
			-- Conta que já existia (ex.: criada pelo Dreamflow): passa a usar a
			-- senha atual do cadastro.
			UPDATE auth.users
			SET encrypted_password = extensions.crypt(coalesce(r.senha, ''), extensions.gen_salt('bf')),
			    email_confirmed_at = coalesce(email_confirmed_at, now()),
			    updated_at = now()
			WHERE id = v_id;
		END IF;

		UPDATE usuario SET authid = v_id WHERE usuarioid = r.usuarioid;
	END LOOP;
END $$;

-- 3. Funções de apoio -------------------------------------------------------
-- SECURITY DEFINER: leem `usuario` sem passar pelas regras de acesso (senão
-- a regra de `usuario` chamaria a si mesma). Usuário inativo = sem acesso.

CREATE OR REPLACE FUNCTION public.app_empresa_id()
RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
	SELECT u.empresaid::bigint
	FROM usuario u
	WHERE u.authid = auth.uid()
	  AND upper(trim(coalesce(u.status, 'A'))) = 'A'
	LIMIT 1
$$;

CREATE OR REPLACE FUNCTION public.app_tipo_usuario()
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
	SELECT upper(trim(u.tipousuario))
	FROM usuario u
	WHERE u.authid = auth.uid()
	  AND upper(trim(coalesce(u.status, 'A'))) = 'A'
	LIMIT 1
$$;

-- Administrador geral (vê todas as empresas).
CREATE OR REPLACE FUNCTION public.app_is_super_admin()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$ SELECT coalesce(public.app_tipo_usuario() = 'A', false) $$;

-- Administrador geral ou da empresa.
CREATE OR REPLACE FUNCTION public.app_is_admin()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$ SELECT coalesce(public.app_tipo_usuario() IN ('A', 'E'), false) $$;

-- Confere e-mail e senha de um administrador (tipo A, ou E da empresa
-- informada) para autorizar ação em pedido Delivery. Não loga ninguém.
-- Retorna {"ok": true, "nome": "..."} ou {"ok": false, "motivo": "senha" | "nao_admin"}.
CREATE OR REPLACE FUNCTION public.app_conferir_senha_admin(p_email text, p_senha text, p_empresaid bigint DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public
AS $$
DECLARE
	r record;
	v_nome text;
BEGIN
	IF auth.uid() IS NULL OR public.app_tipo_usuario() IS NULL THEN
		RAISE EXCEPTION 'Sem permissão.' USING ERRCODE = '42501';
	END IF;

	SELECT u.nome, u.sobrenome, u.email, u.empresaid, upper(trim(u.tipousuario)) AS tipo,
	       upper(trim(coalesce(u.status, 'A'))) AS status, a.encrypted_password AS hash
	INTO r
	FROM usuario u
	JOIN auth.users a ON a.id = u.authid
	WHERE lower(u.email) = lower(trim(p_email))
	LIMIT 1;

	IF NOT FOUND OR coalesce(p_senha, '') = ''
	   OR r.hash IS NULL OR r.hash <> extensions.crypt(p_senha, r.hash) THEN
		RETURN jsonb_build_object('ok', false, 'motivo', 'senha');
	END IF;

	IF r.status <> 'A' OR NOT (r.tipo = 'A' OR (r.tipo = 'E' AND (p_empresaid IS NULL OR r.empresaid = p_empresaid))) THEN
		RETURN jsonb_build_object('ok', false, 'motivo', 'nao_admin');
	END IF;

	v_nome := trim(coalesce(r.nome, '') || ' ' || coalesce(r.sobrenome, ''));
	RETURN jsonb_build_object('ok', true, 'nome', CASE WHEN v_nome = '' THEN r.email ELSE v_nome END);
END $$;

-- Marca a troca de senha do primeiro acesso (o próprio usuário logado).
-- dataprimeiroacesso é timestamp sem fuso: grava a hora de Brasília.
CREATE OR REPLACE FUNCTION public.app_marcar_senha_trocada()
RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = public
AS $$
	UPDATE usuario
	SET dataprimeiroacesso = (now() AT TIME ZONE 'America/Sao_Paulo')
	WHERE authid = auth.uid()
$$;

REVOKE ALL ON FUNCTION public.app_empresa_id() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.app_tipo_usuario() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.app_is_super_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.app_is_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.app_conferir_senha_admin(text, text, bigint) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.app_marcar_senha_trocada() FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.app_empresa_id() TO authenticated;
GRANT EXECUTE ON FUNCTION public.app_tipo_usuario() TO authenticated;
GRANT EXECUTE ON FUNCTION public.app_is_super_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.app_is_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.app_conferir_senha_admin(text, text, bigint) TO authenticated;
GRANT EXECUTE ON FUNCTION public.app_marcar_senha_trocada() TO authenticated;

-- 4. Excluir usuário apaga a conta de login dele ----------------------------

CREATE OR REPLACE FUNCTION public.usuario_apagar_conta_auth()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
	IF OLD.authid IS NOT NULL THEN
		DELETE FROM auth.users WHERE id = OLD.authid;
	END IF;
	RETURN OLD;
END $$;

REVOKE ALL ON FUNCTION public.usuario_apagar_conta_auth() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_usuario_apagar_conta_auth ON usuario;
CREATE TRIGGER trg_usuario_apagar_conta_auth
	AFTER DELETE ON usuario
	FOR EACH ROW EXECUTE FUNCTION public.usuario_apagar_conta_auth();

-- Conferência: todo usuário deve ter authid preenchido.
SELECT u.usuarioid, u.email, u.authid, a.email AS email_auth
FROM usuario u
LEFT JOIN auth.users a ON a.id = u.authid
ORDER BY u.usuarioid;
