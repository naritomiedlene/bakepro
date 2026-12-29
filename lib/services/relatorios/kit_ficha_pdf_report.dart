import 'package:bakepro/services/relatorios/kit_pdf_report.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/services/relatorios/vendas_report.dart' show VendasCusto;
import 'package:bakepro/utils/lucro_liquido.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Produto do kit na ficha.
class KitFichaProduto {
  const KitFichaProduto({
    required this.nome,
    this.quantidade,
    this.precoVendaUn,
    this.precoCalculadoUn,
    this.lucroAtualPct,
  });
  final String nome;
  final num? quantidade;
  final num? precoVendaUn;
  final num? precoCalculadoUn;
  final num? lucroAtualPct;

  num? get total => (precoVendaUn == null || quantidade == null) ? null : precoVendaUn! * quantidade!;
}

/// Embalagem do kit na ficha.
class KitFichaEmbalagem {
  const KitFichaEmbalagem({required this.nome, this.unidade, this.quantidade, this.custoUnitario});
  final String nome;
  final String? unidade;
  final num? quantidade;
  final num? custoUnitario;

  num? get total => (custoUnitario == null || quantidade == null) ? null : custoUnitario! * quantidade!;
}

/// Ficha de um kit (PDF da tela de edição do kit): resumo, produtos,
/// embalagens e valores de lista (site e deliveries).
class KitFichaPdfReport {
  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required String nome,
    String? classificacao,
    String? descricao,
    bool inativo = false,
    /// Kit vendido só no delivery: sem a linha do Site nos preços a publicar.
    bool somenteDelivery = false,
    required List<KitFichaProduto> produtos,
    required List<KitFichaEmbalagem> embalagens,
    num? taxaAdmPct,
    num? impostoPct,
    num? taxaMotoboyPct,
    num? taxaPixPct,
    num? taxaCartaoPct,
    /// Preços praticados do site (PIX e cartão); null = não informado.
    num? precoPraticadoSitePix,
    num? precoPraticadoSiteCartao,
    /// Deliveries ativos, com os preços praticados (os valores de lista são calculados aqui).
    List<KitPdfDelivery> deliveries = const [],
    /// Custo do kit, para o lucro líquido por canal; null = não foi possível calcular.
    VendasCusto? custo,
  }) {
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String pct(num? v) => v == null ? '-' : '${formatPtBrMoney(v, decimalDigits: 2)}%';
    String pctSinal(num? v) => v == null ? '-' : '${v >= 0 ? '+' : '-'}${formatPtBrMoney(v.abs(), decimalDigits: 2)}%';
    String qtde(num? v) => v == null ? '-' : (v % 1 == 0 ? formatPtBrMoneyThousands(v, decimalDigits: 0) : formatPtBrMoney(v));

    num? soma(Iterable<num?> valores) {
      num total = 0;
      var algum = false;
      for (final v in valores) {
        if (v == null) continue;
        total += v;
        algum = true;
      }
      return algum ? total : null;
    }

    // Mesmas regras da tela do kit.
    final totalProdutos = soma(produtos.map((p) => p.total));
    final totalEmbalagens = soma(embalagens.map((e) => e.total));
    final totalEmbalagensComTaxa = totalEmbalagens == null ? null : totalEmbalagens * (1 + ((taxaAdmPct ?? 0) / 100));
    final totalKit = (totalProdutos == null && totalEmbalagens == null) ? null : (totalProdutos ?? 0) + (totalEmbalagensComTaxa ?? 0);
    // Valores de lista: PIX e cartão (taxa da forma em branco conta como 0).
    num? listaSite(num? taxaForma) => calcularValorDeLista(totalKit, [impostoPct, taxaMotoboyPct ?? 0, taxaForma ?? 0]);
    // Delivery: preço único, pago no app (a taxa de pagamento já está na taxa total do app).
    num? listaDelivery(KitPdfDelivery d) => calcularValorDeLista(totalKit, [d.taxaPct, impostoPct]);

    // Lucro líquido de cada canal, pelo preço praticado (mesma conta da lista de kits).
    final lucros = <(String, LucroLiquido?)>[
      if (!somenteDelivery) ...[
        ('Site PIX', custo?.lucroLiquido(precoPraticadoSitePix, [impostoPct, taxaMotoboyPct ?? 0, taxaPixPct ?? 0])),
        ('Site cartão', custo?.lucroLiquido(precoPraticadoSiteCartao, [impostoPct, taxaMotoboyPct ?? 0, taxaCartaoPct ?? 0])),
      ],
      for (final d in deliveries) (d.nome, custo?.lucroLiquido(d.precoPraticado, [d.taxaPct, impostoPct])),
    ];

    pw.Widget bloco(String label, String valor, {bool destaque = false}) => pw.Expanded(
          child: pw.Container(
            margin: const pw.EdgeInsets.only(right: 5),
            padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: pw.BoxDecoration(
              color: destaque ? PdfColors.orange50 : PdfColors.grey100,
              border: pw.Border.all(color: destaque ? PdfColors.orange700 : PdfColors.grey400, width: 0.6),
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

    pw.Widget formulas() {
      String parcelas(Iterable<num?> valores) {
        final v = valores.where((x) => x != null).toList();
        return v.isEmpty ? 'nenhum' : v.map(money).join(' + ');
      }

      final kit = money(totalKit);
      (String, String, String?) lista(String nome, String taxas, String contas, num? valor) =>
          (nome, 'valor total do kit / (1 - $taxas) = $kit / (1 - $contas)', money(valor));
      return RelatorioPdfBase.quadroFormulas([
        (
          'Valor dos produtos',
          'soma de (preço de venda/un. x qtde) dos produtos: ${parcelas(produtos.map((p) => p.total))}',
          money(totalProdutos),
        ),
        (
          'Valor total embalagens',
          'valor das embalagens x (1 + taxa adm) = ${money(totalEmbalagens)} x (1 + ${pct(taxaAdmPct ?? 0)})',
          money(totalEmbalagensComTaxa),
        ),
        (
          'Valor total do kit',
          'valor dos produtos + valor total embalagens = ${money(totalProdutos ?? 0)} + ${money(totalEmbalagensComTaxa ?? 0)}',
          kit,
        ),
        if (!somenteDelivery) ...[
          lista('Lista site PIX', 'imposto - taxa motoboy - taxa PIX',
              '${pct(impostoPct)} - ${pct(taxaMotoboyPct ?? 0)} - ${pct(taxaPixPct ?? 0)}', listaSite(taxaPixPct)),
          lista('Lista site cartão', 'imposto - taxa motoboy - taxa cartão',
              '${pct(impostoPct)} - ${pct(taxaMotoboyPct ?? 0)} - ${pct(taxaCartaoPct ?? 0)}', listaSite(taxaCartaoPct)),
        ],
        for (final d in deliveries)
          lista('Lista ${d.nome}', 'taxa do app - imposto', '${pct(d.taxaPct)} - ${pct(impostoPct)}', listaDelivery(d)),
        KitPdfReport.formulaLucroLiquido,
      ]);
    }

    final conteudo = <pw.Widget>[
      if (descricao != null && descricao.trim().isNotEmpty) ...[
        pw.Text(descricao.trim(), style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey800)),
        pw.SizedBox(height: 8),
      ],
      // Fórmulas com os valores deste kit (como nas fichas de produto e receita).
      formulas(),
      // Resumo: mesmos cards do topo da tela do kit.
      pw.Row(children: [
        bloco('Produtos', money(totalProdutos)),
        bloco('Embalagens', money(totalEmbalagens)),
        bloco('Taxa adm embalagens', pct(taxaAdmPct)),
        bloco('Valor total embalagens', money(totalEmbalagensComTaxa), destaque: true),
        bloco('Valor total do kit', money(totalKit), destaque: true),
      ]),
      RelatorioPdfBase.tituloGrupo('Produtos do kit', info: '${produtos.length} ${produtos.length == 1 ? 'produto' : 'produtos'}'),
      if (produtos.isEmpty)
        pw.Text('Nenhum produto adicionado a este kit.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
      else
        RelatorioPdfBase.tabela(
          headers: const ['Produto', 'Qtde', 'Preço venda calc. / un.', 'Preço de venda / un.', 'Lucro atual', 'Total'],
          data: [
            for (final p in produtos)
              [p.nome, qtde(p.quantidade), money(p.precoCalculadoUn), money(p.precoVendaUn), pctSinal(p.lucroAtualPct), money(p.total)],
            ['Valor dos produtos', '', '', '', '', money(totalProdutos)],
          ],
          larguras: {0: const pw.FlexColumnWidth(3.2), 1: const pw.FlexColumnWidth(0.6)},
          linhasDestaque: {produtos.length},
        ),
      RelatorioPdfBase.tituloGrupo('Embalagens do kit', info: '${embalagens.length} ${embalagens.length == 1 ? 'embalagem' : 'embalagens'}'),
      if (embalagens.isEmpty)
        pw.Text('Nenhuma embalagem adicionada a este kit.', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700))
      else
        RelatorioPdfBase.tabela(
          headers: const ['Embalagem', 'Qtde', 'Custo unitário', 'Total'],
          data: [
            for (final e in embalagens)
              [
                e.unidade == null ? e.nome : '${e.nome} (${e.unidade})',
                qtde(e.quantidade),
                e.custoUnitario == null ? '-' : '${money(e.custoUnitario)}/${e.unidade ?? 'un'}',
                money(e.total),
              ],
            ['Valor das embalagens', '', '', money(totalEmbalagens)],
            ['Taxa adm embalagens (${pct(taxaAdmPct)})', '', '', money(totalEmbalagensComTaxa == null || totalEmbalagens == null ? null : totalEmbalagensComTaxa - totalEmbalagens)],
            ['Valor total embalagens', '', '', money(totalEmbalagensComTaxa)],
          ],
          larguras: {0: const pw.FlexColumnWidth(3.2), 1: const pw.FlexColumnWidth(0.6)},
          linhasDestaque: {embalagens.length, embalagens.length + 2},
        ),
      // Preços a publicar: mesmos valores da lista de kits.
      RelatorioPdfBase.tituloGrupo(somenteDelivery ? 'Preços a serem publicados (somente delivery)' : 'Preços a serem publicados',
          info: 'Imposto: ${pct(impostoPct)}   |   Taxa motoboy: ${pct(taxaMotoboyPct)}   |   '
              'Taxa PIX: ${pct(taxaPixPct)}   |   Taxa cartão: ${pct(taxaCartaoPct)}'),
      RelatorioPdfBase.tabela(
        headers: const ['Canal', 'Taxa', 'Lista PIX / app', 'Praticado PIX / app', 'Lista cartão', 'Praticado cartão'],
        data: [
          ['Valor total do kit', '-', money(totalKit), '', '', ''],
          if (!somenteDelivery)
          [
            'Site (imposto + taxa motoboy)',
            pct(taxaMotoboyPct),
            money(listaSite(taxaPixPct)),
            money(precoPraticadoSitePix),
            money(listaSite(taxaCartaoPct)),
            money(precoPraticadoSiteCartao),
          ],
          for (final d in deliveries)
            [
              d.nome,
              pct(d.taxaPct),
              money(listaDelivery(d)),
              money(d.precoPraticado),
              '',
              '',
            ],
        ],
        larguras: {0: const pw.FlexColumnWidth(2.6)},
        linhasDestaque: const {0},
      ),
      pw.SizedBox(height: 4),
      pw.Text(
        'Apps de delivery: preço único, pago no app; a taxa é a total do app (comissão + pagamento online). '
        'Praticado = preço digitado para o canal ("-" quando não informado).',
        style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey700),
      ),
      if (lucros.isNotEmpty)
        pw.Inseparable(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              RelatorioPdfBase.tituloGrupo('Lucro líquido por canal'),
              RelatorioPdfBase.tabela(
                headers: const ['Canal', 'Preço praticado', 'Imposto e taxas', 'Custo dos produtos', 'Despesas', 'Embalagens', 'Lucro líquido', '% sobre o custo'],
                data: [
                  for (final (canal, l) in lucros)
                    l == null
                        ? [canal, '-', '-', '-', '-', '-', '-', '-']
                        : [
                            canal,
                            money(l.preco),
                            '${money(l.taxas)}\n(${pct(l.taxasPct)})',
                            money(custo!.producao),
                            money(custo.despesas),
                            money(custo.embalagens),
                            money(l.valor),
                            l.percentualTexto,
                          ],
                ],
                larguras: {0: const pw.FlexColumnWidth(1.4)},
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                [
                  KitPdfReport.notaLucroLiquido,
                  if (custo != null && custo.semCusto.isNotEmpty) 'Sem custo: ${custo.semCusto.join(', ')}.',
                  if (custo != null && custo.semRateio.isNotEmpty) 'Sem despesas no rateio: ${custo.semRateio.join(', ')}.',
                ].join(' '),
                style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey700),
              ),
            ],
          ),
        ),
    ];

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Ficha do kit',
      paisagem: false,
      infoLinhas: [
        'Kit: ${inativo ? '$nome (inativo)' : nome}${classificacao == null || classificacao.isEmpty ? '' : '   |   Classificação: $classificacao'}',
        'Empresa: $empresa   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
      ],
      conteudo: conteudo,
    );
  }
}
