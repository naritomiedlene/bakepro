import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:bakepro/components/filtro_empresa.dart';
import 'package:bakepro/pages/acesso/funcao_menu_page.dart';
import 'package:bakepro/pages/ajuda/central_ajuda_page.dart';
import 'package:bakepro/pages/acesso/menu_funcoes_page.dart';
import 'package:bakepro/pages/acesso/perfil_list_page.dart';
import 'package:bakepro/pages/acesso/perfil_page.dart';
import 'package:bakepro/services/acesso/funcoes_app.dart';
import 'package:bakepro/pages/home_page.dart';
import 'package:bakepro/pages/auth/login_page.dart';
import 'package:bakepro/pages/auth/force_password_change_page.dart';
import 'package:bakepro/pages/shell/app_shell.dart';
import 'package:bakepro/pages/placeholder/placeholder_page.dart';
import 'package:bakepro/pages/relatorios/composicao_kits_page.dart';
import 'package:bakepro/pages/relatorios/custo_preco_produto_page.dart';
import 'package:bakepro/pages/relatorios/estoque_lotes_page.dart';
import 'package:bakepro/pages/relatorios/vendas_periodo_page.dart';
import 'package:bakepro/pages/cadastros/cadastro_router_page.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/configuracoes_page.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_list_page.dart';
import 'package:bakepro/pages/cadastros/produto/produto_cascade_page.dart';
import 'package:bakepro/pages/cadastros/kit/kit_cascade_page.dart';
import 'package:bakepro/pages/cadastros/cliente/cliente_cascade_page.dart';
import 'package:bakepro/pages/compras/compras_router_page.dart';
import 'package:bakepro/pages/encomendas/encomenda_list_page.dart';
import 'package:bakepro/pages/estoque/estoque_page.dart';
import 'package:bakepro/pages/estoque/producao_page.dart';
import 'package:bakepro/pages/encomendas/encomenda_page.dart';
import 'package:bakepro/pages/pedidos/pedido_list_page.dart';
import 'package:bakepro/pages/pedidos/pedido_page.dart';
import 'package:bakepro/pages/compras/compra/compra_cascade_page.dart';
import 'package:bakepro/pages/compras/compra/compra_nota_foto.dart';
import 'package:bakepro/pages/listas/itens/item_edit_page.dart';
import 'package:bakepro/pages/listas/itens/itens_table_page.dart';
import 'package:bakepro/pages/listas/precificacao/precificacao_produtos_page.dart';
import 'package:bakepro/pages/listas/precificacao/preco_venda_produto_page.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/route_observer.dart';

