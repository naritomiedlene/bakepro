import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Uma linha (ingrediente ou material) da receita no relatório.
class ReceitaPdfItem {
  const ReceitaPdfItem({required this.nome, this.unidade, this.quantidade, this.custoUnitario, this.custoNaReceita});
  final String nome;
  final String? unidade;
  final num? quantidade;
  final num? custoUnitario;
  final num? custoNaReceita;
}

/// Uma receita do relatório, com seus ingredientes e materiais.
class ReceitaPdfDados {
  const ReceitaPdfDados({
    this.receitaId,
    required this.nome,
    this.descricao,
    this.qtdReceita,
    this.unidade,
    this.inativa = false,
    this.virouItem = false,
    this.ingredientes = const [],
    this.materiais = const [],
  });
  final int? receitaId;
  final String nome;
  final String? descricao;
  final num? qtdReceita;
  final String? unidade;
  final bool inativa;

  /// Receita marcada como "Virou item" (`receita.virouitem`).
  final bool virouItem;
  final List<ReceitaPdfItem> ingredientes;
  final List<ReceitaPdfItem> materiais;

  num get custoIngredientes => ingredientes.fold<num>(0, (acc, i) => acc + (i.custoNaReceita ?? 0));
  num get custoMateriais => materiais.fold<num>(0, (acc, i) => acc + (i.custoNaReceita ?? 0));
  num get custoTotal => custoIngredientes + custoMateriais;
}

/// Relatório "Receitas": custos totais e a relação de ingredientes e de
/// materiais de cada receita (mesmos valores das telas da receita).
class ReceitaPdfReport {
  /// Carrega as receitas [receitaIds] (já filtradas pela empresa na tela),
  /// na ordem informada, com ingredientes e materiais.
  static Future<List<ReceitaPdfDados>> carregar(List<int> receitaIds) async {
    if (receitaIds.isEmpty) return const [];
    final client = SupabaseConfig.client;
    const itemSelect = 'item:itemid(nome,custounitario,unidade:unidadeid(unidade))';

    final results = await Future.wait([
      client.from('receita').select('receitaid,nome,descricao,qtdreceita,status,virouitem,unidade:unidadeid(unidade)').inFilter('receitaid', receitaIds),
      client.from('ingrediente').select('receitaid,quantidadegrama,custoingrediente,$itemSelect').inFilter('receitaid', receitaIds),
      client.from('material').select('receitaid,quantidade,customaterial,$itemSelect').inFilter('receitaid', receitaIds),
    ]);
    final receitas = List<Map<String, dynamic>>.from(results[0] as List);
    final ingredientes = List<Map<String, dynamic>>.from(results[1] as List);
    final materiais = List<Map<String, dynamic>>.from(results[2] as List);

    List<ReceitaPdfItem> itensDa(int receitaId, List<Map<String, dynamic>> rows, String colQtde, String colCusto) {
      final itens = [
        for (final r in rows.where((r) => _toInt(r['receitaid']) == receitaId)) _item(r, colQtde, colCusto),
      ];
      itens.sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
      return itens;
    }

    final porId = {for (final r in receitas) _toInt(r['receitaid']): r};
    final out = <ReceitaPdfDados>[];
    for (final id in receitaIds) {
      final r = porId[id];
      if (r == null) continue;
      out.add(ReceitaPdfDados(
        receitaId: id,
        nome: (r['nome'] ?? '').toString().trim(),
        descricao: _texto(r['descricao']),
        qtdReceita: parsePtBrNumber(r['qtdreceita']),
        unidade: _rel(r['unidade'], 'unidade'),
        inativa: (r['status'] ?? '').toString().trim().toUpperCase() == 'I',
        virouItem: r['virouitem'] == true,
        ingredientes: itensDa(id, ingredientes, 'quantidadegrama', 'custoingrediente'),
        materiais: itensDa(id, materiais, 'quantidade', 'customaterial'),
      ));
    }
    debugPrint('ReceitaPdfReport: ${out.length} receita(s), ${ingredientes.length} ingrediente(s), ${materiais.length} material(is)');
    return out;
  }

