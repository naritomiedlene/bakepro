// A "Doce Exemplo": confeitaria inventada das imagens do manual. Nenhum nome,
// endereço, telefone ou valor daqui é real.

typedef Linha = Map<String, dynamic>;
typedef Banco = Map<String, List<Linha>>;

const _empresa = 1;

double _r(num v, [int casas = 2]) => double.parse(v.toStringAsFixed(casas));

/// [menus]: (chave, nome, [(chave, nome, grupo, liberada)]), lidos do app.
/// O que 1 unidade da base ou do produto usa, como a função `app_producao_receita`
/// do banco: estoqueid -> quantidade.
Map<int, num> receitaDeProducao(Banco b, int estoqueId) {
  Linha um(String t, String c, Object? v) => b[t]!.firstWhere((l) => l[c] == v);
  final r = <int, num>{};
  void usa(int itemId, num q) => r.update(um('estoque', 'itemid', itemId)['estoqueid'] as int, (v) => v + q, ifAbsent: () => q);
  void abrir(int receitaId, num q) {
    final rende = um('receita', 'receitaid', receitaId)['qtdreceita'] as num;
    for (final (t, c) in const [('ingrediente', 'quantidadegrama'), ('material', 'quantidade')]) {
      for (final l in b[t]!.where((l) => l['receitaid'] == receitaId)) {
        usa(l['itemid'] as int, q * (l[c] as num) / rende);
      }
    }
  }

  final e = um('estoque', 'estoqueid', estoqueId);
  if (e['itemid'] != null) {
    abrir(um('item', 'itemid', e['itemid'])['receitaid'] as int, 1);
  } else {
    final p = um('produto', 'produtoid', e['produtoid']);
    for (final x in b['produtoreceita']!.where((x) => x['produtoid'] == p['produtoid'])) {
      final q = (x['quantidadereceita'] as num) / (p['qtdproduzida'] as num);
      final base = b['item']!.where((i) => i['receitaid'] == x['receitaid']).firstOrNull;
      base == null ? abrir(x['receitaid'] as int, q) : usa(base['itemid'] as int, q);
    }
  }
  return r;
}

