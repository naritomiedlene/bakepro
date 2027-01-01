import 'dart:math' as math;

import 'package:bakepro/services/embalagem_compra_service.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

int _int(Object? v) => (v as num).toInt();
num _num(Object? v) => parsePtBrNumber(v) ?? 0;
String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Quatro casas, como o banco guarda.
num arredondarQuantidade(num v) => (v * 10000).round() / 10000;

/// Para mostrar: duas casas bastam a partir de 1 (285,71 g). A conta usa as quatro.
String quantidadeCurta(num v, String unidade) =>
    '${formatarQuantidade(v.abs() < 1 ? v : (v * 100).round() / 100)} $unidade'.trim();

/// Nome e unidade de quem está numa linha de `estoque` (item ou produto).
(String, String) _nomeUnidade(Map? estoque) {
  final produto = estoque?['produto'] as Map?;
  final item = estoque?['item'] as Map?;
  return produto != null ? ('${produto['nome']}', 'un') : ('${item?['nome'] ?? ''}', '${(item?['unidade'] as Map?)?['unidade'] ?? ''}');
}

/// Uma linha da tabela `producao`: registrada (nada mudou no estoque), produzida ou cancelada.
class Producao {
  Producao.deRow(Map<String, dynamic> r)
      : id = _int(r['producaoid']),
        paiId = (r['producaopaiid'] as num?)?.toInt(),
        estoqueId = _int(r['estoqueid']),
        ehProduto = (r['estoque'] as Map?)?['produtoid'] != null,
        nome = _nomeUnidade(r['estoque'] as Map?).$1,
        unidade = _nomeUnidade(r['estoque'] as Map?).$2,
        data = DateTime.parse('${r['dataproducao']}'),
        prevista = _num(r['quantidadeprevista']),
        produzida = _num(r['quantidadeproduzida']),
        status = '${r['status']}',
        observacao = '${r['observacao'] ?? ''}',
        usuario = '${(r['usuario'] as Map?)?['nome'] ?? ''}',
        registro = DateTime.parse('${r['datacriacao']}').toLocal();

  final int id;

  /// Produção principal, quando esta base foi feita junto com ela.
  final int? paiId;
  final int estoqueId;
  final bool ehProduto;
  final String nome;
  final String unidade;
  final DateTime data;
  final num prevista;
  final num produzida;

  /// R = registrada; F = produzida; C = cancelada.
  final String status;
  final String observacao;
  final String usuario;
  final DateTime registro;

  bool get registrada => status == 'R';
  bool get feita => status == 'F';
  bool get cancelada => status == 'C';

  String qtd(num v) => '${formatarQuantidade(v)} $unidade'.trim();
}

/// O que saiu dos lotes feitos por uma produção e impede que ela volte para registrada.
class SaidaDaProducao {
  SaidaDaProducao.deRow(Map<String, dynamic> r)
      : tipo = '${r['tipo']}',
        quantidade = _num(r['quantidade']).abs(),
        nome = _nomeUnidade((r['lote'] as Map?)?['estoque'] as Map?).$1,
        unidade = _nomeUnidade((r['lote'] as Map?)?['estoque'] as Map?).$2,
        pedidoId = (r['pedidoid'] as num?)?.toInt(),
        ehEncomenda = (r['pedido'] as Map?)?['tipopedido'] == 'E',
        // Base feita junto: quem volta é a produção principal.
        producaoId = (((r['producao'] as Map?)?['producaopaiid'] ?? r['producaoid']) as num?)?.toInt(),
        data = DateTime.parse('${r['datamov']}').toLocal();

  final String tipo;
  final num quantidade;
  final String nome;
  final String unidade;
  final int? pedidoId;
  final bool ehEncomenda;
  final int? producaoId;
  final DateTime data;

  String get pedido => '${ehEncomenda ? 'encomenda' : 'pedido'} nº $pedidoId';

  /// Voltar o pedido ou a outra produção devolve ao lote; perda, ajuste e mudança de local, não.
  bool get temVolta => (tipo == 'V' && pedidoId != null) || (tipo == 'U' && producaoId != null);
}