  /// Mesma regra das listas da receita: usa o custo gravado; se vier vazio ou
  /// zero, calcula custo unitário do item × quantidade.
  static ReceitaPdfItem _item(Map<String, dynamic> r, String colQtde, String colCusto) {
    final item = r['item'];
    final nome = item is Map ? _texto(item['nome']) : null;
    final custoUnit = item is Map ? parsePtBrNumber(item['custounitario']) : null;
    final unidade = item is Map ? _rel(item['unidade'], 'unidade') : null;
    final qtde = parsePtBrNumber(r[colQtde]);
    var custo = parsePtBrNumber(r[colCusto]);
    if ((custo == null || custo == 0) && custoUnit != null && qtde != null) {
      final calculado = custoUnit * qtde;
      if (custo == null || calculado > 0) custo = calculado;
    }
    return ReceitaPdfItem(
      nome: nome ?? 'Item #${r['itemid'] ?? '?'}',
      unidade: unidade,
      quantidade: qtde,
      custoUnitario: custoUnit,
      custoNaReceita: custo,
    );
  }

  /// Quantidade com 2 a 4 casas (zeros finais além da 2ª casa removidos).
  static String qtdeTexto(num? v) {
    if (v == null) return '-';
    var q = formatPtBrMoneyThousands(v, decimalDigits: 4);
    while (q.endsWith('0') && q.length - q.lastIndexOf(',') - 1 > 2) {
      q = q.substring(0, q.length - 1);
    }
    return q;
  }

