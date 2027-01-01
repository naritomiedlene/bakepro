import 'package:bakepro/services/totaldespesas_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Códigos das tabelas de estoque (sql/estoque.sql).
class EstoqueCodigos {
  const EstoqueCodigos._();

  static const conservacoes = {'A': 'Ambiente', 'D': 'Adega', 'G': 'Geladeira', 'F': 'Freezer'};

  static IconData conservacaoIcon(String c) => switch (c) {
        'D' => Icons.wine_bar_rounded,
        'G' => Icons.kitchen_rounded,
        'F' => Icons.ac_unit_rounded,
        _ => Icons.shelves,
      };

  static const tiposMov = {
    'I': 'Contagem inicial',
    'C': 'Compra',
    'P': 'Produção',
    'U': 'Uso na produção',
    'V': 'Pedido embalado',
    'D': 'Perda',
    'A': 'Ajuste',
    'E': 'Estorno',
    'T': 'Mudança de local',
    'L': 'Correção do lote',
  };

  static const motivoVencido = 'V';
  static const motivoOutro = 'O';
  static const motivosPerda = {'V': 'Vencido', 'S': 'Sobra descongelada', 'Q': 'Quebra ou estrago', 'O': 'Outro'};
}

int _int(Object? v) => (v as num).toInt();
num _num(Object? v) => parsePtBrNumber(v) ?? 0;
DateTime? _data(Object? v) => v == null ? null : DateTime.parse(v.toString());
String? _iso(DateTime? d) =>
    d == null ? null : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Hoje, sem a hora.
DateTime hojeSemHora() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

/// Quantidade em pt-BR sem zeros à toa: 1500 -> "1.500"; 0.25 -> "0,25".
String formatarQuantidade(num v) {
  final [inteiro, casas] = formatPtBrMoneyThousands(v, decimalDigits: 4).split(',');
  final c = casas.replaceFirst(RegExp(r'0+$'), '');
  return c.isEmpty ? inteiro : '$inteiro,$c';
}

/// Um item, base pronta ou produto na tela de estoque.
class EstoqueLinha {
  EstoqueLinha.deRow(Map<String, dynamic> r, Map<String, dynamic>? saldos)
      : id = _int(r['estoqueid']),
        itemId = (r['itemid'] as num?)?.toInt(),
        produtoId = (r['produtoid'] as num?)?.toInt(),
        ehProduto = r['produtoid'] != null,
        ehBase = (r['item'] as Map?)?['receitaid'] != null,
        ativo = (r['produto'] as Map?)?['status'] != 'I',
        nome = '${((r['produto'] ?? r['item']) as Map?)?['nome'] ?? ''}',
        descricao = '${(r['produto'] as Map?)?['descricao'] ?? ''}'.trim(),
        unidade = r['produtoid'] != null ? 'un' : '${((r['item'] as Map?)?['unidade'] as Map?)?['unidade'] ?? ''}',
        grupo = r['produtoid'] != null
            ? '${((r['produto'] as Map?)?['categoria'] as Map?)?['nome'] ?? 'Sem categoria'}'
            : (r['item'] as Map?)?['receitaid'] != null
                ? 'Base pronta'
                : '${((r['item'] as Map?)?['tipoitem'] as Map?)?['nome'] ?? 'Sem tipo'}',
        rateioPorUnidade = _rateio((r['produto'] as Map?)?['categoria'] as Map?),
        controlaValidade = r['controlavalidade'] == true,
        conservacao = '${r['conservacao'] ?? 'A'}',
        dias = {
          'A': (r['diasambiente'] as num?)?.toInt(),
          'D': (r['diasadega'] as num?)?.toInt(),
          'G': (r['diasgeladeira'] as num?)?.toInt(),
          'F': (r['diasfreezer'] as num?)?.toInt(),
        },
        minimo = _num(r['estoqueminimo']),
        seguranca = _num(r['estoqueseguranca']),
        saldo = _num(saldos?['saldo']),
        vencido = _num(saldos?['vencido']),
        reservado = _num(saldos?['reservado']),
        disponivel = _num(saldos?['disponivel']),
        proximaValidade = _data(saldos?['proximavalidade']);

