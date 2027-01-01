import 'package:flutter/material.dart';

/// Quem pode usar a função, além de ela estar marcada no perfil. Acompanha as
/// regras do banco (RLS), que recusam a gravação para os demais.
enum NivelFuncao { todos, admin, plataforma }

/// Tela do app ligada a uma linha de `funcao` pela [chave]. Nome, menu e ordem
/// vêm do banco; os daqui só valem enquanto as tabelas não existem.
class FuncaoApp {
  const FuncaoApp(this.chave, this.nome, this.rota, this.icone, {this.subtitulo, this.grupo, this.nivel = NivelFuncao.todos});

  final String chave;
  final String nome;
  final String rota;
  final IconData icone;
  final String? subtitulo;

  /// Subtítulo que agrupa funções dentro do menu.
  final String? grupo;
  final NivelFuncao nivel;
}

/// Menu do app ligado a uma linha de `menu` pela [chave]. Os quatro são fixos; o
/// menu de cada função muda na tela "Funcionalidades e menus".
class MenuApp {
  const MenuApp(this.chave, this.nome, this.icone, this.funcoes, {required this.rota});

  final String chave;
  final String nome;
  final IconData icone;

  /// Tela com a lista de funções (submenu).
  final String rota;
  final List<FuncaoApp> funcoes;
}

/// Funções que o app sabe abrir. Função nova: inclua aqui e em `funcao`
/// (e `perfilfuncao`) no banco, com a mesma chave.
class FuncoesApp {
  static const _basico = '/cadastros';
  static const _operacional = '/cadastros-operacional';
  static const _grupoBasico = 'Cadastros básicos';
  static const _grupoOperacional = 'Cadastros operacionais';

