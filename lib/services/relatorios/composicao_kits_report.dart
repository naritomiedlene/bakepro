import 'package:bakepro/services/produto_revenda_service.dart';
import 'dart:math' as math;

import 'package:bakepro/services/relatorios/receita_pdf_report.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Kit escolhido na tela do relatório, com a quantidade a produzir.
class ComposicaoKitPedido {
  const ComposicaoKitPedido({required this.kitId, required this.nome, required this.quantidade, this.classificacao});
  final int kitId;
  final String nome;
  final num quantidade;
  final String? classificacao;
}

/// Produto dentro de um kit: quantidade por kit e total para os kits pedidos.
class ComposicaoProdutoNoKit {
  const ComposicaoProdutoNoKit({required this.produto, this.codigo, required this.porKit, required this.total});
  final String produto;
  final String? codigo;
  final num porKit;
  final num total;
}

/// Total de um produto somando todos os kits.
class ComposicaoProdutoTotal {
  ComposicaoProdutoTotal({required this.produto, this.codigo});
  final String produto;
  final String? codigo;
  num total = 0;

  /// Produto de revenda: comprado pronto, sem receitas.
  bool revenda = false;
  final List<ComposicaoReceitaDoProduto> receitas = [];

  /// "Qtde produzida" do cadastro do produto (ex.: 30 macarons).
  num? qtdProduzida;

  /// Itens (por itemid) usados nas receitas do produto, para o [total] a
  /// produzir; os feitos por uma receita trazem os itens dela dentro.
  final Map<int, ComposicaoItemProduto> itens = {};

  num get custoItens => itens.values.fold<num>(0, (a, i) => a + (i.custo ?? 0));

  num get custoNoProduto => receitas.fold<num>(0, (a, r) => a + (r.custoNoProduto ?? 0));
  num get custo => receitas.fold<num>(0, (a, r) => a + (r.custo ?? 0));
}

/// Item de um produto. Quando é feito por uma receita (ex.: biscuit), o custo
/// é a soma dos [itens] dela.
class ComposicaoItemProduto {
  ComposicaoItemProduto({required this.nome, this.unidade, num? custoUnitario, this.base = false, this.produzido = false}) : _custoUnitario = custoUnitario;
  final String nome;
  final String? unidade;
  final num? _custoUnitario;

  /// Feito por uma receita (receita base).
  final bool base;

  /// "Produzido pela empresa" ainda sem receita ligada (marcado com *).
  final bool produzido;
  num quantidade = 0;
  final Map<int, ComposicaoItemProduto> itens = {};

  num? get custo {
    if (base) return itens.isEmpty ? null : itens.values.fold<num>(0, (a, i) => a + (i.custo ?? 0));
    return _custoUnitario == null ? null : quantidade * _custoUnitario;
  }

  num? get custoUnitario => !base ? _custoUnitario : (custo == null || quantidade <= 0 ? null : custo! / quantidade);

  /// Este item e, logo abaixo, os itens da receita dele (com o nível do recuo).
  List<(ComposicaoItemProduto, int)> linhas([int nivel = 0]) =>
      [(this, nivel), for (final i in emOrdem(itens)) ...i.linhas(nivel + 1)];

  static List<ComposicaoItemProduto> emOrdem(Map<int, ComposicaoItemProduto> itens) =>
      itens.values.toList()..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
}

/// Receita de um produto: quantidade e custo dela no produto (para toda a
/// "Qtde produzida" dele) e a parte necessária para os kits.
class ComposicaoReceitaDoProduto {
  const ComposicaoReceitaDoProduto({
    required this.nome,
    this.unidade,
    required this.qtdNoProduto,
    this.custoNoProduto,
    required this.fracao,
  });
  final String nome;
  final String? unidade;
  final num qtdNoProduto;

  /// Custo da receita ÷ rendimento × quantidade no produto.
  final num? custoNoProduto;

  /// Quantidade do produto nos kits ÷ quantidade produzida (ex.: 2 ÷ 30).
  final num fracao;

  num get quantidade => qtdNoProduto * fracao;
  num? get custo => custoNoProduto == null ? null : custoNoProduto! * fracao;
}

/// Receita a preparar: quantidade necessária na unidade da receita.
class ComposicaoReceita {
  ComposicaoReceita({required this.nome, this.unidade, this.rendimento});
  final String nome;
  final String? unidade;
  final num? rendimento;
  num quantidade = 0;

  /// 0 = usada direto nos produtos; 1 ou mais = usada como item dentro de outra receita.
  int nivel = 0;

  /// Quantas receitas inteiras (quantidade ÷ rendimento).
  num? get vezes => (rendimento == null || rendimento! <= 0) ? null : quantidade / rendimento!;
}

/// Unidades de medida; as demais (unid, caixa, rolo...) são de contagem.
const _unidadesDeMedida = {'g', 'kg', 'mg', 'ml', 'l', 'm', 'cm', 'mm'};

/// Onde um item é usado: uma receita (ou, nas embalagens, um kit; na revenda, um produto).
class ComposicaoUso {
  ComposicaoUso.receita(ComposicaoReceita this.receita)
      : nome = receita.nome,
        kits = null;
  ComposicaoUso.kit({required this.nome, required num this.kits}) : receita = null;
  ComposicaoUso.produto({required this.nome, required num quantidade})
      : receita = null,
        kits = quantidade;

  final String nome;
  final ComposicaoReceita? receita;
  final num? kits;

  /// Quantidade do item neste uso, na unidade de uso do item.
  num quantidade = 0;

