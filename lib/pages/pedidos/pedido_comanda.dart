import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/logo_pdf.dart';
import 'package:bakepro/services/relatorios/pedido_cliente_pdf.dart';
import 'package:bakepro/services/relatorios/pedido_comanda_pdf.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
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
      chaveFormato: ConfiguracaoService.pedidoComandaFormato,
      build: (format, pedido, empresa, _) => PedidoComandaPdf.build(format, pedido, empresaNome: empresa),
    );

/// Abre o pedido [pedidoId] para imprimir e entregar ao cliente (logo, preços,
/// sem taxas nem imposto). O papel tem opção própria nas Configurações. O
/// arquivo baixado leva o nome do cliente e a data de entrega prevista.
Future<void> abrirImpressaoPedido(BuildContext context, int pedidoId) => _abrir(
      context,
      pedidoId,
      titulo: 'Pedido nº $pedidoId',
      arquivo: _nomeArquivoCliente,
      arquivoComData: false,
      erro: 'Não foi possível gerar a impressão do pedido.',
      chaveFormato: ConfiguracaoService.pedidoImpressaoFormato,
      comLogo: true,
      build: (format, pedido, empresa, logo) => PedidoClientePdf.build(format, pedido, empresaNome: empresa, logo: logo),
    );

/// "Pedido - Nome do cliente dd-mm-aaaa" (sem a data, se o pedido não tiver entrega
/// prevista). Tira os caracteres que o Windows não aceita em nome de arquivo.
String _nomeArquivoCliente(Map<String, dynamic> pedido) {
  final nome = nomeClienteDoPedido(pedido)
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'[. ]+$'), '')
      .trim();
  final entrega = lerDataHora(pedido['dataentrega']);
  return [
    'Pedido - ${nome.isEmpty ? pedido['pedidoid'] : nome}',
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
  required String chaveFormato,
  bool comLogo = false,
  required Future<Uint8List> Function(PdfPageFormat format, Map<String, dynamic> pedido, String? empresa, pw.ImageProvider? logo) build,
}) async {
  final session = context.read<AppSessionController>();
  final empresaNome = session.empresaNome;
  final Map<String, dynamic> pedido;
  final PdfPageFormat formato;
  pw.ImageProvider? logo;
  try {
    pedido = await PedidoComandaPdf.carregar(pedidoId);
    final empresaId = (pedido['empresaid'] as num?)?.toInt() ?? session.empresaId;
    final config = await ConfiguracaoService.lerTexto(empresaId, chaveFormato, forcar: true);
    formato = config == ConfiguracaoService.papelA4 ? PdfPageFormat.a4 : PedidoComandaPdf.bobina80;
    // Só o logo da empresa do pedido (o administrador geral vê as outras).
    if (comLogo && empresaId == session.empresaId) {
      // Logo depois do login ele ainda pode estar baixando.
      await session.logoCarregado.timeout(const Duration(seconds: 8), onTimeout: () {});
      final bytes = session.empresaLogoBytes;
      final url = session.empresaLogoUrl;
      final ImageProvider? origem = bytes != null ? MemoryImage(bytes) : (url != null ? NetworkImage(url) : null);
      if (origem != null) logo = await logoParaPdf(origem, pretoEBranco: formato != PdfPageFormat.a4);
    }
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
    build: (format) => build(format, pedido, empresaNome, logo),
    formato: formato,
  );
}
