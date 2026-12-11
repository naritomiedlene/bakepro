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

  static const _itemSelect =
      'itemid,nome,origem,receitaid,custounitario,conteudoitem,fatorconversao,'
      'unidade:unidadeid(unidade),compraunidade:compraunidadeid(unidade),conteudounidade:conteudounidadeid(unidade)';

  static Future<ComposicaoKitsDados> carregar(List<ComposicaoKitPedido> pedidos) async {
    final client = SupabaseConfig.client;
    final dados = ComposicaoKitsDados()..kits.addAll(pedidos.where((k) => k.quantidade > 0));
    final kitIds = dados.kits.map((k) => k.kitId).toList();
    if (kitIds.isEmpty) return dados;

    final base = await Future.wait([
      client.from('kitproduto').select('kitid,produtoid,quantidade,produto:produtoid(codigo,nome)').inFilter('kitid', kitIds),
      client.from('kitembalagem').select('kitid,quantidade,item:itemid($_itemSelect)').inFilter('kitid', kitIds),
    ]);
    final kitProdutos = base[0].cast<Map<String, dynamic>>();
    final kitEmbalagens = base[1].cast<Map<String, dynamic>>();

    // Produtos por kit e total por produto.
    final qtdKit = {for (final k in dados.kits) k.kitId: k.quantidade};
    final totalPorProduto = <int, ComposicaoProdutoTotal>{};
    for (final k in dados.kits) {
      final linhas = <ComposicaoProdutoNoKit>[];
      for (final kp in kitProdutos.where((r) => _int(r['kitid']) == k.kitId)) {
        final pid = _int(kp['produtoid']);
        final porKit = parsePtBrNumber(kp['quantidade']) ?? 0;
        if (pid == null || porKit <= 0) continue;
        final nome = _rel(kp['produto'], 'nome') ?? 'Produto #$pid';
        final codigo = _rel(kp['produto'], 'codigo');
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
        client.from('receita').select('receitaid,nome,qtdreceita,unidade:unidadeid(unidade)').inFilter('receitaid', ids),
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

    void somarItem(String grupo, Map item, num qtd) {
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
    }

    void somarReceita(int rid, num qtd, int nivel, int profundidade) {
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
          somarReceita(sub, q, nivel + 1, profundidade + 1);
        } else {
          somarItem(grupo, item, q);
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
      final porProduto = parsePtBrNumber(pr['quantidadereceita']) ?? 0;
      if (rid == null || total <= 0 || porProduto <= 0) continue;
      somarReceita(rid, total * porProduto, 0, 0);
    }
    for (final e in kitEmbalagens) {
      final item = e['item'];
      final q = (parsePtBrNumber(e['quantidade']) ?? 0) * (qtdKit[_int(e['kitid'])] ?? 0);
      if (item is! Map || q <= 0) continue;
      final sub = _int(item['receitaid']);
      if (sub != null) {
        somarReceita(sub, q, 1, 0);
      } else {
        somarItem(grupoEmbalagens, item, q);
      }
    }

    final semReceita = totalPorProduto.entries
        .where((p) => !produtoReceitas.any((pr) => _int(pr['produtoid']) == p.key))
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
    for (final g in const [grupoIngredientes, grupoMateriais, grupoEmbalagens]) {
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
    // Itens: 2 casas (ex.: 135,23 g; 0,05 kg).
    String qtde2(num? v, [String? unidade]) => v == null ? '-' : _comUnidade(formatPtBrMoneyThousands(v), unidade);
    String inteiro(num v) {
      var t = ReceitaPdfReport.qtdeTexto(v);
      if (t.endsWith(',00')) t = t.substring(0, t.length - 3);
      return t;
    }

    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);

    final totalKits = dados.kits.fold<num>(0, (a, k) => a + k.quantidade);
    final custoTotal = dados.itens.values.expand((l) => l).fold<num>(0, (a, i) => a + (i.custo ?? 0));

    // Itens: comprados por unidade aparecem em unidades (arredondado para cima);
    // os demais na unidade de uso, com a conversão ao lado quando houver.
    String nomeItem(ComposicaoItem i) => i.produzido ? '${i.nome} *' : i.nome;
    final temProduzidoSemReceita = dados.itens.values.expand((l) => l).any((i) => i.produzido);

    List<String> linhaItem(ComposicaoItem i) {
      final conv = i.convertida;
      if (conv != null && i.emContagem) {
        final arred = (conv.qtd - 1e-6).ceil();
        return [
          nomeItem(i),
          '${math.max(arred, 1)} ${conv.unidade}',
          '${qtde2(conv.qtd, conv.unidade)} = ${qtde2(i.quantidade, i.unidadeUso)}',
          money(i.custo),
        ];
      }
      return [
        nomeItem(i),
        qtde2(i.quantidade, i.unidadeUso),
        conv == null ? '-' : qtde2(conv.qtd, conv.unidade),
        money(i.custo),
      ];
    }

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
          RelatorioPdfBase.tituloGrupo('3. Total de produtos a produzir', info: '${dados.produtos.length} produto(s)'),
          if (dados.produtos.isEmpty)
            pw.Text('Nenhum produto.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
          else
            RelatorioPdfBase.tabela(
              headers: const ['Produto', 'Código', 'Total'],
              data: [for (final p in dados.produtos) [p.produto, p.codigo ?? '-', inteiro(p.total)]],
              colunasEsquerda: const {0, 1},
              larguras: {0: const pw.FlexColumnWidth(4), 1: const pw.FlexColumnWidth(1)},
            ),

          // 4. Receitas a preparar
          RelatorioPdfBase.tituloGrupo('4. Receitas a preparar', info: 'Receitas base (usadas como item) primeiro'),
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

          // 5. Itens necessários
          RelatorioPdfBase.tituloGrupo('5. Itens necessários', info: 'Custo estimado: ${money(custoTotal)}'),
          if (dados.itens.isEmpty)
            pw.Text('Nenhum item.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
          else
            for (final e in dados.itens.entries) ...[
              pw.Padding(
                padding: const pw.EdgeInsets.only(top: 6, bottom: 3),
                child: pw.Text(e.key, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
              ),
              RelatorioPdfBase.tabela(
                headers: const ['Item', 'Qtde necessária', 'Equivale a', 'Custo estimado'],
                data: [
                  for (final i in e.value) linhaItem(i),
                  ['Total', '', '', money(e.value.fold<num>(0, (a, i) => a + (i.custo ?? 0)))],
                ],
                larguras: {0: const pw.FlexColumnWidth(3), 2: const pw.FlexColumnWidth(1.8)},
                linhasDestaque: {e.value.length},
              ),
            ],

          pw.SizedBox(height: 8),
          pw.Text(
            'Itens comprados por unidade (ex.: limão, ovo) aparecem em unidades, arredondadas para cima; '
            'a coluna "Equivale a" mostra a conta exata. Itens feitos por uma receita entram como receita base (item 4) '
            'e seus ingredientes já estão somados aqui.',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
          if (temProduzidoSemReceita) ...[
            pw.SizedBox(height: 4),
            pw.Text(
              '* Item produzido pela empresa ainda sem receita ligada: entra como item pronto. Ligue-o à receita '
              '(Receitas > Virou item) para o relatório abrir os ingredientes dele.',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
            ),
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