/// O que uma produção tirou ou colocou num lote.
class ProducaoMov {
  ProducaoMov.deRow(Map<String, dynamic> r)
      : producaoId = _int(r['producaoid']),
        tipo = '${r['tipo']}',
        quantidade = _num(r['quantidade']),
        custo = _num(r['custounitario']),
        observacao = '${r['observacao'] ?? ''}',
        loteId = _int(r['estoqueloteid']),
        local = '${((r['lote'] as Map?)?['local'] as Map?)?['nome'] ?? ''}',
        validade = DateTime.tryParse('${(r['lote'] as Map?)?['datavalidade']}'),
        nome = _nomeUnidade((r['lote'] as Map?)?['estoque'] as Map?).$1,
        unidade = _nomeUnidade((r['lote'] as Map?)?['estoque'] as Map?).$2;

  final int producaoId;

  /// P = entrou; U = usado; D = sobra descartada.
  final String tipo;
  final num quantidade;
  final num custo;
  final String observacao;
  final int loteId;
  final String local;
  final DateTime? validade;
  final String nome;
  final String unidade;

  num get valor => quantidade.abs() * custo;
  String get qtd => quantidadeCurta(quantidade.abs(), unidade);
}

/// Quanto sai de um lote. [lote] null = a base que está sendo feita junto.
class ParteUso {
  const ParteUso(this.lote, this.quantidade, {this.descarte = 0});

  final LoteEstoque? lote;
  final num quantidade;

  /// Sobra descongelada que vai para o lixo.
  final num descarte;
}

/// Ingrediente, material ou base que a produção usa.
class UsoProducao {
  UsoProducao(this.linha, this.porUnidade);

  final EstoqueLinha linha;

  /// Quanto a receita pede para 1 unidade.
  final num porUnidade;

  /// Usado de verdade, quando diferente da receita.
  num? usado;

  /// Lotes escolhidos à mão (null = o que vence primeiro).
  List<ParteUso>? escolha;

  /// Base que falta e será feita na mesma produção.
  PreparoProducao? junto;

  // Resultado de [PlanoProducao.calcular].
  num pede = 0;
  num necessario = 0;
  num falta = 0;
  List<ParteUso> partes = const [];
}

/// Onde vai ficar uma parte do que foi feito.
class EntradaProducao {
  EntradaProducao({required this.localId, this.quantidade = 0});

  int? localId;
  num quantidade;
  DateTime? validade;

  /// A validade foi escolhida à mão: o prazo não a troca mais.
  bool validadeManual = false;
}

/// Uma base ou um produto sendo feito.
class PreparoProducao {
  PreparoProducao(this.linha, this.usos, this.entradas);

  final EstoqueLinha linha;
  final List<UsoProducao> usos;
  final List<EntradaProducao> entradas;
  num prevista = 0;
  num produzida = 0;

  /// Quantidade digitada: não acompanha mais o que falta na principal.
  bool quantidadeManual = false;

  /// Na ordem de fazer: as bases antes de quem usa elas. O cadastro já impede
  /// que uma receita dependa dela mesma.
  Iterable<PreparoProducao> get emOrdem sync* {
    for (final u in usos) {
      if (u.junto != null) yield* u.junto!.emOrdem;
    }
    yield this;
  }
}

/// Distribui os lotes entre a produção e as bases feitas junto.
class PlanoProducao {
  PlanoProducao(this.lotes);

  /// Todos os lotes com saldo, o que vence primeiro antes.
  final List<LoteEstoque> lotes;

  List<LoteEstoque> lotesDe(EstoqueLinha e) => [for (final l in lotes) if (l.estoqueId == e.id) l];

  /// Escolha automática de [quantidade], sem lote vencido.
  static List<ParteUso> automatico(Iterable<LoteEstoque> lotes, num quantidade, num Function(LoteEstoque l) saldo) {
    final r = <ParteUso>[];
    var resta = quantidade;
    for (final l in lotes) {
      if (resta <= 0) break;
      if (l.vencido) continue;
      final q = arredondarQuantidade(math.min(saldo(l), resta));
      if (q <= 0) continue;
      r.add(ParteUso(l, q));
      resta = arredondarQuantidade(resta - q);
    }
    return r;
  }

