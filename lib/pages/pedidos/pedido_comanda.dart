import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/pedido_cliente_pdf.dart';
import 'package:bakepro/services/relatorios/pedido_comanda_pdf.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:provider/provider.dart';

/// Abre a comanda de embalagem do pedido [pedidoId] (pré-visualização com
/// Imprimir e Baixar). Lê o pedido do banco: o que não foi salvo não sai.
/// O papel (bobina 80 mm ou A4) vem das Configurações da empresa.
Future<void> abrirComandaPedido(BuildContext context, int pedidoId) => _abrir(
      context,
      pedidoId,
      titulo: 'Comanda do pedido nº $pedidoId',
      arquivo: (_) => 'comanda_pedido_$pedidoId',
      erro: 'Não foi possível gerar a comanda.',
      build: PedidoComandaPdf.build,
    );

/// Abre o pedido [pedidoId] para imprimir e entregar ao cliente (com preços,
/// sem taxas nem imposto). Mesmo papel da comanda. O arquivo baixado leva o
/// nome do cliente e a data de entrega prevista.
Future<void> abrirImpressaoPedido(BuildContext context, int pedidoId) => _abrir(
      context,
      pedidoId,
      titulo: 'Pedido nº $pedidoId',
      arquivo: _nomeArquivoCliente,
      arquivoComData: false,
      erro: 'Não foi possível gerar a impressão do pedido.',
      build: PedidoClientePdf.build,
    );

/// "Nome do cliente dd-mm-aaaa" (sem a data, se o pedido não tiver entrega
/// prevista). Tira os caracteres que o Windows não aceita em nome de arquivo.
String _nomeArquivoCliente(Map<String, dynamic> pedido) {
  final nome = nomeClienteDoPedido(pedido)
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'[. ]+$'), '')
      .trim();
  final entrega = lerDataHora(pedido['dataentrega']);
  return [
    nome.isEmpty ? 'Pedido ${pedido['pedidoid']}' : nome,
    if (entrega != null) formatarDataBr(entrega).replaceAll('/', '-'),
  ].join(' ');
}

Future<void> _abrir(
  BuildContext context,
  int pedidoId, {
  required String titulo,
  required String Function(Map<String, dynamic> pedido) arquivo,
  bool arquivoComData = true,
  required String erro,
  required Future<Uint8List> Function(PdfPageFormat format, Map<String, dynamic> pedido, {String? empresaNome}) build,
}) async {
  final session = context.read<AppSessionController>();
  final empresaNome = session.empresaNome;
  final Map<String, dynamic> pedido;
  final PdfPageFormat formato;
  try {
    pedido = await PedidoComandaPdf.carregar(pedidoId);
    final empresaId = (pedido['empresaid'] as num?)?.toInt() ?? session.empresaId;
    final config = await ConfiguracaoService.lerTexto(empresaId, ConfiguracaoService.pedidoComandaFormato, forcar: true);
    formato = config == ConfiguracaoService.comandaA4 ? PdfPageFormat.a4 : PedidoComandaPdf.bobina80;
  } catch (e) {
    debugPrint('Impressão do pedido: falha ao carregar pedido $pedidoId: $e');
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(erro)));
    return;
  }
  if (!context.mounted) return;
  await showPdfPreviewDialog(
    context,
    titulo: titulo,
    arquivo: arquivo(pedido),
    arquivoComData: arquivoComData,
    build: (format) => build(format, pedido, empresaNome: empresaNome),
    formato: formato,
  );
}
