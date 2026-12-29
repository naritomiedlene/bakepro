import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/services/relatorios/custo_preco_produto_report.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Relatório "Custo, preço e lucro por produto": tabela no computador, cards no
/// celular, e PDF com os produtos filtrados.
class CustoPrecoProdutoPage extends StatefulWidget {
  const CustoPrecoProdutoPage({super.key});

  @override
  State<CustoPrecoProdutoPage> createState() => _CustoPrecoProdutoPageState();
}

class _CustoPrecoProdutoPageState extends State<CustoPrecoProdutoPage> {
  final _busca = TextEditingController();
  bool _carregando = true;
  String? _erro;
  List<CustoPrecoProduto> _produtos = const [];

  /// null = todas as categorias.
  int? _categoriaId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _carregar());
  }

  @override
  void dispose() {
    _busca.dispose();
    super.dispose();
  }

  Future<void> _carregar() async {
    final session = context.read<AppSessionController>();
    final empresaId = session.empresaId;
    // O cartão só aparece para administradores; aqui cobre o endereço direto.
    if (!session.isAdminEmpresa || empresaId == null) {
      setState(() {
        _carregando = false;
        _erro = empresaId == null ? 'Empresa não identificada. Faça login novamente.' : 'Relatório disponível só para administradores.';
      });
      return;
    }
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      final produtos = await CustoPrecoProdutoReport.carregar(empresaId);
      if (mounted) setState(() => _produtos = produtos);
    } catch (e) {
      debugPrint('CustoPrecoProdutoPage: carregar falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar os produtos.');
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  List<CustoPrecoProduto> get _filtrados {
    final busca = semAcentoMinusculo(_busca.text.trim());
    return [
      for (final p in _produtos)
        if ((_categoriaId == null || p.categoriaId == _categoriaId) && semAcentoMinusculo(p.nome).contains(busca)) p,
    ];
  }

  Map<int, String> get _categorias {
    final nomes = {
      for (final p in _produtos)
        if (p.categoriaId != null) p.categoriaId!: p.categoria,
    };
    return Map.fromEntries(nomes.entries.toList()..sort((a, b) => chaveOrdenacaoAlfabetica(a.value).compareTo(chaveOrdenacaoAlfabetica(b.value))));
  }

  Future<void> _pdf(List<CustoPrecoProduto> produtos) {
    final empresa = context.read<AppSessionController>().empresaLabel;
    final busca = _busca.text.trim();
    final filtro = 'Categoria: ${_categoriaId == null ? 'TODAS' : _categorias[_categoriaId]}'
        '${busca.isEmpty ? '' : '   |   Produto contém: "$busca"'}';
    return showPdfPreviewDialog(
      context,
      titulo: CustoPrecoProdutoReport.titulo,
      arquivo: 'custo_preco_lucro_produtos',
      build: (format) => CustoPrecoProdutoReport.pdf(format: format, empresa: empresa, filtro: filtro, produtos: produtos),
    );
  }

  Widget _filtros(bool largo) {
    final categoria = SearchableSelectField<int?>(
      value: _categoriaId,
      onChanged: (v) => setState(() => _categoriaId = v),
      hint: 'TODAS',
      decoration: const InputDecoration(labelText: 'Categoria do produto', prefixIcon: Icon(Icons.filter_alt_outlined)),
      options: [
        const SearchableOption<int?>(value: null, label: 'TODAS'),
        for (final c in _categorias.entries) SearchableOption<int?>(value: c.key, label: c.value),
      ],
    );
    final nome = TextField(
      controller: _busca,
      onChanged: (_) => setState(() {}),
      decoration: const InputDecoration(labelText: 'Buscar produto', prefixIcon: Icon(Icons.search_rounded)),
    );
    if (!largo) return Column(children: [categoria, const SizedBox(height: AppSpacing.sm), nome]);
    return Row(children: [Expanded(child: categoria), const SizedBox(width: AppSpacing.md), Expanded(child: nome)]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final altura = MediaQuery.sizeOf(context).height;

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: LayoutBuilder(
          builder: (context, c) {
            // Tabela só com espaço para as 8 colunas (celular deitado usa cards).
            final largo = c.maxWidth >= 760 && altura >= 600;
            final produtos = _filtrados;
            final incompletos = produtos.where((p) => p.custoUnitario == null).length;
            final topo = <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: () => context.canPop() ? context.pop() : null,
                    icon: const Icon(Icons.arrow_back_rounded),
                    tooltip: 'Voltar',
                  ),
                  const AjudaBotao('rel_custo_preco_produtos'),
                ],
              ),
              Text(CustoPrecoProdutoReport.titulo, style: AppDestaque.tituloTela(context, theme.textTheme.headlineSmall)),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Produtos ativos. A margem de lucro é a da categoria; o lucro atual compara o preço definido com o custo mais as despesas por unidade.',
                style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
              ),
              const SizedBox(height: AppSpacing.md),
            ];

            if (_carregando || _erro != null) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...topo,
                  Expanded(
                    child: Center(
                      child: _carregando
                          ? const CircularProgressIndicator()
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_erro!, textAlign: TextAlign.center),
                                const SizedBox(height: AppSpacing.sm),
                                OutlinedButton.icon(
                                  onPressed: _carregar,
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: const Text('Tentar novamente'),
                                ),
                              ],
                            ),
                    ),
                  ),
                ],
              );
            }

            topo.addAll([
              _filtros(largo),
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    CountBadge(produtos.length == 1 ? '1 produto' : '${produtos.length} produtos'),
                    FilledButton.icon(
                      onPressed: produtos.isEmpty ? null : () => _pdf(produtos),
                      icon: const Icon(Icons.picture_as_pdf_rounded),
                      label: const Text('Gerar PDF'),
                    ),
                  ],
                ),
              ),
              if (incompletos > 0) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '$incompletos sem custo calculado: falta receita com custo ou a quantidade produzida.',
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
            ]);

            final vazio = Padding(
              padding: AppSpacing.paddingLg,
              child: Center(child: Text('Nenhum produto encontrado.', style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant))),
            );

            if (!largo) {
              return ListView(
                padding: EdgeInsets.zero,
                children: [
                  ...topo,
                  if (produtos.isEmpty) vazio,
                  for (final p in produtos) _ProdutoCard(p),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...topo,
                if (produtos.isEmpty)
                  vazio
                else ...[
                  const _LinhaTabela.cabecalho(),
                  Expanded(
                    child: ListView.builder(
                      padding: EdgeInsets.zero,
                      itemCount: produtos.length,
                      itemBuilder: (context, i) => _LinhaTabela(produtos[i], zebra: i.isOdd),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Rótulo e valor de cada coluna, na ordem do relatório (sem o lucro atual).
List<(String, String)> _valores(CustoPrecoProduto p) => [
      ('Custo de produção', CustoPrecoProdutoReport.moeda(p.custoProducao)),
      ('Qtd produzida', CustoPrecoProdutoReport.qtd(p.qtdProduzida)),
      ('Custo produção / un.', CustoPrecoProdutoReport.moeda(p.custoUnitario)),
      ('Preço venda calculado / un.', CustoPrecoProdutoReport.moeda(p.precoCalculado)),
      ('Margem de lucro', CustoPrecoProdutoReport.pct(p.margemPct)),
      ('Preço venda definido / un.', CustoPrecoProdutoReport.moeda(p.precoDefinido)),
    ];

/// Lucro atual com as cores da Precificação: bordô no prejuízo, âmbar abaixo
/// da margem da categoria.
class _LucroAtual extends StatelessWidget {
  const _LucroAtual(this.produto);
  final CustoPrecoProduto produto;

  @override
  Widget build(BuildContext context) {
    final fundo = produto.prejuizo
        ? AppStatusColors.lucroPrejuizoBackground
        : produto.abaixoDaMargem
            ? AppStatusColors.lucroAtencaoBackground
            : null;
    final texto = Text(
      CustoPrecoProdutoReport.pct(produto.lucroAtualPct),
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: fundo == null ? null : AppStatusColors.onCalculatedValue,
          ),
    );
    if (fundo == null) return texto;
    return Tooltip(
      message: produto.prejuizo ? 'Prejuízo: preço menor que custo + despesas' : 'Abaixo da margem de lucro da categoria',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: fundo, borderRadius: BorderRadius.circular(AppRadius.sm)),
        child: texto,
      ),
    );
  }
}

class _LinhaTabela extends StatelessWidget {
  const _LinhaTabela(CustoPrecoProduto this.produto, {required this.zebra});
  const _LinhaTabela.cabecalho()
      : produto = null,
        zebra = false;

  /// Null = linha do cabeçalho.
  final CustoPrecoProduto? produto;
  final bool zebra;

  static const _titulos = [
    'Custo de produção',
    'Qtd produzida',
    'Custo produção / un.',
    'Preço venda calculado / un.',
    'Margem de lucro',
    'Preço venda definido / un.',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final p = produto;
    final estiloTitulo = theme.textTheme.labelMedium?.copyWith(color: cs.onPrimaryContainer, fontWeight: FontWeight.w700);

    Widget celula(Widget child) => Expanded(
          flex: 10,
          child: Padding(padding: const EdgeInsets.only(left: AppSpacing.sm), child: Align(alignment: Alignment.centerRight, child: child)),
        );
    Widget titulo(String t) => celula(Text(t, textAlign: TextAlign.right, style: estiloTitulo));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 10),
      decoration: BoxDecoration(
        color: p == null
            ? cs.primaryContainer
            : zebra
                ? cs.surfaceContainerHighest.withValues(alpha: 0.45)
                : null,
        borderRadius: p == null ? const BorderRadius.vertical(top: Radius.circular(AppRadius.md)) : null,
      ),
      child: Row(
        children: [
          Expanded(
            flex: 20,
            child: p == null
                ? Text('Produto', style: estiloTitulo)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.nome, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                      if (p.categoria.isNotEmpty)
                        Text(p.categoria, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ],
                  ),
          ),
          if (p == null) ...[
            for (final t in _titulos) titulo(t),
            titulo('Lucro atual'),
          ] else ...[
            for (final (_, v) in _valores(p)) celula(Text(v, textAlign: TextAlign.right, style: theme.textTheme.bodyMedium)),
            celula(_LucroAtual(p)),
          ],
        ],
      ),
    );
  }
}

class _ProdutoCard extends StatelessWidget {
  const _ProdutoCard(this.produto);
  final CustoPrecoProduto produto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    Widget linha(String rotulo, Widget valor) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            children: [
              Expanded(child: Text(rotulo, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
              const SizedBox(width: AppSpacing.sm),
              valor,
            ],
          ),
        );

    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: AppSpacing.paddingMd,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(produto.nome, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            if (produto.categoria.isNotEmpty)
              Text(produto.categoria, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            for (final (r, v) in _valores(produto)) linha(r, Text(v, style: theme.textTheme.bodyMedium)),
            linha('Lucro atual', _LucroAtual(produto)),
          ],
        ),
      ),
    );
  }
}