  void calcular(PreparoProducao p) => _calcular(p, {for (final l in lotes) l.id: l.saldo});

  void _calcular(PreparoProducao p, Map<int, num> saldos) {
    for (final u in p.usos) {
      u.pede = arredondarQuantidade(u.porUnidade * p.prevista);
      u.necessario = u.usado ?? u.pede;
      u.partes = [...u.escolha ?? automatico(lotesDe(u.linha), u.necessario, (l) => saldos[l.id]!)];
      for (final x in u.partes) {
        saldos[x.lote!.id] = arredondarQuantidade(saldos[x.lote!.id]! - x.quantidade - x.descarte);
      }
      u.falta = arredondarQuantidade(u.necessario - u.partes.fold<num>(0, (s, x) => s + x.quantidade));
    }
    for (final u in p.usos) {
      final j = u.junto;
      if (j == null) continue;
      if (!j.quantidadeManual) {
        if (u.falta <= 0) {
          u.junto = null;
          continue;
        }
        j.prevista = j.produzida = u.falta;
      }
      final q = arredondarQuantidade(math.min(math.max(u.falta, 0), j.produzida));
      if (q > 0) {
        u.partes.add(ParteUso(null, q));
        u.falta = arredondarQuantidade(u.falta - q);
      }
      _calcular(j, saldos);
    }
    _estouro = saldos.entries.where((e) => e.value < 0).map((e) => e.key).toSet();
  }

  Set<int> _estouro = const {};

  /// Lotes escolhidos à mão em dois lugares, somando mais que o saldo.
  bool estourou(UsoProducao u) => u.partes.any((x) => x.lote != null && _estouro.contains(x.lote!.id));
}

/// Quantas embalagens comprar, num dos tamanhos em que o item é vendido.
class PacoteCompra {
  const PacoteCompra(this.quantidade, this.tamanho, this.marcas);

  final int quantidade;

  /// "Caixa · 12 × 395 g".
  final String tamanho;
  final String marcas;
}

/// Item ou base que não chega para uma produção.
class FaltaProducao {
  FaltaProducao(this.linha);

  final EstoqueLinha linha;
  num necessario = 0;

  /// A comprar ou, na base, a produzir.
  num falta = 0;

  /// Base com receita incompleta: não dá para saber os ingredientes.
  bool semReceita = false;

  /// Um por tamanho, o de menor gasto antes. Vazio = sem embalagem cadastrada.
  List<PacoteCompra> pacotes = const [];

  /// Lotes vencidos que ainda têm saldo: não contam como estoque.
  List<LoteEstoque> vencidos = const [];
}

/// Produto que leva uma base na composição.
class UsoDaBase {
  const UsoDaBase(this.produtoId, this.nome, this.porUnidade);

  final int produtoId;
  final String nome;

  /// Quanto da base vai em 1 unidade (null = cadastro incompleto).
  final num? porUnidade;
}

class ProducaoService {
  ProducaoService._();

  static SupabaseClient get _db => SupabaseConfig.client;

  static const _estoque = 'estoque:estoqueid(itemid, produtoid, item:itemid(nome, unidade:unidadeid(unidade)), produto:produtoid(nome))';
  static const limite = 500;

  /// Produções, as de data mais recente antes (até [limite]). [status] null = todos;
  /// sem [de] e [ate] = todas as datas.
  static Future<List<Producao>> listar(int empresaId, {String? status, DateTime? de, DateTime? ate}) async {
    var consulta = _db.from('producao').select('*, usuario:usuarioid(nome), $_estoque').eq('empresaid', empresaId);
    if (status != null) consulta = consulta.eq('status', status);
    if (de != null) consulta = consulta.gte('dataproducao', _iso(de));
    if (ate != null) consulta = consulta.lte('dataproducao', _iso(ate));
    final rows = await consulta
        .order('dataproducao', ascending: false)
        .order('producaoid', ascending: false)
        .limit(limite);
    return [for (final r in rows) Producao.deRow(r)];
  }

