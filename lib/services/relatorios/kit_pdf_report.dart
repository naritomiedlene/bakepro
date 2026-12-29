import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/utils/lucro_liquido.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Delivery ativo da empresa, com o valor de lista calculado para um kit e o
/// preço praticado. Preço único por app (o cliente paga na plataforma).
class KitPdfDelivery {
  const KitPdfDelivery({
    required this.nome,
    this.taxaPct,
    this.valorLista,
    this.precoPraticado,
    this.lucro,
  });
  final String nome;

  /// Taxa total do app (comissão + taxa de pagamento online).
  final num? taxaPct;
  final num? valorLista;
  final num? precoPraticado;

  /// Lucro líquido pelo preço praticado.
  final LucroLiquido? lucro;
}

/// Uma linha (kit) do relatório.
class KitPdfLinha {
  const KitPdfLinha({
    required this.nome,
    this.classificacao,
    this.inativo = false,
    this.qtdeDoces,
    this.totalProdutos,
    this.totalEmbalagem,
    this.valorTotal,
    this.valorListaSitePix,
    this.valorListaSiteCartao,
    this.precoPraticadoSitePix,
    this.precoPraticadoSiteCartao,
    this.lucroSitePix,
    this.lucroSiteCartao,
    this.deliveries = const [],
  });
  final String nome;
  final String? classificacao;
  final bool inativo;
  /// Soma das quantidades dos produtos do kit (doces: bombom, macaron, biscoito...).
  final num? qtdeDoces;
  /// Soma dos produtos do kit (valor de venda x quantidade).
  final num? totalProdutos;
  /// Embalagens acrescidas da taxa adm ("Valor total embalagem").
  final num? totalEmbalagem;
  final num? valorTotal;
  /// Valor de lista do site no PIX e no cartão de crédito.
  final num? valorListaSitePix;
  final num? valorListaSiteCartao;
  /// Preços praticados (digitados) no site; null = não informado.
  final num? precoPraticadoSitePix;
  final num? precoPraticadoSiteCartao;
  /// Lucro líquido no site, pelo preço praticado.
  final LucroLiquido? lucroSitePix;
  final LucroLiquido? lucroSiteCartao;
  final List<KitPdfDelivery> deliveries;
}

/// Valor de lista = valor / (1 - soma dos percentuais / 100).
/// Retorna null se algum percentual obrigatório faltar ou se o divisor ficar <= 0.
num? calcularValorDeLista(num? valor, List<num?> percentuais) {
  if (valor == null || percentuais.any((p) => p == null)) return null;
  final divisor = 1 - percentuais.fold<num>(0, (acc, p) => acc + p!) / 100;
  if (divisor <= 0) return null;
  return valor / divisor;
}

/// Relatório "Preços dos kits" (mesmas informações da lista de kits).
class KitPdfReport {
  static String _pct(num? v) => v == null ? '-' : '${formatPtBrMoney(v, decimalDigits: 2)}%';

  /// Fórmulas do valor total do kit (com as taxas da empresa já preenchidas).
  static List<(String, String, String?)> _formulasTotal(num? taxaAdmEmbalagemPct) => [
        ('Total de produtos', 'soma de (preço de venda definido x quantidade) dos produtos do kit', null),
        (
          'Valor total embalagem',
          'soma das embalagens x (1 + taxa adm embalagem)'
              '${taxaAdmEmbalagemPct == null ? '' : ' = embalagens x (1 + ${_pct(taxaAdmEmbalagemPct)})'}',
          null,
        ),
        ('Valor total do kit', 'total de produtos + valor total embalagem', null),
      ];

  /// Fórmula do lucro líquido (também na ficha do kit).
  static const (String, String, String?) formulaLucroLiquido = (
    'Lucro líquido',
    'preço praticado - imposto e taxas do canal - custo dos produtos - despesas - embalagens (sem a taxa adm, que fica no lucro); % sobre o custo',
    null,
  );
  static const String notaLucroLiquido = 'Lucro líquido "-": sem preço praticado ou com item sem custo no cadastro.';