  /// Seção "Ingredientes"/"Materiais" com a tabela dos itens e a linha de total.
  /// Também usada no relatório de produto (ficha completa).
  static pw.Widget secaoItens(String titulo, List<ReceitaPdfItem> itens, num total, String vazio) {
    String money(num? v, {int casas = 2}) => v == null ? '-' : formatPtBrCurrency(v, decimalDigits: casas);
    final secao = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 8, bottom: 3),
          child: pw.Text('$titulo (${itens.length})', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
        ),
        if (itens.isEmpty)
          pw.Text(vazio, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
        else
          RelatorioPdfBase.tabela(
            headers: const ['Item', 'Unid', 'Qtde', 'Custo unit.', 'Custo na receita'],
            data: [
              for (final i in itens)
                [i.nome, i.unidade ?? '-', qtdeTexto(i.quantidade), money(i.custoUnitario, casas: 4), money(i.custoNaReceita)],
              ['Total', '', '', '', money(total)],
            ],
            colunasEsquerda: const {0, 1},
            larguras: {0: const pw.FlexColumnWidth(4), 1: const pw.FlexColumnWidth(0.8)},
            linhasDestaque: {itens.length},
          ),
      ],
    );
    // Tabela curta: título e tabela vão juntos para a próxima página (o título
    // não fica sozinho no fim da página). Tabela longa pode quebrar entre páginas.
    return itens.length <= limiteLinhasJuntas ? pw.Inseparable(child: secao) : secao;
  }

  /// Até quantas linhas uma tabela é mantida inteira na mesma página.
  static const int limiteLinhasJuntas = 20;

  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    String filtroNome = '',
    String filtroVirouItem = '',
    required List<ReceitaPdfDados> receitas,
  }) {
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String qtde(num? v) => qtdeTexto(v);
    final secao = secaoItens;

    pw.Widget resumo(ReceitaPdfDados r) {
      pw.Widget bloco(String label, String valor, {bool destaque = false}) => pw.Expanded(
            child: pw.Container(
              margin: const pw.EdgeInsets.only(right: 6),
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: pw.BoxDecoration(
                color: destaque ? PdfColors.orange50 : PdfColors.grey100,
                border: pw.Border.all(color: destaque ? PdfColors.orange700 : PdfColors.grey400, width: 0.6),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(label, style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
                  pw.Text(valor, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                ],
              ),
            ),
          );
      return pw.Padding(
        padding: const pw.EdgeInsets.only(top: 4),
        child: pw.Row(
          children: [
            bloco('Custo dos ingredientes', money(r.custoIngredientes)),
            bloco('Custo dos materiais', money(r.custoMateriais)),
            bloco('Custo total da receita', money(r.custoTotal), destaque: true),
          ],
        ),
      );
    }

    String tituloReceita(ReceitaPdfDados r) {
      final rendimento = [
        if (r.qtdReceita != null) qtde(r.qtdReceita),
        if (r.unidade != null) r.unidade!,
      ].join(' ');
      return [
        r.nome.isEmpty ? '(sem nome)' : r.nome,
        if (rendimento.isNotEmpty) '($rendimento)',
        if (r.inativa) '- INATIVA',
      ].join(' ');
    }

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: receitas.length == 1 ? 'Receita' : 'Receitas',
      paisagem: false,
      infoLinhas: [
        [
          'Empresa: $empresa',
          if (filtroNome.trim().isNotEmpty) 'Filtro: ${filtroNome.trim()}',
          if (filtroVirouItem.isNotEmpty) 'Virou item: $filtroVirouItem',
          'Receitas: ${receitas.length}',
          'Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        ].join('   |   '),
      ],
      conteudo: [
        if (receitas.isEmpty)
          pw.Padding(padding: const pw.EdgeInsets.only(top: 24), child: pw.Text('Nenhuma receita encontrada para o filtro selecionado.'))
        else
          for (final (i, r) in receitas.indexed) ...[
            if (i > 0) pw.SizedBox(height: 14),
            RelatorioPdfBase.tituloGrupo(tituloReceita(r)),
            if (r.descricao != null)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 2),
                child: pw.Text(r.descricao!, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800)),
              ),
            resumo(r),
            secao('Ingredientes', r.ingredientes, r.custoIngredientes, 'Nenhum ingrediente cadastrado.'),
            secao('Materiais', r.materiais, r.custoMateriais, 'Nenhum material cadastrado.'),
          ],
      ],
    );
  }

  /// Planilha "Receitas": uma linha por receita, com rendimento, custos,
  /// situação e se virou item (receitas filtradas na lista).
  static Future<Uint8List> planilha({
    required PdfPageFormat format,
    required String empresa,
    String filtroNome = '',
    String filtroVirouItem = '',
    required List<ReceitaPdfDados> receitas,
  }) {
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String rendimento(ReceitaPdfDados r) {
      final partes = [if (r.qtdReceita != null) qtdeTexto(r.qtdReceita), if (r.unidade != null) r.unidade!];
      return partes.isEmpty ? '-' : partes.join(' ');
    }

    String custoPorUnidade(ReceitaPdfDados r) {
      final q = r.qtdReceita;
      if (q == null || q == 0) return '-';
      return formatPtBrCurrency(r.custoTotal / q, decimalDigits: 4);
    }

    final marcadas = receitas.where((r) => r.virouItem).length;
    return RelatorioPdfBase.gerarTabela(
      format: format,
      titulo: 'Planilha de receitas',
      infoLinhas: [
        [
          'Empresa: $empresa',
          if (filtroNome.trim().isNotEmpty) 'Filtro: ${filtroNome.trim()}',
          if (filtroVirouItem.isNotEmpty) 'Virou item: $filtroVirouItem',
          'Receitas: ${receitas.length}',
          'Viraram item: $marcadas',
          'Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        ].join('   |   '),
      ],
      headers: const [
        'Código',
        'Receita',
        'Descrição',
        'Rendimento',
        'Ingred.',
        'Custo ingredientes',
        'Mat.',
        'Custo materiais',
        'Custo total',
        'Custo / un.',
        'Situação',
        'Virou item',
      ],
      data: [
        for (final r in receitas)
          [
            r.receitaId?.toString() ?? '-',
            r.nome.isEmpty ? '(sem nome)' : r.nome,
            r.descricao ?? '-',
            rendimento(r),
            '${r.ingredientes.length}',
            money(r.custoIngredientes),
            '${r.materiais.length}',
            money(r.custoMateriais),
            money(r.custoTotal),
            custoPorUnidade(r),
            r.inativa ? 'Inativa' : 'Ativa',
            r.virouItem ? 'Sim' : 'Não',
          ],
      ],
      colunasEsquerda: const {0, 1, 2, 3, 10, 11},
      larguras: {
        0: const pw.FlexColumnWidth(0.7),
        1: const pw.FlexColumnWidth(2.6),
        2: const pw.FlexColumnWidth(2.0),
        3: const pw.FlexColumnWidth(1.1),
        4: const pw.FlexColumnWidth(0.75),
        5: const pw.FlexColumnWidth(1.25),
        6: const pw.FlexColumnWidth(0.6),
        10: const pw.FlexColumnWidth(0.8),
        11: const pw.FlexColumnWidth(0.8),
      },
      mensagemVazio: 'Nenhuma receita encontrada para o filtro selecionado.',
      notaFinal: 'Ingred./Mat. = quantidade de ingredientes e de materiais da receita. '
          'Custo / un. = custo total ÷ rendimento da receita.',
    );
  }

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