  /// Quantas produções [listar] encontraria com o mesmo filtro, sem o [limite].
  static Future<int> contar(int empresaId, {String? status, DateTime? de, DateTime? ate}) {
    var consulta = _db.from('producao').count(CountOption.exact).eq('empresaid', empresaId);
    if (status != null) consulta = consulta.eq('status', status);
    if (de != null) consulta = consulta.gte('dataproducao', _iso(de));
    if (ate != null) consulta = consulta.lte('dataproducao', _iso(ate));
    return consulta;
  }

  /// O que a produção usou e o que entrou. O que foi desfeito só vem na cancelada.
  static Future<List<ProducaoMov>> movimentos(Producao p) async {
    final rows = await _db
        .from('estoquemov')
        .select('*, lote:estoqueloteid(datavalidade, local:localestoque!fk_estoquelote_localestoque(nome), $_estoque)')
        .eq('producaoid', p.id)
        .order('estoquemovid', ascending: true);
    final desfeitos = {for (final r in rows) r['estornodeid']};
    return [
      for (final r in rows)
        if (r['tipo'] != 'E' && (p.cancelada || !desfeitos.contains(r['estoquemovid']))) ProducaoMov.deRow(r),
    ];
  }

  /// Saídas ainda valendo dos lotes que [p] e as bases feitas junto criaram.
  static Future<List<SaidaDaProducao>> saidas(Producao p) async {
    final juntas = await _db.from('producao').select('producaoid').eq('producaopaiid', p.id);
    final ids = {p.id, for (final j in juntas) _int(j['producaoid'])};
    final feitos = await _db.from('estoquemov').select('estoqueloteid').eq('tipo', 'P').inFilter('producaoid', ids.toList());
    if (feitos.isEmpty) return const [];
    final rows = await _db
        .from('estoquemov')
        .select('*, pedido:pedidoid(tipopedido), producao:producaoid(producaopaiid), lote:estoqueloteid($_estoque)')
        .inFilter('estoqueloteid', {for (final f in feitos) _int(f['estoqueloteid'])}.toList())
        .order('estoquemovid', ascending: true);
    final desfeitos = {for (final r in rows) r['estornodeid']};
    return [
      for (final r in rows)
        if (r['tipo'] != 'E' && _num(r['quantidade']) < 0 && !desfeitos.contains(r['estoquemovid']) && !ids.contains(r['producaoid']))
          SaidaDaProducao.deRow(r),
    ];
  }

  /// estoqueid -> quanto 1 unidade usa. null = cadastro incompleto.
  static Future<Map<int, num>?> receita(int estoqueId) async {
    final rows = List<Map<String, dynamic>>.from(await _db.rpc('app_producao_receita', params: {'p_estoqueid': estoqueId}) as List);
    if (rows.isEmpty || rows.any((r) => r['quantidade'] == null)) return null;
    return {for (final r in rows) _int(r['estoqueid']): _num(r['quantidade'])};
  }

