import 'package:bakepro/services/produto_revenda_service.dart';
import 'package:bakepro/services/relatorios/produto_pdf_report.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/services/totaldespesas_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Um produto no relatório "Custo, preço e lucro por produto". Mesmas fórmulas
/// da tela Precificação ([ProdutoPdfReport.formulasPlanilha]).
class CustoPrecoProduto {
  const CustoPrecoProduto({
    required this.nome,
    required this.categoriaId,
    required this.categoria,
    required this.custoProducao,
    required this.qtdProduzida,
    required this.despesasUn,
    required this.margemPct,
    required this.precoDefinido,
  });

  final String nome;
  final int? categoriaId;
  final String categoria;

  /// Null: produto sem receita (ou item de revenda) com custo (não dá para calcular).
  final double? custoProducao;
  final double qtdProduzida;

  /// Despesa fixa + despesa variável por unidade (rateio da categoria).
  final double despesasUn;

  /// Margem de lucro da categoria. Null: produto sem categoria.
  final double? margemPct;
  final double? precoDefinido;

  double? get custoUnitario {
    final c = custoProducao;
    return c == null || qtdProduzida <= 0 ? null : c / qtdProduzida;
  }

  double? get _base {
    final c = custoUnitario;
    return c == null ? null : c + despesasUn;
  }

  double? get precoCalculado {
    final b = _base;
    return b == null ? null : b * (1 + (margemPct ?? 0) / 100);
  }

  /// Lucro atual (%): preço definido sobre custo + despesas por unidade.
  double? get lucroAtualPct {
    final b = _base, p = precoDefinido;
    return b == null || b <= 0 || p == null ? null : (p / b - 1) * 100;
  }

  bool get prejuizo => (lucroAtualPct ?? 0) < 0;

  /// Preço definido abaixo do calculado (centavos de arredondamento não contam).
  bool get abaixoDaMargem {
    final p = precoDefinido, c = precoCalculado;
    return lucroAtualPct != null && p != null && c != null && precoDefinidoAbaixoDoCalculado(p, c);
  }
}

/// Relatório "Custo, preço e lucro por produto" (produtos ativos).
class CustoPrecoProdutoReport {
  static const titulo = 'Custo, preço e lucro por produto';

  static String moeda(num? v) => v == null ? '-' : formatPtBrCurrency(v);
  static String pct(num? v) => v == null ? '-' : '${formatPtBrMoneyThousands(v)}%';
  static String qtd(num v) => v == v.roundToDouble() ? formatPtBrMoneyThousands(v, decimalDigits: 0) : formatPtBrMoneyThousands(v);

  /// Falha de qualquer consulta vira erro: custo zerado daria lucro errado.
  static Future<List<CustoPrecoProduto>> carregar(int empresaId) async {
    final client = SupabaseConfig.client;
    final (produtos, fixa, variavel) = await (
      client
          .from('produto')
          .select('produtoid,nome,categoriaid,qtdproduzida,valorvenda, '
              'categoria:categoriaid(nome,percentualrateiodespesa,percentuallucro,quantidadeproducaomes)')
          .eq('empresaid', empresaId)
          .eq('status', 'A')
          .order('nome', ascending: true)
          .limit(5000),
      TotalDespesasService.somarDespesaFixaAtiva(empresaId),
      TotalDespesasService.somarDespesaVariavelAtiva(empresaId),
    ).wait;

    final ids = [for (final p in produtos) (p['produtoid'] as num).toInt()];
    final receitas = ids.isEmpty
        ? const <Map<String, dynamic>>[]
        : [
            ...await client
                .from('produtoreceita')
                .select('produtoid,quantidadereceita, receita:receitaid(custoreceita,qtdreceita)')
                .inFilter('produtoid', ids)
                .limit(5000),
            // Revenda: o item comprado entra como uma receita de 1 unidade.
            ...await ProdutoRevenda.comoReceitas(ids),
          ];

    // Custo da receita / rendimento x quantidade usada no produto.
    final custos = <int, double>{};
    for (final r in receitas) {
      final receita = r['receita'] as Map?;
      final usada = parsePtBrNumber(r['quantidadereceita']) ?? 0;
      final custo = parsePtBrNumber(receita?['custoreceita']) ?? 0;
      final rendimento = parsePtBrNumber(receita?['qtdreceita']) ?? 0;
      if (usada <= 0 || custo <= 0 || rendimento <= 0) continue;
      final id = (r['produtoid'] as num).toInt();
      custos[id] = (custos[id] ?? 0) + custo / rendimento * usada;
    }

    return [
      for (final p in produtos)
        () {
          final cat = p['categoria'] as Map?;
          final rateio = parsePtBrNumber(cat?['percentualrateiodespesa']) ?? 0;
          final producaoMes = parsePtBrNumber(cat?['quantidadeproducaomes']) ?? 0;
          return CustoPrecoProduto(
            nome: (p['nome'] ?? '').toString().trim(),
            categoriaId: (p['categoriaid'] as num?)?.toInt(),
            categoria: (cat?['nome'] ?? '').toString().trim(),
            custoProducao: custos[(p['produtoid'] as num).toInt()],
            qtdProduzida: parsePtBrNumber(p['qtdproduzida']) ?? 0,
            despesasUn: rateio > 0 && producaoMes > 0 ? (fixa + variavel) * rateio / 100 / producaoMes : 0,
            margemPct: cat == null ? null : parsePtBrNumber(cat['percentuallucro']) ?? 0,
            precoDefinido: parsePtBrNumber(p['valorvenda']),
          );
        }(),
    ];
  }

  static Future<Uint8List> pdf({
    required PdfPageFormat format,
    required String empresa,
    required String filtro,
    required List<CustoPrecoProduto> produtos,
  }) =>
      RelatorioPdfBase.gerarTabela(
        format: format,
        titulo: titulo,
        infoLinhas: [
          'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
          '$filtro   |   Produtos: ${produtos.length}',
        ],
        headers: const [
          'Produto',
          'Categoria',
          'Custo de produção',
          'Qtd produzida',
          'Custo produção / un.',
          'Preço venda calculado / un.',
          'Margem de lucro',
          'Preço venda definido / un.',
          'Lucro atual',
        ],
        data: [
          for (final p in produtos)
            [
              p.nome,
              p.categoria.isEmpty ? '-' : p.categoria,
              moeda(p.custoProducao),
              qtd(p.qtdProduzida),
              moeda(p.custoUnitario),
              moeda(p.precoCalculado),
              pct(p.margemPct),
              moeda(p.precoDefinido),
              pct(p.lucroAtualPct),
            ],
        ],
        colunasEsquerda: const {0, 1},
        larguras: const {0: pw.FlexColumnWidth(2.4), 1: pw.FlexColumnWidth(1.4)},
        antes: [
          RelatorioPdfBase.quadroFormulas(ProdutoPdfReport.formulasPlanilha),
          pw.SizedBox(height: 2),
        ],
      );
}