  static const List<MenuApp> menus = [
    MenuApp('controle_acesso', 'Controle de Acesso', Icons.admin_panel_settings_outlined, rota: '/menu/controle_acesso', [
      FuncaoApp('perfil', 'Perfil de acesso', '$_basico/perfil', Icons.admin_panel_settings_rounded, nivel: NivelFuncao.admin,
          subtitulo: 'Cadastro dos perfis: nome, tipo e situação'),
      FuncaoApp('perfilfuncao', 'Funções do perfil', '$_basico/perfilfuncao', Icons.checklist_rounded, nivel: NivelFuncao.admin,
          subtitulo: 'Marca as funcionalidades que cada perfil pode usar'),
      FuncaoApp('usuario', 'Usuário', '$_basico/usuario', Icons.people_alt_rounded, nivel: NivelFuncao.admin,
          subtitulo: 'Cadastro dos usuários e o perfil de cada um'),
      FuncaoApp('funcao', 'Funcionalidades e menus', '$_basico/funcao', Icons.account_tree_rounded, nivel: NivelFuncao.plataforma,
          subtitulo: 'Define em qual menu cada funcionalidade aparece, o nome e a ordem'),
    ]),
    MenuApp('cadastros', 'Cadastros', Icons.inventory_2_outlined, rota: _basico, [
      FuncaoApp('empresa', 'Empresa', '$_basico/empresa', Icons.apartment_rounded, nivel: NivelFuncao.admin, grupo: _grupoBasico),
      FuncaoApp('marca', 'Marca', '$_basico/marca', Icons.sell_rounded, grupo: _grupoBasico),
      FuncaoApp('fornecedor', 'Fornecedor', '$_basico/fornecedor', Icons.local_shipping_rounded, grupo: _grupoBasico),
      FuncaoApp('cartaopagamento', 'Cartão de Pagamento', '$_basico/cartaopagamento', Icons.credit_card_rounded, grupo: _grupoBasico),
      FuncaoApp('unidade', 'Unidade', '$_basico/unidade', Icons.straighten_rounded, grupo: _grupoBasico),
      FuncaoApp('rateiodespesa', 'Despesas Fixas', '$_basico/rateiodespesa', Icons.account_balance_wallet_rounded, grupo: _grupoBasico),
      FuncaoApp('despesavariavel', 'Despesas Variáveis', '$_basico/despesavariavel', Icons.payments_rounded, grupo: _grupoBasico),
      FuncaoApp('categoria', 'Categoria de Produto', '$_basico/categoria', Icons.category_outlined, grupo: _grupoBasico),
      FuncaoApp('tipoendereco', 'Tipo de Endereço', '$_basico/tipoendereco', Icons.home_work_rounded, grupo: _grupoBasico),
      FuncaoApp('delivery', 'Delivery', '$_basico/delivery', Icons.delivery_dining_rounded, nivel: NivelFuncao.plataforma, grupo: _grupoBasico),
      FuncaoApp('empresataxas', 'Imposto e taxas da empresa', '$_basico/empresataxas', Icons.request_quote_rounded, nivel: NivelFuncao.admin, grupo: _grupoBasico),
      FuncaoApp('item', 'Item', '$_operacional/item', Icons.inventory_2_rounded, grupo: _grupoOperacional),
      FuncaoApp('receita', 'Receita', '$_operacional/receita', Icons.receipt_long_rounded, grupo: _grupoOperacional),
      FuncaoApp('produto', 'Produto', '$_operacional/produto', Icons.local_offer_rounded, grupo: _grupoOperacional),
      FuncaoApp('kit', 'Kit', '$_operacional/kit', Icons.card_giftcard_rounded, grupo: _grupoOperacional),
      FuncaoApp('classificacaokit', 'Classificação de Kit', '$_operacional/classificacaokit', Icons.label_rounded, grupo: _grupoOperacional),
      FuncaoApp('cliente', 'Cliente', '$_operacional/cliente', Icons.person_pin_circle_rounded, grupo: _grupoOperacional),
      FuncaoApp('tipoencomenda', 'Tipo de Encomenda', '$_operacional/tipoencomenda', Icons.cake_rounded, grupo: _grupoOperacional),
      FuncaoApp('localestoque', 'Local de Estoque', '$_operacional/localestoque', Icons.kitchen_rounded, grupo: _grupoOperacional),
      FuncaoApp('empresadelivery', 'Delivery da Empresa', '$_operacional/empresadelivery', Icons.handshake_rounded, nivel: NivelFuncao.admin, grupo: _grupoOperacional),
      FuncaoApp('entregarapida', 'Entrega Rápida', '$_operacional/entregarapida', Icons.moped_rounded, nivel: NivelFuncao.admin, grupo: _grupoOperacional),
      FuncaoApp('configuracoes', 'Configurações', '$_operacional/configuracoes', Icons.settings_rounded, nivel: NivelFuncao.admin, grupo: _grupoOperacional),
    ]),
    MenuApp('operacional', 'Operacional', Icons.storefront_outlined, rota: '/menu/operacional', [
      FuncaoApp('pedido', 'Pedidos', '/pedidos', Icons.receipt_long_outlined),
      FuncaoApp('encomenda', 'Encomendas', '/encomendas', Icons.cake_outlined),
      FuncaoApp('compra', 'Compras', '/compras', Icons.shopping_cart_outlined),
      FuncaoApp('vendas', 'Vendas', '/vendas', Icons.point_of_sale_outlined),
      FuncaoApp('pcp', 'PCP', '/pcp', Icons.factory_outlined),
      FuncaoApp('producao', 'Produção', '/producao', Icons.blender_outlined),
      FuncaoApp('estoque_producao', 'Estoque de Produção', '/estoque-producao', Icons.precision_manufacturing_outlined),
      FuncaoApp('estoque_produtos', 'Estoque de Produtos', '/estoque-produtos', Icons.inventory_outlined),
      FuncaoApp('lista_itens', 'Itens', '/listas/itens', Icons.inventory_2_outlined,
          subtitulo: 'Tabela completa de itens; clique no ID ou nome para editar', grupo: 'Listas'),
      FuncaoApp('precificacao_produtos', 'Precificação de produtos', '/listas/precificacao-produtos', Icons.sell_outlined,
          subtitulo: 'Simulação de preço de venda com base nos custos', grupo: 'Listas'),
    ]),
    MenuApp('relatorios', 'Relatórios', Icons.bar_chart_outlined, rota: '/relatorios', [
      FuncaoApp('rel_composicao_kits', 'Composição de kits', '/relatorios/composicao-kits', Icons.card_giftcard_rounded,
          subtitulo: 'Produtos, receitas e itens necessários para uma quantidade de kits'),
      FuncaoApp('rel_faturamento', 'Faturamento', '/relatorios/faturamento', Icons.payments_rounded,
          subtitulo: 'Valor vendido no período, por dia, canal de venda e forma de pagamento'),
      FuncaoApp('rel_faturamento_lucro', 'Faturamento e Lucro', '/relatorios/faturamento-lucro', Icons.trending_up_rounded,
          subtitulo: 'Pedidos do período com status, valor e lucro, do faturamento ao lucro líquido', nivel: NivelFuncao.admin),
      FuncaoApp('rel_custo_preco_produtos', 'Custo, preço e lucro por produto', '/relatorios/custo-preco-produtos', Icons.price_check_rounded,
          subtitulo: 'Custo de produção, preço calculado e definido, margem da categoria e lucro atual', nivel: NivelFuncao.admin),
      FuncaoApp('rel_doces_vendidos', 'Doces vendidos', '/relatorios/doces-vendidos', Icons.cookie_rounded,
          subtitulo: 'Quantidade de cada doce e de cada kit vendidos no período'),
      FuncaoApp('rel_variacao_frete', 'Variação do frete', '/relatorios/variacao-frete', Icons.two_wheeler_rounded,
          subtitulo: 'Frete cotado e cobrado pela Lalamove ou Uber em cada entrega, com a variação média', nivel: NivelFuncao.admin),
      FuncaoApp('rel_estoque_produtos', 'Estoque de Produtos por lote', '/relatorios/estoque-produtos', Icons.inventory_outlined,
          subtitulo: 'Quantidade de cada produto em cada lote, com local e validade'),
      FuncaoApp('rel_estoque_producao', 'Estoque de Produção por lote', '/relatorios/estoque-producao', Icons.precision_manufacturing_outlined,
          subtitulo: 'Quantidade de cada item e base pronta em cada lote, com local e validade'),
    ]),
  ];