  /// Produtos ativos que usam a base [itemId], com a mesma conta de `app_producao_receita`.
  /// Vale também a base que entra em outra receita (biscuit na receita do buche), em qualquer nível.
  static Future<List<UsoDaBase>> produtosDaBase(int itemId) async {
    void somar(Map<int, num?> mapa, int id, num? q) =>
        mapa[id] = mapa.containsKey(id) ? (mapa[id] == null || q == null ? null : mapa[id]! + q) : q;

    final item = await _db.from('item').select('receitaid').eq('itemid', itemId).single();
    // receitaid -> quanto da base vai em 1 unidade do que ela rende. null = cadastro incompleto.
    final total = <int, num?>{};
    var nivel = <int, num?>{_int(item['receitaid']): 1};
    // O banco não deixa uma receita usar a si mesma; o limite é só uma garantia.
    for (var i = 0; nivel.isNotEmpty && i < 20; i++) {
      for (final MapEntry(:key, :value) in nivel.entries) {
        somar(total, key, value);
      }
      final itens = await _db.from('item').select('itemid, receitaid').inFilter('receitaid', nivel.keys.toList());
      final ids = [for (final x in itens) _int(x['itemid'])];
      if (ids.isEmpty) break;
      final porItem = {for (final x in itens) _int(x['itemid']): nivel[_int(x['receitaid'])]};
      final (ingredientes, materiais) = await (
        _db.from('ingrediente').select('receitaid, itemid, quantidade:quantidadegrama, receita:receitaid(qtdreceita)').inFilter('itemid', ids),
        _db.from('material').select('receitaid, itemid, quantidade, receita:receitaid(qtdreceita)').inFilter('itemid', ids),
      ).wait;
      final acima = <int, num?>{};
      for (final x in [...ingredientes, ...materiais]) {
        final rende = _num((x['receita'] as Map?)?['qtdreceita']);
        final usa = _num(x['quantidade']);
        final daBase = porItem[_int(x['itemid'])];
        somar(acima, _int(x['receitaid']), rende <= 0 || usa <= 0 || daBase == null ? null : usa / rende * daBase);
      }
      nivel = acima;
    }

    final rows = await _db
        .from('produtoreceita')
        .select('produtoid, receitaid, quantidadereceita, produto:produtoid(nome, status, tipo, qtdproduzida)')
        .inFilter('receitaid', total.keys.toList());
    final nomes = <int, String>{};
    final usos = <int, num?>{};
    for (final x in rows) {
      final produto = x['produto'] as Map?;
      if (produto == null || produto['status'] == 'I' || produto['tipo'] == 'R') continue;
      final id = _int(x['produtoid']);
      final rende = _num(produto['qtdproduzida']);
      final usa = _num(x['quantidadereceita']);
      final daBase = total[_int(x['receitaid'])];
      nomes[id] = '${produto['nome']}';
      somar(usos, id, rende <= 0 || usa <= 0 || daBase == null ? null : usa / rende * daBase);
    }
    return [for (final MapEntry(:key, :value) in usos.entries) UsoDaBase(key, nomes[key]!, value)]
      ..sort((a, b) => semAcentoMinusculo(a.nome).compareTo(semAcentoMinusculo(b.nome)));
  }

  /// O que falta no estoque de hoje (sem os vencidos) para fazer [quantidade]. A base
  /// que falta entra na lista, e os ingredientes para fazê-la são somados aos demais.
  static Future<List<FaltaProducao>> faltas(int empresaId, int estoqueId, num quantidade) async {
    final (itens, lotes) = await (EstoqueService.listar(empresaId, produtos: false), EstoqueService.lotes(empresaId)).wait;
    final linhas = {for (final e in itens) e.id: e};
    final resta = {for (final e in linhas.values) e.id: e.saldo};
    final receitas = <int, Map<int, num>?>{};
    final usos = <int, FaltaProducao>{};

    Future<bool> usar(int id, num q) async {
      final receita = receitas.containsKey(id) ? receitas[id] : receitas[id] = await ProducaoService.receita(id);
      if (receita == null) return false;
      for (final MapEntry(key: filho, value: porUnidade) in receita.entries) {
        final linha = linhas[filho];
        if (linha == null) continue;
        final pede = porUnidade * q;
        final uso = usos[filho] ??= FaltaProducao(linha);
        final sai = math.min(resta[filho]!, pede);
        resta[filho] = resta[filho]! - sai;
        uso.necessario += pede;
        uso.falta += pede - sai;
        if (linha.ehBase && arredondarQuantidade(pede - sai) > 0 && !await usar(filho, pede - sai)) uso.semReceita = true;
      }
      return true;
    }

    if (!await usar(estoqueId, quantidade)) throw StateError('receita incompleta');
    final r = [
      for (final u in usos.values)
        if (arredondarQuantidade(u.falta) > 0)
          u
            ..necessario = arredondarQuantidade(u.necessario)
            ..falta = arredondarQuantidade(u.falta),
    ]..sort((a, b) => semAcentoMinusculo(a.linha.nome).compareTo(semAcentoMinusculo(b.linha.nome)));

    for (final u in r) {
      u.vencidos = [for (final l in lotes) if (l.estoqueId == u.linha.id && l.vencido) l];
    }

    final comprar = {for (final u in r) if (!u.linha.ehBase) u.linha.itemId!: u};
    if (comprar.isEmpty) return r;
    final embalagens = await _db
        .from('embalagemcompra')
        .select(EmbalagemCompraService.select)
        .inFilter('itemid', comprar.keys.toList())
        .eq('status', 'A')
        .order('embalagemcompraid');
    for (final MapEntry(key: itemId, value: u) in comprar.entries) {
      u.pacotes = pacotes([for (final e in embalagens) if (_int(e['itemid']) == itemId) e], u.falta);
    }
    return r;
  }

