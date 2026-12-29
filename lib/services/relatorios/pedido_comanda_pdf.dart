import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/relatorio_pdf_base.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Comanda de embalagem do pedido: número do pedido (BakePro e app), nome do
/// cliente, entrega, kits com quantidade (sem preços) e observação.
///
/// Nos pedidos de app (Delivery) o nome é o informado em `nomeclienteapp`,
/// não o do cliente genérico "Cliente de aplicativo".
class PedidoComandaPdf {
  PedidoComandaPdf._();

  /// Bobina de impressora térmica de 80 mm: altura do tamanho do conteúdo.
  static const bobina80 = PdfPageFormat(80 * PdfPageFormat.mm, double.infinity, marginAll: 3 * PdfPageFormat.mm);

  /// Lê o pedido com tudo o que a comanda e o pedido impresso
  /// (`PedidoClientePdf`) mostram.
  static Future<Map<String, dynamic>> carregar(int pedidoId) async {
    final row = await SupabaseConfig.client
        .from('pedido')
        .select(
          '*, cliente:clienteid(nome,dddcel,cel), '
          'pedidokit(pedidokitid,quantidade,precounitario,personalizacao,kit:kitid(nome)), '
          'pedidoproduto!fk_pedidoproduto_pedido(quantidade,personalizacao,produto:produtoid(nome)), '
          'pedidoadicional!fk_pedidoadicional_pedido(quantidade,descricao), '
          'empresadelivery:empresadeliveryid(delivery:deliveryid(nome)), entregarapida:entregarapidaid(nome), '
          'endereco:clienteenderecoid(logradouro,numero,complemento,bairro,cidade,nomecontato,uf:ufid(sigla)), '
          'encomenda!fk_encomenda_pedido(localevento,logradouro,numero,complemento,bairro,cidade,observacaolocal,uf:ufid(sigla))',
        )
        .eq('pedidoid', pedidoId)
        .single();
    return Map<String, dynamic>.from(row);
  }

