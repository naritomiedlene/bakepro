-- Login seguro — correção da fase 1 (2026-12-10).
--
-- Contas do Supabase Auth que já existiam antes da fase 1 (criadas pelo
-- Dreamflow) ficaram com a senha antiga delas. Este script grava nelas a
-- senha atual do cadastro (usuario.senha), criptografada.
-- Só mexe em quem está diferente; pode rodar de novo.

UPDATE auth.users a
SET encrypted_password = extensions.crypt(u.senha, extensions.gen_salt('bf')),
    updated_at = now()
FROM usuario u
WHERE u.authid = a.id
  AND coalesce(u.senha, '') <> ''
  AND a.encrypted_password IS DISTINCT FROM extensions.crypt(u.senha, a.encrypted_password);

-- Conferência: hash_confere deve vir true para todos.
SELECT u.usuarioid, u.email,
       a.encrypted_password = extensions.crypt(u.senha, a.encrypted_password) AS hash_confere
FROM usuario u
JOIN auth.users a ON a.id = u.authid
ORDER BY u.usuarioid;
