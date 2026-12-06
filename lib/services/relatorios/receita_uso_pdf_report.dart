import 'package:bakepro/services/relatorios/receita_pdf_report.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Um produto que usa a receita.
class ReceitaUsoProduto {
  ReceitaUsoProduto({this.codigo, required this.produto, this.categoria, this.inativo = false});
  final String? codigo;
  final String produto;
  final String? categoria;
  final bool inativo;

  /// Quantidade de cada lançamento da receita no produto.
  final List<num> parcelas = [];

  num get quantidade => parcelas.fold<num>(0, (acc, q) => acc + q);
}

/// Dados da receita e dos produtos que a usam.
class ReceitaUsoDados {
  const ReceitaUsoDados({
    required this.receita,
    this.unidade,
    this.qtdReceita,
    this.custoReceita,
    this.virouItem = false,
    this.produtos = const [],
  });
  final String receita;
  final String? unidade;
  final num? qtdReceita;
  final num? custoReceita;

  /// Receita marcada como "Virou item" (`receita.virouitem`).
  final bool virouItem;
  final List<ReceitaUsoProduto> produtos;

  /// Custo da receita por unidade de rendimento (custo ÷ rendimento).
  num? get custoPorUnidade {
    final q = qtdReceita;
    final c = custoReceita;
    if (q == null || q <= 0 || c == null) return null;
    return c / q;
  }
}

/// Relatório "Uso da receita nos produtos": em quais produtos a receita entra
/// e com que quantidade (na unidade de rendimento da receita).
class ReceitaUsoPdfReport {
  /// Carrega a receita [receitaId] e os produtos da empresa [empresaId] que a usam.
  static Future<ReceitaUsoDados> carregar(int receitaId, {int? empresaId}) async {
    final client = SupabaseConfig.client;
    final results = await Future.wait<Object?>([
      client.from('receita').select('nome,custoreceita,qtdreceita,virouitem,unidade:unidadeid(unidade)').eq('receitaid', receitaId).maybeSingle(),
      client
          .from('produtoreceita')
          .select('produtoid,quantidadereceita,produto:produtoid(codigo,nome,status,empresaid,categoria:categoriaid(nome))')
          .eq('receitaid', receitaId),
    ]);
    final rec = results[0] as Map<String, dynamic>?;
    final rows = List<Map<String, dynamic>>.from(results[1] as List);

    // Uma linha por produto, somando os lançamentos da receita nele.
    final porProduto = <Object, ReceitaUsoProduto>{};
    for (final r in rows) {
      final p = r['produto'];
      if (p is! Map) continue;
      final emp = p['empresaid'];
      if (empresaId != null && emp is num && emp.toInt() != empresaId) continue;
      final uso = porProduto.putIfAbsent(
        r['produtoid'] ?? p['nome'] ?? '',
        () => ReceitaUsoProduto(
          codigo: _texto(p['codigo']),
          produto: _texto(p['nome']) ?? '-',
          categoria: _rel(p['categoria'], 'nome'),
          inativo: (p['status'] ?? '').toString().trim().toUpperCase() == 'I',
        ),
      );
      final q = parsePtBrNumber(r['quantidadereceita']);
      if (q != null) uso.parcelas.add(q);
    }
    final produtos = porProduto.values.toList()..sort((a, b) => a.produto.toLowerCase().compareTo(b.produto.toLowerCase()));
    debugPrint('ReceitaUsoPdfReport: receita=$receitaId ${produtos.length} produto(s)');

    return ReceitaUsoDados(
      receita: _texto(rec?['nome']) ?? 'Receita #$receitaId',
      unidade: _rel(rec?['unidade'], 'unidade'),
      qtdReceita: parsePtBrNumber(rec?['qtdreceita']),
      custoReceita: parsePtBrNumber(rec?['custoreceita']),
      virouItem: rec?['virouitem'] == true,
      produtos: produtos,
    );
  }

  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required ReceitaUsoDados dados,
  }) {
    String money(num? v, {int casas = 2}) => v == null ? '-' : formatPtBrCurrency(v, decimalDigits: casas);
    String qtde(num v) => _comUnidade(ReceitaPdfReport.qtdeTexto(v), dados.unidade);
    String curto(num v) {
      var t = ReceitaPdfReport.qtdeTexto(v);
      if (t.endsWith(',00')) t = t.substring(0, t.length - 3);
      return t;
    }

    // Receita lançada mais de uma vez no produto: soma e as parcelas.
    String qtdeDoProduto(ReceitaUsoProduto p) {
      if (p.parcelas.isEmpty) return '-';
      final soma = qtde(p.quantidade);
      return p.parcelas.length == 1 ? soma : '$soma (${p.parcelas.map(curto).join(' + ')})';
    }

    final custoUn = dados.custoPorUnidade;
    num? custoNoProduto(num q) => custoUn == null ? null : custoUn * q;

    final produtos = dados.produtos;
    final totalQtde = produtos.fold<num>(0, (acc, p) => acc + p.quantidade);
    final totalCusto = custoUn == null ? null : custoUn * totalQtde;

    final rendimento = dados.qtdReceita == null ? '-' : qtde(dados.qtdReceita!);
    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Uso da receita nos produtos',
      paisagem: false,
      infoLinhas: [
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Receita: ${dados.receita}',
        'Rendimento: $rendimento   |   Custo da receita: ${money(dados.custoReceita)}'
            '${custoUn == null ? '' : '   |   Custo por ${dados.unidade ?? 'unidade'}: ${money(custoUn, casas: 4)}'}',
        'Usada em ${produtos.length} produto(s)${dados.virouItem ? '   |   Virou item' : ''}',
      ],
      conteudo: [
        if (produtos.isEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 24),
            child: pw.Text('Esta receita não é usada em nenhum produto.'),
          )
        else ...[
          RelatorioPdfBase.tituloGrupo('Produtos', info: '${produtos.length} produto(s)'),
          RelatorioPdfBase.tabela(
            headers: const ['Código', 'Produto', 'Categoria', 'Situação', 'Qtde utilizada', 'Custo no produto'],
            data: [
              for (final p in produtos)
                [
                  p.codigo ?? '-',
                  p.produto,
                  p.categoria ?? '-',
                  p.inativo ? 'Inativo' : 'Ativo',
                  qtdeDoProduto(p),
                  money(custoNoProduto(p.quantidade)),
                ],
              if (produtos.length > 1) ['Total', '', '', '', qtde(totalQtde), money(totalCusto)],
            ],
            colunasEsquerda: const {0, 1, 2, 3},
            larguras: {
              0: const pw.FlexColumnWidth(0.8),
              1: const pw.FlexColumnWidth(2.6),
              2: const pw.FlexColumnWidth(1.4),
              3: const pw.FlexColumnWidth(0.7),
              4: const pw.FlexColumnWidth(1.5),
              5: const pw.FlexColumnWidth(1.1),
            },
            linhasDestaque: produtos.length > 1 ? {produtos.length} : const {},
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Custo no produto = custo da receita ÷ rendimento × quantidade utilizada.',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
          ),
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
