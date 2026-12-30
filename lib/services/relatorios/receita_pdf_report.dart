import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Uma linha (ingrediente ou material) da receita no relatório.
class ReceitaPdfItem {
  const ReceitaPdfItem({required this.nome, this.unidade, this.quantidade, this.custoUnitario, this.custoNaReceita, this.receitaOrigemId});
  final String nome;
  final String? unidade;
  final num? quantidade;
  final num? custoUnitario;
  final num? custoNaReceita;

  /// Receita que produz o item (`item.receitaid`), quando o item é uma receita
  /// que virou item. A unidade e o rendimento são os da receita.
  final int? receitaOrigemId;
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
    this.controlaEstoque = false,
    this.ingredientes = const [],
    this.materiais = const [],
  });
  final int? receitaId;
  final String nome;
  final String? descricao;
  final num? qtdReceita;
  final String? unidade;
  final bool inativa;

  /// O que a receita faz tem estoque próprio (há um item ligado a ela).
  final bool controlaEstoque;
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
    const itemSelect = 'item:itemid(nome,custounitario,receitaid,unidade:unidadeid(unidade))';

    final results = await Future.wait([
      client.from('receita').select('receitaid,nome,descricao,qtdreceita,status,itemligado:item!fk_item_receita(itemid),unidade:unidadeid(unidade)').inFilter('receitaid', receitaIds),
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
        controlaEstoque: _rel(r['itemligado'], 'itemid') != null,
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
      receitaOrigemId: item is Map ? _toInt(item['receitaid']) : null,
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
  /// [dentroDeBloco]: título menor e cabeçalho da tabela claro (a seção fica
  /// dentro do bloco da receita, que já tem o nome em destaque).
  static pw.Widget secaoItens(String titulo, List<ReceitaPdfItem> itens, num total, String vazio, {bool dentroDeBloco = false}) {
    String money(num? v, {int casas = 2}) => v == null ? '-' : formatPtBrCurrency(v, decimalDigits: casas);
    final secao = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Padding(
          padding: pw.EdgeInsets.only(top: dentroDeBloco ? 6 : 8, bottom: 3),
          child: pw.Text(
            '$titulo (${itens.length})',
            style: pw.TextStyle(
              fontSize: dentroDeBloco ? 9 : 10,
              fontWeight: pw.FontWeight.bold,
              color: dentroDeBloco ? PdfColors.brown800 : null,
            ),
          ),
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
            cabecalhoClaro: dentroDeBloco,
          ),
      ],
    );
    // Tabela curta: título e tabela vão juntos para a próxima página (o título
    // não fica sozinho no fim da página). Tabela longa pode quebrar entre páginas.
    return itens.length <= limiteLinhasJuntas ? pw.Inseparable(child: secao) : secao;
  }

  /// Até quantas linhas uma tabela é mantida inteira na mesma página.
  static const int limiteLinhasJuntas = 20;

  /// Tabela longa: quantas linhas acompanham o título da seção na mesma página.
  static const int _linhasIniciais = 6;

  /// Receita com até esta soma de ingredientes + materiais fica inteira na mesma página.
  static const int _receitaInteiraAte = 16;

  /// Descrição acima deste tamanho não é presa ao restante (evita bloco maior que a página).
  static const int _descricaoLongaAcima = 300;

  /// Seção "Ingredientes"/"Materiais" em duas partes, para o relatório de receitas
  /// controlar a quebra de página: [primeiro] = título da seção + tabela inteira
  /// (curta) ou as primeiras linhas (longa); [resto] = demais linhas da tabela
  /// longa (repete o cabeçalho e pode quebrar entre páginas).
  static ({pw.Widget primeiro, pw.Widget? resto}) _secaoPartes(
      String titulo, List<ReceitaPdfItem> itens, num total, String vazio) {
    String money(num? v, {int casas = 2}) => v == null ? '-' : formatPtBrCurrency(v, decimalDigits: casas);
    pw.Widget tabela(List<List<String>> linhas, {required bool comTotal}) => RelatorioPdfBase.tabela(
          headers: const ['Item', 'Unid', 'Qtde', 'Custo unit.', 'Custo na receita'],
          data: linhas,
          colunasEsquerda: const {0, 1},
          larguras: {0: const pw.FlexColumnWidth(4), 1: const pw.FlexColumnWidth(0.8)},
          linhasDestaque: comTotal ? {linhas.length - 1} : const {},
        );
    pw.Widget comTitulo(pw.Widget corpo) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 8, bottom: 3),
              child: pw.Text('$titulo (${itens.length})', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
            ),
            corpo,
          ],
        );

    if (itens.isEmpty) {
      return (primeiro: comTitulo(pw.Text(vazio, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))), resto: null);
    }
    final linhas = [
      for (final i in itens)
        [i.nome, i.unidade ?? '-', qtdeTexto(i.quantidade), money(i.custoUnitario, casas: 4), money(i.custoNaReceita)],
      ['Total', '', '', '', money(total)],
    ];
    if (itens.length <= limiteLinhasJuntas) {
      return (primeiro: comTitulo(tabela(linhas, comTotal: true)), resto: null);
    }
    return (
      primeiro: comTitulo(tabela(linhas.sublist(0, _linhasIniciais), comTotal: false)),
      resto: tabela(linhas.sublist(_linhasIniciais), comTotal: true),
    );
  }

  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    String filtroNome = '',
    String filtroEstoque = '',
    required List<ReceitaPdfDados> receitas,
  }) {
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String qtde(num? v) => qtdeTexto(v);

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

    // Fórmulas com os valores da receita, logo acima dos cards de custo.
    pw.Widget formulas(ReceitaPdfDados r) {
      String soma(List<ReceitaPdfItem> itens) =>
          itens.isEmpty ? 'nenhum' : itens.map((i) => money(i.custoNaReceita)).join(' + ');
      final rendimento = [if (r.qtdReceita != null) qtde(r.qtdReceita), if (r.unidade != null) r.unidade!].join(' ');
      final q = r.qtdReceita;
      return pw.Padding(
        padding: const pw.EdgeInsets.only(top: 2),
        child: RelatorioPdfBase.quadroFormulas([
          (
            'Custo dos ingredientes',
            'soma de (custo unit. x qtde) de cada ingrediente: ${soma(r.ingredientes)}',
            money(r.custoIngredientes),
          ),
          (
            'Custo dos materiais',
            'soma de (custo unit. x qtde) de cada material: ${soma(r.materiais)}',
            money(r.custoMateriais),
          ),
          (
            'Custo total da receita',
            'custo dos ingredientes + custo dos materiais = ${money(r.custoIngredientes)} + ${money(r.custoMateriais)}',
            money(r.custoTotal),
          ),
          (
            'Custo por unidade',
            q == null || q == 0
                ? 'custo total / rendimento (sem rendimento)'
                : 'custo total / rendimento = ${money(r.custoTotal)} / $rendimento',
            q == null || q == 0 ? '-' : formatPtBrCurrency(r.custoTotal / q, decimalDigits: 4),
          ),
        ]),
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

    // Quebra de página: o título da receita nunca fica sozinho no fim da página.
    // - Receita pequena: inteira na mesma página (vai toda para a próxima se não couber).
    // - Receita grande: título + descrição + custos + início dos ingredientes juntos;
    //   o restante pode quebrar, e cada seção mantém seu título com a tabela.
    pw.Widget junto(List<pw.Widget> filhos) =>
        pw.Inseparable(child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: filhos));

    List<pw.Widget> receitaBlocos(ReceitaPdfDados r) {
      final titulo = RelatorioPdfBase.tituloGrupo(tituloReceita(r));
      final descricao = r.descricao == null
          ? null
          : pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 2),
              child: pw.Text(r.descricao!, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800)),
            );
      final ing = _secaoPartes('Ingredientes', r.ingredientes, r.custoIngredientes, 'Nenhum ingrediente cadastrado.');
      final mat = _secaoPartes('Materiais', r.materiais, r.custoMateriais, 'Nenhum material cadastrado.');
      final descricaoLonga = (r.descricao?.length ?? 0) > _descricaoLongaAcima;

      if (!descricaoLonga && r.ingredientes.length + r.materiais.length <= _receitaInteiraAte) {
        return [junto([titulo, if (descricao != null) descricao, formulas(r), resumo(r), ing.primeiro, mat.primeiro])];
      }
      return [
        if (descricaoLonga) ...[
          junto([titulo, descricao!]),
          junto([formulas(r), resumo(r), ing.primeiro]),
        ] else
          junto([titulo, if (descricao != null) descricao, formulas(r), resumo(r), ing.primeiro]),
        if (ing.resto != null) ing.resto!,
        junto([mat.primeiro]),
        if (mat.resto != null) mat.resto!,
      ];
    }

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: receitas.length == 1 ? 'Receita' : 'Receitas',
      paisagem: false,
      infoLinhas: [
        [
          'Empresa: $empresa',
          if (filtroNome.trim().isNotEmpty) 'Filtro: ${filtroNome.trim()}',
          if (filtroEstoque.isNotEmpty) 'Controla estoque: $filtroEstoque',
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
            ...receitaBlocos(r),
          ],
      ],
    );
  }

  /// Planilha "Receitas": uma linha por receita, com rendimento, custos,
  /// situação e se controla estoque (receitas filtradas na lista).
  static Future<Uint8List> planilha({
    required PdfPageFormat format,
    required String empresa,
    String filtroNome = '',
    String filtroEstoque = '',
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

    final marcadas = receitas.where((r) => r.controlaEstoque).length;
    return RelatorioPdfBase.gerarTabela(
      format: format,
      titulo: 'Planilha de receitas',
      infoLinhas: [
        [
          'Empresa: $empresa',
          if (filtroNome.trim().isNotEmpty) 'Filtro: ${filtroNome.trim()}',
          if (filtroEstoque.isNotEmpty) 'Controla estoque: $filtroEstoque',
          'Receitas: ${receitas.length}',
          'Controlam estoque: $marcadas',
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
        'Controla estoque',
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
            r.controlaEstoque ? 'Sim' : 'Não',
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
      // Fórmulas no alto (uma vez; os valores de cada receita estão na linha dela).
      antes: [
        RelatorioPdfBase.quadroFormulas(const [
          ('Custo ingredientes', 'soma de (custo unit. x qtde) de cada ingrediente da receita', null),
          ('Custo materiais', 'soma de (custo unit. x qtde) de cada material da receita', null),
          ('Custo total', 'custo ingredientes + custo materiais', null),
          ('Custo / un.', 'custo total / rendimento da receita', null),
        ]),
        pw.SizedBox(height: 2),
      ],
      notaFinal: 'Ingred./Mat. = quantidade de ingredientes e de materiais da receita.',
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
