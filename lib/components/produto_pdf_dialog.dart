import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/relatorios/produto_ingredientes_pdf_report.dart';
import 'package:bakepro/services/relatorios/produto_lista_pdf_report.dart';
import 'package:bakepro/services/relatorios/produto_pdf_report.dart';
import 'package:flutter/material.dart';

/// Acima desta quantidade de produtos, o PDF pede confirmação antes de gerar.
const int _produtoPdfLimiteSemAviso = 10;

/// Pergunta qual PDF gerar (ingredientes, custos, fichas...) e abre a
/// pré-visualização com Imprimir e Salvar. Usado na lista de Produtos (produtos
/// visíveis, com os filtros) e dentro do produto (só ele).
Future<void> abrirPdfProdutos(
  BuildContext context, {
  required List<int> produtoIds,
  required String empresa,
  String filtroNome = '',
  String filtroCategoria = '',
}) async {
  final ids = List<int>.from(produtoIds);
  final umSo = ids.length == 1;

  final tipo = await showDialog<ProdutoPdfTipo>(
    context: context,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      Widget opcao(ProdutoPdfTipo t, IconData icon, String titulo, String descricao) => ListTile(
            leading: Icon(icon, color: cs.primary),
            title: Text(titulo),
            subtitle: Text(descricao),
            onTap: () => Navigator.of(ctx).pop(t),
          );
      return AlertDialog(
        icon: const Icon(Icons.picture_as_pdf_rounded),
        title: Text(umSo ? 'PDF do produto' : 'PDF de ${ids.length} produtos'),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        // Tela baixa: as opções rolam em vez de estourar.
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!umSo)
                opcao(ProdutoPdfTipo.lista, Icons.format_list_bulleted_rounded, 'Lista por categoria',
                    'Código, nome e descrição dos produtos, agrupados por categoria.'),
              opcao(ProdutoPdfTipo.ingredientes, Icons.egg_alt_outlined, 'Ingredientes (sem custos)',
                  'Rendimento do produto e a quantidade de cada ingrediente.'),
              opcao(ProdutoPdfTipo.custos, Icons.price_change_outlined, 'Custos e preços',
                  'Planilha com os custos e preços, uma linha por produto.'),
              opcao(ProdutoPdfTipo.ficha, Icons.description_outlined, 'Ficha do produto',
                  'Custos, preço de venda e as receitas que compõem o produto.'),
              opcao(ProdutoPdfTipo.completa, Icons.list_alt_rounded, 'Ficha completa',
                  'A ficha e, em cada receita, os ingredientes e materiais.'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancelar')),
        ],
      );
    },
  );
  if (tipo == null || !context.mounted) return;

  // Lista por categoria: uma linha por produto, sem aviso de PDF longo.
  if (tipo == ProdutoPdfTipo.lista) {
    await showPdfPreviewDialog(
      context,
      titulo: 'Lista de produtos',
      arquivo: 'produtos_lista',
      build: (format) async => ProdutoListaPdfReport.build(
        format: format,
        empresa: empresa,
        filtroNome: filtroNome,
        filtroCategoria: filtroCategoria,
        produtos: await ProdutoListaPdfReport.carregar(ids),
      ),
    );
    return;
  }

  // Muitos produtos (lista sem filtro): confirmar antes, pois o PDF fica longo.
  // O de custos e preços é uma planilha (uma linha por produto): sem aviso.
  if (ids.length > _produtoPdfLimiteSemAviso && tipo != ProdutoPdfTipo.custos) {
    final completa = tipo == ProdutoPdfTipo.completa;
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.picture_as_pdf_rounded),
        title: Text('Gerar o PDF de ${ids.length} produtos?'),
        content: Text(
          'O relatório vai trazer todos os produtos da lista'
          '${completa ? ', cada um em uma página ou mais' : ''}, '
          'e pode demorar alguns segundos para montar.\n\n'
          'Para um produto só, use o filtro ou abra o produto pelo lápis do card e use o botão PDF no topo da tela.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Gerar PDF')),
        ],
      ),
    );
    if (confirmar != true || !context.mounted) return;
  }

  final (titulo, prefixo) = switch (tipo) {
    ProdutoPdfTipo.custos => (umSo ? 'Custos e preços do produto' : 'Custos e preços dos produtos', 'custos'),
    ProdutoPdfTipo.ingredientes => (umSo ? 'Ingredientes do produto' : 'Ingredientes por produto', 'ingredientes'),
    ProdutoPdfTipo.completa => (umSo ? 'Ficha completa do produto' : 'Ficha completa dos produtos', 'completo'),
    ProdutoPdfTipo.ficha || ProdutoPdfTipo.lista => (umSo ? 'Ficha do produto' : 'Fichas dos produtos', ''),
  };
  await showPdfPreviewDialog(
    context,
    titulo: titulo,
    arquivo: [umSo ? 'produto' : 'produtos', if (prefixo.isNotEmpty) prefixo, if (umSo) '${ids.first}'].join('_'),
    build: (format) async {
      final (produtos, detalhes) = await ProdutoPdfReport.carregar(ids, tipo: tipo);
      if (tipo == ProdutoPdfTipo.ingredientes) {
        return ProdutoIngredientesPdfReport.build(
          format: format,
          empresa: empresa,
          filtroNome: filtroNome,
          filtroCategoria: filtroCategoria,
          produtos: produtos,
          detalhes: detalhes,
        );
      }
      return ProdutoPdfReport.build(
        format: format,
        empresa: empresa,
        tipo: tipo,
        filtroNome: filtroNome,
        filtroCategoria: filtroCategoria,
        produtos: produtos,
        detalhesReceitas: detalhes,
      );
    },
  );
}
