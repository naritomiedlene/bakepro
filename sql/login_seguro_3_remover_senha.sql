-- Login seguro — fase 3: apaga a coluna usuario.senha (2026-12-10).
--
-- Rode depois da fase 2 e de conferir login, troca de senha, cadastro de
-- usuário e autorização de pedido. A senha fica só no Supabase Auth.
-- (O diagnóstico de 2026-12-10 não achou função do banco usando `senha`.)

ALTER TABLE public.usuario DROP COLUMN IF EXISTS senha;
