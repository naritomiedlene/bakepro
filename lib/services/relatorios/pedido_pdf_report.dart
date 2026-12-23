import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Kit do pedido (uma linha do PDF).
class PedidoPdfKit {
  const PedidoPdfKit({required this.nome, required this.qtd, required this.preco, this.valorTotalKit});
  final String nome;
  final num qtd;
  /// Preço unitário cobrado no pedido.
  final num preco;
  /// "Valor total do kit" do cadastro (produtos + embalagens com taxa adm).
  final num? valorTotalKit;
  num get subtotal => qtd * preco;
}

/// Taxa ou imposto descontado do pedido: [pct] sobre [base] ("kits" ou "total").
class PedidoPdfDesconto {
  const PedidoPdfDesconto({required this.nome, required this.pct, required this.base, required this.sobreTotal, required this.valor});
  final String nome;
  final num pct;
  final num base;
  final bool sobreTotal;
  final num valor;
}

/// PDF de um pedido (tela do pedido): dados, kits, totais, taxas, valor
/// líquido e o quadro com as fórmulas.
class PedidoPdfReport {
  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required String titulo,
    required List<String> dados,
    required List<PedidoPdfKit> kits,
    required num frete,
    required bool temFrete,
    required List<PedidoPdfDesconto> descontos,
    String? observacao,
  }) {
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String pct(num v) => '${formatPtBrMoney(v)}%';
    String qtde(num v) => v % 1 == 0 ? v.toInt().toString() : formatPtBrMoney(v);

    final totalKits = kits.fold<num>(0, (s, k) => s + k.subtotal);
    final total = totalKits + frete;
    final totalDescontos = descontos.fold<num>(0, (s, d) => s + d.valor);
    final liquido = total - totalDescontos;
    final temValorKit = kits.isNotEmpty && kits.every((k) => k.valorTotalKit != null);
    final valorTotalKits = temValorKit ? kits.fold<num>(0, (s, k) => s + k.qtd * k.valorTotalKit!) : null;

    final formulas = <(String, String, String?)>[
      (
        'Kits',
        'soma de (quantidade x preço unitário) dos kits: '
            '${kits.isEmpty ? 'nenhum' : kits.map((k) => '${qtde(k.qtd)} x ${money(k.preco)}').join(' + ')}',
        money(totalKits),
      ),
      (
        'Total do pedido',
        temFrete ? 'kits + frete = ${money(totalKits)} + ${money(frete)}' : 'kits (sem frete)',
        money(total),
      ),
      for (final d in descontos)
        (
          d.nome,
          '${d.sobreTotal ? 'total do pedido' : 'kits'} x ${pct(d.pct)} = ${money(d.base)} x ${pct(d.pct)}',
          money(d.valor),
        ),
      if (descontos.isNotEmpty) ...[
        (
          'Total de taxas e imposto',
          'soma das taxas e do imposto = ${descontos.map((d) => money(d.valor)).join(' + ')}',
          money(totalDescontos),
        ),
        (
          'Valor líquido',
          'total do pedido - total de taxas e imposto = ${money(total)} - ${money(totalDescontos)}',
          money(liquido),
        ),
      ],
      if (valorTotalKits != null)
        (
          'Valor total dos kits',
          'soma de (quantidade x "Valor total do kit" do cadastro) = '
              '${kits.map((k) => '${qtde(k.qtd)} x ${money(k.valorTotalKit)}').join(' + ')}',
          money(valorTotalKits),
        ),
    ];

    pw.Widget linhaTotal(String rotulo, String valor, {bool forte = false, PdfColor? cor}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
          child: pw.Row(children: [
            pw.Expanded(
              child: pw.Text(rotulo, style: pw.TextStyle(fontSize: forte ? 10 : 9, fontWeight: forte ? pw.FontWeight.bold : null, color: cor)),
            ),
            pw.Text(valor, style: pw.TextStyle(fontSize: forte ? 10 : 9, fontWeight: forte ? pw.FontWeight.bold : null, color: cor)),
          ]),
        );
    const vermelho = PdfColors.red800;

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: titulo,
      paisagem: false,
      infoLinhas: [
        ...dados,
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
      ],
      conteudo: [
        RelatorioPdfBase.quadroFormulas(formulas),
        RelatorioPdfBase.tituloGrupo('Kits do pedido', info: '${kits.length} ${kits.length == 1 ? 'kit' : 'kits'}'),
        if (kits.isEmpty)
          pw.Text('Nenhum kit no pedido.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
        else
          RelatorioPdfBase.tabela(
            headers: const ['Kit', 'Qtde', 'Preço unitário', 'Valor total do kit (cadastro)', 'Total'],
            data: [
              for (final k in kits) [k.nome, qtde(k.qtd), money(k.preco), money(k.valorTotalKit), money(k.subtotal)],
              ['Kits', '', '', '', money(totalKits)],
            ],
            larguras: {0: const pw.FlexColumnWidth(3), 1: const pw.FlexColumnWidth(0.7)},
            linhasDestaque: {kits.length},
          ),
        RelatorioPdfBase.tituloGrupo('Total'),
        pw.Container(
          padding: const pw.EdgeInsets.all(8),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400, width: 0.6)),
          child: pw.Column(children: [
            linhaTotal('Kits', money(totalKits)),
            if (temFrete) linhaTotal('Frete', money(frete)),
            pw.Divider(height: 6, thickness: 0.5, color: PdfColors.grey500),
            linhaTotal('Total do pedido', money(total), forte: true),
            if (descontos.isNotEmpty) ...[
              pw.SizedBox(height: 4),
              for (final d in descontos) linhaTotal('${d.nome} (${pct(d.pct)})', '- ${money(d.valor)}', cor: vermelho),
              pw.Divider(height: 6, thickness: 0.5, color: PdfColors.red200),
              linhaTotal('Total de taxas e imposto', '- ${money(totalDescontos)}', forte: true, cor: vermelho),
              pw.Divider(height: 6, thickness: 0.5, color: PdfColors.grey500),
              linhaTotal('Valor líquido para preço praticado no catálogo', money(liquido), forte: true),
            ],
            if (valorTotalKits != null) ...[
              pw.SizedBox(height: 4),
              linhaTotal('Valor total dos kits', money(valorTotalKits)),
            ],
          ]),
        ),
        if (observacao != null && observacao.trim().isNotEmpty) ...[
          pw.SizedBox(height: 8),
          pw.Text('Observação: ${observacao.trim()}', style: const pw.TextStyle(fontSize: 9)),
        ],
        pw.SizedBox(height: 6),
        pw.Text(
          'Taxas e imposto: estimativa com os percentuais do cadastro da empresa, os mesmos da tabela de preços dos kits. '
          'Taxa motoboy sobre os kits; imposto e taxa do PIX, do cartão e do app sobre o total do pedido (kits + frete).',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
      ],
    );
  }
}