  /// Nº de receitas a preparar (ou de kits, ou de produtos na revenda).
  num? get vezes => receita == null ? kits : receita!.vezes;
}

/// Item comprado necessário, na unidade de uso, com a conversão para a
/// unidade em que é comprado/contado (ex.: suco de limão em g → limões).
class ComposicaoItem {
  ComposicaoItem({
    required this.nome,
    this.produzido = false,
    this.unidadeUso,
    this.unidadeConteudo,
    this.unidadeCompra,
    this.conteudoItem,
    this.fatorConversao,
    this.custoUnitario,
  });

  final String nome;

  /// Item "Produzido pela empresa" ainda sem receita ligada: entra como item
  /// pronto (os ingredientes dele não são abertos).
  final bool produzido;
  final String? unidadeUso;
  final String? unidadeConteudo;
  final String? unidadeCompra;
  final num? conteudoItem;
  final num? fatorConversao;
  final num? custoUnitario;
  num quantidade = 0;

  /// Quantidade por receita (ou kit); a soma é [quantidade].
  final Map<int, ComposicaoUso> usos = {};

  num? get custo => custoUnitario == null ? null : quantidade * custoUnitario!;

  /// Quantidade convertida, quando o item é comprado numa unidade diferente
  /// da de uso:
  /// - conteúdo em outra unidade (ovo: 1 unid = 50 g; farinha: 1 kg = 1000 g):
  ///   quantidade ÷ fator de conversão, na unidade do conteúdo;
  /// - comprado por unidade com conteúdo na unidade de uso (limão: 1 unid =
  ///   6 g de raspas): quantidade ÷ (conteúdo × fator), na unidade de compra.
  ({num qtd, String unidade})? get convertida {
    final uso = unidadeUso?.toLowerCase();
    final fator = fatorConversao;
    if (fator == null || fator <= 0) return null;
    final conteudo = unidadeConteudo;
    if (conteudo != null && conteudo.toLowerCase() != uso) return (qtd: quantidade / fator, unidade: conteudo);
    final compra = unidadeCompra;
    final porItem = conteudoItem;
    if (compra != null && compra.toLowerCase() != uso && compra != conteudo && porItem != null && porItem > 0) {
      return (qtd: quantidade / (porItem * fator), unidade: compra);
    }
    return null;
  }

  /// true quando a conversão é para uma unidade de contagem (unid, caixa...):
  /// o relatório mostra essa quantidade (arredondada para cima) no lugar da de uso.
  bool get emContagem {
    final c = convertida;
    return c != null && !_unidadesDeMedida.contains(c.unidade.toLowerCase());
  }
}

/// Tudo que o relatório mostra.
class ComposicaoKitsDados {
  final List<ComposicaoKitPedido> kits = [];

  /// Produtos de cada kit (na ordem dos kits).
  final Map<int, List<ComposicaoProdutoNoKit>> produtosPorKit = {};
  final List<ComposicaoProdutoTotal> produtos = [];
  final List<ComposicaoReceita> receitas = [];

  /// Itens por grupo: Ingredientes, Materiais de preparo, Embalagens do kit.
  final Map<String, List<ComposicaoItem>> itens = {};
  final List<String> avisos = [];
}

/// Relatório "Composição de kits": para uma quantidade de cada kit, os
/// produtos a produzir, as receitas a preparar e os itens necessários.
/// Itens feitos por uma receita (`item.receitaid`) são abertos até os
/// ingredientes comprados.
class ComposicaoKitsReport {
  static const grupoIngredientes = 'Ingredientes';
  static const grupoMateriais = 'Materiais de preparo';
  static const grupoEmbalagens = 'Embalagens do kit';
  static const grupoRevenda = 'Itens de revenda';

  static const _itemSelect =
      'itemid,nome,origem,receitaid,custounitario,conteudoitem,fatorconversao,'
      'unidade:unidadeid(unidade),compraunidade:compraunidadeid(unidade),conteudounidade:conteudounidadeid(unidade)';

