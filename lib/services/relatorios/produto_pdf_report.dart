import 'package:bakepro/services/produto_revenda_service.dart';
import 'package:bakepro/services/relatorios/receita_pdf_report.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/services/totaldespesas_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Os modelos do PDF de produto.
enum ProdutoPdfTipo {
  /// Planilha com os custos e preços (cards da lista de Produtos), uma linha por produto.
  custos,

  /// Custos/preço do produto e as receitas que o compõem.
  ficha,

  /// A ficha e, em cada receita, os ingredientes e materiais.
  completa,

  /// Rendimento e ingredientes com as quantidades, sem custos (ProdutoIngredientesPdfReport).
  ingredientes,

  /// Código, nome e descrição, agrupados por categoria (ProdutoListaPdfReport).
  lista,
}

/// Uma receita usada no produto.
class ProdutoPdfReceita {
  const ProdutoPdfReceita({
    this.receitaId,
    required this.nome,
    this.qtdReceita,
    this.unidade,
    this.custoReceita,
    this.qtdUsada,
    this.custoNoProduto,
    this.inativa = false,
  });
  final int? receitaId;
  final String nome;

  /// Rendimento da receita (qtdreceita + unidade).
  final num? qtdReceita;
  final String? unidade;
  final num? custoReceita;

  /// Quantidade da receita usada no produto.
  final num? qtdUsada;

  /// custo da receita / rendimento × quantidade usada (null se não der para calcular).
  final num? custoNoProduto;
  final bool inativa;
}

/// Um produto do relatório, com os mesmos valores da tela do produto.
class ProdutoPdfDados {
  const ProdutoPdfDados({
    required this.codigo,
    required this.nome,
    this.descricao,
    this.inativo = false,
    this.categoria,
    this.producaoMes,
    this.rateioPct,
    this.margemPct,
    this.qtdProduzida,
    required this.custoProducao,
    required this.custoUn,
    required this.fixaUn,
    required this.variavelUn,
    required this.precoCalculado,
    this.precoDefinido,
    this.atualizadoEm,
    this.receitas = const [],
    this.itemRevenda,
  });
  final String codigo;
  final String nome;
  final String? descricao;
  final bool inativo;

  final String? categoria;
  final num? producaoMes;
  final num? rateioPct;
  final num? margemPct;

  final num? qtdProduzida;
  final double custoProducao;
  final double custoUn;
  final double fixaUn;
  final double variavelUn;
  final double precoCalculado;
  final num? precoDefinido;
  final DateTime? atualizadoEm;
  final List<ProdutoPdfReceita> receitas;

  /// Produto de revenda: nome do item comprado (custo = [custoProducao]). Null = fabricado.
  final String? itemRevenda;

  /// Lucro atual (%) = preço definido / (custo + despesas por unidade) - 1.
  double? get lucroAtualPct {
    final base = custoUn + fixaUn + variavelUn;
    if (precoDefinido == null || base == 0) return null;
    return (precoDefinido! / base - 1) * 100;
  }
}