  static final Map<String, FuncaoApp> porChave = {
    for (final m in menus)
      for (final f in m.funcoes) f.chave: f,
  };

  static final Map<String, MenuApp> menuPorChave = {for (final m in menus) m.chave: m};

  static final Map<String, String> _chavePorRota = {for (final f in porChave.values) f.rota: f.chave};

  /// Funções que liberam o endereço [path] (basta ter uma). null = livre
  /// (Home, telas de menu, login).
  static Set<String>? chavesDaRota(String path) {
    final s = Uri.parse(path).pathSegments.where((p) => p.isNotEmpty).toList();
    if (s.isEmpty) return null;
    final detalhe = s.length > 2;
    switch (s.first) {
      case 'cadastros' || 'cadastros-operacional':
        if (s.length == 1) return null;
        return switch (s[1]) {
          // Abertos também de dentro de outras telas (editar produto na
          // Precificação, cadastrar cliente no Pedido).
          'produto' when detalhe => const {'produto', 'precificacao_produtos'},
          'cliente' when detalhe => const {'cliente', 'pedido', 'encomenda'},
          final entidade => {entidade},
        };
      case 'listas':
        if (s.length == 1) return null;
        // "Preço de venda" abre também pelas telas de Produto e de Kit.
        if (s.last == 'preco-venda') return const {'precificacao_produtos', 'produto', 'kit'};
        return {_chavePorRota['/listas/${s[1]}'] ?? s[1]};
      case 'relatorios':
        return s.length == 1 ? null : {_chavePorRota['/relatorios/${s[1]}'] ?? s[1]};
      case 'compras' || 'pedidos' || 'encomendas' || 'pcp' || 'vendas' || 'producao' || 'estoque-producao' || 'estoque-produtos':
        return {_chavePorRota['/${s.first}']!};
      default:
        return null;
    }
  }
}