  static Future<Uint8List> build(PdfPageFormat format, Map<String, dynamic> p, {String? empresaNome}) async {
    final theme = await RelatorioPdfBase.tema();
    final doc = pw.Document(theme: theme, title: 'Comanda do pedido ${p['pedidoid']}', author: 'BakePro');

    final id = (p['pedidoid'] as num?)?.toInt();
    final tipo = p['tipopedido']?.toString();
    final forma = p['formaentrega']?.toString();
    final delivery = tipo == PedidoCodigos.tipoDelivery;
    final cliente = nomeClienteDoPedido(p);
    final codigo = p['codigoexterno']?.toString().trim() ?? '';
    final appDelivery = (p['empresadelivery'] as Map?)?['delivery'] as Map?;
    final entregaRapida = p['entregarapida'] as Map?;
    final appMap = delivery ? appDelivery : entregaRapida;
    final app = (appMap?['nome'] ?? '').toString().trim();
    final entrega = lerDataHora(p['dataentrega']);
    final obs = p['observacao']?.toString().trim() ?? '';

    // Celular só para cliente cadastrado (o genérico do app não tem).
    final cli = p['cliente'] as Map?;
    final cel = cli?['cel']?.toString().trim() ?? '';
    final fone = delivery || cel.isEmpty || ehClienteAplicativo(cli?['nome']) ? '' : '(${cli?['dddcel'] ?? ''}) $cel';

    String comPersonalizacao(Object nome, Object? personalizacao) =>
        [nome, personalizacao ?? ''].map((s) => s.toString().trim()).where((s) => s.isNotEmpty).join(' - ');
    final kits = [
      for (final k in (p['pedidokit'] as List? ?? const []))
        if (k is Map)
          (
            qtd: parsePtBrNumber(k['quantidade']) ?? 0,
            nome: comPersonalizacao((k['kit'] as Map?)?['nome'] ?? 'Kit', k['personalizacao']),
          ),
      // Encomenda: produtos avulsos (com a personalização) e adicionais.
      for (final k in (p['pedidoproduto'] as List? ?? const []))
        if (k is Map)
          (
            qtd: parsePtBrNumber(k['quantidade']) ?? 0,
            nome: comPersonalizacao((k['produto'] as Map?)?['nome'] ?? 'Produto', k['personalizacao']),
          ),
      for (final k in (p['pedidoadicional'] as List? ?? const []))
        if (k is Map) (qtd: parsePtBrNumber(k['quantidade']) ?? 0, nome: (k['descricao'] ?? 'Adicional').toString().trim()),
    ];
    final rotuloItens = tipo == PedidoCodigos.tipoEncomenda ? 'Itens' : 'Kits';
    final totalKits = kits.fold<num>(0, (s, k) => s + k.qtd);

    // Encomenda entregue no local do evento: vale o endereço da festa.
    final encomenda = tipo == PedidoCodigos.tipoEncomenda ? Encomenda.deRow(p) : null;
    final noEvento = encomenda?.entregaNoEvento ?? false;
    final Map? e = noEvento ? encomenda!.dados : p['endereco'] as Map?;
    final endereco = e == null
        ? <String>[]
        : [
            if (noEvento) (e['localevento'] ?? '').toString().trim(),
            [e['logradouro'], e['numero']].map((v) => v?.toString().trim() ?? '').where((s) => s.isNotEmpty).join(', '),
            [e['complemento'], e['bairro']].map((v) => v?.toString().trim() ?? '').where((s) => s.isNotEmpty).join(' • '),
            [e['cidade']?.toString().trim() ?? '', ((e['uf'] as Map?)?['sigla'] ?? '').toString().trim()]
                .where((s) => s.isNotEmpty)
                .join(' - '),
            if ((e['nomecontato']?.toString().trim() ?? '').isNotEmpty) 'Contato: ${e['nomecontato'].toString().trim()}',
            if (noEvento && encomenda!.localEvento.observacao.isNotEmpty) 'Obs. do local: ${encomenda.localEvento.observacao}',
          ].where((s) => s.isNotEmpty).toList();

    final formaTexto = switch (forma) {
      PedidoCodigos.entregaDelivery => 'Delivery${app.isEmpty ? '' : ' • $app'}',
      PedidoCodigos.entregaApp => 'Entregador de app${app.isEmpty ? '' : ' • $app'}',
      _ => '${PedidoCodigos.entregaLabel(forma)}${noEvento ? ' no local do evento' : ''}',
    };
    final rotuloData = forma == PedidoCodigos.entregaRetirada ? 'Retirada prevista' : 'Entrega prevista';

    // Bobina (largura de até ~10 cm): uma coluna, só preto, partes separadas
    // por linha tracejada, como nos cupons.
    if (format.width < 100 * PdfPageFormat.mm) {
      pw.Widget tracejado() => pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 5),
            child: pw.Divider(height: 1, thickness: 0.8, borderStyle: pw.BorderStyle.dashed, color: PdfColors.black),
          );
      pw.Widget rotuloB(String s) => pw.Text(s.toUpperCase(), style: pw.TextStyle(fontSize: 7, fontWeight: pw.FontWeight.bold));
      final caixaB = pw.Container(
        width: 9,
        height: 9,
        decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.black, width: 0.8)),
      );
      doc.addPage(
        pw.Page(
          pageFormat: format,
          build: (context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              pw.Center(child: pw.Text('COMANDA DE EMBALAGEM', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold))),
              if (empresaNome != null && empresaNome.trim().isNotEmpty)
                pw.Center(child: pw.Text(empresaNome.trim(), style: const pw.TextStyle(fontSize: 8))),
              tracejado(),
              pw.Text('Pedido nº ${id ?? ''}', style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
              if (codigo.isNotEmpty)
                pw.Text('${app.isEmpty ? (delivery ? 'App' : 'Entrega') : app} nº $codigo',
                    style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
              // Observação em destaque, logo abaixo do número: caixa de borda
              // grossa e texto em negrito (a bobina só imprime em preto).
              if (obs.isNotEmpty) ...[
                pw.SizedBox(height: 5),
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(5),
                  decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.black, width: 2)),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('>> OBSERVAÇÃO <<', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                      pw.SizedBox(height: 2),
                      pw.Text(obs, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                    ],
                  ),
                ),
              ],
              tracejado(),
              rotuloB('Cliente'),
              pw.Text(cliente.isEmpty ? '—' : cliente, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
              if (fone.isNotEmpty) pw.Text(fone, style: const pw.TextStyle(fontSize: 9)),
              tracejado(),
              rotuloB('Entrega'),
              pw.Text(formaTexto, style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
              pw.Text('$rotuloData: ${entrega == null ? 'não definida' : formatarDataHoraBr(entrega)}',
                  style: const pw.TextStyle(fontSize: 9)),
              for (final l in endereco) pw.Text(l, style: const pw.TextStyle(fontSize: 8)),
              tracejado(),
              rotuloB('$rotuloItens (${_qtd(totalKits)} ${totalKits == 1 ? 'unidade' : 'unidades'})'),
              pw.SizedBox(height: 2),
              for (final k in kits)
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 2.5),
                  child: pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Padding(padding: const pw.EdgeInsets.only(top: 1.5), child: caixaB),
                      pw.SizedBox(width: 5),
                      pw.SizedBox(
                        width: kits.any((k) => k.qtd >= 100) ? 36 : 26,
                        child: pw.Text('${_qtd(k.qtd)} x', style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                      ),
                      pw.Expanded(child: pw.Text(k.nome, style: const pw.TextStyle(fontSize: 11))),
                    ],
                  ),
                ),
              if (kits.isEmpty) pw.Text('Nenhum item no pedido.', style: const pw.TextStyle(fontSize: 9)),
              tracejado(),
              pw.Center(child: pw.Text('Emitida em ${RelatorioPdfBase.dataHoraAgora()}', style: const pw.TextStyle(fontSize: 7))),
              // Sobra para o corte do papel.
              pw.SizedBox(height: 14),
            ],
          ),
        ),
      );
      return doc.save();
    }

    pw.Widget rotulo(String s) =>
        pw.Text(s.toUpperCase(), style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700, letterSpacing: 0.6));

    pw.Widget bloco(String titulo, pw.Widget conteudo) => pw.Container(
          width: double.infinity,
          margin: const pw.EdgeInsets.only(bottom: 10),
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.grey500, width: 0.8),
            borderRadius: pw.BorderRadius.circular(4),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [rotulo(titulo), pw.SizedBox(height: 4), conteudo],
          ),
        );

    final caixa = pw.Container(
      width: 12,
      height: 12,
      decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey800, width: 0.8)),
    );

    doc.addPage(
      pw.Page(
        pageFormat: format.portrait,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            // Cabeçalho: tipo do documento e empresa.
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('COMANDA DE EMBALAGEM', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
                if (empresaNome != null && empresaNome.trim().isNotEmpty)
                  pw.Text(empresaNome.trim(), style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
              ],
            ),
            pw.Divider(color: PdfColors.grey500),
            // Números do pedido, bem grandes para achar o pacote.
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text('Pedido nº ${id ?? ''}', style: pw.TextStyle(fontSize: 26, fontWeight: pw.FontWeight.bold)),
                if (codigo.isNotEmpty) ...[
                  pw.SizedBox(width: 18),
                  pw.Text(
                    '${app.isEmpty ? (delivery ? 'App' : 'Entrega') : app} nº $codigo',
                    style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.red800),
                  ),
                ],
              ],
            ),
            pw.SizedBox(height: 10),
            // Observação em destaque, logo abaixo do número: borda grossa,
            // fundo cinza claro e texto em negrito.
            if (obs.isNotEmpty)
              pw.Container(
                width: double.infinity,
                margin: const pw.EdgeInsets.only(bottom: 10),
                padding: const pw.EdgeInsets.all(10),
                decoration: pw.BoxDecoration(
                  color: PdfColors.grey200,
                  border: pw.Border.all(color: PdfColors.black, width: 2.2),
                  borderRadius: pw.BorderRadius.circular(4),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('OBSERVAÇÃO', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, letterSpacing: 0.6)),
                    pw.SizedBox(height: 4),
                    pw.Text(obs, style: pw.TextStyle(fontSize: 15, fontWeight: pw.FontWeight.bold)),
                  ],
                ),
              ),
            bloco(
              'Cliente',
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(cliente.isEmpty ? '—' : cliente, style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
                  if (fone.isNotEmpty) pw.Text(fone, style: const pw.TextStyle(fontSize: 11)),
                ],
              ),
            ),
            bloco(
              'Entrega',
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(formaTexto, style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
                  pw.Text('$rotuloData: ${entrega == null ? 'não definida' : formatarDataHoraBr(entrega)}',
                      style: const pw.TextStyle(fontSize: 12)),
                  for (final l in endereco) pw.Text(l, style: const pw.TextStyle(fontSize: 11)),
                ],
              ),
            ),
            bloco(
              '$rotuloItens (${_qtd(totalKits)} ${totalKits == 1 ? 'unidade' : 'unidades'})',
              pw.Column(
                children: [
                  for (final k in kits)
                    pw.Padding(
                      padding: const pw.EdgeInsets.symmetric(vertical: 4),
                      child: pw.Row(
                        children: [
                          caixa,
                          pw.SizedBox(width: 10),
                          pw.SizedBox(
                            width: kits.any((k) => k.qtd >= 100) ? 54 : 44,
                            child: pw.Text('${_qtd(k.qtd)} x', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
                          ),
                          pw.Expanded(child: pw.Text(k.nome, style: const pw.TextStyle(fontSize: 14))),
                        ],
                      ),
                    ),
                  if (kits.isEmpty) pw.Text('Nenhum item no pedido.', style: const pw.TextStyle(fontSize: 11)),
                ],
              ),
            ),
            pw.Spacer(),
            pw.Text('Emitida em ${RelatorioPdfBase.dataHoraAgora()}', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
          ],
        ),
      ),
    );
    return doc.save();
  }

  static String _qtd(num q) => q == q.roundToDouble() ? q.toInt().toString() : q.toString().replaceAll('.', ',');
}