  /// Mesma conta da Precificação: % de rateio ÷ produção do mês da categoria.
  static num _rateio(Map? categoria) {
    final percentual = _num(categoria?['percentualrateiodespesa']);
    final producao = _num(categoria?['quantidadeproducaomes']);
    return percentual <= 0 || producao <= 0 ? 0 : percentual / 100 / producao;
  }

  final int id;

  /// null = produto.
  final int? itemId;

  /// null = item.
  final int? produtoId;
  final bool ehProduto;

  /// Item feito aqui (receita que virou item).
  final bool ehBase;
  final bool ativo;
  final String nome;

  /// Do cadastro do produto; vazia para item.
  final String descricao;
  final String unidade;

  /// Tipo do item ou categoria do produto, para o filtro.
  final String grupo;

  /// Parte das despesas do mês que cabe a 1 unidade do produto (0 = categoria sem rateio, ou item).
  final num rateioPorUnidade;
  final bool controlaValidade;
  final String conservacao;

  /// Prazo de validade, em dias, por conservação (null = não informado).
  final Map<String, int?> dias;
  final num minimo;
  final num seguranca;

  /// Dentro da validade.
  final num saldo;
  final num vencido;
  final num reservado;
  final num disponivel;
  final DateTime? proximaValidade;

  /// "Geladeira: 7 dias de validade"; só o nome quando não há prazo.
  String get conservacaoComPrazo {
    final nome = EstoqueCodigos.conservacoes[conservacao]!;
    final d = controlaValidade ? dias[conservacao] : null;
    return d == null ? nome : '$nome: $d ${d == 1 ? 'dia' : 'dias'} de validade';
  }

  bool get abaixoDoMinimo => minimo > 0 && disponivel < minimo;
  bool venceEmBreve(int diasAviso) =>
      proximaValidade != null && !proximaValidade!.isAfter(hojeSemHora().add(Duration(days: diasAviso)));

  /// "1.500 g".
  String qtd(num v) => '${formatarQuantidade(v)} $unidade'.trim();
}

/// O que o botão Zerar estoque apaga.
typedef ResumoZerar = ({int lotes, int comSaldo, int movimentacoes});

class LocalEstoque {
  LocalEstoque.deRow(Map<String, dynamic> r)
      : id = _int(r['localestoqueid']),
        nome = '${r['nome'] ?? ''}',
        conservacao = '${r['conservacao'] ?? 'A'}',
        ativo = r['status'] != 'I';

  final int id;
  final String nome;
  final String conservacao;
  final bool ativo;

  /// "Freezer 2 (Freezer)"; só o nome quando os dois são iguais.
  String get rotulo {
    final c = EstoqueCodigos.conservacoes[conservacao]!;
    return nome.toLowerCase() == c.toLowerCase() ? nome : '$nome ($c)';
  }
}

class LoteEstoque {
  LoteEstoque.deRow(Map<String, dynamic> r)
      : id = _int(r['estoqueloteid']),
        estoqueId = _int(r['estoqueid']),
        local = LocalEstoque.deRow(Map<String, dynamic>.from(r['local'] as Map)),
        fabricacao = _data(r['datafabricacao']),
        validade = _data(r['datavalidade']),
        custo = _num(r['custounitario']),
        saldo = _num(r['saldo']),
        movido = r['loteorigemid'] != null,
        avisoAoMover = r['loteorigemid'] != null
            ? null
            : r['producaoid'] != null
                ? 'Depois de mover, a produção nº ${r['producaoid']} não volta mais para "Registrada". Se ela tiver algum erro, corrija antes.'
                : r['compraitem'] != null
                    ? 'Depois de mover, a compra nº ${(r['compraitem'] as Map)['compraid']} não pode mais ser excluída. Se ela tiver algum erro, corrija antes.'
                    : null,
        origem = [
          if (r['producaoid'] != null)
            'Produção nº ${r['producaoid']}'
          else if (r['compraitem'] != null)
            'Compra nº ${(r['compraitem'] as Map)['compraid']}'
          else if (r['loteorigemid'] == null)
            'Contagem',
          if (r['loteorigemid'] != null) 'veio do lote ${r['loteorigemid']}',
        ].join(' • ');

