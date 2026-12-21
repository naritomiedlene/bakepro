import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Pedido impresso para o cliente: logo e nome da empresa, dados do pedido, entrega, kits com preços,
/// frete, total, pagamento e observação. Não mostra taxas, imposto nem valor
/// líquido (esses ficam no PDF interno, `PedidoPdfReport`).
///
/// O pedido vem de `PedidoComandaPdf.carregar`. Na bobina sai em uma coluna,
/// só em preto; no A4 usa as mesmas partes com letras maiores.
class PedidoClientePdf {
  PedidoClientePdf._();

  static Future<Uint8List> build(PdfPageFormat format, Map<String, dynamic> p, {String? empresaNome, pw.ImageProvider? logo}) async {
    final theme = await RelatorioPdfBase.tema();
    final doc = pw.Document(theme: theme, title: 'Pedido ${p['pedidoid']}', author: 'BakePro');
    final bobina = format.width < 100 * PdfPageFormat.mm;
    String texto(Object? v) => v?.toString().trim() ?? '';

    final status = p['status']?.toString();
    final cancelado = status == PedidoCodigos.statusCancelado;
    final delivery = p['tipopedido']?.toString() == PedidoCodigos.tipoDelivery;
    final forma = p['formaentrega']?.toString();
    final cliente = nomeClienteDoPedido(p);
    final codigo = texto(p['codigoexterno']);
    final appDelivery = (p['empresadelivery'] as Map?)?['delivery'] as Map?;
    final entregaRapida = p['entregarapida'] as Map?;
    final appMap = delivery ? appDelivery : entregaRapida;
    final app = texto(appMap?['nome']);
    final dataPedido = lerDataHora(p['datapedido']);
    final entrega = lerDataHora(p['dataentrega']);
    final obs = texto(p['observacao']);

    // Celular só para cliente cadastrado (o genérico do app não tem).
    final cli = p['cliente'] as Map?;
    final cel = texto(cli?['cel']);
    final ddd = texto(cli?['dddcel']);
    final fone = delivery || cel.isEmpty || ehClienteAplicativo(cli?['nome']) ? '' : '${ddd.isEmpty ? '' : '($ddd) '}$cel';

    final kits = [
      for (final k in (p['pedidokit'] as List? ?? const []))
        if (k is Map)
          (
            nome: texto((k['kit'] as Map?)?['nome'] ?? 'Kit'),
            qtd: parsePtBrNumber(k['quantidade']) ?? 0,
            preco: parsePtBrNumber(k['precounitario']) ?? 0,
          ),
    ];
    final totalKits = kits.fold<num>(0, (s, k) => s + k.qtd * k.preco);
    final frete = parsePtBrNumber(p['valorfrete']) ?? 0;
    final comFrete = PedidoCodigos.usaEndereco(forma) || frete != 0;

    final e = p['endereco'] as Map?;
    final endereco = e == null
        ? const <String>[]
        : [
            [texto(e['logradouro']), texto(e['numero'])].where((s) => s.isNotEmpty).join(', '),
            [texto(e['complemento']), texto(e['bairro'])].where((s) => s.isNotEmpty).join(' • '),
            [texto(e['cidade']), texto((e['uf'] as Map?)?['sigla'])].where((s) => s.isNotEmpty).join(' - '),
            if (texto(e['nomecontato']).isNotEmpty) 'Contato: ${texto(e['nomecontato'])}',
          ].where((s) => s.isNotEmpty).toList();

    final formaTexto = switch (forma) {
      PedidoCodigos.entregaDelivery => 'Delivery${app.isEmpty ? '' : ' • $app'}',
      PedidoCodigos.entregaApp => 'Entregador de app${app.isEmpty ? '' : ' • $app'}',
      _ => PedidoCodigos.entregaLabel(forma),
    };

    // Pagar depois: o status anda sem o pagamento; vale a data do recebimento.
    final pago = p['pagardepois'] == true ? p['datarecebimento'] != null : PedidoCodigos.foiPago(status, null);
    final formaPagamento = PedidoCodigos.pagamentoLabel(p['formapagamento']?.toString());
    final pagamento = delivery
        ? 'Pago no app'
        : [
            if (formaPagamento.isNotEmpty) formaPagamento,
            if (!cancelado) pago ? 'Pago' : 'A pagar',
          ].join(' • ');

    // Tamanhos de letra: bobina / A4.
    double tam(double b, double a4) => bobina ? b : a4;
    final normal = tam(9, 12);
    final negrito = pw.FontWeight.bold;

    pw.Widget separador() => pw.Padding(
          padding: pw.EdgeInsets.symmetric(vertical: tam(5, 9)),
          child: pw.Divider(
            height: 1,
            thickness: 0.8,
            borderStyle: bobina ? pw.BorderStyle.dashed : pw.BorderStyle.solid,
            color: bobina ? PdfColors.black : PdfColors.grey500,
          ),
        );
    pw.Widget rotulo(String s) => pw.Padding(
          padding: pw.EdgeInsets.only(bottom: tam(1, 3)),
          child: pw.Text(s.toUpperCase(), style: pw.TextStyle(fontSize: tam(7, 9), fontWeight: negrito)),
        );
    pw.Widget linhaValor(String nome, num valor, {bool forte = false}) {
      final estilo = pw.TextStyle(fontSize: forte ? tam(13, 18) : normal, fontWeight: forte ? negrito : null);
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text(nome, style: estilo)),
          pw.Text(formatPtBrCurrency(valor), style: estilo),
        ]),
      );
    }

    final rodape = pw.Center(
      child: pw.Text(
        'Documento sem valor fiscal • Impresso em ${RelatorioPdfBase.dataHoraAgora()}',
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(fontSize: tam(7, 9)),
      ),
    );

    final conteudo = <pw.Widget>[
      if (logo != null)
        pw.Center(
          child: pw.Container(
            height: tam(64, 80),
            margin: pw.EdgeInsets.only(bottom: tam(4, 6)),
            child: pw.Image(logo, fit: pw.BoxFit.contain),
          ),
        ),
      if (texto(empresaNome).isNotEmpty)
        pw.Center(
          child: pw.Text(texto(empresaNome),
              textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: tam(12, 18), fontWeight: negrito)),
        ),
      separador(),
      pw.Text('Pedido nº ${p['pedidoid'] ?? ''}', style: pw.TextStyle(fontSize: tam(18, 24), fontWeight: negrito)),
      if (cancelado) pw.Text('PEDIDO CANCELADO', style: pw.TextStyle(fontSize: tam(12, 16), fontWeight: negrito)),
      if (codigo.isNotEmpty)
        pw.Text('${app.isEmpty ? (delivery ? 'App' : 'Entrega') : app} nº $codigo',
            style: pw.TextStyle(fontSize: tam(11, 14), fontWeight: negrito)),
      if (dataPedido != null) pw.Text('Feito em ${formatarDataHoraBr(dataPedido)}', style: pw.TextStyle(fontSize: normal)),
      separador(),
      rotulo('Cliente'),
      pw.Text(cliente.isEmpty ? '—' : cliente, style: pw.TextStyle(fontSize: tam(12, 15), fontWeight: negrito)),
      if (fone.isNotEmpty) pw.Text(fone, style: pw.TextStyle(fontSize: normal)),
      separador(),
      rotulo('Entrega'),
      pw.Text(formaTexto, style: pw.TextStyle(fontSize: tam(10, 13), fontWeight: negrito)),
      pw.Text(
        '${forma == PedidoCodigos.entregaRetirada ? 'Retirada prevista' : 'Entrega prevista'}: '
        '${entrega == null ? 'não definida' : formatarDataHoraBr(entrega)}',
        style: pw.TextStyle(fontSize: normal),
      ),
      for (final l in endereco) pw.Text(l, style: pw.TextStyle(fontSize: normal)),
      separador(),
      rotulo('Itens'),
      // Nome em cima e a conta embaixo: nome longo cabe também na bobina.
      for (final k in kits)
        pw.Padding(
          padding: pw.EdgeInsets.symmetric(vertical: tam(2, 4)),
          // Não separa o nome do valor na troca de folha.
          child: pw.Inseparable(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(k.nome, style: pw.TextStyle(fontSize: tam(10, 13), fontWeight: negrito)),
                pw.Row(children: [
                  pw.Expanded(
                    child: pw.Text('${_qtd(k.qtd)} x ${formatPtBrCurrency(k.preco)}', style: pw.TextStyle(fontSize: normal)),
                  ),
                  pw.Text(formatPtBrCurrency(k.qtd * k.preco), style: pw.TextStyle(fontSize: tam(10, 13))),
                ]),
              ],
            ),
          ),
        ),
      if (kits.isEmpty) pw.Text('Nenhum kit no pedido.', style: pw.TextStyle(fontSize: normal)),
      separador(),
      if (comFrete) ...[
        linhaValor('Subtotal', totalKits),
        linhaValor('Frete', frete),
      ],
      linhaValor('Total', totalKits + frete, forte: true),
      if (pagamento.isNotEmpty) pw.Text('Pagamento: $pagamento', style: pw.TextStyle(fontSize: normal)),
      if (obs.isNotEmpty) ...[
        separador(),
        rotulo('Observação'),
        pw.Text(obs, style: pw.TextStyle(fontSize: normal)),
      ],
      if (bobina) ...[separador(), rodape],
      // Sobra para o corte do papel.
      if (bobina) pw.SizedBox(height: 14),
    ];

    if (bobina) {
      doc.addPage(
        pw.Page(
          pageFormat: format,
          build: (context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            mainAxisSize: pw.MainAxisSize.min,
            children: conteudo,
          ),
        ),
      );
    } else {
      // Pedido com muitos kits continua na folha seguinte.
      doc.addPage(
        pw.MultiPage(
          pageFormat: format.portrait,
          margin: const pw.EdgeInsets.all(36),
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          footer: (context) => pw.Padding(padding: const pw.EdgeInsets.only(top: 8), child: rodape),
          build: (context) => conteudo,
        ),
      );
    }
    return doc.save();
  }

  static String _qtd(num q) => q == q.roundToDouble() ? q.toInt().toString() : q.toString().replaceAll('.', ',');
}
