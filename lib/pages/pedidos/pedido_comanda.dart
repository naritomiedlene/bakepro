import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/relatorios/pedido_comanda_pdf.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:provider/provider.dart';

/// Abre a comanda de embalagem do pedido [pedidoId] (pré-visualização com
/// Imprimir e Baixar). Lê o pedido do banco: o que não foi salvo não sai.
/// O papel (bobina 80 mm ou A4) vem das Configurações da empresa.
Future<void> abrirComandaPedido(BuildContext context, int pedidoId) async {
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
    debugPrint('Comanda: falha ao carregar pedido $pedidoId: $e');
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível gerar a comanda.')));
    return;
  }
  if (!context.mounted) return;
  await showPdfPreviewDialog(
    context,
    titulo: 'Comanda do pedido nº $pedidoId',
    arquivo: 'comanda_pedido_$pedidoId',
    build: (format) => PedidoComandaPdf.build(format, pedido, empresaNome: empresaNome),
    formato: formato,
  );
}