  final int id;
  final int estoqueId;
  final LocalEstoque local;
  final DateTime? fabricacao;
  final DateTime? validade;
  final num custo;
  final num saldo;

  /// Nasceu de outro lote, ao mudar de local.
  final bool movido;

  /// O que deixa de ser possível quando parte do lote muda de local. Null = nada.
  final String? avisoAoMover;
  final String origem;

  bool get vencido => validade != null && validade!.isBefore(hojeSemHora());

  /// Validade de quem sai hoje deste lote para [para]. Mesma conservação: a mesma. Outra: hoje mais
  /// o prazo dela, sem passar da validade do lote ao sair do freezer. Null = sem prazo em Configurar.
  DateTime? validadeAoMover(EstoqueLinha linha, LocalEstoque para) {
    if (para.conservacao == local.conservacao) return validade;
    final dias = linha.dias[para.conservacao];
    if (!linha.controlaValidade || dias == null) return null;
    final hoje = hojeSemHora();
    final nova = DateTime(hoje.year, hoje.month, hoje.day + dias);
    return local.conservacao == 'F' && !vencido && validade != null && validade!.isBefore(nova) ? validade : nova;
  }
}

/// Lote com a validade diferente do prazo de Configurar. [corrigida] = a data já foi mudada depois da entrada.
typedef LoteValidade = ({LoteEstoque lote, DateTime nova, bool corrigida});

/// Uma linha do histórico.
class MovEstoque {
  MovEstoque.deRow(Map<String, dynamic> r)
      : estoqueId = _int((r['lote'] as Map)['estoqueid']),
        loteId = _int(r['estoqueloteid']),
        tipo = '${r['tipo']}',
        quantidade = _num(r['quantidade']),
        saldoLote = _num(r['saldolote']),
        custo = _num(r['custounitario']),
        motivo = r['motivo']?.toString(),
        observacao = _texto(r),
        pedidoId = (r['pedidoid'] as num?)?.toInt(),
        usuario = '${(r['usuario'] as Map?)?['nome'] ?? ''}',
        data = DateTime.parse('${r['datamov']}').toLocal();

  /// Observação gravada ou, no que veio de uma produção, qual foi e o que ela fez. No estorno,
  /// quem usou o lote devolve e quem fez o lote retira: com o mesmo texto, um parecia repetir o outro.
  static String _texto(Map<String, dynamic> r) {
    final gravada = '${r['observacao'] ?? ''}';
    final producao = r['producao'] as Map?;
    if (producao == null) return gravada;
    final pai = producao['producaopaiid'];
    final estoque = producao['estoque'] as Map?;
    final nome = ((estoque?['produto'] ?? estoque?['item']) as Map?)?['nome'];
    // Base feita junto: a produção que aparece na tela é a principal.
    final qual = pai != null ? 'nº $pai' : 'nº ${producao['producaoid']}${nome == null ? '' : ' ($nome)'}';
    return switch (r['tipo']) {
      'E' when _num(r['quantidade']) > 0 => 'Devolvido: a produção $qual voltou para registrada',
      'E' => 'Retirado: a produção $qual, que fez este lote, voltou para registrada',
      _ => ['Produção $qual', if (gravada.isNotEmpty) gravada].join(' • '),
    };
  }

  final int estoqueId;
  final int loteId;
  final String tipo;
  final num quantidade;
  final num saldoLote;
  final num custo;
  final String? motivo;
  final String observacao;
  final int? pedidoId;
  final String usuario;
  final DateTime data;