  /// Fórmulas do valor de lista do site (PIX e cartão), com as taxas da empresa.
  static List<(String, String, String?)> _formulasSite(num? imposto, num? motoboy, num? pix, num? cartao) => [
        (
          'Lista site PIX',
          'valor total do kit / (1 - imposto - taxa motoboy - taxa PIX) = '
              'valor total / (1 - ${_pct(imposto)} - ${_pct(motoboy ?? 0)} - ${_pct(pix ?? 0)})',
          null,
        ),
        (
          'Lista site cartão',
          'valor total do kit / (1 - imposto - taxa motoboy - taxa cartão) = '
              'valor total / (1 - ${_pct(imposto)} - ${_pct(motoboy ?? 0)} - ${_pct(cartao ?? 0)})',
          null,
        ),
      ];

  static Future<Uint8List> build({
    required PdfPageFormat format,
    required String empresa,
    required String filtroClassificacao,
    required num? impostoPct,
    required num? taxaMotoboyPct,
    required num? taxaPixPct,
    required num? taxaCartaoPct,
    /// Deliveries ativos (nome + taxa), um por coluna.
    required List<KitPdfDelivery> deliveries,
    required List<KitPdfLinha> linhas,
  }) {
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String pct(num? v) => v == null ? '-' : '${formatPtBrMoney(v, decimalDigits: 2)}%';
    final deliveriesNomes = [for (final d in deliveries) d.nome];
    KitPdfDelivery? deliveryDe(KitPdfLinha l, String nome) => l.deliveries.where((x) => x.nome == nome).firstOrNull;

    // Agrupado por classificação (título + tabela de cada grupo, ordem
    // alfabética, "Sem classificação" por último), como a Lista de kits.
    // Uma linha por kit: Kit e Valor total aparecem uma vez só
    // (centralizados na altura); as colunas do site se dividem em PIX e Cartão
    // e as de cada app têm um valor só (pago no app).
    const fonte = 9.0;
    const borda = PdfColors.grey400;
    final headers = [
      'Kit',
      'Valor total do kit',
      'Forma',
      'Lista site',
      'Praticado site',
      'Lucro líq. site',
      for (final d in deliveries) ...['Lista ${d.nome} (taxa ${pct(d.taxaPct)})', 'Praticado ${d.nome}', 'Lucro líq. ${d.nome}'],
    ];
    final larguras = <int, pw.TableColumnWidth>{
      for (var i = 0; i < headers.length; i++) i: const pw.FlexColumnWidth(1),
      0: const pw.FlexColumnWidth(2.5),
      1: const pw.FlexColumnWidth(1.25),
      2: const pw.FlexColumnWidth(0.8),
    };
    // Praticado: fundo verde-claro (âmbar se abaixo do valor de lista); "-" se não informado.
    String moneyCurto(num? v) => v == null ? '-' : formatPtBrMoney(v, decimalDigits: 2);

    pw.Widget texto(String t, {bool esquerda = false, bool negrito = false, PdfColor? cor, double tamanho = fonte}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: pw.Align(
            alignment: esquerda ? pw.Alignment.centerLeft : pw.Alignment.centerRight,
            child: pw.Text(t, style: pw.TextStyle(fontSize: tamanho, fontWeight: negrito ? pw.FontWeight.bold : null, color: cor)),
          ),
        );

    // Célula dividida: PIX em cima, Cartão embaixo, com um traço fino entre eles.
    pw.Widget dupla(String pix, String cartao, {bool esquerda = false}) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            texto(pix, esquerda: esquerda),
            pw.Container(height: 0.8, color: PdfColors.grey500),
            texto(cartao, esquerda: esquerda),
          ],
        );

    pw.Widget praticadoCel(num? preco, num? lista) {
      final abaixo = preco != null && lista != null && preco < lista - 0.005;
      return pw.Container(
        color: preco == null ? null : (abaixo ? PdfColors.amber100 : PdfColors.green50),
        child: texto(moneyCurto(preco), negrito: preco != null, cor: abaixo ? PdfColors.amber900 : (preco == null ? null : PdfColors.green900)),
      );
    }

    // Lucro líquido: valor e, menor, o percentual sobre o custo (vermelho se prejuízo).
    pw.Widget lucroCel(LucroLiquido? l) {
      if (l == null) return texto('-');
      final cor = l.valor < 0 ? PdfColors.red800 : PdfColors.black;
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Text(moneyCurto(l.valor), style: pw.TextStyle(fontSize: fonte, fontWeight: pw.FontWeight.bold, color: cor)),
            pw.Text(l.percentualTexto, style: pw.TextStyle(fontSize: 6.5, color: l.valor < 0 ? cor : PdfColors.grey700)),
          ],
        ),
      );
    }

    pw.Widget duplaPraticado(num? pix, num? listaPix, num? cartao, num? listaCartao) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            praticadoCel(pix, listaPix),
            pw.Container(height: 0.8, color: PdfColors.grey500),
            praticadoCel(cartao, listaCartao),
          ],
        );

    pw.Widget tabela(List<KitPdfLinha> linhas) => pw.Table(
      border: const pw.TableBorder(
        left: pw.BorderSide(color: borda, width: 0.5),
        right: pw.BorderSide(color: borda, width: 0.5),
        top: pw.BorderSide(color: borda, width: 0.5),
        bottom: pw.BorderSide(color: borda, width: 0.5),
        horizontalInside: pw.BorderSide(color: borda, width: 0.5),
        verticalInside: pw.BorderSide(color: borda, width: 0.5),
      ),
      columnWidths: larguras,
      defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
      children: [
        pw.TableRow(
          repeat: true,
          decoration: const pw.BoxDecoration(color: PdfColors.brown700),
          children: [
            for (var i = 0; i < headers.length; i++)
              texto(headers[i], esquerda: i == 0 || i == 2, negrito: true, cor: PdfColors.white, tamanho: 7.5),
          ],
        ),
        for (var k = 0; k < linhas.length; k++)
          pw.TableRow(
            // Zebra por kit (as duas formas de pagamento no mesmo fundo).
            decoration: k.isOdd ? const pw.BoxDecoration(color: PdfColors.grey100) : null,
            children: [
              texto(linhas[k].inativo ? '${linhas[k].nome} (inativo)' : linhas[k].nome, esquerda: true),
              texto(money(linhas[k].valorTotal)),
              dupla('PIX', 'Cartão', esquerda: true),
              dupla(moneyCurto(linhas[k].valorListaSitePix), moneyCurto(linhas[k].valorListaSiteCartao)),
              duplaPraticado(linhas[k].precoPraticadoSitePix, linhas[k].valorListaSitePix, linhas[k].precoPraticadoSiteCartao,
                  linhas[k].valorListaSiteCartao),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  lucroCel(linhas[k].lucroSitePix),
                  pw.Container(height: 0.8, color: PdfColors.grey500),
                  lucroCel(linhas[k].lucroSiteCartao),
                ],
              ),
              for (final d in deliveriesNomes) ...[
                texto(moneyCurto(deliveryDe(linhas[k], d)?.valorLista)),
                praticadoCel(deliveryDe(linhas[k], d)?.precoPraticado, deliveryDe(linhas[k], d)?.valorLista),
                lucroCel(deliveryDe(linhas[k], d)?.lucro),
              ],
            ],
          ),
      ],
    );

    final porClassificacao = <String, List<KitPdfLinha>>{};
    for (final l in linhas) {
      porClassificacao.putIfAbsent(l.classificacao?.trim() ?? '', () => []).add(l);
    }
    final classificacoes = porClassificacao.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty) return 1;
        if (b.isEmpty) return -1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });

    return RelatorioPdfBase.gerarDocumento(
      format: format,
      titulo: 'Preços dos kits',
      infoLinhas: [
        'Empresa: $empresa   |   Classificação: $filtroClassificacao   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Imposto: ${pct(impostoPct)}   |   Taxa motoboy: ${pct(taxaMotoboyPct)}   |   '
            'Taxa PIX: ${pct(taxaPixPct)}   |   Taxa cartão: ${pct(taxaCartaoPct)}   |   Kits: ${linhas.length}   |   Valores em R\$',
      ],
      conteudo: [
        if (linhas.isEmpty)
          pw.Padding(padding: const pw.EdgeInsets.only(top: 24), child: pw.Text('Nenhum kit encontrado para o filtro selecionado.'))
        else ...[
          // Fórmulas no alto, com as taxas da empresa e de cada app.
          RelatorioPdfBase.quadroFormulas([
            ..._formulasTotal(null),
            ..._formulasSite(impostoPct, taxaMotoboyPct, taxaPixPct, taxaCartaoPct),
            for (final d in deliveries)
              (
                'Lista ${d.nome}',
                'valor total do kit / (1 - taxa do app - imposto) = valor total / (1 - ${pct(d.taxaPct)} - ${pct(impostoPct)})',
                null,
              ),
            formulaLucroLiquido,
          ]),
          for (final c in classificacoes) ...[
            RelatorioPdfBase.tituloGrupo(c.isEmpty ? 'Sem classificação' : c, info: '${porClassificacao[c]!.length} kit(s)'),
            tabela(porClassificacao[c]!),
          ],
        ],
        pw.SizedBox(height: 10),
        pw.Text(
          'Taxa da forma de pagamento (só no site): PIX ou cartão de crédito (em branco conta como 0). '
          'Nos apps de delivery o preço é único, pago no app; a taxa do app soma comissão e pagamento online. '
          'Praticado = preço digitado para o canal (verde; âmbar quando abaixo do valor de lista; "-" quando não informado). $notaLucroLiquido',
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
        ),
      ],
    );
  }

  /// Relatório "Totais dos kits": por kit, total dos produtos, valor total da
  /// embalagem (com taxa adm), valor total do kit e valor de lista do site.
  static Future<Uint8List> totais({
    required PdfPageFormat format,
    required String empresa,
    required String filtroClassificacao,
    required num? impostoPct,
    required num? taxaMotoboyPct,
    required num? taxaPixPct,
    required num? taxaCartaoPct,
    required num? taxaAdmEmbalagemPct,
    required List<KitPdfLinha> linhas,
  }) {
    String money(num? v) => v == null ? '-' : formatPtBrCurrency(v);
    String pct(num? v) => v == null ? '-' : '${formatPtBrMoney(v, decimalDigits: 2)}%';
    String lucro(LucroLiquido? l) => l == null ? '-' : '${money(l.valor)}\n${l.percentualTexto}';

    return RelatorioPdfBase.gerarTabela(
      format: format,
      titulo: 'Totais dos kits',
      infoLinhas: [
        'Empresa: $empresa   |   Classificação: $filtroClassificacao   |   Gerado em: ${RelatorioPdfBase.dataHoraAgora()}',
        'Imposto: ${pct(impostoPct)}   |   Taxa motoboy: ${pct(taxaMotoboyPct)}   |   '
            'Taxa PIX: ${pct(taxaPixPct)}   |   Taxa cartão: ${pct(taxaCartaoPct)}   |   '
            'Taxa adm embalagem: ${pct(taxaAdmEmbalagemPct)}   |   Kits: ${linhas.length}',
      ],
      headers: const [
        'Kit',
        'Classificação',
        'Qtde doces',
        'Total de produtos',
        'Valor total embalagem',
        'Valor total do kit',
        'Lista site PIX',
        'Praticado PIX',
        'Lucro líquido PIX',
        'Lista site cartão',
        'Praticado cartão',
        'Lucro líquido cartão',
      ],
      data: [
        for (final l in linhas)
          [
            l.inativo ? '${l.nome} (inativo)' : l.nome,
            l.classificacao ?? '-',
            l.qtdeDoces == null ? '-' : formatPtBrMoney(l.qtdeDoces!, decimalDigits: l.qtdeDoces! % 1 == 0 ? 0 : 2),
            money(l.totalProdutos),
            money(l.totalEmbalagem),
            money(l.valorTotal),
            money(l.valorListaSitePix),
            money(l.precoPraticadoSitePix),
            lucro(l.lucroSitePix),
            money(l.valorListaSiteCartao),
            money(l.precoPraticadoSiteCartao),
            lucro(l.lucroSiteCartao),
          ],
      ],
      colunasEsquerda: const {0, 1},
      larguras: {0: const pw.FlexColumnWidth(2.8), 1: const pw.FlexColumnWidth(1.9), 4: const pw.FlexColumnWidth(1.15)},
      mensagemVazio: 'Nenhum kit encontrado para o filtro selecionado.',
      // Fórmulas no alto, com as taxas da empresa já preenchidas.
      antes: [
        RelatorioPdfBase.quadroFormulas([
          ..._formulasTotal(taxaAdmEmbalagemPct),
          ..._formulasSite(impostoPct, taxaMotoboyPct, taxaPixPct, taxaCartaoPct),
          formulaLucroLiquido,
        ]),
        pw.SizedBox(height: 2),
      ],
      notaFinal: 'Taxa PIX ou cartão em branco conta como 0. '
          'Praticado = preço digitado para o site em cada forma de pagamento ("-" quando não informado). $notaLucroLiquido',
    );
  }
}
