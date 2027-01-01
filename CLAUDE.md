# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Visão geral

BakePro é um app Flutter (gerado originalmente no **Dreamflow**) de gestão para confeitarias/padarias: cadastros, receitas, custos, precificação, kits e compras. Backend é **Supabase** (Postgres via PostgREST). UI e domínio são em português (pt-BR) — nomes de tabelas, colunas, telas e comentários seguem esse padrão; mantenha-o.

O usuário conversa em português.

## Ambiente e comandos

- Flutter SDK em `C:\src\flutter` (stable, no PATH do usuário). Git em `C:\Program Files\Git\cmd`. Em shells abertos antes da instalação, prefixe o PATH: `$env:Path = "C:\src\flutter\bin;C:\Program Files\Git\cmd;" + $env:Path`.
- Plataforma de desenvolvimento: **web (Chrome)**. Não há Android SDK nem Visual Studio instalados.

```powershell
flutter pub get
flutter analyze                 # lint (flutter_lints); use para validar mudanças
flutter run -d chrome           # rodar o app (longo; execute em background)
flutter run -d chrome --dart-define=OPENAI_PROXY_API_KEY=... --dart-define=OPENAI_PROXY_ENDPOINT=...
```

Não existe pasta `test/` — não há testes automatizados. Valide com `flutter analyze` e rodando o app.

**Toda mudança visível na tela deve ser conferida no computador e no celular.** Rode o app em web-server (`.claude/launch.json`, config `bakepro-web-8085`) e confira na largura de desktop e em largura de celular (375×812; no painel do navegador, `resize_window` com `preset: "mobile"`, voltando depois para `"desktop"`). Procure título cortado, botões fora da tela, faixas amarelas/pretas de estouro (overflow) e textos cortados. O app usa 600px como limite de "tela estreita" (ex.: `_ListHeader`, cards abaixo do nome); siga esse padrão em telas novas. Não salve/exclua dados reais para testar sem pedir ao usuário.

## Arquitetura

**Inicialização** — `main.dart` inicializa o Supabase (`lib/supabase/supabase_config.dart`, URL e anon key fixos no código) e fornece um único `AppSessionController` (Provider/ChangeNotifier) para o app inteiro.

**Sessão / autenticação** — `lib/services/state/app_session_controller.dart`. Login pelo **Supabase Auth** (`signInWithPassword`); a linha de `usuario` é ligada à conta pela coluna `authid`. A senha **não fica na tabela** (só no Auth): troca de senha usa `auth.updateUser`; criar usuário/alterar e-mail ou senha de outro usuário passa pela Edge Function `usuarios-admin` (`SupabaseService.sincronizarLoginUsuario`); excluir a linha de `usuario` apaga a conta por gatilho. `usuario.dataprimeiroacesso == null` força troca de senha (marcada pela RPC `app_marcar_senha_trocada`). Perfis por `tipousuario`: `A` = administrador geral (`isSuperAdmin`, vê todas as empresas), `E` = admin da empresa (`isAdminEmpresa` cobre A e E). Roteiro da migração: `sql/login_seguro_LEIA-ME.md`.

**Controle de acesso por perfil** — `sql/controle_acesso.sql` cria `menu`, `funcao`, `perfil`, `perfilfuncao` e `usuario.perfilid`. `perfil.tipo`: `P` = plataforma (todas as empresas), `A` = admin da empresa, `U` = usuário; um gatilho deriva `usuario.tipousuario` do perfil (P→A, A→E, U→U), e é o `tipousuario` que vale no RLS. O menu lateral tem cinco itens fixos (`sql/menu_fixo.sql` e `sql/menu_estoque.sql`): Controle de Acesso, Cadastros, Operacional, Estoque e Relatórios; cada um abre um submenu (`MenuFuncoesPage`) montado de `session.menus`. Menu, `grupo` (subtítulo), nome, ordem e `exibirmenu` de cada função vêm da tabela `funcao` e mudam na tela "Funcionalidades e menus" (só perfil P, vale para todas as empresas); `nav.dart` manda para `/sem-acesso` a rota não liberada (`session.podeAcessar`). Essa trava por função é **só do app**: o banco protege por empresa e tipo, não por função. **Função nova** = entrada em `FuncoesApp` (`lib/services/acesso/funcoes_app.dart`) + rota + SQL inserindo em `funcao` (mesma `chave`) e em `perfilfuncao`. Sem os SQLs no banco, o app usa os menus de `FuncoesApp` e a regra antiga por tipo.