Banco criarBanco(DateTime hoje, List<(String, String, List<(String, String, String?, bool)>)> menus) {
  final b = <String, List<Linha>>{};
  int add(String tabela, Linha linha) {
    final lista = b[tabela] ??= [];
    final id = lista.length + 1;
    lista.add({'${tabela}id': id, ...linha});
    return id;
  }

  String dia(int atras, [int hora = 10, int minuto = 0]) =>
      DateTime(hoje.year, hoje.month, hoje.day - atras, hora, minuto).toIso8601String();
  String data(int atras) => dia(atras).substring(0, 10);

  // Gerais ------------------------------------------------------------------
  for (final (sigla, nome) in const [('SP', 'São Paulo'), ('RJ', 'Rio de Janeiro'), ('MG', 'Minas Gerais')]) {
    add('uf', {'sigla': sigla, 'nome': nome});
  }
  for (final n in const ['Ingrediente', 'Embalagem', 'Material de preparo', 'Despesa variável', 'Revenda']) {
    add('tipoitem', {'nome': n});
  }
  final un = <String, int>{
    for (final (u, g, f) in const [
      ('g', 'M', 1),
      ('kg', 'M', 1000),
      ('ml', 'V', 1),
      ('litro', 'V', 1000),
      ('un', null, null),
      ('caixa', null, null),
      ('pacote', null, null),
      ('cm', 'C', 1),
    ])
      u: add('unidade', {'unidade': u, 'grupo': g, 'fatorbase': f}),
  };

  add('empresa', {
    'razaosocial': 'Doce Exemplo Confeitaria Ltda',
    'nomefantasia': 'Doce Exemplo',
    'tipodocumento': 'J',
    'cnpj': '00.000.000/0001-00',
    'cep': '01000000',
    'endereco': 'Rua das Amoras',
    'numero': '100',
    'bairro': 'Centro',
    'cidade': 'São Paulo',
    'ufid': 1,
    'dddcelular': '11',
    'celular': '90000-0000',
    'email': 'contato@exemplo.com',
    'status': 'A',
  });
  add('empresasetup', {'empresaid': _empresa, 'imposto': 6.0, 'taxaadm': 10.0, 'taxamotoboy': 2.0, 'taxapix': 1.0, 'taxacartaocredito': 4.0});

  // Acesso --------------------------------------------------------------------
  final perfis = [
    for (final (nome, tipo) in const [('Administração', 'A'), ('Atendimento', 'U'), ('Produção', 'U')])
      add('perfil', {'empresaid': _empresa, 'nome': nome, 'tipo': tipo, 'status': 'A'}),
  ];
  const atendimento = {'cliente', 'pedido', 'encomenda', 'kit', 'rel_doces_vendidos', 'tipoendereco'};
  const producao = {'producao', 'estoque_producao', 'estoque_produtos', 'item', 'receita', 'lista_itens', 'compra', 'rel_composicao_kits', 'rel_estoque_produtos', 'rel_estoque_producao', 'fornecedor', 'marca'};
  for (final (i, (chave, nome, funcoes)) in menus.indexed) {
    final menuId = add('menu', {'chave': chave, 'nome': nome, 'ordem': i + 1});
    for (final (j, (fc, fn, grupo, liberada)) in funcoes.indexed) {
      final f = add('funcao', {'menuid': menuId, 'chave': fc, 'nome': fn, 'ordem': j + 1, 'grupo': grupo, 'exibirmenu': true});
      void liberar(int perfil) => add('perfilfuncao', {'perfilid': perfil, 'funcaoid': f, 'empresaid': _empresa});
      if (liberada) liberar(perfis[0]);
      if (atendimento.contains(fc)) liberar(perfis[1]);
      if (producao.contains(fc)) liberar(perfis[2]);
    }
  }
  for (final (nome, sobrenome, perfil, tipo) in const [('Clara', 'Exemplo', 0, 'E'), ('Bruno', 'Modelo', 1, 'U'), ('Lia', 'Amostra', 2, 'U')]) {
    add('usuario', {
      'empresaid': _empresa,
      'nome': nome,
      'sobrenome': sobrenome,
      'email': '${nome.toLowerCase()}@exemplo.com',
      'status': 'A',
      'tipousuario': tipo,
      'perfilid': perfis[perfil],
      'dataprimeiroacesso': dia(200),
      'authid': '00000000-0000-4000-8000-00000000000${perfil + 1}',
    });
  }

  // Compras: quem vende e como paga -------------------------------------------
  final marcas = {
    for (final m in const ['Campo Doce', 'Serra Clara', 'Cacau Bom', 'Embala Fácil']) m: add('marca', {'empresaid': _empresa, 'nome': m}),
  };
  for (final (n, r, c) in const [
    ('Atacado da Praça', 'Atacado da Praça Ltda', '00.000.000/0002-00'),
    ('Casa das Embalagens', 'Casa das Embalagens Ltda', '00.000.000/0003-00'),
    ('Empório do Confeiteiro', 'Empório do Confeiteiro Ltda', '00.000.000/0004-00'),
  ]) {
    add('fornecedor', {
      'empresaid': _empresa,
      'nomefantasia': n,
      'razaosocial': r,
      'tipodocumento': 'J',
      'cnpj': c,
      'status': 'A',
      'cidade': 'São Paulo',
      'ufid': 1,
    });
  }
  add('cartaopagamento', {'empresaid': _empresa, 'tipo': 'C', 'finalcartao': '0001', 'bandeira': 'Visa', 'emissor': 'Banco Exemplo', 'status': 'A', 'diafatura': 10, 'diafechamento': 2});
  add('cartaopagamento', {'empresaid': _empresa, 'tipo': 'D', 'finalcartao': '0002', 'bandeira': 'Mastercard', 'emissor': 'Banco Modelo', 'status': 'A'});

  // Itens: (nome, tipo, unidade, marca, fornecedor, embalagens na caixa, conteúdo, preço)
  final itens = <String, int>{};
  void item(String nome, int tipo, String unidade, String? marca, int fornecedor, int qtd, num conteudo, num preco) {
    final custo = _r(preco / (qtd * conteudo), 4);
    final id = add('item', {
      'empresaid': _empresa,
      'nome': nome,
      'tipoitemid': tipo,
      'marcaid': marcas[marca],
      'unidadeid': un[unidade],
      'custounitario': custo,
      'custoultimo': custo,
      'customedio': _r(custo * 0.98, 4),
      'custoanterior': _r(custo * 0.95, 4),
      'custoorigem': 'U',
      'custorevisar': false,
      'dataatualizacao': dia(6),
      'dataultimacompra': data(6),
      'custoatualizadoem': dia(6),
      'origem': 'C',
      'fornecedorid': fornecedor,
      'compraunidadeid': un[qtd > 1 ? 'caixa' : 'pacote'],
      'conteudounidadeid': un[unidade],
      'conteudoitem': conteudo,
      'qtditemporembalagem': qtd,
      'qtdembalagem': 1,
      'qtdecomprada': qtd * conteudo,
      'qtdecompradaitem': qtd * conteudo,
      'valorcompra': preco,
      'fatorconversao': 1,
    });
    itens[nome] = id;
    add('embalagemcompra', {
      'itemid': id,
      'fornecedorid': fornecedor,
      'marcaid': marcas[marca],
      'descricao': null,
      'compraunidadeid': un[qtd > 1 ? 'caixa' : 'pacote'],
      'qtditemporembalagem': qtd,
      'conteudoitem': conteudo,
      'conteudounidadeid': un[unidade],
      'fatorconversao': 1,
      'qtdusoporembalagem': qtd * conteudo,
      'status': 'A',
      'precoembalagem': preco,
      'precoatualizadoem': dia(6),
      'dataatualizacao': dia(6),
    });
  }

  item('Leite condensado', 1, 'g', 'Campo Doce', 1, 12, 395, 78.00);
  item('Creme de leite', 1, 'g', 'Campo Doce', 1, 12, 200, 42.00);
  item('Chocolate em pó 50%', 1, 'g', 'Cacau Bom', 3, 1, 1000, 46.00);
  item('Chocolate meio amargo', 1, 'g', 'Cacau Bom', 3, 1, 1000, 62.00);
  item('Manteiga sem sal', 1, 'g', 'Serra Clara', 1, 1, 500, 27.50);
  item('Coco ralado', 1, 'g', 'Serra Clara', 1, 1, 1000, 38.00);
  item('Farinha de trigo', 1, 'g', 'Serra Clara', 1, 1, 5000, 24.00);
  item('Açúcar refinado', 1, 'g', 'Campo Doce', 1, 1, 5000, 22.50);
  item('Ovos', 1, 'g', null, 1, 30, 50, 24.00);
  item('Granulado de chocolate', 1, 'g', 'Cacau Bom', 3, 1, 500, 19.00);
  item('Forminha nº 4', 3, 'un', 'Embala Fácil', 2, 1, 100, 6.00);
  item('Papel manteiga', 3, 'un', 'Embala Fácil', 2, 1, 50, 15.00);
  item('Caixa para 4 doces', 2, 'un', 'Embala Fácil', 2, 1, 50, 60.00);
  item('Caixa para 9 doces', 2, 'un', 'Embala Fácil', 2, 1, 50, 95.00);
  item('Caixa de festa', 2, 'un', 'Embala Fácil', 2, 1, 25, 87.50);
  item('Fita de cetim', 2, 'cm', 'Embala Fácil', 2, 1, 1000, 12.00);
  item('Etiqueta adesiva', 2, 'un', 'Embala Fácil', 2, 1, 200, 24.00);
  item('Detergente neutro', 4, 'ml', null, 1, 1, 5000, 21.00);
  item('Papel toalha', 4, 'un', null, 1, 1, 12, 38.40);
  item('Água mineral 500 ml', 5, 'un', 'Serra Clara', 1, 12, 1, 15.60);
  double custoDe(String nome) => (b['item']!.firstWhere((i) => i['nome'] == nome)['custounitario'] as num).toDouble();
  b['itemapelido'] = [
    {'itemapelidoid': 1, 'itemid': itens['Leite condensado'], 'apelido': 'Leite cond.', 'chave': 'leite cond'},
  ];

  // Receitas --------------------------------------------------------------------
  final receitas = <String, int>{};
  void receita(String nome, String descricao, int rende, Map<String, num> ingredientes, Map<String, num> materiais, {bool virouItem = false}) {
    double soma(Map<String, num> m) => m.entries.fold(0.0, (t, e) => t + _r(custoDe(e.key) * e.value));
    final id = add('receita', {
      'empresaid': _empresa,
      'nome': nome,
      'descricao': descricao,
      'qtdreceita': rende,
      'unidadeid': un['g'],
      'status': 'A',
      'virouitem': virouItem,
      'custototalingrediente': _r(soma(ingredientes)),
      'custototalmaterial': _r(soma(materiais)),
      'custoreceita': _r(soma(ingredientes) + soma(materiais)),
    });
    receitas[nome] = id;
    ingredientes.forEach((n, q) => add('ingrediente', {'receitaid': id, 'itemid': itens[n], 'quantidadegrama': q, 'custoingrediente': _r(custoDe(n) * q)}));
    materiais.forEach((n, q) => add('material', {'receitaid': id, 'itemid': itens[n], 'quantidade': q, 'customaterial': _r(custoDe(n) * q)}));
  }

  receita('Ganache meio amarga', 'Cobertura e recheio.', 700, {'Chocolate meio amargo': 500, 'Creme de leite': 200}, {}, virouItem: true);
  final ganache = b['receita']!.first;
  itens['Ganache meio amarga'] = add('item', {
    ...b['item']!.first,
    'itemid': b['item']!.length + 1,
    'nome': 'Ganache meio amarga',
    'marcaid': null,
    'fornecedorid': null,
    'origem': 'P',
    'receitaid': ganache['receitaid'],
    for (final c in const ['custounitario', 'custoultimo', 'customedio', 'custoanterior']) c: _r((ganache['custoreceita'] as num) / 700, 4),
    for (final c in const ['compraunidadeid', 'conteudounidadeid', 'dataultimacompra']) c: null,
    for (final c in const ['qtdecomprada', 'qtdecompradaitem', 'valorcompra', 'conteudoitem']) c: 0,
  });
  receita('Massa de brigadeiro', 'Cozinhar até soltar do fundo da panela.', 900,
      {'Leite condensado': 790, 'Creme de leite': 200, 'Chocolate em pó 50%': 60, 'Manteiga sem sal': 30, 'Granulado de chocolate': 150}, {'Forminha nº 4': 60});
  receita('Massa de beijinho', 'Enrolar e passar no coco.', 900, {'Leite condensado': 790, 'Creme de leite': 100, 'Coco ralado': 200, 'Manteiga sem sal': 30}, {'Forminha nº 4': 60});
  receita('Massa de brownie', 'Forno a 180 graus por 30 minutos.', 1500,
      {'Chocolate meio amargo': 400, 'Manteiga sem sal': 250, 'Açúcar refinado': 450, 'Ovos': 300, 'Farinha de trigo': 200}, {'Papel manteiga': 2});

  // Despesas e produtos -----------------------------------------------------------
  const fixas = {'Aluguel': 1800.0, 'Energia elétrica': 420.0, 'Contador': 350.0, 'Gás': 180.0, 'Internet': 110.0};
  fixas.forEach((n, v) => add('despesafixa', {'empresaid': _empresa, 'nome': n, 'valormensal': v, 'status': 'A', 'dataatualizacao': data(20)}));
  var variaveis = 0.0;
  const {'Detergente neutro': 5000, 'Papel toalha': 24}.forEach((n, q) {
    final v = _r(custoDe(n) * q);
    variaveis += v;
    add('despesavariavel', {'empresaid': _empresa, 'itemid': itens[n], 'consumomensal': q, 'valormensal': v, 'status': 'A', 'dataatualizacao': data(20)});
  });
  add('totaldespesas', {'empresaid': _empresa, 'totaldespesafixa': fixas.values.reduce((a, c) => a + c), 'totaldespesavariavel': variaveis});

  final categorias = {
    for (final (n, q, rateio, lucro) in const [('Brigadeiros', 2400, 55, 80), ('Brownies', 600, 35, 60), ('Bebidas', 300, 10, 50)])
      n: add('categoria', {'empresaid': _empresa, 'nome': n, 'quantidadeproducaomes': q, 'percentualrateiodespesa': rateio, 'percentuallucro': lucro}),
  };
  final produtos = <String, int>{};
  void produto(String codigo, String nome, String categoria, int rende, Map<String, num> usa, double preco, {String? revenda}) {
    final id = add('produto', {
      'empresaid': _empresa,
      'codigo': codigo,
      'nome': nome,
      'descricao': const {
        'Beijinho': 'Coco fresco e leite condensado, com cravo',
        'Brigadeiro tradicional': 'Chocolate 50% cacau, com granulado belga',
      }[nome],
      'categoriaid': categorias[categoria],
      'qtdproduzida': rende,
      'valorvenda': preco,
      'dataatualizacaovalorvenda': dia(15),
      'status': 'A',
      'tipo': revenda == null ? 'F' : 'R',
      'itemid': itens[revenda],
      'ncm': revenda == null ? '19059090' : '22011000',
      'cest': null,
      'cfop': null,
      'csosn': null,
      'origemfiscal': '0',
    });
    produtos[nome] = id;
    usa.forEach((r, q) => add('produtoreceita', {'produtoid': id, 'receitaid': receitas[r], 'quantidadereceita': q}));
  }

  produto('BRI01', 'Brigadeiro tradicional', 'Brigadeiros', 60, {'Massa de brigadeiro': 900}, 2.40);
  produto('BRI02', 'Beijinho', 'Brigadeiros', 60, {'Massa de beijinho': 900}, 2.20);
  produto('BRW01', 'Brownie com ganache', 'Brownies', 20, {'Massa de brownie': 1500, 'Ganache meio amarga': 350}, 8.90);
  produto('BRW02', 'Brownie tradicional', 'Brownies', 20, {'Massa de brownie': 1500}, 7.50);
  produto('BEB01', 'Água mineral 500 ml', 'Bebidas', 1, {}, 3.50, revenda: 'Água mineral 500 ml');

  // Canais, kits e preços ------------------------------------------------------------
  for (final (n, taxa) in const [('iFood', 26.2), ('99Food', 18.0)]) {
    final d = add('delivery', {'nome': n, 'status': 'A'});
    add('empresadelivery', {'empresaid': _empresa, 'deliveryid': d, 'status': 'A', 'taxadelivery': taxa});
  }
  add('entregarapida', {'empresaid': _empresa, 'nome': 'Lalamove', 'status': 'A'});
  add('entregarapida', {'empresaid': _empresa, 'nome': 'Uber Direct', 'status': 'A'});
  for (final n in const ['Presentes', 'Festas', 'Lanches']) {
    add('classificacaokit', {'empresaid': _empresa, 'nome': n, 'status': 'A'});
  }
  final precos = <int, (double, double, double)>{};
  void kit(String nome, String descricao, int classe, Map<String, int> ps, Map<String, int> es, double pix, double cartao, double app) {
    final id = add('kit', {'empresaid': _empresa, 'nome': nome, 'descricao': descricao, 'status': 'A', 'classificacaokitid': classe, 'canalvenda': 'T'});
    ps.forEach((n, q) => add('kitproduto', {'kitid': id, 'produtoid': produtos[n], 'quantidade': q}));
    es.forEach((n, q) => add('kitembalagem', {'kitid': id, 'itemid': itens[n], 'quantidade': q}));
    precos[id] = (pix, cartao, app);
    for (final (d, f, v) in [(null, 'P', pix), (null, 'C', cartao), (1, 'A', app), (2, 'A', _r(app * 0.92))]) {
      add('kitpreco', {'empresaid': _empresa, 'kitid': id, 'deliveryid': d, 'formapagamento': f, 'valorpraticado': v, 'dataatualizacao': dia(15)});
    }
  }

  kit('Caixa com 4 brigadeiros', 'Quatro brigadeiros tradicionais.', 1, {'Brigadeiro tradicional': 4}, {'Caixa para 4 doces': 1, 'Fita de cetim': 40, 'Etiqueta adesiva': 1}, 13.90, 14.50, 19.90);
  kit('Caixa sortida com 9', 'Brigadeiros e beijinhos.', 1, {'Brigadeiro tradicional': 5, 'Beijinho': 4}, {'Caixa para 9 doces': 1, 'Fita de cetim': 60, 'Etiqueta adesiva': 1}, 26.90, 27.90, 37.90);
  kit('Festa com 50 doces', 'Para comemorar em casa.', 2, {'Brigadeiro tradicional': 30, 'Beijinho': 20}, {'Caixa de festa': 2, 'Etiqueta adesiva': 2}, 139.00, 145.00, 198.00);
  kit('Brownie e água', 'O lanche da tarde.', 3, {'Brownie com ganache': 1, 'Água mineral 500 ml': 1}, {'Etiqueta adesiva': 1}, 14.90, 15.50, 21.90);

  // Clientes --------------------------------------------------------------------------
  final tipos = [
    for (final n in const ['Residencial', 'Comercial']) add('tipoendereco', {'empresaid': _empresa, 'nome': n, 'status': 'A'}),
  ];
  for (final (i, (nome, rua, numero, bairro)) in const [
    ('Marina Exemplo', 'Rua das Pitangas', '45', 'Jardim Modelo'),
    ('Rafael Modelo', 'Avenida dos Ipês', '1200', 'Centro'),
    ('Joana Amostra', 'Rua do Alecrim', '78', 'Vila Fictícia'),
    ('Pedro Ilustrativo', 'Rua das Laranjeiras', '310', 'Jardim Modelo'),
    ('Escritório Fictício', 'Avenida Central', '500', 'Centro'),
  ].indexed) {
    final c = add('cliente', {
      'empresaid': _empresa,
      'nome': nome,
      'tipo': i == 4 ? 'J' : 'F',
      'cnpj': i == 4 ? '00.000.000/0005-00' : null,
      'dddcel': '11',
      'cel': '90000-000${i + 1}',
      'email': 'cliente${i + 1}@exemplo.com',
    });
    add('clienteendereco', {
      'empresaid': _empresa,
      'clienteid': c,
      'tipoenderecoid': tipos[i == 4 ? 1 : 0],
      'logradouro': rua,
      'numero': numero,
      'complemento': i == 4 ? 'Sala 12' : 'Casa',
      'bairro': bairro,
      'cidade': 'São Paulo',
      'ufid': 1,
      'cep': '01000-00${i + 1}',
      'nomecontato': nome,
      'status': 'A',
    });
  }
  final clienteApp = add('cliente', {'empresaid': _empresa, 'nome': 'Cliente de aplicativo', 'tipo': 'F', 'dddcel': '11', 'cel': '90000-0000'});

  // Compras ------------------------------------------------------------------------------
  void compra(int atras, int fornecedor, String nota, String status, String pagamento, Map<String, int> linhas) {
    final id = add('compra', {
      'empresaid': _empresa,
      'fornecedorid': fornecedor,
      'numeronf': nota,
      'datacompra': data(atras),
      'formapagamento': pagamento,
      'cartaopagamentoid': pagamento == '3' ? 1 : (pagamento == '2' ? 2 : null),
      'status': status,
    });
    var total = 0.0;
    linhas.forEach((n, q) {
      final e = b['embalagemcompra']!.firstWhere((e) => e['itemid'] == itens[n]);
      final v = (e['precoembalagem'] as num).toDouble();
      total += v * q;
      add('compraitem', {
        'compraid': id,
        'itemid': itens[n],
        'embalagemcompraid': e['embalagemcompraid'],
        'quantidade': q,
        'valorunitario': v,
        'descontoembalagem': 0,
        'valortotalitem': _r(v * q),
      });
    });
    final linha = b['compra']!.last
      ..['valorcompra'] = _r(total)
      ..['datapagamento'] = data(atras);
    if (pagamento == '3') {
      linha
        ..['qtdparcelas'] = 2
        ..['valorparcela'] = _r(total / 2);
      for (final p in const [1, 2]) {
        add('pagamentoparcelado', {'compraid': id, 'parcela': p, 'valor': _r(total / 2), 'datapagamento': data(atras - 30 * p)});
      }
    }
  }

  compra(26, 1, '1001', 'P', '4', {'Leite condensado': 3, 'Creme de leite': 2, 'Manteiga sem sal': 6});
  compra(18, 2, '2040', 'P', '2', {'Caixa para 4 doces': 2, 'Caixa para 9 doces': 1, 'Fita de cetim': 2, 'Forminha nº 4': 10});
  compra(11, 3, '3307', 'P', '3', {'Chocolate em pó 50%': 2, 'Chocolate meio amargo': 4, 'Granulado de chocolate': 3});
  compra(2, 1, '1088', 'E', '4', {'Leite condensado': 4, 'Creme de leite': 2, 'Ovos': 3, 'Farinha de trigo': 1});

  // Pedidos --------------------------------------------------------------------------------
  // (dias atrás, cliente, kits, entrega, pagamento, status, pagar depois)
  void pedido(int atras, int cliente, Map<int, int> kits, String entrega, String pagamento, String status, {bool pagarDepois = false, String? nomeApp, double? frete, double? cobrado}) {
    final app = pagamento == 'A';
    final id = b['pedido']?.length ?? 0;
    add('pedido', {
      'empresaid': _empresa,
      'clienteid': app ? clienteApp : cliente,
      'nomeclienteapp': nomeApp,
      'tipopedido': app ? 'D' : 'B',
      'datapedido': dia(atras, 9 + id % 8, (id * 7) % 60),
      'dataentrega': dia(atras - (status == 'X' || status == 'C' ? 0 : 1), 15 + id % 4),
      'dataenvio': status == 'X' ? dia(atras, 15 + id % 4, 20) : null,
      'usuarioid': 1,
      'status': status,
      'formaentrega': entrega,
      'formapagamento': pagamento,
      'clienteenderecoid': entrega == 'P' || entrega == 'A' ? cliente : null,
      'empresadeliveryid': app ? 1 : null,
      'taxadelivery': app ? 26.2 : null,
      'codigoexterno': app ? '${4100 + id}' : (cobrado == null ? null : 'EXEMPLO-$id'),
      'entregarapidaid': entrega == 'A' ? 1 : null,
      'valorfrete': frete ?? 0,
      'fretecotado': cobrado == null ? null : _r(frete! / 1.1),
      'fretemargem': cobrado == null ? null : 10,
      'entregavalor': cobrado,
      'entregastatus': cobrado == null ? null : 'COMPLETED',
      'entregaservico': cobrado == null ? null : 'LALAPRO',
      'pagardepois': pagarDepois,
      'motivocancelamento': status == 'C' ? 'Cliente desistiu da compra' : null,
      'datacancelamento': status == 'C' ? dia(atras, 11) : null,
      'statuscancelamento': status == 'C' ? 'A' : null,
    });
    final pedidoId = b['pedido']!.length;
    kits.forEach((k, q) {
      final (pix, cartao, valorApp) = precos[k]!;
      add('pedidokit', {'empresaid': _empresa, 'pedidoid': pedidoId, 'kitid': k, 'quantidade': q, 'precounitario': app ? valorApp : (pagamento == 'C' ? cartao : pix)});
    });
  }

  pedido(27, 1, {1: 2}, 'R', 'P', 'X');
  pedido(26, 2, {3: 1}, 'P', 'C', 'X', frete: 12);
  pedido(25, 0, {2: 1}, 'D', 'A', 'X', nomeApp: 'Bia');
  pedido(23, 3, {2: 2}, 'A', 'P', 'X', frete: 19.80, cobrado: 18.90);
  pedido(21, 5, {4: 12}, 'P', 'C', 'X', frete: 10);
  pedido(20, 0, {1: 1, 4: 1}, 'D', 'A', 'X', nomeApp: 'Caio');
  pedido(18, 4, {3: 2}, 'A', 'P', 'X', frete: 24.20, cobrado: 23.40);
  pedido(16, 1, {2: 1}, 'R', 'D', 'X');
  pedido(14, 2, {1: 3}, 'R', 'P', 'X');
  pedido(13, 0, {2: 2}, 'D', 'A', 'X', nomeApp: 'Duda');
  pedido(12, 3, {4: 4}, 'P', 'P', 'C');
  pedido(10, 5, {3: 1, 4: 6}, 'A', 'C', 'X', frete: 17.60, cobrado: 18.70);
  pedido(8, 4, {2: 1, 1: 1}, 'R', 'P', 'X');
  pedido(7, 0, {4: 2}, 'D', 'A', 'X', nomeApp: 'Enzo');
  pedido(5, 1, {3: 1}, 'P', 'P', 'X', frete: 12);
  pedido(4, 2, {2: 3}, 'A', 'C', 'X', frete: 22.00, cobrado: 21.50);
  pedido(3, 3, {1: 4}, 'R', 'P', 'X', pagarDepois: true);
  pedido(1, 0, {2: 1}, 'D', 'A', 'D', nomeApp: 'Fernanda');
  pedido(1, 4, {3: 1}, 'P', 'P', 'E', frete: 12);
  pedido(0, 5, {4: 10}, 'P', 'C', 'E', frete: 10);
  pedido(0, 1, {2: 2, 1: 1}, 'R', 'P', 'A');

  // Encomendas -----------------------------------------------------------------------------
  for (final (n, minimo, sugerido, antes, quita, cancela, retem) in const [
    ('Encomenda pequena', 30, 50, 3, 0, 2, 50),
    ('Festa ou evento', 50, 50, 15, 3, 10, 50),
    ('Casamento', 30, 50, 60, 15, 30, 50),
    ('Produto personalizado', 50, 50, 7, 0, 5, 50),
  ]) {
    add('tipoencomenda', {
      'empresaid': _empresa,
      'nome': n,
      'percentualsinalminimo': minimo,
      'percentualsinalsugerido': sugerido,
      'antecedenciaminimadias': antes,
      'validadeorcamentodias': 7,
      'diasquitacaosaldo': quita,
      'diascancelamento': cancela,
      'percentualretencao': retem,
      'status': 'A',
    });
  }
  b['pedidoimagem'] = [];
  b['agendaencomenda'] = [];
  // [daqui]: dias até a entrega. [adicional]: (descrição, custo, preço).
  void encomenda(int daqui, int cliente, int tipo, String evento, String status, Map<String, (int, double, String?)> avulsos,
      {Map<int, int> kits = const {}, (String, double, double)? adicional, double desconto = 0, double frete = 0, bool quitada = false, bool noEvento = false}) {
    final t = b['tipoencomenda']![tipo - 1];
    final cancelada = status == 'C';
    add('pedido', {
      'empresaid': _empresa,
      'clienteid': cliente,
      'tipopedido': 'E',
      'datapedido': dia(12, 10 + daqui.abs() % 7),
      'dataentrega': dia(-daqui, 14 + daqui.abs() % 4),
      'dataenvio': status == 'X' ? dia(-daqui, 15) : null,
      'usuarioid': 1,
      'status': status,
      'formaentrega': frete > 0 ? 'P' : 'R',
      'formapagamento': 'P',
      'clienteenderecoid': frete > 0 && !noEvento ? cliente : null,
      'valorfrete': frete,
      'pagardepois': false,
      'motivocancelamento': cancelada ? 'O cliente adiou a festa' : null,
      'datacancelamento': cancelada ? dia(2, 11) : null,
      'statuscancelamento': cancelada ? 'E' : null,
    });
    final pedidoId = b['pedido']!.length;
    var total = frete - desconto;
    avulsos.forEach((nome, v) {
      total += v.$1 * v.$2;
      add('pedidoproduto', {'empresaid': _empresa, 'pedidoid': pedidoId, 'produtoid': produtos[nome], 'quantidade': v.$1, 'precounitario': v.$2, 'personalizacao': v.$3});
    });
    kits.forEach((k, q) {
      total += precos[k]!.$1 * q;
      add('pedidokit', {'empresaid': _empresa, 'pedidoid': pedidoId, 'kitid': k, 'quantidade': q, 'precounitario': precos[k]!.$1, 'personalizacao': 'Caixa branca com fita dourada'});
    });
    if (adicional != null) {
      total += adicional.$3;
      add('pedidoadicional', {
        'empresaid': _empresa,
        'pedidoid': pedidoId,
        'pedidoprodutoid': null,
        'itemid': null,
        'descricao': adicional.$1,
        'quantidade': 1,
        'custounitario': adicional.$2,
        'precounitario': adicional.$3,
      });
    }
    final limite = data(-daqui + (t['diasquitacaosaldo'] as int));
    final aceita = status != 'O';
    final e = add('encomenda', {
      'empresaid': _empresa,
      'pedidoid': pedidoId,
      'tipoencomendaid': tipo,
      'nomeevento': evento,
      'dataevento': dia(-daqui, 19),
      'localevento': 'Salão Modelo',
      'cep': '13300000',
      'logradouro': 'Rua Modelo',
      'numero': '100',
      'complemento': null,
      'bairro': 'Centro',
      'cidade': 'Itu',
      'ufid': 1,
      'latitude': '-23.2642000',
      'longitude': '-47.2992000',
      'precisaolocalizacao': 'M',
      'observacaolocal': 'Entrada de serviço pela rua de trás',
      'qtdconvidados': 60,
      'datavalidadeorcamento': data(-5),
      'dataaceite': aceita ? dia(9, 15) : null,
      'valordesconto': desconto,
      'percentualsinal': t['percentualsinalsugerido'],
      'usuarioautorizacaoid': null,
      'datalimitesaldo': limite,
      'diascancelamento': t['diascancelamento'],
      'percentualretencao': t['percentualretencao'],
    });
    final sinal = _r(total * (t['percentualsinalsugerido'] as int) / 100);
    final pagouSinal = aceita && status != 'A';
    for (final (tp, valor, vence, pago) in [('S', sinal, data(8), pagouSinal), ('Q', _r(total - sinal), limite, quitada)]) {
      add('pedidopagamento', {
        'empresaid': _empresa,
        'pedidoid': pedidoId,
        'tipo': tp,
        'valor': valor,
        'datavencimento': vence,
        'datapagamento': pago ? dia(tp == 'S' ? 8 : 1, 16) : null,
        'formapagamento': pago ? 'P' : null,
        'usuarioid': pago ? 1 : null,
        'observacao': null,
      });
    }
    final passos = [('O', 12), if (aceita) ('A', 9), if (pagouSinal) ('E', 8), if (status == 'D' || status == 'X') ('D', 1), if (status == 'X') ('X', 1), if (cancelada) ('C', 2)];
    for (final (s, atras) in passos) {
      add('statusencomenda', {'encomendaid': e, 'datastatus': dia(atras, 15), 'status': s, 'usuarioid': 1});
    }
  }

  encomenda(-1, 2, 1, 'Café da equipe', 'X', {'Brownie tradicional': (30, 7.50, null)}, quitada: true);
  encomenda(1, 5, 1, 'Reunião anual', 'D', {'Brownie com ganache': (24, 8.90, null)}, kits: {4: 6}, frete: 15, quitada: true);
  encomenda(2, 1, 2, 'Aniversário da Bia', 'E', {
    'Brigadeiro tradicional': (150, 2.40, 'Forminhas lilás e confeito prateado'),
    'Beijinho': (100, 2.20, 'Forminhas brancas'),
  }, kits: {2: 5}, adicional: ('Topo de bolo com nome', 18, 35), desconto: 20, frete: 25, noEvento: true);
  encomenda(10, 4, 4, 'Formatura do Caio', 'A', {'Brownie com ganache': (40, 9.50, 'Logo da turma na embalagem')});
  encomenda(10, 3, 2, 'Chá de bebê', 'O', {'Beijinho': (120, 2.20, 'Forminhas verdes')});
  encomenda(75, 3, 3, 'Casamento Joana e Leo', 'E', {'Brigadeiro tradicional': (400, 2.40, null), 'Beijinho': (300, 2.20, null)}, frete: 40);
  encomenda(14, 2, 2, 'Festa junina', 'C', {'Brigadeiro tradicional': (100, 2.40, null)});

  // Estoque ----------------------------------------------------------------------------------
  final locais = {
    for (final (n, c) in const [('Prateleira', 'A'), ('Adega', 'D'), ('Geladeira', 'G'), ('Freezer 1', 'F'), ('Freezer 2', 'F')])
      n: add('localestoque', {'empresaid': _empresa, 'nome': n, 'conservacao': c, 'status': 'A'}),
  };
  // Entradas e saídas: (tipo, quantidade, dias atrás, motivo). Validade em dias a partir de hoje.
  void lote(int estoque, String local, int? validade, num custo, List<(String, num, int, String?)> movs, {int? feito, int? compraItem}) {
    // Lote que nasceu de uma produção.
    final feitos = movs.first.$1 == 'P' ? movs.first : null;
    final producao = feitos == null
        ? null
        : add('producao', {
            'empresaid': _empresa,
            'estoqueid': estoque,
            'producaopaiid': null,
            'dataproducao': data(feitos.$3),
            'quantidadeprevista': feitos.$2 == 56 ? 60 : feitos.$2,
            'quantidadeproduzida': feitos.$2,
            'status': 'F',
            'observacao': feitos.$2 == 56 ? 'Quatro amassaram ao enrolar' : null,
            'usuarioid': 3,
            'datacriacao': dia(feitos.$3, 11, 20),
          });
    final id = add('estoquelote', {
      'empresaid': _empresa,
      'estoqueid': estoque,
      'compraitemid': compraItem,
      'producaoid': producao,
      'localestoqueid': locais[local],
      'datafabricacao': feito == null ? null : data(feito),
      'datavalidade': validade == null ? null : data(-validade),
      'custounitario': custo,
      'saldo': 0,
    });
    num saldo = 0;
    for (final (tipo, q, atras, motivo) in movs) {
      saldo += q;
      add('estoquemov', {
        'empresaid': _empresa,
        'estoqueloteid': id,
        'tipo': tipo,
        'quantidade': q,
        'saldolote': saldo,
        'custounitario': custo,
        'motivo': motivo,
        'observacao': tipo == 'A' ? 'Contagem' : null,
        'pedidoid': null,
        'producaoid': tipo == 'P' ? producao : null,
        'usuarioid': 3,
        'datamov': dia(atras, 9 + id % 8, (id * 11) % 60),
      });
    }
    b['estoquelote']!.last['saldo'] = saldo;
  }

  // (nome, validade, custo da contagem, movimentações)
  const lotesItens = <String, List<(String, int?, List<(String, num, int, String?)>)>>{
    'Leite condensado': [('Prateleira', 120, [('I', 9480, 12, null)]), ('Prateleira', 210, [('C', 4740, 3, null)])],
    'Creme de leite': [('Prateleira', 2, [('I', 1200, 12, null), ('D', -200, 4, 'Q')]), ('Prateleira', 75, [('C', 2400, 3, null)])],
    'Chocolate meio amargo': [('Adega', 160, [('I', 3500, 12, null), ('A', -120, 5, null)])],
    'Manteiga sem sal': [('Geladeira', 24, [('I', 1500, 12, null)])],
    'Coco ralado': [('Prateleira', -3, [('I', 400, 12, null)])],
    'Farinha de trigo': [('Prateleira', 60, [('I', 6200, 12, null)])],
    'Caixa para 4 doces': [('Prateleira', null, [('I', 90, 12, null)])],
    'Forminha nº 4': [('Prateleira', null, [('I', 640, 12, null)])],
    'Ganache meio amarga': [('Geladeira', 2, [('P', 450, 2, null)]), ('Freezer 1', 40, [('I', 700, 12, null), ('D', -150, 6, 'S')])],
  };
  const lotesProdutos = <String, List<(String, int?, List<(String, num, int, String?)>)>>{
    'Brigadeiro tradicional': [('Geladeira', 3, [('P', 80, 2, null)]), ('Freezer 2', 55, [('P', 150, 9, null)])],
    'Beijinho': [('Geladeira', 5, [('P', 56, 1, null), ('D', -4, 1, 'Q')])],
    'Brownie com ganache': [('Freezer 2', 38, [('I', 32, 9, null)])],
  };
  const minimos = {'Leite condensado': 5000, 'Creme de leite': 2000, 'Coco ralado': 1000, 'Caixa para 4 doces': 100, 'Ovos': 1500, 'Brigadeiro tradicional': 60, 'Beijinho': 60, 'Brownie tradicional': 20};
  void estoque(String nome, {int? item, int? produto, required bool validade, required String conservacao, required num custo}) {
    final id = add('estoque', {
      'empresaid': _empresa,
      'itemid': item,
      'produtoid': produto,
      'controlavalidade': validade,
      'conservacao': conservacao,
      'diasambiente': null,
      'diasadega': null,
      'diasgeladeira': produto != null || conservacao == 'G' ? 7 : null,
      'diasfreezer': produto != null || conservacao == 'G' ? 60 : null,
      'estoqueminimo': minimos[nome] ?? 0,
      'estoqueseguranca': 0,
    });
    for (final (local, vence, movs) in (produto == null ? lotesItens : lotesProdutos)[nome] ?? const <(String, int?, List<(String, num, int, String?)>)>[]) {
      final naCompra = movs.first.$1 == 'C' ? b['compraitem']!.firstWhere((c) => c['itemid'] == item)['compraitemid'] as int : null;
      lote(id, local, vence, custo, movs, feito: produto != null || conservacao == 'G' ? movs.first.$3 : null, compraItem: naCompra);
    }
    final meus = [...?b['estoquelote']?.where((l) => l['estoqueid'] == id && (l['saldo'] as num) > 0)];
    bool venceu(Linha l) => l['datavalidade'] != null && (l['datavalidade'] as String).compareTo(data(0)) < 0;
    final bons = meus.where((l) => !venceu(l)).toList();
    num soma(Iterable<Linha> ls) => ls.fold<num>(0, (t, l) => t + (l['saldo'] as num));
    final datas = [for (final l in bons) if (l['datavalidade'] != null) l['datavalidade'] as String]..sort();
    (b['estoquesaldo'] ??= []).add({
      'estoqueid': id,
      'empresaid': _empresa,
      'itemid': item,
      'produtoid': produto,
      'saldo': soma(bons),
      'vencido': soma(meus.where(venceu)),
      'reservado': 0,
      'disponivel': soma(bons),
      'proximavalidade': datas.firstOrNull,
    });
  }

  for (final i in b['item']!) {
    final base = i['receitaid'] != null;
    estoque(i['nome'] as String,
        item: i['itemid'] as int,
        validade: base || const [1, 5].contains(i['tipoitemid']),
        conservacao: base ? 'G' : 'A',
        custo: i['custounitario'] as num);
  }
  for (final p in b['produto']!.where((p) => p['tipo'] == 'F')) {
    estoque(p['nome'] as String, produto: p['produtoid'] as int, validade: true, conservacao: 'G', custo: 0.85);
  }

  // O que essas produções usaram sai do primeiro lote que tiver saldo.
  for (final p in [...b['producao']!]) {
    for (final u in receitaDeProducao(b, p['estoqueid'] as int).entries) {
      final q = _r(u.value * (p['quantidadeprevista'] as num), 4);
      final l = b['estoquelote']!.where((l) => l['estoqueid'] == u.key && (l['saldo'] as num) >= q && '${l['datavalidade'] ?? '9999'}'.compareTo(data(0)) >= 0).firstOrNull;
      if (l == null) continue;
      l['saldo'] = _r((l['saldo'] as num) - q, 4);
      add('estoquemov', {
        'empresaid': _empresa,
        'estoqueloteid': l['estoqueloteid'],
        'tipo': 'U',
        'quantidade': -q,
        'saldolote': l['saldo'],
        'custounitario': l['custounitario'],
        'motivo': null,
        'observacao': null,
        'pedidoid': null,
        'producaoid': p['producaoid'],
        'usuarioid': 3,
        'datamov': p['datacriacao'],
      });
      final s = b['estoquesaldo']!.firstWhere((s) => s['estoqueid'] == u.key);
      for (final c in const ['saldo', 'disponivel']) {
        s[c] = _r((s[c] as num) - q, 4);
      }
    }
  }

  // Pedidos: os confirmados reservam; os embalados já tiraram dos lotes.
  b['estoquereserva'] = [];
  for (final p in b['pedido']!.where((p) => p['status'] == 'E' || p['status'] == 'D')) {
    final usos = <int, num>{};
    void usa(String coluna, Object? id, num q) {
      final e = b['estoque']!.where((e) => e[coluna] == id).firstOrNull;
      if (id != null && e != null) usos.update(e['estoqueid'] as int, (v) => v + q, ifAbsent: () => q);
    }

    void usaProduto(Object? id, num q) {
      final produto = b['produto']!.firstWhere((x) => x['produtoid'] == id);
      produto['tipo'] == 'R' ? usa('itemid', produto['itemid'], q) : usa('produtoid', id, q);
    }

    Iterable<Linha> doPedido(String tabela) => (b[tabela] ?? const <Linha>[]).where((l) => l['pedidoid'] == p['pedidoid']);
    for (final k in doPedido('pedidokit')) {
      final kits = k['quantidade'] as num;
      for (final x in b['kitproduto']!.where((x) => x['kitid'] == k['kitid'])) {
        usaProduto(x['produtoid'], kits * (x['quantidade'] as num));
      }
      for (final x in b['kitembalagem']!.where((x) => x['kitid'] == k['kitid'])) {
        usa('itemid', x['itemid'], kits * (x['quantidade'] as num));
      }
    }
    for (final x in doPedido('pedidoproduto')) {
      usaProduto(x['produtoid'], x['quantidade'] as num);
    }
    for (final x in doPedido('pedidoadicional')) {
      usa('itemid', x['itemid'], x['quantidade'] as num);
    }
    for (final MapEntry(key: e, value: q) in usos.entries) {
      final s = b['estoquesaldo']!.firstWhere((s) => s['estoqueid'] == e);
      if (p['status'] == 'E') {
        b['estoquereserva']!.add({'estoqueid': e, 'empresaid': _empresa, 'pedidoid': p['pedidoid'], 'tipopedido': p['tipopedido'], 'dataentrega': p['dataentrega'], 'quantidade': q});
        s['reservado'] = (s['reservado'] as num) + q;
        s['disponivel'] = _r((s['disponivel'] as num) - q, 4);
        continue;
      }
      final l = b['estoquelote']!.where((l) => l['estoqueid'] == e && (l['saldo'] as num) >= q && '${l['datavalidade'] ?? '9999'}'.compareTo(data(0)) >= 0).firstOrNull;
      if (l == null) continue;
      l['saldo'] = _r((l['saldo'] as num) - q, 4);
      add('estoquemov', {
        'empresaid': _empresa,
        'estoqueloteid': l['estoqueloteid'],
        'tipo': 'V',
        'quantidade': -q,
        'saldolote': l['saldo'],
        'custounitario': l['custounitario'],
        'motivo': null,
        'observacao': null,
        'pedidoid': p['pedidoid'],
        'producaoid': null,
        'estornodeid': null,
        'usuarioid': 3,
        'datamov': dia(0, 9, 40),
      });
      for (final c in const ['saldo', 'disponivel']) {
        s[c] = _r((s[c] as num) - q, 4);
      }
    }
  }

  // Registrada, ainda não produzida: não mexe no estoque.
  add('producao', {
    'empresaid': _empresa,
    'estoqueid': b['estoque']!.firstWhere((e) => e['produtoid'] == b['produto']!.firstWhere((p) => p['nome'] == 'Brownie com ganache')['produtoid'])['estoqueid'],
    'producaopaiid': null,
    'dataproducao': data(0),
    'quantidadeprevista': 40,
    'quantidadeproduzida': 0,
    'status': 'R',
    'observacao': null,
    'usuarioid': 3,
    'datacriacao': dia(0, 8, 10),
  });

  // Preferências ------------------------------------------------------------------------------
  for (final (c, v) in const [('pedido.frete_margem_pct', '10'), ('pedido.receber_atraso_dias', '7'), ('item.custo_medio_dias', '90'), ('entrega.origem_lat', '-23.5505000'), ('entrega.origem_lon', '-46.6333000')]) {
    add('configuracao', {'empresaid': _empresa, 'chave': c, 'valor': v});
  }
  return b;
}