/// Relatório de produtos: "Ficha do produto" (custos, preço e receitas) ou
/// "Ficha completa" (também os ingredientes e materiais de cada receita).
class ProdutoPdfReport {
  /// Carrega os produtos [produtoIds] (já filtrados pela empresa na tela), na
  /// ordem informada, com os mesmos cálculos da lista de Produtos e da
  /// Precificação. Com [tipo] completa ou ingredientes, carrega também ingredientes e materiais
  /// das receitas (chave: receitaid).
  static Future<(List<ProdutoPdfDados>, Map<int, ReceitaPdfDados>)> carregar(
    List<int> produtoIds, {
    required ProdutoPdfTipo tipo,
  }) async {
    if (produtoIds.isEmpty) return (const <ProdutoPdfDados>[], const <int, ReceitaPdfDados>{});
    final client = SupabaseConfig.client;

    final results = await Future.wait([
      client
          .from('produto')
          .select(
            'produtoid,codigo,nome,descricao,status,empresaid,qtdproduzida,valorvenda,dataatualizacaovalorvenda, '
            'categoria:categoriaid(nome,percentualrateiodespesa,percentuallucro,quantidadeproducaomes)',
          )
          .inFilter('produtoid', produtoIds),
      client
          .from('produtoreceita')
          .select('produtoid,receitaid,quantidadereceita, receita:receitaid(nome,custoreceita,qtdreceita,status,unidade:unidadeid(unidade))')
          .inFilter('produtoid', produtoIds)
          .limit(5000),
    ]);
    final produtos = List<Map<String, dynamic>>.from(results[0] as List);
    final prs = List<Map<String, dynamic>>.from(results[1] as List);

    // Revenda: item comprado, por produto.
    final revendas = {
      for (final r in await ProdutoRevenda.comoReceitas(produtoIds)) _toInt(r['produtoid']): r['receita'] as Map,
    };

    // Despesas ativas por empresa (mesma regra do total de despesas).
    final somasFixa = <int, double>{};
    final somasVariavel = <int, double>{};
    for (final p in produtos) {
      final empresaId = _toInt(p['empresaid']);
      if (empresaId == null || somasFixa.containsKey(empresaId)) continue;
      try {
        final somas = await Future.wait([
          TotalDespesasService.somarDespesaFixaAtiva(empresaId),
          TotalDespesasService.somarDespesaVariavelAtiva(empresaId),
        ]);
        somasFixa[empresaId] = somas[0];
        somasVariavel[empresaId] = somas[1];
      } catch (e) {
        debugPrint('ProdutoPdfReport: falha ao somar despesas empresa=$empresaId: $e');
        somasFixa[empresaId] = 0;
        somasVariavel[empresaId] = 0;
      }
    }

    List<ProdutoPdfReceita> receitasDo(int produtoId) {
      final out = <ProdutoPdfReceita>[];
      for (final pr in prs.where((r) => _toInt(r['produtoid']) == produtoId)) {
        final receita = pr['receita'];
        final r = receita is Map ? receita : const {};
        final qtdUsada = parsePtBrNumber(pr['quantidadereceita']);
        final custoReceita = parsePtBrNumber(r['custoreceita']);
        final qtdReceita = parsePtBrNumber(r['qtdreceita']);
        // Mesma regra do custo de produção da lista/tela do produto.
        final calculavel = qtdUsada != null && qtdUsada > 0 && qtdReceita != null && qtdReceita > 0;
        out.add(ProdutoPdfReceita(
          receitaId: _toInt(pr['receitaid']),
          nome: _texto(r['nome']) ?? 'Receita #${pr['receitaid'] ?? '?'}',
          qtdReceita: qtdReceita,
          unidade: _rel(r['unidade'], 'unidade'),
          custoReceita: custoReceita,
          qtdUsada: qtdUsada,
          custoNoProduto: calculavel ? (custoReceita ?? 0) / qtdReceita * qtdUsada : null,
          inativa: (r['status'] ?? '').toString().trim().toUpperCase() == 'I',
        ));
      }
      out.sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
      return out;
    }

    final porId = {for (final p in produtos) _toInt(p['produtoid']): p};
    final out = <ProdutoPdfDados>[];
    for (final id in produtoIds) {
      final p = porId[id];
      if (p == null) continue;
      final categoria = p['categoria'];
      final cat = categoria is Map ? categoria : const {};
      final empresaId = _toInt(p['empresaid']);
      final rateioPct = parsePtBrNumber(cat['percentualrateiodespesa']);
      final margemPct = parsePtBrNumber(cat['percentuallucro']);
      final producaoMes = parsePtBrNumber(cat['quantidadeproducaomes']);
      final rateio = rateioPct?.toDouble() ?? 0.0;
      final producao = producaoMes?.toDouble() ?? 0.0;

      double porUnidade(double soma) => (rateio <= 0 || producao <= 0 || soma <= 0) ? 0.0 : soma * (rateio / 100.0) / producao;

      final receitas = receitasDo(id);
      final revenda = revendas[id];
      final custoProducao = revenda != null
          ? parsePtBrNumber(revenda['custoreceita'])?.toDouble() ?? 0.0
          : receitas.fold<double>(0, (acc, r) => acc + (r.custoNoProduto?.toDouble() ?? 0));
      final qtdProduzida = parsePtBrNumber(p['qtdproduzida']);
      final qtd = qtdProduzida?.toDouble() ?? 0.0;
      final custoUn = qtd > 0 ? custoProducao / qtd : 0.0;
      final fixaUn = porUnidade(empresaId == null ? 0.0 : (somasFixa[empresaId] ?? 0.0));
      final variavelUn = porUnidade(empresaId == null ? 0.0 : (somasVariavel[empresaId] ?? 0.0));

      out.add(ProdutoPdfDados(
        codigo: _texto(p['codigo']) ?? '',
        nome: _texto(p['nome']) ?? '',
        descricao: _texto(p['descricao']),
        inativo: (p['status'] ?? '').toString().trim().toUpperCase() == 'I',
        categoria: _texto(cat['nome']),
        producaoMes: producaoMes,
        rateioPct: rateioPct,
        margemPct: margemPct,
        qtdProduzida: qtdProduzida,
        custoProducao: custoProducao,
        custoUn: custoUn,
        fixaUn: fixaUn,
        variavelUn: variavelUn,
        precoCalculado: (custoUn + fixaUn + variavelUn) * (1 + (margemPct?.toDouble() ?? 0.0) / 100.0),
        precoDefinido: parsePtBrNumber(p['valorvenda']),
        atualizadoEm: DateTime.tryParse(p['dataatualizacaovalorvenda']?.toString().trim() ?? '')?.toLocal(),
        receitas: receitas,
        itemRevenda: revenda == null ? null : _texto(revenda['nome']) ?? '-',
      ));
    }

    var detalhes = const <int, ReceitaPdfDados>{};
    if (tipo == ProdutoPdfTipo.completa || tipo == ProdutoPdfTipo.ingredientes) {
      final receitaIds = {
        for (final p in out)
          for (final r in p.receitas)
            if (r.receitaId != null) r.receitaId!,
      }.toList();
      final dados = await ReceitaPdfReport.carregar(receitaIds);
      detalhes = {for (final d in dados) if (d.receitaId != null) d.receitaId!: d};

      // Ingrediente que é uma receita que virou item: carrega também essa
      // receita (e as de dentro dela), para abrir os ingredientes no relatório.
      if (tipo == ProdutoPdfTipo.ingredientes) {
        final pedidas = {...receitaIds};
        var novas = dados;
        while (novas.isNotEmpty) {
          final faltam = {
            for (final d in novas)
              for (final i in d.ingredientes) if (i.receitaOrigemId != null) i.receitaOrigemId!,
          }.difference(pedidas);
          pedidas.addAll(faltam);
          novas = await ReceitaPdfReport.carregar(faltam.toList());
          detalhes.addAll({for (final d in novas) if (d.receitaId != null) d.receitaId!: d});
        }
      }
    }
    debugPrint('ProdutoPdfReport: ${out.length} produto(s), ${prs.length} receita(s) de produto, ${detalhes.length} detalhada(s)');
    return (out, detalhes);
  }

  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required ProdutoPdfTipo tipo,
    String filtroNome = '',
    String filtroCategoria = '',
    required List<ProdutoPdfDados> produtos,
    Map<int, ReceitaPdfDados> detalhesReceitas = const {},
  }) {
    final completa = tipo == ProdutoPdfTipo.completa;
    if (tipo == ProdutoPdfTipo.custos) {
      return _planilhaCustos(
        format: format,
        empresa: empresa,
        filtroNome: filtroNome,
        filtroCategoria: filtroCategoria,
        produtos: produtos,
      );
    }
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String pct(num? v) => v == null ? '-' : '${formatPtBrMoney(v)}%';
    String qtde(num? v) => ReceitaPdfReport.qtdeTexto(v);
    String qtdInteira(num? v) => v == null ? '-' : (v % 1 == 0 ? formatPtBrMoneyThousands(v, decimalDigits: 0) : qtde(v));
    String data(DateTime? dt) {
      if (dt == null) return '-';
      String two(int n) => n.toString().padLeft(2, '0');
      return '${two(dt.day)}/${two(dt.month)}/${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
    }

    String rendimento(num? qtd, String? unidade) {
      final partes = [if (qtd != null) qtde(qtd), if (unidade != null) unidade];
      return partes.isEmpty ? '-' : partes.join(' ');
    }

    pw.Widget bloco(String label, String valor, {PdfColor? fundo, PdfColor? borda}) => pw.Expanded(
          child: pw.Container(
            margin: const pw.EdgeInsets.only(right: 5),
            padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: pw.BoxDecoration(
              color: fundo ?? PdfColors.grey100,
              border: pw.Border.all(color: borda ?? PdfColors.grey400, width: 0.6),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(label, style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey700)),
                pw.Text(valor, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
              ],
            ),
          ),
        );

    // Mesma grade da tela do produto: 5 cards na 1ª linha e 4 na 2ª.
    pw.Widget resumo(ProdutoPdfDados p) {
      final lucro = p.lucroAtualPct;
      final lucroTxt = lucro == null ? '-' : '${lucro >= 0 ? '+' : '-'}${formatPtBrMoney(lucro.abs())}%';
      final destaque = (fundo: PdfColors.orange50, borda: PdfColors.orange700);
      final abaixoDaMargem = lucro != null &&
          lucro >= 0 &&
          p.margemPct != null &&
          lucro < p.margemPct! &&
          p.precoDefinido != null &&
          precoDefinidoAbaixoDoCalculado(p.precoDefinido!, p.precoCalculado);
      return pw.Column(
        children: [
          pw.Row(children: [
            bloco(p.itemRevenda != null ? 'Custo do item' : 'Custo de produção', money(p.custoProducao), fundo: destaque.fundo, borda: destaque.borda),
            bloco('Qtd produzida', p.itemRevenda != null ? '-' : qtdInteira(p.qtdProduzida)),
            bloco(p.itemRevenda != null ? 'Custo / un.' : 'Custo produção / un.', money(p.custoUn)),
            bloco('Despesa fixa / un.', money(p.fixaUn)),
            bloco('Despesa variável / un.', money(p.variavelUn)),
          ]),
          pw.SizedBox(height: 5),
          pw.Row(children: [
            bloco('Preço venda calculado / un.', money(p.precoCalculado), fundo: destaque.fundo, borda: destaque.borda),
            bloco('Preço venda definido / un.', money(p.precoDefinido), fundo: p.precoDefinido == null ? null : PdfColors.green50),
            bloco(
              'Lucro atual',
              lucroTxt,
              // Prejuízo em vermelho; abaixo da margem da categoria em âmbar (como na tela).
              fundo: lucro != null && lucro < 0 ? PdfColors.red50 : (abaixoDaMargem ? PdfColors.amber50 : null),
              borda: lucro != null && lucro < 0 ? PdfColors.red300 : (abaixoDaMargem ? PdfColors.amber700 : null),
            ),
            bloco('Preço venda atualizado em', data(p.atualizadoEm)),
          ]),
        ],
      );
    }

    pw.Widget tabelaReceitas(ProdutoPdfDados p) {
      if (p.itemRevenda != null) {
        return pw.Text('${p.itemRevenda} (produto de revenda: comprado pronto, sem receita)', style: const pw.TextStyle(fontSize: 9));
      }
      if (p.receitas.isEmpty) {
        return pw.Text('Nenhuma receita cadastrada para este produto.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700));
      }
      return RelatorioPdfBase.tabela(
        headers: const ['Receita', 'Rendimento', 'Custo da receita', 'Qtd usada', 'Custo no produto'],
        data: [
          for (final r in p.receitas)
            [
              r.inativa ? '${r.nome} (inativa)' : r.nome,
              rendimento(r.qtdReceita, r.unidade),
              money(r.custoReceita),
              qtde(r.qtdUsada),
              money(r.custoNoProduto),
            ],
          ['Custo de produção', '', '', '', money(p.custoProducao)],
        ],
        colunasEsquerda: const {0, 1},
        larguras: {0: const pw.FlexColumnWidth(3.5), 1: const pw.FlexColumnWidth(1.3)},
        linhasDestaque: {p.receitas.length},
      );
    }

    // Ficha completa: ingredientes e materiais de cada receita do produto.
    // Cada receita é um bloco com uma borda só: o nome numa faixa escura no
    // alto e, dentro, as tabelas de itens (cabeçalho mais claro). A borda é
    // feita por partes (laterais em todas, fundo na última) para o bloco
    // poder quebrar entre páginas.
    const corBloco = PdfColors.brown800;
    const lado = pw.BorderSide(color: corBloco, width: 0.8);
    pw.Widget parte(pw.Widget filho, {bool ultima = false}) => pw.Container(
          // Largura toda: sem tabela (ex.: "Nenhum material"), a borda encolhia.
          width: double.infinity,
          padding: pw.EdgeInsets.fromLTRB(6, 0, 6, ultima ? 6 : 0),
          decoration: pw.BoxDecoration(
            border: pw.Border(left: lado, right: lado, bottom: ultima ? lado : pw.BorderSide.none),
          ),
          child: filho,
        );
    List<pw.Widget> detalheReceitas(ProdutoPdfDados p) => [
          for (final r in p.receitas)
            ..._juntarSeCouber(r.receitaId == null ? 0 : detalhesReceitas[r.receitaId]?.ingredientes.length ?? 0, [
              pw.Container(
                margin: const pw.EdgeInsets.only(top: 12),
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: const pw.BoxDecoration(
                  color: corBloco,
                  border: pw.Border(top: lado, left: lado, right: lado),
                ),
                child: pw.Row(
                  children: [
                    pw.Expanded(
                      child: pw.Text(
                        'Receita: ${r.nome}${r.inativa ? ' (inativa)' : ''}',
                        style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                      ),
                    ),
                    pw.SizedBox(width: 8),
                    pw.Text(
                      'Rendimento: ${rendimento(r.qtdReceita, r.unidade)}   |   Usado no produto: ${qtde(r.qtdUsada)}   |   Custo no produto: ${money(r.custoNoProduto)}',
                      style: const pw.TextStyle(fontSize: 8, color: PdfColors.white),
                    ),
                  ],
                ),
              ),
              if (r.receitaId != null && detalhesReceitas[r.receitaId] != null) ...[
                parte(ReceitaPdfReport.secaoItens('Ingredientes', detalhesReceitas[r.receitaId]!.ingredientes,
                    detalhesReceitas[r.receitaId]!.custoIngredientes, 'Nenhum ingrediente cadastrado.', dentroDeBloco: true)),
                parte(
                  ReceitaPdfReport.secaoItens('Materiais', detalhesReceitas[r.receitaId]!.materiais,
                      detalhesReceitas[r.receitaId]!.custoMateriais, 'Nenhum material cadastrado.', dentroDeBloco: true),
                  ultima: true,
                ),
              ] else
                parte(
                  pw.Padding(
                    padding: const pw.EdgeInsets.only(top: 6),
                    child: pw.Text('Não foi possível carregar os itens desta receita.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
                  ),
                  ultima: true,
                ),
            ]),
        ];

    String tituloProduto(ProdutoPdfDados p) => [
          p.nome.isEmpty ? '(sem nome)' : p.nome,
          if (p.inativo) '- INATIVO',
        ].join(' ');

    String infoProduto(ProdutoPdfDados p) => [
          if (p.codigo.isNotEmpty) 'Código: ${p.codigo}',
          'Categoria: ${p.categoria ?? '-'}',
        ].join('   |   ');

    String infoCategoria(ProdutoPdfDados p) => [
          'Produção mensal prevista: ${qtdInteira(p.producaoMes)}',
          '% Rateio de despesa: ${pct(p.rateioPct)}',
          'Margem de lucro: ${pct(p.margemPct)}',
        ].join('   |   ');

    // Ficha do produto e Ficha completa: as fórmulas com os valores deste produto, logo abaixo
    // da linha da categoria (Produção mensal prevista...).
    pw.Widget formulas(ProdutoPdfDados p) {
      final unidade = '${money(p.custoUn)} + ${money(p.fixaUn)} + ${money(p.variavelUn)}';
      final lucro = p.lucroAtualPct;
      return _quadroFormulas([
        (
          p.itemRevenda != null ? 'Custo do item' : 'Custo de produção',
          p.itemRevenda != null
              ? 'custo de 1 unidade do item comprado (${p.itemRevenda})'
              : p.receitas.isEmpty
              ? 'soma do custo das receitas no produto (sem receitas)'
              : 'soma do custo das receitas no produto (custo da receita / rendimento x qtd usada): '
                  '${p.receitas.map((r) => money(r.custoNoProduto)).join(' + ')}',
          money(p.custoProducao),
        ),
        (
          'Preço venda calculado / un.',
          '(custo produção/un. + despesa fixa/un. + despesa variável/un.) x (1 + margem de lucro) = '
              '($unidade) x (1 + ${pct(p.margemPct)})',
          money(p.precoCalculado),
        ),
        (
          'Lucro atual',
          p.precoDefinido == null
              ? 'preço definido / (custo + despesas por unidade) - 1 (sem preço definido)'
              : 'preço definido / (custo produção/un. + despesa fixa/un. + despesa variável/un.) - 1 = '
                  '${money(p.precoDefinido)} / ($unidade) - 1',
          lucro == null ? '-' : '${lucro >= 0 ? '+' : '-'}${formatPtBrMoney(lucro.abs())}%',
        ),
      ]);
    }

    final titulo = completa
        ? (produtos.length == 1 ? 'Ficha completa do produto' : 'Ficha completa dos produtos')
        : (produtos.length == 1 ? 'Ficha do produto' : 'Fichas dos produtos');

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: titulo,
      paisagem: false,
      infoLinhas: [
        [
          'Empresa: $empresa',
          if (filtroCategoria.trim().isNotEmpty) 'Categoria: ${filtroCategoria.trim()}',
          if (filtroNome.trim().isNotEmpty) 'Filtro: ${filtroNome.trim()}',
          'Produtos: ${produtos.length}',
          'Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        ].join('   |   '),
      ],
      conteudo: [
        if (produtos.isEmpty)
          pw.Padding(padding: const pw.EdgeInsets.only(top: 24), child: pw.Text('Nenhum produto encontrado para o filtro selecionado.'))
        else ...[
          for (final (i, p) in produtos.indexed) ...[
            // Ficha completa: cada produto começa numa página nova.
            if (i > 0) completa ? pw.NewPage() : pw.SizedBox(height: 16),
            RelatorioPdfBase.tituloGrupo(tituloProduto(p), info: infoProduto(p)),
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 4),
              child: pw.Text(infoCategoria(p), style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey800)),
            ),
            formulas(p),
            if (p.descricao != null)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 4),
                child: pw.Text(p.descricao!, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800)),
              ),
            resumo(p),
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 8, bottom: 3),
              child: pw.Text(p.itemRevenda != null ? 'Item comprado' : 'Receitas (${p.receitas.length})', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
            ),
            tabelaReceitas(p),
            if (completa) ...detalheReceitas(p),
          ],
          pw.SizedBox(height: 10),
          pw.Text(
            [
              'Custo no produto = custo da receita / rendimento x quantidade usada. '
                  'Preço venda calculado = (custo produção + despesa fixa + despesa variável por unidade) x (1 + margem de lucro/100). '
                  'Lucro atual = preço definido / (custo + despesas por unidade) - 1.',
              if (completa) 'Nos ingredientes e materiais, os custos são da receita inteira (todo o rendimento).',
            ].join(' '),
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
        ],
      ],
    );
  }

  /// "Custos e preços": planilha com uma linha por produto (os mesmos valores dos
  /// cards da lista), agrupada por categoria, em paisagem.
  static Future<Uint8List> _planilhaCustos({
    required PdfPageFormat format,
    required String empresa,
    required String filtroNome,
    required String filtroCategoria,
    required List<ProdutoPdfDados> produtos,
  }) {
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String pct(num? v) => v == null ? '-' : '${formatPtBrMoney(v)}%';
    String pctSinal(num? v) => v == null ? '-' : '${v >= 0 ? '+' : '-'}${formatPtBrMoney(v.abs())}%';
    String qtd(num? v) => v == null ? '-' : (v % 1 == 0 ? formatPtBrMoneyThousands(v, decimalDigits: 0) : ReceitaPdfReport.qtdeTexto(v));
    String data(DateTime? dt) {
      if (dt == null) return '-';
      String two(int n) => n.toString().padLeft(2, '0');
      return '${two(dt.day)}/${two(dt.month)}/${dt.year}';
    }

    // Agrupa por categoria (ordem alfabética; "Sem categoria" por último),
    // mantendo dentro do grupo a ordem da lista.
    final porCategoria = <String, List<ProdutoPdfDados>>{};
    for (final p in produtos) {
      porCategoria.putIfAbsent((p.categoria ?? '').trim(), () => []).add(p);
    }
    final nomes = porCategoria.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty) return 1;
        if (b.isEmpty) return -1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });

    final grupos = [
      for (final nome in nomes)
        () {
          final itens = porCategoria[nome]!;
          final c = itens.first; // dados da categoria são iguais em todos os produtos dela
          return RelatorioPdfGrupo(
            titulo: nome.isEmpty ? 'Sem categoria' : nome,
            info: [
              if (nome.isNotEmpty) ...[
                'Produção mensal prevista: ${qtd(c.producaoMes)}',
                '% Rateio de despesa: ${pct(c.rateioPct)}',
                'Margem de lucro: ${pct(c.margemPct)}',
              ],
              '${itens.length} produto(s)',
            ].join('   |   '),
            data: [
              for (final p in itens)
                [
                  p.codigo,
                  [p.nome.isEmpty ? '(sem nome)' : p.nome, if (p.inativo) '(inativo)'].join(' '),
                  money(p.custoProducao),
                  qtd(p.qtdProduzida),
                  money(p.custoUn),
                  money(p.fixaUn),
                  money(p.variavelUn),
                  money(p.precoCalculado),
                  money(p.precoDefinido),
                  pctSinal(p.lucroAtualPct),
                  data(p.atualizadoEm),
                ],
            ],
          );
        }(),
    ];

    return RelatorioPdfBase.gerarTabela(
      format: format,
      titulo: produtos.length == 1 ? 'Custos e preços do produto' : 'Custos e preços dos produtos',
      infoLinhas: [
        [
          'Empresa: $empresa',
          if (filtroCategoria.trim().isNotEmpty) 'Categoria: ${filtroCategoria.trim()}',
          if (filtroNome.trim().isNotEmpty) 'Filtro: ${filtroNome.trim()}',
          'Produtos: ${produtos.length}',
          'Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        ].join('   |   '),
      ],
      headers: const [
        'Código',
        'Produto',
        'Custo de produção',
        'Qtd produzida',
        'Custo produção / un.',
        'Despesa fixa / un.',
        'Despesa variável / un.',
        'Preço venda calculado / un.',
        'Preço venda definido / un.',
        'Lucro atual',
        'Preço atualizado em',
      ],
      grupos: grupos,
      colunasEsquerda: const {0, 1},
      larguras: {0: const pw.FlexColumnWidth(0.9), 1: const pw.FlexColumnWidth(2.6)},
      mensagemVazio: 'Nenhum produto encontrado para o filtro selecionado.',
      // Fórmulas no alto (uma vez; os valores de cada produto estão na linha dele).
      antes: [
        _quadroFormulas(formulasPlanilha),
        pw.SizedBox(height: 2),
      ],
    );
  }

  /// Faixa da receita + ingredientes + materiais: se os ingredientes cabem numa
  /// página, a faixa e a tabela de ingredientes vão juntas (a faixa não fica
  /// sozinha no fim da página).
  static List<pw.Widget> _juntarSeCouber(int linhasIngredientes, List<pw.Widget> partes) {
    if (partes.length < 2 || linhasIngredientes > ReceitaPdfReport.limiteLinhasJuntas) return partes;
    return [
      pw.Inseparable(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: partes.sublist(0, 2))),
      ...partes.sublist(2),
    ];
  }

  static pw.Widget _quadroFormulas(List<(String, String, String?)> linhas) => RelatorioPdfBase.quadroFormulas(linhas);

  /// Fórmulas das planilhas de produtos (Custos e preços e Precificação),
  /// sem valores: cada produto tem os seus na própria linha.
  static const List<(String, String, String?)> formulasPlanilha = [
    ('Custo de produção', 'soma do custo das receitas no produto (custo da receita / rendimento x qtd usada); na revenda, custo do item comprado', null),
    ('Custo produção / un.', 'custo de produção / qtd produzida', null),
    (
      'Despesa fixa / un. e Despesa variável / un.',
      'soma das despesas ativas x % rateio da categoria / produção mensal prevista da categoria',
      null,
    ),
    (
      'Preço venda calculado / un.',
      '(custo produção/un. + despesa fixa/un. + despesa variável/un.) x (1 + margem de lucro)',
      null,
    ),
    ('Lucro atual', 'preço definido / (custo produção/un. + despesa fixa/un. + despesa variável/un.) - 1', null),
  ];

  static int? _toInt(Object? v) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');

  static String? _texto(Object? v) {
    final t = v?.toString().trim();
    return (t == null || t.isEmpty || t == 'null') ? null : t;
  }

  static String? _rel(Object? related, String field) {
    final m = related is List ? (related.isEmpty ? null : related.first) : related;
    return m is Map ? _texto(m[field]) : null;
  }
}