  bool get ehPerda => tipo == 'D';
  num get valor => quantidade.abs() * custo;
}

/// Lote que a contagem encontrou e não estava no estoque.
class LoteNovo {
  const LoteNovo({required this.quantidade, required this.localId, this.fabricacao, this.validade});

  final num quantidade;
  final int localId;
  final DateTime? fabricacao;
  final DateTime? validade;
}

class EstoqueService {
  EstoqueService._();

  static SupabaseClient get _db => SupabaseConfig.client;

  /// Mensagem do banco, quando há; senão, [padrao].
  static String mensagem(Object e, String padrao) => e is PostgrestException && e.code == 'BK001' ? e.message : padrao;

  /// Lê todas as páginas (o Supabase devolve no máximo 1000 linhas por vez).
  static Future<List<Map<String, dynamic>>> _todas(PostgrestTransformBuilder<PostgrestList> Function() consulta) async {
    const pagina = 1000;
    final r = <Map<String, dynamic>>[];
    while (true) {
      final parte = await consulta().range(r.length, r.length + pagina - 1);
      r.addAll(parte);
      if (parte.length < pagina) return r;
    }
  }

  /// Itens e bases prontas ou, com [produtos], os produtos fabricados.
  static Future<List<EstoqueLinha>> listar(int empresaId, {required bool produtos}) async {
    final (linhas, saldos) = await (
      _todas(() {
        final q = _db
            .from('estoque')
            .select(produtos
                ? '*, produto:produtoid(nome, descricao, status, categoria:categoriaid(nome, percentualrateiodespesa, quantidadeproducaomes))'
                : '*, item:itemid(nome, receitaid, tipoitem:tipoitemid(nome), unidade:unidadeid(unidade))')
            .eq('empresaid', empresaId);
        return (produtos ? q.not('produtoid', 'is', null) : q.not('itemid', 'is', null)).order('estoqueid');
      }),
      _todas(() => _db
          .from('estoquesaldo')
          .select('estoqueid, saldo, vencido, reservado, disponivel, proximavalidade')
          .eq('empresaid', empresaId)
          .order('estoqueid')),
    ).wait;
    final porId = {for (final s in saldos) _int(s['estoqueid']): s};
    return [
      for (final l in linhas)
        if (EstoqueLinha.deRow(l, porId[_int(l['estoqueid'])]) case final e when e.ativo || e.saldo + e.vencido > 0) e,
    ];
  }

  /// estoqueid -> item ou produto, sem os saldos.
  static Future<Map<int, EstoqueLinha>> porIds(List<int> ids) async {
    if (ids.isEmpty) return const {};
    final rows = await _db
        .from('estoque')
        .select('*, produto:produtoid(nome, status), item:itemid(nome, receitaid, unidade:unidadeid(unidade))')
        .inFilter('estoqueid', ids);
    return {for (final r in rows) _int(r['estoqueid']): EstoqueLinha.deRow(r, null)};
  }

  /// Despesas fixas e variáveis de hoje que cabem a 1 unidade do produto, como na Precificação.
  static Future<num> despesaPorUnidade(int empresaId, EstoqueLinha linha) async {
    if (linha.rateioPorUnidade <= 0) return 0;
    final (fixas, variaveis) = await (
      TotalDespesasService.somarDespesaFixaAtiva(empresaId),
      TotalDespesasService.somarDespesaVariavelAtiva(empresaId),
    ).wait;
    return (fixas + variaveis) * linha.rateioPorUnidade;
  }

  static Future<List<LocalEstoque>> locais(int empresaId) async {
    final rows = await _db.from('localestoque').select().eq('empresaid', empresaId).order('nome');
    return [for (final r in rows) LocalEstoque.deRow(r)];
  }