**Multiempresa** — quase toda tabela tem `empresaid`. O filtro por empresa é aplicado **no cliente** (lista genérica e lookups de FK), exceto com `session.todasEmpresas` (plataforma sem empresa escolhida no combo). Ao criar consultas novas, filtre por `session.empresaId` (empresa do combo ou a do usuário), nunca por `isSuperAdmin`, e envolva a tela em `FiltroEmpresa` (`lib/components/filtro_empresa.dart`) no `nav.dart`. O banco também aplica **RLS** (`sql/login_seguro_2_rls.sql`): funções `app_empresa_id()`, `app_pode_empresa()`, `app_is_admin()`, `app_is_super_admin()`. **Toda tabela nova precisa de RLS ligado e política** no mesmo SQL que a cria (com empresaid, filha pela tabela mãe, ou geral: leitura para logados e gravação só tipo A).

**Navegação** — `lib/nav.dart` (go_router). `redirect` depende do estado da sessão (`refreshListenable: session`). Todas as telas autenticadas ficam sob um `ShellRoute` com `AppShell` (menu lateral em `lib/pages/shell/app_shell.dart`). Use as constantes de `AppRoutes`. Seções ainda não implementadas apontam para `PlaceholderPage`.

**Cadastros genéricos (núcleo do app)** — `lib/pages/cadastros/cadastro_definitions.dart` declara cada entidade como `CadastroDefinition` (tabela, coluna id, colunas exibidas, campos, FKs, `scopedByEmpresa`, `visibleInMenu`). A partir disso:
- `GenericCadastroListPage` e `GenericCadastroFormSheet` montam lista e formulário de qualquer entidade. Esses arquivos são grandes e contêm muitas regras específicas por entidade (`if keyName == ...`) — procure lá antes de criar tela nova.
- `CadastroRouterPage` resolve `/cadastros/:entity`; "básico" e "operacional" são só grupos do menu Cadastros.
- `FkDeleteGuard` (`lib/services/fk_delete_guard.dart`) usa os metadados de FK das definições para bloquear exclusões referenciadas; filhos excluídos em cascata são listados em `_cascadeChildrenByKeyName`.
- `Cadastros.all` é um **getter** (não `const`/`static final`) de propósito, para o hot reload refletir mudanças de schema.

Para adicionar um cadastro simples: crie a `CadastroDefinition`, crie a função dela (ver Controle de acesso) e, se tiver FKs/filhos, revise `FkDeleteGuard`.

**Ajuda da tela (botão "?")** — `AjudaBotao(chave)` (`lib/components/ajuda_botao.dart`) abre o texto de `lib/ajuda/` (chave = `keyName` do cadastro ou `chave` da função/menu; sem texto, o botão não aparece). A **Central de Ajuda** (`/ajuda`, item fixo do menu lateral, sem função no banco) reúne os mesmos textos com busca e mostra só os das telas liberadas; ajuda de formulário interno precisa entrar em `AjudaTextos.internas` para aparecer nela. Todas as telas prontas do menu têm ajuda; **tela ou função nova entra com o texto dela**. **Mudou regra, campo ou nome de botão de uma tela? Atualize o texto dela junto.** Textos curtos, em linguagem de quem usa a confeitaria. O **manual do usuário em PDF** (`docs/manual/`) sai desses mesmos textos: `dart run tool/gerar_manual.dart` (tela nova precisa entrar em `_capitulos`; o programa avisa se faltar). As imagens das telas (`docs/manual/imagens/`) têm **dados fictícios**: `tool/manual/` compila o app ligado a um servidor de mentira, sem tocar no banco real, e fotografa cada rota. Mudou o visual de uma tela? Rode os dois comandos do alto de `tool/manual/gerar_imagens.dart` e gere o PDF de novo; tela nova entra em `_telas`, e tabela ou coluna nova que ela leia entra em `dados_exemplo.dart`.

