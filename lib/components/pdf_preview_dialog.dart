import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

/// Abre, em tela cheia, a pré-visualização de um relatório PDF com os botões
/// Imprimir e Salvar (no navegador, "compartilhar" baixa o arquivo).
/// [arquivo] é o prefixo do nome do arquivo; a data (AAAAMMDD) é acrescentada,
/// a não ser com [arquivoComData] false (o nome já vem completo).
Future<void> showPdfPreviewDialog(
  BuildContext context, {
  required String titulo,
  required String arquivo,
  bool arquivoComData = true,
  required Future<Uint8List> Function(PdfPageFormat format) build,
  /// Papel fixo do documento (ex.: bobina de 80 mm); null = A4.
  PdfPageFormat? formato,
}) {
  final hoje = DateTime.now();
  final data = '_${hoje.year}${hoje.month.toString().padLeft(2, '0')}${hoje.day.toString().padLeft(2, '0')}';
  final fileName = '$arquivo${arquivoComData ? data : ''}.pdf';
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          title: Text(titulo),
          leading: IconButton(
            icon: const Icon(Icons.close_rounded),
            tooltip: 'Fechar',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        body: PdfPreview(
          build: build,
          pdfFileName: fileName,
          allowPrinting: true,
          // O botão padrão de compartilhar (ícone "share") é substituído por
          // um ícone de download, mais fácil de reconhecer.
          allowSharing: false,
          canChangePageFormat: false,
          initialPageFormat: formato,
          pageFormats: formato == null ? const {'A4': PdfPageFormat.a4} : {'Papel': formato},
          canChangeOrientation: false,
          canDebug: false,
          actions: [
            PdfShareAction(
              filename: fileName,
              icon: const Tooltip(
                message: 'Baixar PDF',
                child: Icon(Icons.download_rounded),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