  /// Lotes com saldo, o que vence primeiro antes. [estoqueId] null = todos.
  static Future<List<LoteEstoque>> lotes(int empresaId, {int? estoqueId}) async {
    final rows = await _todas(() {
      var q = _db
          .from('estoquelote')
          // Pelo nome da ligação: ela usa duas colunas (local + empresa), e o PostgREST não aceita só a coluna.
          .select('*, local:localestoque!fk_estoquelote_localestoque(localestoqueid, nome, conservacao, status), compraitem:compraitemid(compraid)')
          .eq('empresaid', empresaId)
          .gt('saldo', 0);
      if (estoqueId != null) q = q.eq('estoqueid', estoqueId);
      return q.order('datavalidade', ascending: true, nullsFirst: false).order('estoqueloteid', ascending: true);
    });
    return [for (final r in rows) LoteEstoque.deRow(r)];
  }

  /// Quanto será apagado ao zerar o estoque da empresa.
  static Future<ResumoZerar> resumoZerar(int empresaId) async {
    final [lotes, comSaldo, movimentacoes] = await Future.wait([
      _db.from('estoquelote').count(CountOption.exact).eq('empresaid', empresaId).then((n) => n),
      _db.from('estoquelote').count(CountOption.exact).eq('empresaid', empresaId).gt('saldo', 0).then((n) => n),
      _db.from('estoquemov').count(CountOption.exact).eq('empresaid', empresaId).then((n) => n),
    ]);
    return (lotes: lotes, comSaldo: comSaldo, movimentacoes: movimentacoes);
  }

  static const limiteHistorico = 500;

  /// Movimentações do período, as mais recentes antes (até [limiteHistorico]).
  static Future<List<MovEstoque>> historico(int empresaId, {required DateTime de, required DateTime ate, required bool produtos, int? estoqueId}) async {
    var q = _db
        .from('estoquemov')
        .select('*, usuario:usuarioid(nome), lote:estoqueloteid!inner(estoqueid, estoque:estoqueid!inner(produtoid)), '
            'producao:producaoid(producaoid, producaopaiid, estoque:estoqueid(item:itemid(nome), produto:produtoid(nome)))')
        .eq('empresaid', empresaId)
        .gte('datamov', DateTime(de.year, de.month, de.day).toUtc().toIso8601String())
        .lt('datamov', DateTime(ate.year, ate.month, ate.day + 1).toUtc().toIso8601String());
    if (estoqueId != null) {
      q = q.eq('lote.estoqueid', estoqueId);
    } else {
      q = produtos ? q.not('lote.estoque.produtoid', 'is', null) : q.filter('lote.estoque.produtoid', 'is', null);
    }
    final rows = await q.order('estoquemovid', ascending: false).limit(limiteHistorico);
    return [for (final r in rows) MovEstoque.deRow(r)];
  }

  /// Grava a mesma configuração em todos os [estoqueIds], de uma vez. Null = não muda essa parte.
  static Future<void> configurar(
    List<int> estoqueIds, {
    ({bool controla, String conservacao, Map<String, int?> dias})? validade,
    ({num minimo, num seguranca})? quantidades,
  }) async {
    final rows = await _db.from('estoque').update({
      if (validade != null) ...{
        'controlavalidade': validade.controla,
        'conservacao': validade.conservacao,
        'diasambiente': validade.dias['A'],
        'diasadega': validade.dias['D'],
        'diasgeladeira': validade.dias['G'],
        'diasfreezer': validade.dias['F'],
      },
      if (quantidades != null) ...{
        'estoqueminimo': quantidades.minimo,
        'estoqueseguranca': quantidades.seguranca,
      },
    }).inFilter('estoqueid', estoqueIds).select('estoqueid');
    if (rows.length != estoqueIds.length) throw StateError('${rows.length} de ${estoqueIds.length} linhas alteradas');
  }

  /// Só o nome e a descrição; descrição vazia grava null.
  static Future<void> editarProduto(int empresaId, int produtoId, {required String nome, required String descricao}) async {
    final rows = await _db
        .from('produto')
        .update({'nome': nome, 'descricao': descricao.isEmpty ? null : descricao})
        .eq('produtoid', produtoId)
        .eq('empresaid', empresaId)
        .select('produtoid');
    if (rows.isEmpty) throw StateError('nenhuma linha alterada');
  }

