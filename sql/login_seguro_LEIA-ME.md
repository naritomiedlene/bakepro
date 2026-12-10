# Login seguro — roteiro

Troca o login caseiro (senha em texto na tabela `usuario`, conferida no
navegador) pelo **Supabase Auth** (senha criptografada, sessão com token) e
liga as **regras de acesso (RLS)**: sem login ninguém lê nada, e cada usuário
só vê a própria empresa (o tipo A vê todas).

Faça na ordem. Até a fase 2, o app antigo continua funcionando.

## Fase 1 — contas e funções (SQL Editor)

1. Rode `sql/login_seguro_diagnostico.sql` e me mande o resultado (Export >
   Copy as CSV). Com ele eu escrevo as regras de acesso da fase 2.
2. Rode `sql/login_seguro_1_contas.sql`. A última consulta lista os usuários:
   todos devem ter `authid` e `email_auth` preenchidos.

## Fase 1b — painel do Supabase

1. **Edge Functions > Deploy a new function > Via Editor**, nome
   `usuarios-admin`, cole `supabase/functions/usuarios-admin/index.ts`, Deploy.
2. Republique `lalamove` e `uber-direct` com o código novo (agora exigem
   usuário logado e só mexem em pedidos da empresa dele).
3. **Authentication > Sign In / Providers > Email**: desligue
   **Allow new users to sign up** (os usuários são criados só pelo
   administrador, pela função). Deixe o provedor Email ligado.

## Teste

Entre no app com e-mail e senha de sempre. Confira: cadastrar usuário,
alterar a senha de um usuário, autorizar cancelamento de pedido Delivery com
a senha do administrador.

## Fase 2 — regras de acesso (RLS)

Rode `sql/login_seguro_2_rls.sql`. Liga o RLS em todas as tabelas, apaga as
senhas em texto e marca todos para trocar a senha no próximo login (as
senhas atuais ficaram expostas). A última consulta deve vir **vazia** (sem
tabela sem RLS).

Atenção: tabelas gerais (uf, unidade, tipo de item, delivery, adquirente,
parcela, status de encomenda) passam a ser alteradas só pelo administrador
geral (tipo A), porque valem para todas as empresas.

Teste de novo: entrar (vai pedir senha nova), navegar pelas telas, salvar
algo, e confirmar que um usuário de uma empresa não vê dados de outra.

## Fase 3 — apagar a coluna senha

`sql/login_seguro_3_remover_senha.sql`, depois de tudo conferido.