  static Future<ComposicaoKitsDados> carregar(List<ComposicaoKitPedido> pedidos) async {
    final client = SupabaseConfig.client;
    final dados = ComposicaoKitsDados()..kits.addAll(pedidos.where((k) => k.quantidade > 0));
    final kitIds = dados.kits.map((k) => k.kitId).toList();
    if (kitIds.isEmpty) return dados;

    final base = await Future.wait([
      client.from('kitproduto').select('kitid,produtoid,quantidade,produto:produtoid(codigo,nome,qtdproduzida)').inFilter('kitid', kitIds),
      client.from('kitembalagem').select('kitid,quantidade,item:itemid($_itemSelect)').inFilter('kitid', kitIds),
    ]);
    final kitProdutos = base[0].cast<Map<String, dynamic>>();
    final kitEmbalagens = base[1].cast<Map<String, dynamic>>();

    // Produtos por kit e total por produto.
    final qtdKit = {for (final k in dados.kits) k.kitId: k.quantidade};
    final totalPorProduto = <int, ComposicaoProdutoTotal>{};
    final qtdProduzida = <int, num?>{};
    for (final k in dados.kits) {
      final linhas = <ComposicaoProdutoNoKit>[];
      for (final kp in kitProdutos.where((r) => _int(r['kitid']) == k.kitId)) {
        final pid = _int(kp['produtoid']);
        final porKit = parsePtBrNumber(kp['quantidade']) ?? 0;
        if (pid == null || porKit <= 0) continue;
        final nome = _rel(kp['produto'], 'nome') ?? 'Produto #$pid';
        final codigo = _rel(kp['produto'], 'codigo');
        qtdProduzida[pid] = parsePtBrNumber(_rel(kp['produto'], 'qtdproduzida'));
        linhas.add(ComposicaoProdutoNoKit(produto: nome, codigo: codigo, porKit: porKit, total: porKit * k.quantidade));
        totalPorProduto.putIfAbsent(pid, () => ComposicaoProdutoTotal(produto: nome, codigo: codigo)).total += porKit * k.quantidade;
      }
      linhas.sort((a, b) => a.produto.toLowerCase().compareTo(b.produto.toLowerCase()));
      dados.produtosPorKit[k.kitId] = linhas;
    }
    dados.produtos
      ..addAll(totalPorProduto.values)
      ..sort((a, b) => a.produto.toLowerCase().compareTo(b.produto.toLowerCase()));

    // Receitas dos produtos.
    final produtoReceitas = totalPorProduto.isEmpty
        ? const <Map<String, dynamic>>[]
        : (await client
                .from('produtoreceita')
                .select('produtoid,receitaid,quantidadereceita')
                .inFilter('produtoid', totalPorProduto.keys.toList()))
            .cast<Map<String, dynamic>>();

    // Carrega receitas, ingredientes e materiais; as receitas dos itens
    // ligados entram nas rodadas seguintes.
    final receitas = <int, Map<String, dynamic>>{};
    final ingredientes = <int, List<Map<String, dynamic>>>{};
    final materiais = <int, List<Map<String, dynamic>>>{};
    var pendentes = produtoReceitas.map((pr) => _int(pr['receitaid'])).whereType<int>().toSet();
    for (final e in kitEmbalagens) {
      final rid = _int((e['item'] as Map?)?['receitaid']);
      if (rid != null) pendentes.add(rid);
    }
    var rodadas = 0;
    while (pendentes.isNotEmpty && rodadas++ < 20) {
      final ids = pendentes.toList();
      final res = await Future.wait([
        client.from('receita').select('receitaid,nome,qtdreceita,custoreceita,unidade:unidadeid(unidade)').inFilter('receitaid', ids),
        client.from('ingrediente').select('receitaid,quantidadegrama,item:itemid($_itemSelect)').inFilter('receitaid', ids),
        client.from('material').select('receitaid,quantidade,item:itemid($_itemSelect)').inFilter('receitaid', ids),
      ]);
      for (final r in res[0].cast<Map<String, dynamic>>()) {
        final id = _int(r['receitaid']);
        if (id != null) receitas[id] = r;
      }
      for (final r in res[1].cast<Map<String, dynamic>>()) {
        final id = _int(r['receitaid']);
        if (id != null) ingredientes.putIfAbsent(id, () => []).add(r);
      }
      for (final r in res[2].cast<Map<String, dynamic>>()) {
        final id = _int(r['receitaid']);
        if (id != null) materiais.putIfAbsent(id, () => []).add(r);
      }
      final novas = <int>{};
      for (final linha in [...res[1], ...res[2]]) {
        final rid = _int((linha['item'] as Map?)?['receitaid']);
        if (rid != null && !receitas.containsKey(rid)) novas.add(rid);
      }
      pendentes = novas.difference(ids.toSet());
    }

    // Explosão: produtos → receitas → ingredientes (abrindo itens ligados).
    final receitasAcc = <int, ComposicaoReceita>{};
    final itensAcc = <String, Map<int, ComposicaoItem>>{};
    final avisos = <String>{};

    // [destino]: itens do produto (ou da receita base dentro dele) onde somar;
    // null nas embalagens do kit.
    void somarItem(String grupo, Map item, num qtd, int usoId, ComposicaoUso Function() novoUso,
        Map<int, ComposicaoItemProduto>? destino) {
      final id = _int(item['itemid']);
      if (id == null) return;
      final it = itensAcc.putIfAbsent(grupo, () => {}).putIfAbsent(
            id,
            () => ComposicaoItem(
              nome: _texto(item['nome']) ?? 'Item #$id',
              produzido: (item['origem'] ?? '').toString().trim().toUpperCase() == 'P',
              unidadeUso: _rel(item['unidade'], 'unidade'),
              unidadeConteudo: _rel(item['conteudounidade'], 'unidade'),
              unidadeCompra: _rel(item['compraunidade'], 'unidade'),
              conteudoItem: parsePtBrNumber(item['conteudoitem']),
              fatorConversao: parsePtBrNumber(item['fatorconversao']),
              custoUnitario: parsePtBrNumber(item['custounitario']),
            ),
          );
      it.quantidade += qtd;
      it.usos.putIfAbsent(usoId, novoUso).quantidade += qtd;
      destino
          ?.putIfAbsent(
            id,
            () => ComposicaoItemProduto(
              nome: it.nome,
              produzido: it.produzido,
              unidade: it.unidadeUso,
              custoUnitario: it.custoUnitario,
            ),
          )
          .quantidade += qtd;
    }

    void somarReceita(int rid, num qtd, int nivel, int profundidade, Map<int, ComposicaoItemProduto>? destino) {
      final r = receitas[rid];
      if (r == null) {
        avisos.add('Receita #$rid não encontrada.');
        return;
      }
      final nome = _texto(r['nome']) ?? 'Receita #$rid';
      if (profundidade > 20) {
        avisos.add('A receita "$nome" está em uma cadeia muito longa de receitas e foi interrompida.');
        return;
      }
      final rendimento = parsePtBrNumber(r['qtdreceita']);
      final acc = receitasAcc.putIfAbsent(
        rid,
        () => ComposicaoReceita(nome: nome, unidade: _rel(r['unidade'], 'unidade'), rendimento: rendimento),
      );
      acc.quantidade += qtd;
      acc.nivel = math.max(acc.nivel, nivel);
      if (rendimento == null || rendimento <= 0) {
        avisos.add('A receita "$nome" não tem rendimento (Qtd receita): seus ingredientes não foram calculados.');
        return;
      }
      final fracao = qtd / rendimento;
      void usar(Map<String, dynamic> linha, String colQtd, String grupo) {
        final item = linha['item'];
        if (item is! Map) return;
        final q = (parsePtBrNumber(linha[colQtd]) ?? 0) * fracao;
        if (q <= 0) return;
        final sub = _int(item['receitaid']);
        if (sub != null) {
          final base = destino?.putIfAbsent(
            _int(item['itemid']) ?? -sub,
            () => ComposicaoItemProduto(
              nome: _texto(item['nome']) ?? 'Receita #$sub',
              unidade: _rel(item['unidade'], 'unidade'),
              base: true,
            ),
          );
          base?.quantidade += q;
          somarReceita(sub, q, nivel + 1, profundidade + 1, base?.itens);
        } else {
          somarItem(grupo, item, q, rid, () => ComposicaoUso.receita(acc), destino);
        }
      }

      for (final l in ingredientes[rid] ?? const <Map<String, dynamic>>[]) {
        usar(l, 'quantidadegrama', grupoIngredientes);
      }
      for (final l in materiais[rid] ?? const <Map<String, dynamic>>[]) {
        usar(l, 'quantidade', grupoMateriais);
      }
    }

    for (final pr in produtoReceitas) {
      final pid = _int(pr['produtoid']);
      final rid = _int(pr['receitaid']);
      final total = totalPorProduto[pid]?.total ?? 0;
      final qtdReceita = parsePtBrNumber(pr['quantidadereceita']) ?? 0;
      if (rid == null || total <= 0 || qtdReceita <= 0) continue;
      // `quantidadereceita` é para toda a `qtdproduzida` do produto (ex.: 60
      // casquinhas para 30 macarons): 2 macarons usam 2 ÷ 30 × 60 = 4.
      final produzida = qtdProduzida[pid];
      if (produzida == null || produzida <= 0) {
        avisos.add('O produto "${totalPorProduto[pid]!.produto}" está sem "Qtde produzida": suas receitas não foram calculadas.');
        continue;
      }
      final receita = receitas[rid];
      final rendimento = parsePtBrNumber(receita?['qtdreceita']);
      final custoReceita = parsePtBrNumber(receita?['custoreceita']);
      final doProduto = ComposicaoReceitaDoProduto(
        nome: _texto(receita?['nome']) ?? 'Receita #$rid',
        unidade: _rel(receita?['unidade'], 'unidade'),
        qtdNoProduto: qtdReceita,
        custoNoProduto:
            (custoReceita == null || rendimento == null || rendimento <= 0) ? null : custoReceita / rendimento * qtdReceita,
        fracao: total / produzida,
      );
      totalPorProduto[pid]!
        ..qtdProduzida = produzida
        ..receitas.add(doProduto);
      somarReceita(rid, doProduto.quantidade, 0, 0, totalPorProduto[pid]!.itens);
    }
    // Revenda: 1 unidade do item por produto.
    for (final r in await ProdutoRevenda.itens(totalPorProduto.keys, _itemSelect)) {
      final pid = _int(r['produtoid']);
      final p = totalPorProduto[pid];
      final item = r['item'];
      if (pid == null || p == null || item is! Map) continue;
      p.revenda = true;
      somarItem(grupoRevenda, item, p.total, pid, () => ComposicaoUso.produto(nome: p.produto, quantidade: p.total), p.itens);
    }
    for (final p in totalPorProduto.values) {
      p.receitas.sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
    }
    for (final e in kitEmbalagens) {
      final item = e['item'];
      final kitId = _int(e['kitid']);
      final kits = qtdKit[kitId] ?? 0;
      final q = (parsePtBrNumber(e['quantidade']) ?? 0) * kits;
      if (kitId == null || item is! Map || q <= 0) continue;
      final sub = _int(item['receitaid']);
      if (sub != null) {
        somarReceita(sub, q, 1, 0, null);
      } else {
        somarItem(
          grupoEmbalagens,
          item,
          q,
          kitId,
          () => ComposicaoUso.kit(nome: dados.kits.firstWhere((k) => k.kitId == kitId).nome, kits: kits),
          null,
        );
      }
    }

    final semReceita = totalPorProduto.entries
        .where((p) => !p.value.revenda && !produtoReceitas.any((pr) => _int(pr['produtoid']) == p.key))
        .map((p) => p.value.produto);
    for (final p in semReceita) {
      avisos.add('O produto "$p" não tem receita cadastrada: seus ingredientes não foram calculados.');
    }

    // Receitas base (usadas como item) primeiro: são preparadas antes.
    dados.receitas
      ..addAll(receitasAcc.values)
      ..sort((a, b) {
        final n = b.nivel.compareTo(a.nivel);
        return n != 0 ? n : a.nome.toLowerCase().compareTo(b.nome.toLowerCase());
      });
    for (final g in const [grupoIngredientes, grupoMateriais, grupoRevenda, grupoEmbalagens]) {
      final lista = itensAcc[g]?.values.toList() ?? <ComposicaoItem>[];
      lista.sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
      if (lista.isNotEmpty) dados.itens[g] = lista;
    }
    dados.avisos.addAll(avisos);
    debugPrint('ComposicaoKitsReport: ${dados.kits.length} kit(s), ${dados.produtos.length} produto(s), '
        '${dados.receitas.length} receita(s), ${dados.itens.values.fold<int>(0, (a, l) => a + l.length)} item(ns)');
    return dados;
  }

  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    List<String> classificacoes = const [],
    required ComposicaoKitsDados dados,
  }) {
    String qtde(num? v, [String? unidade]) => v == null ? '-' : _comUnidade(ReceitaPdfReport.qtdeTexto(v), unidade);
    // Itens: 2 casas (ex.: 135,23 g; 0,05 kg); até 4 quando apareceria 0,00 (ex.: 0,0011 kg).
    String qtde2(num? v, [String? unidade]) => v == null
        ? '-'
        : _comUnidade(v > 0 && v < 0.005 ? ReceitaPdfReport.qtdeTexto(v) : formatPtBrMoneyThousands(v), unidade);
    String inteiro(num v) {
      var t = ReceitaPdfReport.qtdeTexto(v);
      if (t.endsWith(',00')) t = t.substring(0, t.length - 3);
      return t;
    }

    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    // Nas seções 6 e 7 os valores por produto/receita podem ser menores que um centavo.
    String money4(num? v) => v == null ? '-' : formatPtBrCurrency(v, decimalDigits: 4);

    final totalKits = dados.kits.fold<num>(0, (a, k) => a + k.quantidade);
    final custoTotal = dados.itens.values.expand((l) => l).fold<num>(0, (a, i) => a + (i.custo ?? 0));

    final temProduzidoSemReceita = dados.itens.values.expand((l) => l).any((i) => i.produzido);

    // Explicação do *, no fim da seção 6 e do relatório.
    pw.Widget notaProduzido() => pw.Text(
          '* Item produzido pela empresa ainda sem receita ligada: entra como item pronto. Ligue-o à receita '
          '(Receitas > Controlar estoque) para o relatório abrir os ingredientes dele.',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        );

    // Equivalência na unidade de compra; as de contagem (limão, ovo...) também
    // arredondadas para cima, que é quanto precisa ter.
    String equivalencia(ComposicaoItem i) {
      final conv = i.convertida;
      if (conv == null) return '';
      final exato = qtde2(conv.qtd, conv.unidade);
      if (!i.emContagem) return '  (equivale a $exato)';
      final arred = math.max((conv.qtd - 1e-6).ceil(), 1);
      return '  (equivale a $exato: separar $arred ${conv.unidade})';
    }

    String nomeItem(ComposicaoItem i) => i.produzido ? '${i.nome} *' : i.nome;
    String custoUnitario(ComposicaoItem i) =>
        i.custoUnitario == null ? '-' : formatPtBrCurrency(i.custoUnitario!, decimalDigits: 4);
    num custoGrupo(List<ComposicaoItem> itens) => itens.fold<num>(0, (a, i) => a + (i.custo ?? 0));

    pw.Widget tituloItens(String grupo) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6, bottom: 3),
          child: pw.Text(grupo, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
        );

    // Seção 7 - um quadro por item: uma linha por receita (ou kit) que o usa e
    // o total. Item usado em muitas receitas é dividido em mais de um quadro,
    // para cada um caber em uma página.
    const maxLinhas = 15;
    List<pw.Widget> quadrosItem(String grupo, ComposicaoItem i) {
      final usos = i.usos.values.toList()..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
      return [
        for (var ini = 0; ini < usos.length; ini += maxLinhas)
          () {
            final parte = usos.skip(ini).take(maxLinhas).toList();
            final ultima = ini + maxLinhas >= usos.length;
            return pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 8),
              child: RelatorioPdfBase.tabela(
                headers: [
                  ini == 0 ? nomeItem(i) : '${nomeItem(i)} (continuação)',
                  switch (grupo) { grupoEmbalagens => 'Nº de kits', grupoRevenda => 'Nº de produtos', _ => 'Nº de receitas' },
                  'Qtde necessária',
                  'Custo unitário',
                  'Custo total est.',
                ],
                data: [
                  for (final u in parte)
                    [
                      u.nome,
                      u.vezes == null ? '-' : (u.receita == null ? inteiro(u.vezes!) : ReceitaPdfReport.qtdeTexto(u.vezes)),
                      qtde2(u.quantidade, i.unidadeUso),
                      custoUnitario(i),
                      money4(i.custoUnitario == null ? null : u.quantidade * i.custoUnitario!),
                    ],
                  if (ultima)
                    ['Total${equivalencia(i)}', '', qtde2(i.quantidade, i.unidadeUso), custoUnitario(i), money4(i.custo)],
                ],
                larguras: {0: const pw.FlexColumnWidth(3.2), 2: const pw.FlexColumnWidth(1.15)},
                linhasDestaque: ultima ? {parte.length} : const {},
              ),
            );
          }(),
      ];
    }

    // Os blocos são linhas de uma tabela de uma coluna só: o título da seção é
    // o cabeçalho dela (repetido em toda página) e nenhum bloco é cortado.
    pw.Widget secaoTituloRepetido(pw.Widget titulo, List<List<pw.Widget>> blocos) => pw.Table(
          columnWidths: const {0: pw.FlexColumnWidth(1)},
          children: [
            pw.TableRow(repeat: true, children: [titulo]),
            for (final b in blocos)
              pw.TableRow(children: [pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: b)]),
          ],
        );

    pw.Widget totalDireita(String texto) => pw.Container(
          alignment: pw.Alignment.centerRight,
          padding: const pw.EdgeInsets.only(bottom: 6),
          child: pw.Text(texto, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
        );

    // Seção 4 - um quadro por produto com as receitas dele.
    final custoReceitas = dados.produtos.fold<num>(0, (a, p) => a + p.custo);
    pw.Widget quadroProduto(ComposicaoProdutoTotal p) => pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 8),
          child: RelatorioPdfBase.tabela(
            headers: [
              '${p.produto}\n${inteiro(p.total)} para os kits${p.qtdProduzida == null ? '' : ' (o produto rende ${inteiro(p.qtdProduzida!)})'}',
              'Qtde no produto',
              'Custo no produto',
              'Qtde necessária',
              'Custo estimado',
            ],
            data: [
              if (p.revenda)
                const ['Produto de revenda: comprado pronto, sem receita', '-', '-', '-', '-']
              else if (p.receitas.isEmpty)
                const ['Receitas não calculadas (veja "Atenção" no final)', '-', '-', '-', '-'],
              for (final r in p.receitas)
                [r.nome, qtde2(r.qtdNoProduto, r.unidade), money(r.custoNoProduto), qtde2(r.quantidade, r.unidade), money(r.custo)],
              if (p.receitas.isNotEmpty) ['Total', '', money(p.custoNoProduto), '', money(p.custo)],
            ],
            larguras: {0: const pw.FlexColumnWidth(2.8), 1: const pw.FlexColumnWidth(1.15), 3: const pw.FlexColumnWidth(1.15)},
            linhasDestaque: p.receitas.isEmpty ? const {} : {p.receitas.length},
          ),
        );

    pw.Widget secaoReceitasPorProduto() => secaoTituloRepetido(
          RelatorioPdfBase.tituloGrupo('4. Receitas por produto', info: 'Custo estimado = custo no produto ÷ rendimento do produto × quantidade para os kits'),
          [
            for (final p in dados.produtos) [quadroProduto(p)],
            [totalDireita('Total das receitas: ${money(custoReceitas)}')],
          ],
        );

    // Seção 6 - um quadro por produto com os itens dele, para 1 unidade do
    // produto e para o total dos kits. Dividido quando tem muitos itens.
    final temBase = dados.produtos.any((p) => p.itens.values.any((i) => i.base));
    final custoItensProdutos = dados.produtos.fold<num>(0, (a, p) => a + p.custoItens);
    List<pw.Widget> quadrosItensProduto(ComposicaoProdutoTotal p) {
      // A receita base e os itens dela ficam no mesmo quadro sempre que couberem.
      final partes = <List<(ComposicaoItemProduto, int)>>[[]];
      for (final i in ComposicaoItemProduto.emOrdem(p.itens)) {
        final linhas = i.linhas();
        if (partes.last.isNotEmpty && partes.last.length + linhas.length > maxLinhas) partes.add([]);
        for (final l in linhas) {
          if (partes.last.length >= maxLinhas) partes.add([]);
          partes.last.add(l);
        }
      }
      return [
        for (final (n, parte) in partes.indexed)
          () {
            final ultima = p.itens.isNotEmpty && n == partes.length - 1;
            return pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 8),
              child: RelatorioPdfBase.tabela(
                headers: [
                  n == 0 ? p.produto : '${p.produto} (continuação)',
                  'Qtde para 1 produto',
                  'Custo unitário',
                  'Custo para 1 produto',
                  'Qtde a produzir',
                  'Custo total est.',
                ],
                data: [
                  if (p.itens.isEmpty) const ['Itens não calculados (veja "Atenção" no final)', '-', '-', '-', '-', '-'],
                  for (final (i, _) in parte)
                    [
                      i.base ? '${i.nome} (base)' : (i.produzido ? '${i.nome} *' : i.nome),
                      qtde(i.quantidade / p.total, i.unidade),
                      money4(i.custoUnitario),
                      money4(i.custo == null ? null : i.custo! / p.total),
                      inteiro(p.total),
                      money4(i.custo),
                    ],
                  if (ultima) ['Total', '', '', money4(p.custoItens / p.total), inteiro(p.total), money4(p.custoItens)],
                ],
                larguras: {0: const pw.FlexColumnWidth(2.6), 4: const pw.FlexColumnWidth(0.85)},
                linhasDestaque: ultima ? {parte.length} : const {},
                // Itens da receita base: com recuo e em cinza.
                celula: (coluna, linha, texto) {
                  final nivel = linha < parte.length ? parte[linha].$2 : 0;
                  if (nivel == 0) return null;
                  return pw.Padding(
                    padding: pw.EdgeInsets.only(left: coluna == 0 ? 12.0 * nivel : 0),
                    child: pw.Text(texto, style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey700)),
                  );
                },
              ),
            );
          }(),
      ];
    }

    pw.Widget secaoItensPorProduto() => secaoTituloRepetido(
          RelatorioPdfBase.tituloGrupo('6. Itens por produto', info: 'Custo estimado: ${money(custoItensProdutos)} (sem as embalagens do kit)'),
          [
            for (final p in dados.produtos)
              for (final quadro in quadrosItensProduto(p)) [quadro],
            [
              if (temBase)
                pw.Text(
                  '(base) = item feito por uma receita. As linhas com recuo, logo abaixo, são os itens dessa receita: '
                  'já estão no valor dela e não são somadas de novo no total.',
                  style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
                ),
              if (dados.produtos.any((p) => p.itens.values.expand((i) => i.linhas()).any((l) => l.$1.produzido)))
                pw.Padding(padding: pw.EdgeInsets.only(top: temBase ? 3 : 0), child: notaProduzido()),
              totalDireita('Total dos itens dos produtos: ${money(custoItensProdutos)}'),
            ],
          ],
        );

    pw.Widget secaoItensPorReceita() => secaoTituloRepetido(
          RelatorioPdfBase.tituloGrupo('7. Itens necessários por receita', info: 'Custo estimado: ${money(custoTotal)}'),
          [
            for (final e in dados.itens.entries) ...[
              for (final (n, quadro) in e.value.expand((i) => quadrosItem(e.key, i)).indexed)
                [if (n == 0) tituloItens(e.key), quadro],
              [totalDireita('Total de ${e.key}: ${money(custoGrupo(e.value))}')],
            ],
          ],
        );

    // Seção 8 - uma linha por item, somando todas as receitas e kits.
    List<pw.Widget> secaoConsolidado() => [
          // Título não fica sozinho no fim da página.
          pw.NewPage(freeSpace: 110),
          RelatorioPdfBase.tituloGrupo('8. Total consolidado dos itens necessários', info: 'Custo estimado: ${money(custoTotal)}'),
          for (final (n, e) in dados.itens.entries.indexed) ...[
            if (n > 0) pw.NewPage(freeSpace: 80),
            tituloItens(e.key),
            RelatorioPdfBase.tabela(
              headers: const ['Item', 'Qtde necessária', 'Custo unitário', 'Custo total estimado'],
              data: [
                for (final i in e.value) [nomeItem(i), qtde2(i.quantidade, i.unidadeUso), custoUnitario(i), money(i.custo)],
                ['Total de ${e.key}', '', '', money(custoGrupo(e.value))],
              ],
              larguras: {0: const pw.FlexColumnWidth(3), 3: const pw.FlexColumnWidth(1.2)},
              linhasDestaque: {e.value.length},
            ),
          ],
          pw.Container(
            alignment: pw.Alignment.centerRight,
            padding: const pw.EdgeInsets.only(top: 8),
            child: pw.Text('Custo total estimado: ${money(custoTotal)}',
                style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
          ),
        ];

    // Quadro das fórmulas, na ordem das seções (só as que aparecem no relatório).
    final temContagem = dados.itens.values.expand((l) => l).any((i) => i.emContagem);
    final temReceitas = dados.produtos.any((p) => p.receitas.isNotEmpty);
    final formulas = <(String, String, String?)>[
      if (dados.produtos.isNotEmpty) ...[
        ('Total do produto no kit (2)', 'qtde por kit x quantidade de kits', null),
        ('Total do produto a produzir (3)', 'soma do total do produto em todos os kits', null),
      ],
      if (temReceitas) ...[
        ('Custo no produto (4)', 'custo da receita / rendimento da receita x qtde da receita no produto', null),
        ('Qtde necessária da receita (4)', 'qtde no produto / rendimento do produto x total do produto a produzir', null),
        ('Custo estimado da receita (4)', 'custo no produto / rendimento do produto x total do produto a produzir', null),
        ('Total das receitas (4)', 'soma do custo estimado das receitas de todos os produtos', money(custoReceitas)),
      ],
      if (dados.receitas.isNotEmpty) ...[
        (
          'Qtde necessária da receita (5)',
          'soma da receita em todos os produtos + o que é usado dela como item (receita base)',
          null,
        ),
        ('Nº de receitas (5)', 'qtde necessária / rendimento da receita', null),
      ],
      if (dados.produtos.any((p) => p.itens.isNotEmpty)) ...[
        (
          'Qtde para 1 produto (6)',
          'soma, nas receitas do produto, de: qtde do item na receita / rendimento da receita x qtde da receita no produto / rendimento do produto',
          null,
        ),
        ('Custo para 1 produto (6)', 'qtde para 1 produto x custo unitário', null),
        if (temBase) ...[
          ('Custo para 1 produto da receita base (6)', 'soma do custo para 1 produto dos itens dela', null),
          ('Custo unitário da receita base (6)', 'custo para 1 produto / qtde para 1 produto', null),
        ],
        ('Custo total estimado (6)', 'custo para 1 produto x qtde a produzir', null),
      ],
      if (dados.itens.isNotEmpty) ...[
        if (dados.itens.containsKey(grupoIngredientes) || dados.itens.containsKey(grupoMateriais))
          ('Qtde necessária do item (7)', 'qtde do item na receita x nº de receitas', null),
        if (dados.itens.containsKey(grupoEmbalagens))
          ('Qtde necessária da embalagem (7)', 'qtde da embalagem por kit x nº de kits', null),
        if (temContagem)
          ('Qtde a separar (7)', 'qtde necessária / quanto rende 1 unidade do item, arredondado para cima', null),
        ('Custo unitário (6, 7 e 8)', 'custo de 1 unidade de uso do item (ex.: 1 g)', null),
        ('Custo total estimado do item (7 e 8)', 'qtde necessária x custo unitário', null),
        (
          'Custo total estimado (8)',
          dados.itens.entries.map((e) => '${e.key} ${money(custoGrupo(e.value))}').join(' + '),
          money(custoTotal),
        ),
      ],
    ];

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Composição de kits',
      paisagem: false,
      infoLinhas: [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        '${switch (classificacoes.length) { 0 => '', 1 => 'Classificação: ${classificacoes.first}   |   ', _ => 'Classificações: ${classificacoes.join(', ')}   |   ' }}'
            '${dados.kits.length} kit(s) diferente(s), ${inteiro(totalKits)} kit(s) no total',
      ],
      conteudo: [
        if (dados.kits.isEmpty)
          pw.Padding(padding: const pw.EdgeInsets.only(top: 24), child: pw.Text('Nenhum kit informado.'))
        else ...[
          if (formulas.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            RelatorioPdfBase.quadroFormulas(formulas),
          ],

          // 1. Kits pedidos
          RelatorioPdfBase.tituloGrupo('1. Kits'),
          RelatorioPdfBase.tabela(
            headers: const ['Kit', 'Classificação', 'Quantidade'],
            data: [
              for (final k in dados.kits) [k.nome, k.classificacao ?? '-', inteiro(k.quantidade)],
              if (dados.kits.length > 1) ['Total', '', inteiro(totalKits)],
            ],
            colunasEsquerda: const {0, 1},
            larguras: {0: const pw.FlexColumnWidth(3), 1: const pw.FlexColumnWidth(2.2)},
            linhasDestaque: dados.kits.length > 1 ? {dados.kits.length} : const {},
          ),

          // 2. Produtos por kit
          RelatorioPdfBase.tituloGrupo('2. Produtos por kit'),
          for (final k in dados.kits) ...[
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 6, bottom: 3),
              child: pw.Text('${k.nome}  ×${inteiro(k.quantidade)}',
                  style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
            ),
            if ((dados.produtosPorKit[k.kitId] ?? const []).isEmpty)
              pw.Text('Kit sem produtos cadastrados.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
            else
              RelatorioPdfBase.tabela(
                headers: const ['Produto', 'Código', 'Qtde por kit', 'Total'],
                data: [
                  for (final p in dados.produtosPorKit[k.kitId]!) [p.produto, p.codigo ?? '-', inteiro(p.porKit), inteiro(p.total)],
                ],
                colunasEsquerda: const {0, 1},
                larguras: {0: const pw.FlexColumnWidth(3.5), 1: const pw.FlexColumnWidth(0.9)},
              ),
          ],

          // 3. Total por produto
          // Título não fica sozinho no fim da página.
          pw.NewPage(freeSpace: 90),
          RelatorioPdfBase.tituloGrupo('3. Total de produtos a produzir', info: '${dados.produtos.length} produto(s)'),
          if (dados.produtos.isEmpty)
            pw.Text('Nenhum produto.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
          else
            RelatorioPdfBase.tabela(
              headers: const ['Produto', 'Código', 'Total'],
              data: [
                for (final p in dados.produtos) [p.revenda ? '${p.produto} (revenda)' : p.produto, p.codigo ?? '-', inteiro(p.total)],
              ],
              colunasEsquerda: const {0, 1},
              larguras: {0: const pw.FlexColumnWidth(4), 1: const pw.FlexColumnWidth(1)},
            ),

          // 4. Receitas por produto
          if (dados.produtos.isNotEmpty) ...[
            pw.NewPage(freeSpace: 60 + 20.0 * (dados.produtos.first.receitas.length + 2)),
            secaoReceitasPorProduto(),
          ],

          // 5. Receitas a preparar
          pw.NewPage(freeSpace: 90),
          RelatorioPdfBase.tituloGrupo('5. Receitas a preparar', info: 'Receitas base (usadas como item) primeiro'),
          if (dados.receitas.isEmpty)
            pw.Text('Nenhuma receita.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
          else
            RelatorioPdfBase.tabela(
              headers: const ['Receita', 'Qtde necessária', 'Rendimento', 'Nº de receitas'],
              data: [
                for (final r in dados.receitas)
                  [
                    r.nivel > 0 ? '${r.nome}  (base)' : r.nome,
                    qtde(r.quantidade, r.unidade),
                    qtde(r.rendimento, r.unidade),
                    r.vezes == null ? '-' : ReceitaPdfReport.qtdeTexto(r.vezes),
                  ],
              ],
              larguras: {0: const pw.FlexColumnWidth(3.2)},
            ),

          // 6. Itens por produto
          if (dados.produtos.isNotEmpty) ...[
            pw.NewPage(freeSpace: 70 + 20.0 * (math.min(dados.produtos.first.itens.values.expand((i) => i.linhas()).length, maxLinhas) + 2)),
            secaoItensPorProduto(),
          ],

          // 7. Itens por receita e 8. Total consolidado
          if (dados.itens.isEmpty) ...[
            RelatorioPdfBase.tituloGrupo('7. Itens necessários por receita'),
            pw.Text('Nenhum item.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
          ] else ...[
            // Só começa nesta página se couberem os títulos e o primeiro quadro.
            pw.NewPage(freeSpace: 60 + 20.0 * (math.min(dados.itens.values.first.first.usos.length, maxLinhas) + 2)),
            secaoItensPorReceita(),
            ...secaoConsolidado(),
          ],

          pw.SizedBox(height: 8),
          pw.Text(
            'Itens comprados por unidade (ex.: limão, ovo) mostram no total quantas unidades separar, arredondadas para cima. Itens feitos por uma receita entram como receita base (item 5) '
            'e seus ingredientes já estão somados aqui.',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
          if (temProduzidoSemReceita) ...[
            pw.SizedBox(height: 4),
            notaProduzido(),
          ],
          if (dados.avisos.isNotEmpty) ...[
            pw.SizedBox(height: 8),
            pw.Text('Atenção:', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.red800)),
            for (final a in dados.avisos) pw.Text('• $a', style: const pw.TextStyle(fontSize: 8, color: PdfColors.red800)),
          ],
        ],
      ],
    );
  }

  static String _comUnidade(String valor, String? unidade) => unidade == null ? valor : '$valor $unidade';

  static int? _int(Object? v) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');

  static String? _texto(Object? v) {
    final t = v?.toString().trim();
    return (t == null || t.isEmpty || t == 'null') ? null : t;
  }

  static String? _rel(Object? related, String field) {
    final m = related is List ? (related.isEmpty ? null : related.first) : related;
    return m is Map ? _texto(m[field]) : null;
  }
}