  static bool nomeRepetido(Object e) => e is PostgrestException && e.code == '23505';

  /// [contados]: (lote como a tela mostrava, quantidade contada).
  static Future<void> contar(int estoqueId, {required List<(LoteEstoque, num)> contados, required List<LoteNovo> novos}) =>
      _db.rpc('app_estoque_contar', params: {
        'p_estoqueid': estoqueId,
        'p_lotes': [
          for (final (l, n) in contados) {'id': l.id, 'saldo': l.saldo, 'contado': n},
        ],
        'p_novos': [
          for (final n in novos)
            {'quantidade': n.quantidade, 'local': n.localId, 'fabricacao': _iso(n.fabricacao), 'validade': _iso(n.validade)},
        ],
      });

  static Future<void> perda(int loteId, {required num quantidade, required String motivo, required String observacao}) =>
      _db.rpc('app_estoque_perda', params: {'p_loteid': loteId, 'p_quantidade': quantidade, 'p_motivo': motivo, 'p_observacao': observacao});

  static Future<void> corrigirLote(int loteId, {required DateTime? validade, required int localId}) =>
      _db.rpc('app_estoque_corrigir_lote', params: {'p_loteid': loteId, 'p_validade': _iso(validade), 'p_localid': localId});

  /// Lotes com saldo cuja validade não é a fabricação mais o prazo novo ([dias], por conservação).
  /// Ficam fora os sem data de fabricação (compras) e os que mudaram de local: neles o prazo
  /// conta do dia da mudança. [linha] traz os prazos de antes.
  /// `semPrazo`: lotes sem validade guardados em uma conservação sem prazo; nada a calcular.
  static Future<({List<LoteValidade> fora, List<LoteEstoque> semPrazo})> lotesForaDoPrazo(int empresaId, EstoqueLinha linha, Map<String, int?> dias) async {
    final fora = <(LoteEstoque, DateTime)>[];
    final semPrazo = <LoteEstoque>[];
    for (final l in await lotes(empresaId, estoqueId: linha.id)) {
      final f = l.fabricacao, d = dias[l.local.conservacao];
      if (f == null || l.movido) continue;
      if (d == null) {
        if (l.validade == null) semPrazo.add(l);
        continue;
      }
      final nova = DateTime(f.year, f.month, f.day + d);
      if (l.validade != nova) fora.add((l, nova));
    }
    if (fora.isEmpty) return (fora: const <LoteValidade>[], semPrazo: semPrazo);
    final rows = await _db
        .from('estoquemov')
        .select('estoqueloteid')
        .eq('tipo', 'L')
        .like('observacao', 'Validade:%')
        .inFilter('estoqueloteid', [for (final (l, _) in fora) l.id]);
    final mudados = {for (final r in rows) _int(r['estoqueloteid'])};
    final lista = <LoteValidade>[
      for (final (l, nova) in fora)
        (
          lote: l,
          nova: nova,
          // Se a data bate com o prazo de antes, foi ele que a definiu, e não o usuário.
          corrigida: mudados.contains(l.id) &&
              switch (linha.dias[l.local.conservacao]) {
                null => true,
                final antes => l.validade != DateTime(l.fabricacao!.year, l.fabricacao!.month, l.fabricacao!.day + antes),
              },
        ),
    ];
    return (fora: lista, semPrazo: semPrazo);
  }

  /// Parte de um lote (ou todo ele) vai para outro local, em um lote novo (sql/estoque_mover_lote.sql).
  static Future<void> mover(int loteId, {required num quantidade, required int localId, required DateTime? validade}) async =>
      await _db.rpc('app_estoque_mover',
          params: {'p_loteid': loteId, 'p_quantidade': quantidade, 'p_localid': localId, 'p_validade': _iso(validade)});
}
