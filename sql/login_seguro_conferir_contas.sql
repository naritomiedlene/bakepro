-- Login seguro — conferência das contas criadas na fase 1 (só lê).
-- Não mostra nenhuma senha: só se o hash bate com a senha antiga da tabela.

SELECT
	u.usuarioid,
	u.email,
	length(u.senha) AS tam_senha,
	u.senha ~ '(^\s|\s$)' AS senha_tem_espaco_nas_pontas,
	a.encrypted_password = extensions.crypt(u.senha, a.encrypted_password) AS hash_confere,
	left(a.encrypted_password, 4) AS tipo_hash,
	a.email_confirmed_at IS NOT NULL AS email_confirmado,
	a.aud,
	a.role,
	a.is_sso_user,
	a.deleted_at,
	a.banned_until,
	(SELECT count(*) FROM auth.identities i WHERE i.user_id = a.id) AS identidades,
	a.last_sign_in_at
FROM usuario u
JOIN auth.users a ON a.id = u.authid
ORDER BY u.usuarioid;
