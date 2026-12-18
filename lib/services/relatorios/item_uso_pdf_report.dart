import 'package:bakepro/services/relatorios/receita_pdf_report.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Uma receita que usa o item (como ingrediente ou material de preparo).
class ItemUsoReceita {
  ItemUsoReceita({required this.receita, this.inativa = false, this.rendimento});
  final String receita;
  final bool inativa;

  /// Rendimento da receita já com a unidade (ex.: "14 unid").
  final String? rendimento;

  /// Quantidade de cada lançamento do item na receita (o mesmo item pode
  /// entrar mais de uma vez, ex.: na massa e na cobertura).
  final List<num> parcelas = [];
  num custo = 0;

  num get quantidade => parcelas.fold<num>(0, (acc, q) => acc + q);
}

/// Relatório "Uso do item nas receitas": em quais receitas o item entra e
/// com que quantidade (na unidade de uso do item).
class ItemUsoPdfReport {
  /// Carrega as receitas da empresa [empresaId] que usam o item [itemId];
  /// devolve (ingredientes, materiais), cada lista em ordem alfabética.
  static Future<(List<ItemUsoReceita>, List<ItemUsoReceita>)> carregar(int itemId, {int? empresaId}) async {
    final client = SupabaseConfig.client;
    const receitaSelect = 'receitaid,receita:receitaid(nome,status,empresaid,qtdreceita,unidade:unidadeid(unidade))';
    final results = await Future.wait([
      client.from('ingrediente').select('quantidadegrama,custoingrediente,$receitaSelect').eq('itemid', itemId),
      client.from('material').select('quantidade,customaterial,$receitaSelect').eq('itemid', itemId),
    ]);

    // Uma linha por receita, somando os lançamentos do item nela.
    List<ItemUsoReceita> montar(List rows, String colQtde, String colCusto) {
      final porReceita = <Object, ItemUsoReceita>{};
      for (final r in rows.cast<Map<String, dynamic>>()) {
        final rec = r['receita'];
        if (rec is! Map) continue;
        final emp = rec['empresaid'];
        if (empresaId != null && emp is num && emp.toInt() != empresaId) continue;
        final uso = porReceita.putIfAbsent(r['receitaid'] ?? rec['nome'] ?? '', () {
          final qtdReceita = parsePtBrNumber(rec['qtdreceita']);
          return ItemUsoReceita(
            receita: _texto(rec['nome']) ?? '-',
            inativa: (rec['status'] ?? '').toString().trim().toUpperCase() == 'I',
            rendimento: qtdReceita == null
                ? null
                : _comUnidade(ReceitaPdfReport.qtdeTexto(qtdReceita), _rel(rec['unidade'], 'unidade')),
          );
        });
        final qtde = parsePtBrNumber(r[colQtde]);
        if (qtde != null) uso.parcelas.add(qtde);
        uso.custo += parsePtBrNumber(r[colCusto]) ?? 0;
      }
      return porReceita.values.toList()..sort((a, b) => a.receita.toLowerCase().compareTo(b.receita.toLowerCase()));
    }

    final ingredientes = montar(results[0] as List, 'quantidadegrama', 'custoingrediente');
    final materiais = montar(results[1] as List, 'quantidade', 'customaterial');
    debugPrint('ItemUsoPdfReport: item=$itemId ${ingredientes.length} ingrediente(s), ${materiais.length} material(is)');
    return (ingredientes, materiais);
  }

  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required String item,
    String? tipo,
    String? unidade,
    num? custoUnitario,
    required List<ItemUsoReceita> ingredientes,
    required List<ItemUsoReceita> materiais,
  }) {
    String money(num? v, {int casas = 2}) => v == null ? '-' : formatPtBrCurrency(v, decimalDigits: casas);
    String qtde(num? v) => v == null ? '-' : _comUnidade(ReceitaPdfReport.qtdeTexto(v), unidade);

    // Item lançado mais de uma vez na receita: soma e as parcelas (ex.: "110,00 g (90 + 20)").
    String qtdeDaReceita(ItemUsoReceita l) {
      if (l.parcelas.isEmpty) return '-';
      final soma = qtde(l.quantidade);
      if (l.parcelas.length == 1) return soma;
      String curto(num v) {
        var t = ReceitaPdfReport.qtdeTexto(v);
        if (t.endsWith(',00')) t = t.substring(0, t.length - 3);
        return t;
      }

      return '$soma (${l.parcelas.map(curto).join(' + ')})';
    }

    pw.Widget secao(String titulo, List<ItemUsoReceita> linhas, String vazio) {
      final totalQtde = linhas.fold<num>(0, (acc, l) => acc + l.quantidade);
      final totalCusto = linhas.fold<num>(0, (acc, l) => acc + l.custo);
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          RelatorioPdfBase.tituloGrupo(titulo, info: '${linhas.length} receita(s)'),
          if (linhas.isEmpty)
            pw.Text(vazio, style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
          else
            RelatorioPdfBase.tabela(
              headers: const ['Receita', 'Situação', 'Rendimento', 'Qtde utilizada', 'Custo na receita'],
              data: [
                for (final l in linhas)
                  [l.receita, l.inativa ? 'Inativa' : 'Ativa', l.rendimento ?? '-', qtdeDaReceita(l), money(l.custo)],
                if (linhas.length > 1) ['Total', '', '', qtde(totalQtde), money(totalCusto)],
              ],
              colunasEsquerda: const {0, 1},
              larguras: {
                0: const pw.FlexColumnWidth(2.6),
                1: const pw.FlexColumnWidth(0.7),
                2: const pw.FlexColumnWidth(1.4),
                3: const pw.FlexColumnWidth(1.5),
              },
              linhasDestaque: linhas.length > 1 ? {linhas.length} : const {},
            ),
        ],
      );
    }

    // Receitas distintas (uma receita pode usar o item como ingrediente e como material).
    final total = {for (final l in [...ingredientes, ...materiais]) l.receita}.length;

    // Fórmulas com os valores do item (a 1ª receita como exemplo).
    final todas = [...ingredientes, ...materiais];
    final ex = todas.where((l) => l.parcelas.isNotEmpty).firstOrNull;
    final u = unidade ?? 'unidade';
    final totalCusto = todas.fold<num>(0, (acc, l) => acc + l.custo);
    final formulas = <(String, String, String?)>[
      (
        'Custo unitário',
        'custo em uso do item por $u (do cadastro, da última compra, médio ou anterior; '
            'item produzido: custo da receita / rendimento)',
        money(custoUnitario, casas: 4),
      ),
      if (ex != null)
        (
          'Custo na receita',
          'custo unitário x quantidade utilizada'
              '${custoUnitario == null ? '' : ' (ex.: ${ex.receita}: ${money(custoUnitario, casas: 4)} x ${qtde(ex.quantidade)})'}',
          money(ex.custo),
        ),
      if (todas.length > 1)
        ('Total', 'soma do custo do item em todas as receitas', money(totalCusto)),
    ];
    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Uso do item nas receitas',
      paisagem: false,
      infoLinhas: [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Item: $item${tipo == null ? '' : '   |   Tipo: $tipo'}${unidade == null ? '' : '   |   Unidade de uso: $unidade'}'
            '${custoUnitario == null ? '' : '   |   Custo unitário: ${money(custoUnitario, casas: 4)}'}',
        'Usado em $total receita(s)',
      ],
      conteudo: [
        if (total == 0)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 24),
            child: pw.Text('Este item não é usado em nenhuma receita.'),
          )
        else ...[
          RelatorioPdfBase.quadroFormulas(formulas),
          if (ingredientes.isNotEmpty || materiais.isEmpty)
            secao('Como ingrediente', ingredientes, 'Não é ingrediente de nenhuma receita.'),
          if (materiais.isNotEmpty) secao('Como material de preparo', materiais, 'Não é material de nenhuma receita.'),
        ],
      ],
    );
  }

  static String _comUnidade(String valor, String? unidade) => unidade == null ? valor : '$valor $unidade';

  static String? _texto(Object? v) {
    final t = v?.toString().trim();
    return (t == null || t.isEmpty || t == 'null') ? null : t;
  }

  static String? _rel(Object? related, String field) {
    final m = related is List ? (related.isEmpty ? null : related.first) : related;
    return m is Map ? _texto(m[field]) : null;
  }
}