  /// Embalagens inteiras para chegar a [falta], uma opção por tamanho.
  static List<PacoteCompra> pacotes(List<Map<String, dynamic>> embalagens, num falta) {
    final tamanhos = <String, ({int quantidade, num gasto, Set<String> marcas})>{};
    for (final e in embalagens) {
      final rende = EmbalagemCompraService.qtdUsoPorEmbalagem(e) ?? 0;
      if (rende <= 0) continue;
      // A folga evita 1 pacote a mais por arredondamento (ex.: 3,0000000001).
      final n = math.max(1, (falta / rende - 1e-6).ceil());
      final preco = _num(e['precoembalagem']);
      final gasto = preco > 0 ? preco * n : double.infinity;
      final tamanho = EmbalagemCompraService.tamanho(e);
      final marca = EmbalagemCompraService.marcaNome(e);
      final outro = tamanhos['$tamanho|$n'];
      tamanhos['$tamanho|$n'] = (
        quantidade: n,
        gasto: math.min(gasto, outro?.gasto ?? double.infinity),
        marcas: {...?outro?.marcas, if (marca.isNotEmpty) marca},
      );
    }
    final ordem = tamanhos.entries.toList()..sort((a, b) => a.value.gasto.compareTo(b.value.gasto));
    return [for (final t in ordem) PacoteCompra(t.value.quantidade, t.key.split('|').first, t.value.marcas.join(', '))];
  }

  /// Guarda o que vai ser feito, sem mexer no estoque.
  static Future<void> registrar(PreparoProducao p, {required DateTime data, required String observacao}) => _db.rpc(
        'app_producao_registrar',
        params: {'p_estoqueid': p.linha.id, 'p_data': _iso(data), 'p_quantidade': p.prevista, 'p_observacao': observacao},
      );

  /// Corrige data, quantidade e observação da registrada, sem mexer no estoque.
  static Future<void> editar(int producaoId, PreparoProducao p, {required DateTime data, required String observacao}) => _db.rpc(
        'app_producao_editar',
        params: {'p_producaoid': producaoId, 'p_data': _iso(data), 'p_quantidade': p.prevista, 'p_observacao': observacao},
      );

  /// Marca como produzida: baixa o que foi usado e cria os lotes de [principal] e das
  /// bases feitas junto. Ou grava tudo, ou nada.
  static Future<void> produzir(int producaoId, PreparoProducao principal, {required DateTime data, required String observacao}) =>
      _db.rpc('app_producao_produzir', params: {
        'p_producaoid': producaoId,
        'p_data': _iso(data),
        'p_observacao': observacao,
        'p_producoes': [
          for (final p in principal.emOrdem)
            {
              'estoqueid': p.linha.id,
              'prevista': p.prevista,
              'produzida': p.produzida,
              'usos': [
                for (final u in p.usos)
                  {
                    'estoqueid': u.linha.id,
                    'quantidade': u.necessario,
                    'lotes': [for (final x in u.partes) {'id': x.lote?.id, 'quantidade': x.quantidade, 'descarte': x.descarte}],
                  },
              ],
              'entradas': [
                if (p.produzida > 0)
                  for (final e in p.entradas)
                    if (e.quantidade > 0)
                      {'local': e.localId, 'quantidade': e.quantidade, 'validade': e.validade == null ? null : _iso(e.validade!)},
              ],
            },
        ],
      });

  /// Volta para registrada e desfaz o que mudou no estoque. Só administrador.
  static Future<void> voltar(int producaoId) => _db.rpc('app_producao_voltar', params: {'p_producaoid': producaoId});

  static Future<void> cancelar(int producaoId) => _db.rpc('app_producao_cancelar', params: {'p_producaoid': producaoId});
}
