import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/relatorios/estoque_folha_contagem_pdf.dart';
import 'package:bakepro/services/relatorios/estoque_lotes_report.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';

/// Folha com o que está na lista ([linhas]) para anotar à mão a quantidade e a validade.
Future<void> mostrarFolhaContagem(
  BuildContext context, {
  required String empresa,
  required bool produtos,
  required List<EstoqueLinha> linhas,
  required String filtro,
}) =>
    showPdfPreviewDialog(
      context,
      titulo: EstoqueFolhaContagemPdf.titulo(produtos: produtos),
      arquivo: produtos ? 'folha_contagem_produtos' : 'folha_contagem_producao',
      build: (format) => EstoqueFolhaContagemPdf.pdf(
        format: format,
        produtos: produtos,
        empresa: empresa,
        filtro: filtro,
        linhas: linhas,
      ),
    );

/// PDF do estoque por lote com o que está na lista ([linhas]). Com lotes em mais de
/// um local, pergunta qual. [filtro] descreve os filtros da lista.
Future<void> gerarPdfEstoque(
  BuildContext context, {
  required int empresaId,
  required String empresa,
  required bool produtos,
  required List<EstoqueLinha> linhas,
  required String filtro,
}) async {
  void avisar(String texto) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texto)));

  final List<EstoqueComLotes> todos;
  try {
    final ids = {for (final e in linhas) e.id};
    todos = [
      for (final e in await EstoqueLotesReport.carregar(empresaId, produtos: produtos))
        if (ids.contains(e.linha.id)) e,
    ];
  } catch (e) {
    debugPrint('Estoque: PDF falhou: $e');
    if (context.mounted) avisar('Não foi possível gerar o PDF.');
    return;
  }
  if (!context.mounted) return;
  if (todos.isEmpty) return avisar('Nenhum lote com saldo no que está na lista.');

  final locais = {
    for (final e in todos)
      for (final l in e.lotes) l.local.id: l.local.rotulo,
  }.entries.toList()
    ..sort((a, b) => semAcentoMinusculo(a.value).compareTo(semAcentoMinusculo(b.value)));
  // 0 = todos os locais.
  int? localId = 0;
  if (locais.length > 1) {
    localId = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('PDF de qual local?'),
        children: [
          for (final (id, rotulo) in [(0, 'Todos os locais'), for (final l in locais) (l.key, l.value)])
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(id == 0 ? Icons.select_all_rounded : Icons.place_outlined),
              title: Text(rotulo),
              onTap: () => Navigator.of(context).pop(id),
            ),
        ],
      ),
    );
    if (localId == null || !context.mounted) return;
  }

  final estoques = localId == 0
      ? todos
      : [
          for (final e in todos)
            if ([for (final l in e.lotes) if (l.local.id == localId) l] case final lotes when lotes.isNotEmpty)
              EstoqueComLotes(e.linha, lotes, umLocal: true),
        ];
  final local = localId == 0 ? 'Todos' : locais.firstWhere((l) => l.key == localId).value;
  await showPdfPreviewDialog(
    context,
    titulo: EstoqueLotesReport.titulo(produtos: produtos),
    arquivo: produtos ? 'estoque_produtos_por_lote' : 'estoque_producao_por_lote',
    build: (format) => EstoqueLotesReport.pdf(
      format: format,
      produtos: produtos,
      empresa: empresa,
      filtro: '$filtro   |   Local: $local',
      estoques: estoques,
    ),
  );
}