/// GoRouter configuration for app navigation
///
/// This uses go_router for declarative routing, which provides:
/// - Type-safe navigation
/// - Deep linking support (web URLs, app links)
/// - Easy route parameters
/// - Navigation guards and redirects
///
/// To add a new route:
/// 1. Add a route constant to AppRoutes below
/// 2. Add a GoRoute to the routes list
/// 3. Navigate using context.go() or context.push()
/// 4. Use context.pop() to go back.
class AppRouter {
  static GoRouter router(AppSessionController session) => GoRouter(
    initialLocation: AppRoutes.home,
    refreshListenable: session,
    observers: [appRouteObserver],
    redirect: (context, state) {
      final loc = state.matchedLocation;
      final loggingIn = loc == AppRoutes.login;
      final forcing = loc == AppRoutes.forcePasswordChange;

      if (!session.isInitialized) return AppRoutes.login;
      if (!session.isSignedIn) return loggingIn ? null : AppRoutes.login;
      if (session.mustChangePassword) {
        return forcing ? null : AppRoutes.forcePasswordChange;
      }
      if (loggingIn || forcing) return AppRoutes.home;
      // Perfil de acesso: endereço de função não liberada (link direto, histórico).
      final chaves = FuncoesApp.chavesDaRota(state.uri.path);
      if (chaves != null && !chaves.any(session.podeAcessar)) return AppRoutes.semAcesso;
      return null;
    },
    routes: [
      GoRoute(
        path: AppRoutes.login,
        name: 'login',
        pageBuilder: (context, state) => const NoTransitionPage(child: LoginPage()),
      ),
      GoRoute(
        path: AppRoutes.forcePasswordChange,
        name: 'forcePasswordChange',
        pageBuilder: (context, state) => const NoTransitionPage(child: ForcePasswordChangePage()),
      ),
      ShellRoute(
        builder: (context, state, child) => AppShell(child: child),
        routes: [
          GoRoute(
            path: AppRoutes.home,
            name: 'home',
            pageBuilder: (context, state) => const NoTransitionPage(child: HomePage()),
          ),
          GoRoute(
            path: AppRoutes.semAcesso,
            name: 'semAcesso',
            pageBuilder: (context, state) => const NoTransitionPage(child: SemAcessoPage()),
          ),
          // Livre para todos: a tela só mostra a ajuda do que o perfil libera.
          GoRoute(
            path: AppRoutes.ajuda,
            name: 'ajuda',
            pageBuilder: (context, state) => const NoTransitionPage(child: CentralAjudaPage()),
          ),
          // Submenu: funções do menu (Controle de Acesso, Operacional).
          GoRoute(
            path: '/menu/:chave',
            name: 'menuFuncoes',
            pageBuilder: (context, state) {
              final chave = state.pathParameters['chave'] ?? '';
              return NoTransitionPage(child: MenuFuncoesPage(key: ValueKey('menu-$chave'), chave: chave));
            },
          ),
          GoRoute(
            path: AppRoutes.cadastros,
            name: 'cadastros',
            pageBuilder: (context, state) => const NoTransitionPage(child: CadastroRouterPage()),
            routes: [
              GoRoute(
                path: 'receita/:id/ingredientes',
                name: 'receitaIngredientes',
                pageBuilder: (context, state) {
                  final raw = state.pathParameters['id'] ?? '';
                  final receitaId = int.tryParse(raw);
                  final def = Cadastros.byKey('ingrediente');
                  if (def == null || receitaId == null) {
                    return const NoTransitionPage(child: CadastroRouterPage());
                  }
                  return NoTransitionPage(
                    child: GenericCadastroListPage(
                      definition: def,
                      extraFilters: {'receitaid': receitaId},
                      createForcedValues: {'receitaid': receitaId},
                      createHiddenColumns: {'receitaid'},
                    ),
                  );
                },
              ),
              GoRoute(
                path: 'receita/:id/materiais',
                name: 'receitaMateriais',
                pageBuilder: (context, state) {
                  final raw = state.pathParameters['id'] ?? '';
                  final receitaId = int.tryParse(raw);
                  final def = Cadastros.byKey('material');
                  if (def == null || receitaId == null) {
                    return const NoTransitionPage(child: CadastroRouterPage());
                  }
                  return NoTransitionPage(
                    child: GenericCadastroListPage(
                      definition: def,
                      extraFilters: {'receitaid': receitaId},
                      createForcedValues: {'receitaid': receitaId},
                      createHiddenColumns: {'receitaid'},
                    ),
                  );
                },
              ),
              GoRoute(
                path: 'produto/:id',
                name: 'produtoCascade',
                pageBuilder: (context, state) {
                  final raw = state.pathParameters['id'] ?? '';
                  final id = int.tryParse(raw);
                  return NoTransitionPage(child: ProdutoCascadePage(produtoId: id));
                },
              ),
              GoRoute(
                path: 'kit/:id',
                name: 'kitCascade',
                pageBuilder: (context, state) {
                  final raw = state.pathParameters['id'] ?? '';
                  final id = int.tryParse(raw);
                  return NoTransitionPage(child: KitCascadePage(kitId: id));
                },
              ),
              // Perfil de acesso ("novo" = inclusão).
              GoRoute(
                path: 'perfil',
                name: 'perfil',
                pageBuilder: (context, state) => const NoTransitionPage(child: FiltroEmpresa(child: PerfilListPage())),
              ),
              GoRoute(
                path: 'perfil/:id',
                name: 'perfilEdit',
                pageBuilder: (context, state) {
                  final raw = state.pathParameters['id'] ?? '';
                  return NoTransitionPage(child: PerfilPage(key: ValueKey('perfil-$raw'), perfilId: int.tryParse(raw)));
                },
              ),
              // Funções de cada perfil: escolhe o perfil e marca.
              GoRoute(
                path: 'perfilfuncao',
                name: 'perfilFuncao',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: FiltroEmpresa(child: PerfilListPage(key: ValueKey('perfilfuncao'), funcoes: true))),
              ),
              GoRoute(
                path: 'perfilfuncao/:id',
                name: 'perfilFuncaoEdit',
                pageBuilder: (context, state) {
                  final raw = state.pathParameters['id'] ?? '';
                  return NoTransitionPage(child: PerfilPage(key: ValueKey('perfilfuncao-$raw'), perfilId: int.tryParse(raw), funcoes: true));
                },
              ),
              GoRoute(
                path: 'funcao',
                name: 'funcao',
                pageBuilder: (context, state) => const NoTransitionPage(child: FuncaoMenuPage()),
              ),
              // Cliente (dados + endereços). "novo" = inclusão.
              GoRoute(
                path: 'cliente/:id',
                name: 'clienteCascade',
                pageBuilder: (context, state) {
                  final raw = state.pathParameters['id'] ?? '';
                  final extra = state.extra;
                  final nome = extra is Map ? extra['nome']?.toString() : null;
                  return NoTransitionPage(
                    child: ClienteCascadePage(key: ValueKey('cliente-$raw'), clienteId: int.tryParse(raw), nomeInicial: nome),
                  );
                },
              ),
              GoRoute(
                path: ':entity',
                name: 'cadastroEntity',
                pageBuilder: (context, state) {
                  final entity = state.pathParameters['entity'] ?? '';
                  return NoTransitionPage(child: CadastroRouterPage(entity: entity));
                },
              ),
              GoRoute(
                path: ':entity/form',
                name: 'cadastroEntityForm',
                pageBuilder: (context, state) {
                  final entity = state.pathParameters['entity'] ?? '';
                  return NoTransitionPage(child: CadastroRouterPage(entity: entity, openForm: true));
                },
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.cadastrosOperacional,
            name: 'cadastrosOperacional',
            pageBuilder: (context, state) => const NoTransitionPage(child: MenuFuncoesPage(chave: 'cadastros')),
            routes: [
              // Important: keep operational cadastros under this route so the
              // system back button returns to the operational index instead of
              // falling back to /cadastros (básico).
              GoRoute(
                path: 'configuracoes',
                name: 'configuracoes',
                pageBuilder: (context, state) => const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: ConfiguracoesPage())),
              ),
              GoRoute(
                path: ':entity',
                name: 'cadastrosOperacionalEntity',
                pageBuilder: (context, state) {
                  final entity = state.pathParameters['entity'] ?? '';
                  return NoTransitionPage(child: CadastroRouterPage(entity: entity));
                },
              ),
              GoRoute(
                path: ':entity/form',
                name: 'cadastrosOperacionalEntityForm',
                pageBuilder: (context, state) {
                  final entity = state.pathParameters['entity'] ?? '';
                  return NoTransitionPage(child: CadastroRouterPage(entity: entity, openForm: true));
                },
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.compras,
            name: 'compras',
            pageBuilder: (context, state) => const NoTransitionPage(child: FiltroEmpresa(child: ComprasRouterPage())),
            routes: [
              GoRoute(
                path: 'compra/:id',
                name: 'compraCascade',
                pageBuilder: (context, state) {
                  final raw = state.pathParameters['id'] ?? '';
                  final id = int.tryParse(raw);
                  final extra = state.extra;
                  return NoTransitionPage(
                    child: CompraCascadePage(
                      compraId: id,
                      itensNota: extra is CompraNotaLida ? extra.itens : null,
                      urlSefaz: extra is CompraNotaLida ? extra.urlSefaz : null,
                      origemNota: extra is CompraNotaLida ? extra.origem : null,
                    ),
                  );
                },
              ),
              GoRoute(
                path: ':entity',
                name: 'comprasEntity',
                pageBuilder: (context, state) {
                  final entity = state.pathParameters['entity'] ?? '';
                  return NoTransitionPage(child: FiltroEmpresa(child: ComprasRouterPage(entity: entity)));
                },
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.producao,
            name: 'producao',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: FiltroEmpresa(permiteTodas: false, child: ProducaoPage()),
            ),
          ),
          GoRoute(
            path: AppRoutes.estoqueProducao,
            name: 'estoqueProducao',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: FiltroEmpresa(permiteTodas: false, child: EstoquePage(key: ValueKey('estoque-producao'), produtos: false)),
            ),
          ),
          GoRoute(
            path: AppRoutes.estoqueProdutos,
            name: 'estoqueProdutos',
            pageBuilder: (context, state) => const NoTransitionPage(
              child: FiltroEmpresa(permiteTodas: false, child: EstoquePage(key: ValueKey('estoque-produtos'), produtos: true)),
            ),
          ),
          GoRoute(
            path: AppRoutes.pedidos,
            name: 'pedidos',
            pageBuilder: (context, state) => const NoTransitionPage(child: FiltroEmpresa(child: PedidoListPage())),
            routes: [
              // Pedido (novo ou edição). "novo" = inclusão.
              GoRoute(
                path: ':id',
                name: 'pedido',
                pageBuilder: (context, state) {
                  final raw = state.pathParameters['id'] ?? '';
                  return NoTransitionPage(child: PedidoPage(key: ValueKey('pedido-$raw'), pedidoId: int.tryParse(raw)));
                },
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.encomendas,
            name: 'encomendas',
            pageBuilder: (context, state) => const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: EncomendaListPage())),
            routes: [
              // "novo" = inclusão.
              GoRoute(
                path: ':id',
                name: 'encomenda',
                pageBuilder: (context, state) {
                  final raw = state.pathParameters['id'] ?? '';
                  return NoTransitionPage(
                    child: EncomendaPage(key: ValueKey('encomenda-$raw'), pedidoId: int.tryParse(raw), dataInicial: state.extra is DateTime ? state.extra as DateTime : null),
                  );
                },
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.pcp,
            name: 'pcp',
            pageBuilder: (context, state) => const NoTransitionPage(child: PlaceholderPage(title: 'PCP')),
          ),
          GoRoute(
            path: AppRoutes.vendas,
            name: 'vendas',
            pageBuilder: (context, state) => const NoTransitionPage(child: PlaceholderPage(title: 'Vendas')),
          ),
          GoRoute(
            path: AppRoutes.relatorios,
            name: 'relatorios',
            pageBuilder: (context, state) => const NoTransitionPage(child: MenuFuncoesPage(chave: 'relatorios')),
            routes: [
              GoRoute(
                path: 'composicao-kits',
                name: 'relatorio_composicao_kits',
                pageBuilder: (context, state) => const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: ComposicaoKitsPage())),
              ),
              GoRoute(
                path: 'faturamento',
                name: 'relatorio_faturamento',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: VendasPeriodoPage(key: ValueKey('faturamento'), relatorio: VendasRelatorio.faturamento))),
              ),
              GoRoute(
                path: 'faturamento-lucro',
                name: 'relatorio_faturamento_lucro',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: VendasPeriodoPage(key: ValueKey('lucro'), relatorio: VendasRelatorio.lucro))),
              ),
              GoRoute(
                path: 'variacao-frete',
                name: 'relatorio_variacao_frete',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: VendasPeriodoPage(key: ValueKey('frete'), relatorio: VendasRelatorio.frete))),
              ),
              GoRoute(
                path: 'custo-preco-produtos',
                name: 'relatorio_custo_preco_produtos',
                pageBuilder: (context, state) => const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: CustoPrecoProdutoPage())),
              ),
              GoRoute(
                path: 'doces-vendidos',
                name: 'relatorio_doces_vendidos',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: VendasPeriodoPage(key: ValueKey('doces'), relatorio: VendasRelatorio.doces))),
              ),
              GoRoute(
                path: 'estoque-produtos',
                name: 'relatorio_estoque_produtos',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: EstoqueLotesPage(key: ValueKey('produtos'), produtos: true))),
              ),
              GoRoute(
                path: 'estoque-producao',
                name: 'relatorio_estoque_producao',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: EstoqueLotesPage(key: ValueKey('producao'), produtos: false))),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.listas,
            name: 'listas',
            pageBuilder: (context, state) => const NoTransitionPage(child: MenuFuncoesPage(chave: 'operacional')),
            routes: [
              GoRoute(
                path: 'itens',
                name: 'listas_itens',
                pageBuilder: (context, state) => const NoTransitionPage(child: FiltroEmpresa(child: ItensTablePage())),
                routes: [
                  GoRoute(
                    path: ':id',
                    name: 'listas_itens_edit',
                    pageBuilder: (context, state) {
                      final raw = state.pathParameters['id'];
                      final id = int.tryParse(raw ?? '');
                      if (id == null) {
                        return const NoTransitionPage(child: PlaceholderPage(title: 'Item inválido'));
                      }
                      return NoTransitionPage(child: ItemEditPage(itemId: id, initialRow: state.extra as Map<String, dynamic>?));
                    },
                  ),
                ],
              ),
              GoRoute(
                path: 'precificacao-produtos',
                name: 'listas_precificacao_produtos',
                pageBuilder: (context, state) => const NoTransitionPage(child: FiltroEmpresa(permiteTodas: false, child: PrecificacaoProdutosPage())),
                routes: [
                  GoRoute(
                    path: ':id/preco-venda',
                    name: 'listas_precificacao_preco_venda',
                    pageBuilder: (context, state) {
                      final raw = state.pathParameters['id'] ?? '';
                      final id = int.tryParse(raw);
                      final extra = state.extra;
                      if (id == null || extra is! Map) {
                        return const NoTransitionPage(child: PlaceholderPage(title: 'Produto inválido'));
                      }

                      double? readDouble(String key) {
                        final v = extra[key];
                        if (v == null) return null;
                        if (v is num) return v.toDouble();
                        if (v is String) return double.tryParse(v);
                        return null;
                      }

                      return NoTransitionPage(
                        child: PrecoVendaProdutoPage(
                          produtoId: id,
                          nome: (extra['nome'] ?? '').toString(),
                          percentualLucro: readDouble('percentualLucro') ?? 0.0,
                          custoProdUn: readDouble('custoProdUn') ?? 0.0,
                          despesaFixaUn: readDouble('despesaFixaUn') ?? 0.0,
                          despesaVarUn: readDouble('despesaVarUn') ?? 0.0,
                          valorVendaInicial: readDouble('valorVendaInicial'),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
}

/// Route path constants
/// Use these instead of hard-coding route strings
class AppRoutes {
  static const String home = '/';
  static const String login = '/login';
  static const String forcePasswordChange = '/force-password-change';

  static const String semAcesso = '/sem-acesso';
  static const String ajuda = '/ajuda';

  static const String cadastros = '/cadastros';
  static const String cadastrosOperacional = '/cadastros-operacional';
  static const String compras = '/compras';
  static const String producao = '/producao';
  static const String estoqueProducao = '/estoque-producao';
  static const String estoqueProdutos = '/estoque-produtos';
  static const String pedidos = '/pedidos';
  static const String encomendas = '/encomendas';
  static const String pcp = '/pcp';
  static const String vendas = '/vendas';
  static const String relatorios = '/relatorios';
  static const String relatorioComposicaoKits = '/relatorios/composicao-kits';
  static const String relatorioFaturamento = '/relatorios/faturamento';
  static const String relatorioDocesVendidos = '/relatorios/doces-vendidos';
  static const String relatorioFaturamentoLucro = '/relatorios/faturamento-lucro';
  static const String relatorioVariacaoFrete = '/relatorios/variacao-frete';
  static const String relatorioCustoPrecoProdutos = '/relatorios/custo-preco-produtos';
  static const String listas = '/listas';
  static const String listasItens = '/listas/itens';
  static const String listasPrecificacaoProdutos = '/listas/precificacao-produtos';
  static String listasItemEdit(int itemId) => '/listas/itens/$itemId';

  // Kept for backwards-compatibility with existing (currently unused) pages.
  static const String recipeDetail = '/recipes/:id';
  static String recipeDetails(int id) => '/recipes/$id';
}