**Telas "cascade"** — entidades mestre‑detalhe têm páginas próprias: `produto` (+ `produtoreceita`, `ingrediente`, `material`), `kit` (+ `kitproduto`, `kitembalagem`), `compra` (+ `compraitem`, com importação de itens). Receitas reutilizam a lista genérica filtrada por `receitaid`.

**Produto de revenda** — `produto.tipo` `F` = fabricado (custo das receitas), `R` = revenda (custo de 1 unidade de uso do item em `produto.itemid`; tipo de item 5). SQL: `sql/produto_revenda.sql`. Toda conta de custo de produto que lê `produtoreceita` precisa somar também `ProdutoRevenda.comoReceitas(ids)` (`lib/services/produto_revenda_service.dart`), que devolve o item no mesmo formato.

**Estoque** — desenho e etapas em `docs/estoque/README.md`; SQL em `sql/estoque.sql`; telas em `lib/pages/estoque/`, serviço em `lib/services/estoque_service.dart`. Item e produto usam as mesmas tabelas. O saldo fica no lote e **só muda por `estoquemov`**, dentro das funções do banco (`app_estoque_contar`, `app_estoque_perda`, `app_estoque_mover` etc.): nunca grave saldo direto pelo app. A exceção é `app_estoque_zerar` (Configurações > Zerar estoque; `sql/estoque_zerar.sql`): apaga lotes e histórico da empresa, com senha de administrador. A conservação do lote vem do `localestoque`. Mensagens do banco para o usuário usam o código `BK001`. **Produção** (`/producao`): `producao_service.dart` monta o plano (lotes, faltas, bases feitas junto) e as funções de `sql/estoque_producao.sql` gravam: `app_producao_registrar` (status R, sem mexer no estoque), `app_producao_editar` (só R; `sql/estoque_producao_editar.sql`), `app_producao_produzir` (R→F, baixa e cria lotes de uma vez), `app_producao_voltar` (F→R por estorno, só administrador) e `app_producao_cancelar` (só R). **Pedidos e encomendas**: `estoque_pedido_service.dart` e as funções de `sql/estoque_pedidos.sql`. Embalar (E→D) é sempre por `mostrarEmbalar` → `app_pedido_embalar`, que muda o status e baixa os lotes; um gatilho em `pedido` devolve tudo quando ele deixa de estar embalado; cancelar o que baixou é por `app_pedido_cancelar` (volta ou perda). A reserva é a consulta `estoquereserva`.

**Acesso a dados** — `SupabaseService` (em `supabase_config.dart`) oferece `select/selectSingle/insert/update/delete` com filtros por igualdade; para joins/consultas complexas o código usa `SupabaseConfig.client.from(...)` diretamente. Services em `lib/services/` concentram cálculos (custos de receita, totais de kit, despesas). Precificação (`lib/pages/listas/precificacao/`) combina custo de produção, `despesafixa`, `despesavariavel` e `empresasetup` (imposto).

**Números** — valores podem vir como texto em formato pt-BR; use `parsePtBrNumber` de `lib/utils/number_parsing.dart` em vez de `double.parse`.

**Tema** — `lib/theme.dart` (Material 3, claro/escuro, `AppSpacing`, `AppRadius`, Google Fonts). Use esses tokens em vez de valores soltos.

**OpenAI** — `lib/openai/openai_config.dart` chama um proxy configurado via `--dart-define`; sem esses valores o restante do app funciona normalmente.

## Observações

- O schema do banco não está versionado no repositório. Ao precisar de tabela/coluna nova, escreva o SQL para o usuário executar no painel do Supabase; não presuma colunas que não aparecem no código.
- Se o projeto também for editado no Dreamflow, sincronize via git (commit/push) antes de trocar de ferramenta para evitar conflitos.
