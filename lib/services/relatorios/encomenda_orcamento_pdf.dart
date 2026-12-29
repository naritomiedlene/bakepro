import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Orçamento da encomenda para o cliente (A4): evento, itens com fotos, total,
/// sinal e demais pagamentos, validade e regra de cancelamento. Não mostra
/// custo, taxa nem lucro.
class EncomendaOrcamentoPdf {
  EncomendaOrcamentoPdf._();

  static Future<Uint8List> build(
    PdfPageFormat format,
    Encomenda e, {
    String? empresaNome,
    pw.ImageProvider? logo,
    List<({int? produtoLinhaId, pw.ImageProvider imagem})> fotos = const [],
  }) async {
    final doc = pw.Document(theme: await RelatorioPdfBase.tema(), title: 'Orçamento ${e.id}', author: 'BakePro');
    final negrito = pw.FontWeight.bold;
    String texto(Object? v) => v?.toString().trim() ?? '';
    const normal = pw.TextStyle(fontSize: 11);
    const leve = pw.TextStyle(fontSize: 10, color: PdfColors.grey700);
    final empresa = texto(empresaNome);
    final d = e.dados;
    final cli = e.row['cliente'] as Map?;
    final cel = texto(cli?['cel']);
    final validade = lerDataHora(d['datavalidadeorcamento']);
    final evento = lerDataHora(d['dataevento']);
    final convidados = texto(d['qtdconvidados']);
    final retirada = e.row['formaentrega'] == PedidoCodigos.entregaRetirada;
    final obs = texto(e.row['observacao']);

    pw.Widget titulo(String s) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 14, bottom: 5),
          child: pw.Text(s.toUpperCase(), style: pw.TextStyle(fontSize: 9, fontWeight: negrito, color: PdfColors.grey700, letterSpacing: 0.6)),
        );
    pw.Widget valor(String nome, num v, {bool forte = false}) {
      final estilo = pw.TextStyle(fontSize: forte ? 15 : 11, fontWeight: forte ? negrito : null);
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 2),
        child: pw.Row(children: [pw.Expanded(child: pw.Text(nome, style: estilo)), pw.Text(v < 0 ? '- ${formatPtBrCurrency(-v)}' : formatPtBrCurrency(v), style: estilo)]),
      );
    }

    pw.Widget imagens(int? linha) {
      final lista = [for (final f in fotos) if (f.produtoLinhaId == linha) f.imagem];
      if (lista.isEmpty) return pw.SizedBox();
      return pw.Padding(
        padding: const pw.EdgeInsets.only(top: 5),
        child: pw.Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [for (final i in lista) pw.Container(height: 90, child: pw.Image(i, fit: pw.BoxFit.contain))],
        ),
      );
    }

    pw.Widget item(String nome, Map<String, dynamic> r, {String detalhe = '', int? linha}) {
      final qtd = parsePtBrNumber(r['quantidade']) ?? 0;
      final preco = parsePtBrNumber(r['precounitario']) ?? 0;
      return pw.Inseparable(
        child: pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 6),
          decoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey300, width: 0.6))),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Expanded(child: pw.Text(nome, style: pw.TextStyle(fontSize: 12, fontWeight: negrito))),
                  pw.SizedBox(width: 10),
                  pw.Text(formatPtBrCurrency(centavos(qtd * preco)), style: const pw.TextStyle(fontSize: 12)),
                ],
              ),
              pw.Text('${_qtd(qtd)} x ${formatPtBrCurrency(preco)}', style: leve),
              if (detalhe.isNotEmpty) pw.Text(detalhe, style: normal),
              if (linha != null) imagens(linha),
            ],
          ),
        ),
      );
    }

    final dias = e.diasCancelamento;
    final prazo = 'até $dias ${dias == 1 ? 'dia' : 'dias'} antes da ${retirada ? 'retirada' : 'entrega'}';
    final cancelamento = e.retencao <= 0
        ? 'Em caso de cancelamento, os valores pagos são devolvidos.'
        : 'Cancelamento $prazo: os valores pagos são devolvidos. '
            'Depois desse prazo, ficam retidos ${formatarPercentual(e.retencao)} do sinal.';

    doc.addPage(
      pw.MultiPage(
        pageFormat: format.portrait,
        margin: const pw.EdgeInsets.all(36),
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        footer: (context) => pw.Padding(
          padding: const pw.EdgeInsets.only(top: 8),
          child: pw.Row(children: [
            pw.Expanded(
              child: pw.Text('Documento sem valor fiscal • Emitido em ${RelatorioPdfBase.dataHoraAgora()}', style: const pw.TextStyle(fontSize: 8)),
            ),
            pw.Text('${context.pageNumber}/${context.pagesCount}', style: const pw.TextStyle(fontSize: 8)),
          ]),
        ),
        build: (context) => [
          pw.Row(
            children: [
              if (logo != null) ...[pw.Container(height: 64, width: 90, child: pw.Image(logo, fit: pw.BoxFit.contain)), pw.SizedBox(width: 12)],
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    if (empresa.isNotEmpty) pw.Text(empresa, style: pw.TextStyle(fontSize: 18, fontWeight: negrito)),
                    pw.Text(
                      '${e.status == EncomendaCodigos.orcamento ? 'Orçamento' : 'Encomenda'} nº ${e.id}',
                      style: pw.TextStyle(fontSize: 14, fontWeight: negrito),
                    ),
                    if (e.status == EncomendaCodigos.orcamento && validade != null)
                      pw.Text('Válido até ${formatarDataBr(validade)}', style: normal),
                    if (e.cancelada) pw.Text('CANCELADA', style: pw.TextStyle(fontSize: 12, fontWeight: negrito)),
                  ],
                ),
              ),
            ],
          ),
          titulo('Cliente'),
          pw.Text(e.cliente.isEmpty ? '—' : e.cliente, style: pw.TextStyle(fontSize: 13, fontWeight: negrito)),
          if (cel.isNotEmpty) pw.Text('(${texto(cli?['dddcel'])}) $cel', style: normal),
          titulo('Evento'),
          pw.Text([if (e.evento.isNotEmpty) e.evento, e.tipoNome].join(' • '), style: pw.TextStyle(fontSize: 12, fontWeight: negrito)),
          if (evento != null) pw.Text('Data do evento: ${formatarDataHoraBr(evento)}', style: normal),
          if ([texto(d['localevento']), e.localEvento.resumo].where((s) => s.isNotEmpty).join(' • ') case final local when local.isNotEmpty)
            pw.Text('Local: $local', style: normal),
          if (convidados.isNotEmpty) pw.Text('Convidados: $convidados', style: normal),
          if (e.entrega != null) pw.Text('${retirada ? 'Retirada' : e.entregaNoEvento ? 'Entrega no local do evento' : 'Entrega'}: ${formatarDataHoraBr(e.entrega)}', style: normal),
          titulo('Itens'),
          for (final r in e.produtos)
            item(texto((r['produto'] as Map?)?['nome']), r, detalhe: texto(r['personalizacao']), linha: (r['pedidoprodutoid'] as num).toInt()),
          for (final r in e.kits) item(texto((r['kit'] as Map?)?['nome']), r, detalhe: texto(r['personalizacao'])),
          for (final r in e.adicionais) item(texto(r['descricao']), r),
          imagens(null),
          pw.SizedBox(height: 8),
          if (e.frete > 0 || e.desconto > 0) valor('Itens', e.subtotal),
          if (e.frete > 0) valor('Frete', e.frete),
          if (e.desconto > 0) valor('Desconto', -e.desconto),
          valor('Total', e.total, forte: true),
          titulo('Pagamento'),
          for (final p in e.pagamentos)
            valor(
              '${EncomendaCodigos.pagamentoTipoLabel(p['tipo']?.toString())} • ${_quando(p)}',
              parsePtBrNumber(p['valor']) ?? 0,
            ),
          if (e.status == EncomendaCodigos.orcamento && e.pagamentos.any((p) => p['tipo'] == EncomendaCodigos.pagSinal))
            pw.Padding(padding: const pw.EdgeInsets.only(top: 3), child: pw.Text('A data só fica reservada depois do sinal.', style: normal)),
          titulo('Cancelamento'),
          pw.Text(cancelamento, style: normal),
          if (obs.isNotEmpty) ...[titulo('Observação'), pw.Text(obs, style: normal)],
        ],
      ),
    );
    return doc.save();
  }

  static String _quando(Map<String, dynamic> p) {
    final pago = lerDataHora(p['datapagamento']);
    if (pago != null) return 'recebido em ${formatarDataBr(pago)}';
    final vence = lerDataHora(p['datavencimento']);
    return vence == null ? 'a combinar' : 'até ${formatarDataBr(vence)}';
  }

  static String _qtd(num q) => q == q.roundToDouble() ? q.toInt().toString() : q.toString().replaceAll('.', ',');
}
