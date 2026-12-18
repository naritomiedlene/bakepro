import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Item comprado (uma linha do PDF da compra).
class CompraPdfItem {
  const CompraPdfItem({
    required this.nome,
    this.embalagem,
    this.marca,
    this.quantidade,
    this.valorPago,
    this.desconto,
    this.qtdUsoPorEmbalagem,
    this.unidadeUso,
    this.validade,
    this.totalGravado,
  });
  final String nome;
  final String? embalagem;
  final String? marca;
  /// Quantidade de embalagens compradas.
  final num? quantidade;
  /// Valor pago por embalagem (já com o desconto).
  final num? valorPago;
  /// Desconto por embalagem.
  final num? desconto;
  /// Quantidade na unidade de uso em 1 embalagem (ex.: 1000 g).
  final num? qtdUsoPorEmbalagem;
  final String? unidadeUso;
  final String? validade;
  /// Total gravado no item; sem ele, qtde x valor pago.
  final num? totalGravado;

  num? get total => totalGravado ?? ((quantidade == null || valorPago == null) ? null : quantidade! * valorPago!);
  num? get qtdUso => (quantidade == null || qtdUsoPorEmbalagem == null) ? null : quantidade! * qtdUsoPorEmbalagem!;
  num? get custoUso {
    final q = qtdUso;
    final t = total;
    return (q == null || q <= 0 || t == null) ? null : t / q;
  }
}

/// PDF de uma compra (tela da compra): dados da compra, itens com o custo na
/// unidade de uso e o quadro com as fórmulas.
class CompraPdfReport {
  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required String titulo,
    required List<String> dados,
    required List<CompraPdfItem> itens,
    num? valorCompra,
    num? totalParcelas,
  }) {
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String money4(num? v) => v == null ? '-' : formatPtBrCurrency(v, decimalDigits: 4);
    String qtde(num? v) => v == null ? '-' : (v % 1 == 0 ? formatPtBrMoneyThousands(v, decimalDigits: 0) : formatPtBrMoney(v));

    num totalItens = 0;
    for (final i in itens) {
      totalItens += i.total ?? 0;
    }
    final temDesconto = itens.any((i) => (i.desconto ?? 0) > 0);

    // Fórmulas com os valores do 1º item como exemplo (os demais seguem igual).
    final ex = itens.where((i) => i.custoUso != null).firstOrNull;
    final u = ex?.unidadeUso ?? '';
    final formulas = <(String, String, String?)>[
      (
        'Valor pago / emb.',
        'valor da embalagem na nota - desconto por embalagem'
            '${ex == null ? '' : ' = ${money((ex.valorPago ?? 0) + (ex.desconto ?? 0))} - ${money(ex.desconto ?? 0)}'}',
        ex == null ? null : money(ex.valorPago),
      ),
      (
        'Total do item',
        'qtde de embalagens x valor pago / emb.${ex == null ? '' : ' = ${qtde(ex.quantidade)} x ${money(ex.valorPago)}'}',
        ex == null ? null : money(ex.total),
      ),
      (
        'Quantidade em uso',
        'qtde de embalagens x quantidade de 1 embalagem na unidade de uso'
            '${ex == null ? '' : ' = ${qtde(ex.quantidade)} x ${qtde(ex.qtdUsoPorEmbalagem)} $u'}',
        ex == null ? null : '${qtde(ex.qtdUso)} $u',
      ),
      (
        'Custo em uso',
        'total do item / quantidade em uso${ex == null ? '' : ' = ${money(ex.total)} / ${qtde(ex.qtdUso)} $u'}',
        ex == null ? null : '${money4(ex.custoUso)}/$u',
      ),
      (
        'Total dos itens',
        'soma do total de cada item${valorCompra == null ? '' : ' (deve bater com o valor da compra: ${money(valorCompra)})'}',
        money(totalItens),
      ),
      if (totalParcelas != null) ('Total das parcelas', 'soma das parcelas do cartão', money(totalParcelas)),
    ];

    final headers = [
      'Item',
      'Embalagem',
      'Marca',
      'Qtde emb.',
      'Valor pago / emb.',
      if (temDesconto) 'Desconto / emb.',
      'Quantidade em uso',
      'Custo em uso',
      'Validade',
      'Total',
    ];
    final data = [
      for (final i in itens)
        [
          i.nome,
          i.embalagem ?? '-',
          i.marca ?? '-',
          qtde(i.quantidade),
          money(i.valorPago),
          if (temDesconto) (i.desconto ?? 0) > 0 ? money(i.desconto) : '-',
          i.qtdUso == null ? '-' : '${qtde(i.qtdUso)} ${i.unidadeUso ?? ''}'.trim(),
          i.custoUso == null ? '-' : '${money4(i.custoUso)}/${i.unidadeUso ?? 'un'}',
          i.validade ?? '-',
          money(i.total),
        ],
      ['Total dos itens', '', '', '', '', if (temDesconto) '', '', '', '', money(totalItens)],
    ];

    final diferenca = valorCompra == null ? null : totalItens - valorCompra;
    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: titulo,
      infoLinhas: [
        ...dados,
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
      ],
      conteudo: [
        RelatorioPdfBase.quadroFormulas(formulas),
        RelatorioPdfBase.tituloGrupo('Itens da compra', info: '${itens.length} ${itens.length == 1 ? 'item' : 'itens'}'),
        if (itens.isEmpty)
          pw.Text('Nenhum item cadastrado para esta compra.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
        else
          RelatorioPdfBase.tabela(
            headers: headers,
            data: data,
            colunasEsquerda: const {0, 1, 2},
            larguras: {0: const pw.FlexColumnWidth(2.6), 1: const pw.FlexColumnWidth(1.6), 2: const pw.FlexColumnWidth(1.2)},
            linhasDestaque: {itens.length},
          ),
        if (diferenca != null && diferenca.abs() >= 0.005) ...[
          pw.SizedBox(height: 6),
          pw.Text(
            'Atenção: o total dos itens (${money(totalItens)}) difere do valor da compra (${money(valorCompra)}) '
            'em ${money(diferenca.abs())}.',
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.amber900),
          ),
        ],
        pw.SizedBox(height: 6),
        pw.Text(
          'Custo em uso = custo desta compra por unidade de uso (g, ml, un...). O custo usado nas receitas é escolhido no item '
          '(última compra, médio ou anterior).',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
      ],
    );
  }
}
