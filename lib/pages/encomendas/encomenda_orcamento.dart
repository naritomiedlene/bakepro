import 'dart:typed_data';

import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/encomenda_imagem_service.dart';
import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/relatorios/encomenda_orcamento_pdf.dart';
import 'package:bakepro/services/relatorios/logo_pdf.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:provider/provider.dart';

/// Abre o orçamento da encomenda em PDF, para enviar ou imprimir.
Future<void> abrirOrcamentoEncomenda(BuildContext context, Encomenda e) async {
  final session = context.read<AppSessionController>();
  pw.ImageProvider? logo;
  final fotos = <({int? produtoLinhaId, pw.ImageProvider imagem})>[];
  // Só o logo da empresa da encomenda (o administrador geral vê as outras).
  if (e.empresaId == session.empresaId) {
    await session.logoCarregado.timeout(const Duration(seconds: 8), onTimeout: () {});
    final bytes = session.empresaLogoBytes;
    final url = session.empresaLogoUrl;
    final ImageProvider? origem = bytes != null ? MemoryImage(bytes) : (url != null ? NetworkImage(url) : null);
    if (origem != null) logo = await logoParaPdf(origem);
  }
  try {
    for (final f in await EncomendaImagemService.listar(e.id)) {
      final Uint8List bytes = await EncomendaImagemService.baixar(f.caminho);
      final imagem = await fotoParaPdf(MemoryImage(bytes));
      if (imagem != null) fotos.add((produtoLinhaId: f.produtoLinhaId, imagem: imagem));
    }
  } catch (err) {
    debugPrint('Orçamento: fotos falharam: $err');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('O orçamento saiu sem alguma das fotos.')));
    }
  }
  if (!context.mounted) return;
  final cliente = e.cliente.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  await showPdfPreviewDialog(
    context,
    titulo: 'Orçamento da encomenda nº ${e.id}',
    arquivo: 'Orçamento ${e.id}${cliente.isEmpty ? '' : ' - $cliente'}',
    arquivoComData: false,
    build: (format) => EncomendaOrcamentoPdf.build(format, e, empresaNome: session.empresaNome, logo: logo, fotos: fotos),
  );
}
