import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/catalogo_imagens_sheet.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_form_sheet.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/info_pill.dart';
import 'package:bakepro/components/produto_pdf_dialog.dart';
import 'package:bakepro/services/catalogo_imagem_service.dart';
import 'package:bakepro/services/produto_revenda_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Editor em cascata do Produto:
/// Produto -> ProdutoReceita -> Receita -> (Ingredientes + Materiais)
/// Produto de revenda: no lugar das receitas, o item comprado.
class ProdutoCascadePage extends StatefulWidget {
  const ProdutoCascadePage({super.key, required this.produtoId});

  final int? produtoId;

  @override
  State<ProdutoCascadePage> createState() => _ProdutoCascadePageState();
}

class _ProdutoCascadePageState extends State<ProdutoCascadePage> with RegistroDestaqueMixin {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _produto;
  List<Map<String, dynamic>> _produtoReceitas = const [];

  /// Revenda: o item comprado, no formato de produtoreceita ([ProdutoRevenda]).
  List<Map<String, dynamic>> _itemRevenda = const [];

  double _calcCustoProducao(List<Map<String, dynamic>> prs) {
    var total = 0.0;
    for (final pr in prs) {
      final receita = pr['receita'] as Map?;
      final qtdUsada = parsePtBrNumber(pr['quantidadereceita']) ?? 0.0;
      final custoReceita = parsePtBrNumber(receita?['custoreceita']) ?? 0.0;
      final qtdReceitaTotal = parsePtBrNumber(receita?['qtdreceita']);
      if (qtdUsada <= 0) continue;
      if (qtdReceitaTotal == null || qtdReceitaTotal <= 0) continue;
      total += (custoReceita / qtdReceitaTotal) * qtdUsada;
    }
    return total;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// [silent]: recarga "no lugar" (sem o indicador de carregamento, que fazia
  /// a tela piscar e voltar ao topo) — usada depois de incluir/editar/excluir.
  Future<void> _load({bool silent = false}) async {
    final produtoId = widget.produtoId;
    if (produtoId == null) {
      setState(() {
        _loading = false;
        _error = 'Produto inválido (sem id).';
      });
      return;
    }

    final showSpinner = !silent || _produto == null || _error != null;
    setState(() {
      if (showSpinner) _loading = true;
      _error = null;
    });

    try {
      final produto = await SupabaseService.selectSingle(
        'produto',
        select: '*, categoria:categoriaid(nome)',
        filters: {'produtoid': produtoId},
      );
      final prs = await SupabaseService.select(
        'produtoreceita',
        select: 'produtoreceitaid,produtoid,receitaid,quantidadereceita, receita:receitaid(nome, custoreceita, qtdreceita, unidade:unidadeid(unidade))',
        filters: {'produtoid': produtoId},
        orderBy: 'produtoreceitaid',
        ascending: true,
        limit: 500,
      );

      prs.sort((a, b) {
        final ar = a['receita'];
        final br = b['receita'];
        final an = (ar is Map ? (ar['nome']?.toString() ?? '') : '').toLowerCase();
        final bn = (br is Map ? (br['nome']?.toString() ?? '') : '').toLowerCase();
        return an.compareTo(bn);
      });

      final itemRevenda = ProdutoRevenda.ehRevenda(produto)
          ? await ProdutoRevenda.comoReceitas([produtoId])
          : const <Map<String, dynamic>>[];

      if (!mounted) return;
      setState(() {
        _produto = produto;
        _produtoReceitas = prs;
        _itemRevenda = itemRevenda;
      });
    } catch (e) {
      debugPrint('Load Produto cascade failed: $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar o produto.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editProduto() async {
    final def = Cadastros.byKey('produto');
    final row = _produto;
    if (def == null || row == null) return;

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(definition: def, initialRow: row),
    );
    if (ok == true) await _load(silent: true);
  }

  Future<void> _addProdutoReceita() async {
    final def = Cadastros.byKey('produtoreceita');
    final produtoId = widget.produtoId;
    if (def == null || produtoId == null) return;

    final ok = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: def,
        forcedValues: {'produtoid': produtoId},
        hiddenColumns: const {'produtoid'},
        readOnlyColumns: const {'produtoid'},
      ),
    );
    if (ok == null || ok == false) return;
    // Receita recém-adicionada fica em destaque (como na edição) e a tela rola
    // até ela, já que a lista é ordenada pelo nome da receita.
    if (ok is Map && ok['produtoreceitaid'] != null) marcarRegistroEditado(ok['produtoreceitaid']);
    await _load(silent: true);
    mostrarRegistroEditado();
  }

  Future<void> _editProdutoReceita(Map<String, dynamic> prRow) async {
    final def = Cadastros.byKey('produtoreceita');
    final produtoId = widget.produtoId;
    if (def == null || produtoId == null) return;
    // Ao voltar (salvando ou cancelando), a receita fica em destaque.
    marcarRegistroEditado(prRow['produtoreceitaid']);

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: def,
        initialRow: prRow,
        forcedValues: {'produtoid': produtoId},
        hiddenColumns: const {'produtoid'},
        readOnlyColumns: const {'produtoid'},
      ),
    );
    if (ok == true) await _load(silent: true);
    mostrarRegistroEditado();
  }

  Future<void> _deleteProdutoReceita(Map<String, dynamic> prRow) async {
    final cs = Theme.of(context).colorScheme;
    final id = prRow['produtoreceitaid'];
    if (id is! num) return;

    final receita = prRow['receita'] as Map?;
    final receitaName = (receita?['nome'] ?? prRow['receitaid'] ?? 'Receita').toString();

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir receita do produto?',
        recordIdentifier: receitaName,
        message: 'Você está prestes a remover esta receita deste produto.\n\nEsta ação não poderá ser desfeita.',
        confirmLabel: 'Excluir',
        confirmColor: cs.error,
      ),
    );
    if (ok != true) return;

    try {
      await SupabaseService.delete('produtoreceita', filters: {'produtoreceitaid': id});
      if (!mounted) return;
      await _load(silent: true);
    } catch (e) {
      debugPrint('Delete produtoreceita failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível excluir.')));
    }
  }

  /// Imagens do catálogo deste produto.
  Future<void> _abrirImagens() async {
    final produto = _produto;
    final produtoId = widget.produtoId;
    if (produto == null || produtoId == null) return;
    final empresaRaw = produto['empresaid'];
    final empresaId = empresaRaw is num ? empresaRaw.toInt() : context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    await showCatalogoImagensSheet(
      context,
      service: CatalogoImagemService.produto,
      donoId: produtoId,
      empresaId: empresaId,
      nomeDono: (produto['nome'] ?? 'Produto').toString().trim(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final revenda = ProdutoRevenda.ehRevenda(_produto);
    final custoProducao = _calcCustoProducao(revenda ? _itemRevenda : _produtoReceitas);
    // Tela estreita (celular): botões do topo só com ícone, para o título caber.
    final estreito = MediaQuery.sizeOf(context).width < 600;

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Builder(builder: (context) {
              final titulo = [
                IconButton(
                  onPressed: () => context.pop(),
                  icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface),
                  tooltip: 'Voltar',
                ),
                const SizedBox(width: AppSpacing.sm),
                // Mesmo padrão da tela do kit: título fixo (fora da rolagem) com o nome
                // do produto, para ele continuar visível quando o card sai da tela.
                Expanded(child: Text(_tituloComNome('Produto', _produto), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.titleLarge)?.copyWith(fontWeight: FontWeight.w800))),
              ];
              final acoes = [
                // Imagens do catálogo do produto (ver, adicionar e excluir), como no kit.
                _AcaoTopo(
                  estreito: estreito,
                  icon: Icons.photo_library_outlined,
                  label: 'Imagens',
                  onPressed: _loading || _produto == null || widget.produtoId == null ? null : _abrirImagens,
                ),
                // PDF só deste produto (Ficha do produto ou Ficha completa).
                _AcaoTopo(
                  estreito: estreito,
                  icon: Icons.picture_as_pdf_rounded,
                  label: 'PDF',
                  onPressed: _loading || _produto == null || widget.produtoId == null
                      ? null
                      : () => abrirPdfProdutos(
                            context,
                            produtoIds: [widget.produtoId!],
                            empresa: context.read<AppSessionController>().empresaLabel,
                          ),
                ),
                _AcaoTopo(
                  estreito: estreito,
                  icon: Icons.refresh_rounded,
                  label: 'Atualizar',
                  onPressed: _loading ? null : _load,
                ),
              ];
              final botoes = [
                for (var i = 0; i < acoes.length; i++) ...[if (i > 0) const SizedBox(width: AppSpacing.sm), acoes[i]],
                const SizedBox(width: AppSpacing.xs),
                const AjudaBotao('produto'),
              ];
              // Celular: os ícones descem para uma linha abaixo do título (na mesma
              // linha o nome do produto ficava quase todo cortado), como no kit.
              if (estreito) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Row(children: titulo),
                    const SizedBox(height: AppSpacing.xs),
                    Row(mainAxisSize: MainAxisSize.min, children: botoes),
                  ],
                );
              }
              return Row(children: [...titulo, const SizedBox(width: AppSpacing.sm), ...botoes]);
            }),
            const SizedBox(height: AppSpacing.sm),
            const SizedBox(height: AppSpacing.lg),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? _ErrorPanel(message: _error!, onRetry: _load)
                  : ListView(
                      // Monta todos os cards (poucos por produto): o card em
                      // destaque precisa existir para a tela rolar até ele.
                      scrollCacheExtent: const ScrollCacheExtent.pixels(100000),
                      children: [
                        _ProdutoHeaderCard(
                          produto: _produto ?? const {},
                           custoProducao: custoProducao,
                          onEdit: _editProduto,
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        if (revenda)
                          _ItemRevendaCard(item: _itemRevenda.firstOrNull?['receita'] as Map?)
                        else ...[
                          _SectionHeader(
                            title: 'Produto Receitas',
                            subtitle: 'Componentes e sub-receitas do produto',
                            primaryActionLabel: 'Adicionar',
                            primaryActionIcon: Icons.add_rounded,
                            onPrimaryAction: _addProdutoReceita,
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          if (_produtoReceitas.isEmpty)
                            _EmptyInlineCard(message: 'Nenhum Produto Receita cadastrado para este produto.')
                          else
                            for (var i = 0; i < _produtoReceitas.length; i++)
                              Padding(
                                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                                child: ProdutoReceitaCard(
                                  key: chaveDoRegistro(_produtoReceitas[i]['produtoreceitaid']),
                                  prRow: _produtoReceitas[i],
                                  posicao: i + 1,
                                  total: _produtoReceitas.length,
                                  destaque: registroEmDestaque(_produtoReceitas[i]['produtoreceitaid']),
                                  onEdit: () => _editProdutoReceita(_produtoReceitas[i]),
                                  onDelete: () => _deleteProdutoReceita(_produtoReceitas[i]),
                                ),
                              ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Produto de revenda: o item comprado que ele vende e o custo dele.
class _ItemRevendaCard extends StatelessWidget {
  const _ItemRevendaCard({required this.item});

  /// Nome, custo e unidade do item, no formato de [ProdutoRevenda.comoReceitas].
  final Map? item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final custo = parsePtBrNumber(item?['custoreceita']) ?? 0;
    final unidade = ((item?['unidade'] as Map?)?['unidade'] ?? '').toString().trim();
    return DecoratedBox(
      decoration: registroCardDecoration(context, destaque: false),
      child: Padding(
        padding: AppSpacing.paddingMd,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Item comprado', style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Text(
              (item?['nome'] ?? 'Item não encontrado').toString(),
              style: AppDestaque.nomeRegistro(context, theme.textTheme.titleMedium),
            ),
            const SizedBox(height: AppSpacing.sm),
            InfoPill(
              icon: Icons.request_quote_rounded,
              label: unidade.isEmpty ? 'Custo por unidade' : 'Custo por $unidade',
              value: formatPtBrCurrency(custo),
              total: true,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              custo > 0
                  ? 'Produto de revenda: não tem receita. O custo acompanha o custo do item.'
                  : 'Este item ainda não tem custo. Abra o item em Cadastros > Item e informe a embalagem de compra dele.',
              style: theme.textTheme.bodySmall?.copyWith(color: custo > 0 ? cs.onSurfaceVariant : cs.error),
            ),
          ],
        ),
      ),
    );
  }
}

/// Botão do topo da tela: com rótulo em tela larga; só o ícone (com dica) no celular.
class _AcaoTopo extends StatelessWidget {
  const _AcaoTopo({required this.estreito, required this.icon, required this.label, required this.onPressed});

  final bool estreito;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (estreito) {
      return IconButton.outlined(
        onPressed: onPressed,
        tooltip: label,
        icon: Icon(icon, color: cs.primary),
      );
    }
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, color: cs.primary),
      label: Text(label, style: TextStyle(color: cs.primary)),
    );
  }
}

class ProdutoReceitaCard extends StatefulWidget {
  const ProdutoReceitaCard({
    super.key,
    required this.prRow,
    required this.onDelete,
    this.onEdit,
    this.posicao,
    this.total,
    this.destaque = false,
  });

  final Map<String, dynamic> prRow;

  /// Posição na lista de receitas do produto ("1 de 3"); null = não mostrar.
  final int? posicao;
  final int? total;

  /// Receita que acabou de ser editada: borda laranja até a próxima ação.
  final bool destaque;
  final VoidCallback? onEdit;
  final VoidCallback onDelete;

  @override
  State<ProdutoReceitaCard> createState() => _ProdutoReceitaCardState();
}

class _ProdutoReceitaCardState extends State<ProdutoReceitaCard> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final receita = widget.prRow['receita'] as Map?;
    final receitaName = (receita?['nome'] ?? widget.prRow['receitaid'] ?? 'Receita').toString();

    final unidade = (receita?['unidade'] as Map?)?['unidade']?.toString();

    final custoReceita = parsePtBrNumber(receita?['custoreceita']);
    final qtdTotalReceita = parsePtBrNumber(receita?['qtdreceita']);

    final qtd = parsePtBrNumber(widget.prRow['quantidadereceita']);
    final qtdText = qtd == null ? (widget.prRow['quantidadereceita']?.toString() ?? '-') : formatPtBrMoney(qtd, decimalDigits: 4);

    final unidadeText = (unidade == null || unidade.trim().isEmpty) ? null : unidade.trim();
    String comUnidade(String v) => unidadeText == null ? v : '$v ($unidadeText)';

    // Custo total da receita no produto (rateio pela quantidade total da receita)
    // Fórmula: produtoreceita.quantidadereceita * receita.custoreceita / receita.qtdreceita
    final custoNoProduto = (qtd != null && custoReceita != null && qtdTotalReceita != null && qtdTotalReceita != 0)
        ? (qtd * custoReceita) / qtdTotalReceita
        : null;
    final qtdTotalText = qtdTotalReceita == null
        ? null
        : (qtdTotalReceita % 1 == 0 ? qtdTotalReceita.toStringAsFixed(0) : formatPtBrMoney(qtdTotalReceita, decimalDigits: 4));

    // Duas linhas fixas, iguais em todas as receitas: primeiro os dados da
    // receita (qtd total → custo total), depois os do produto (qtd no
    // produto → custo no produto). Cada linha quebra sozinha se não couber.
    final pillsReceita = <Widget>[
      if (qtdTotalText != null) InfoPill(icon: Icons.inventory_rounded, label: 'Qtd total da receita', value: comUnidade(qtdTotalText)),
      if (custoReceita != null)
        InfoPill(icon: Icons.receipt_long_rounded, label: 'Custo total da receita', value: formatPtBrCurrency(custoReceita), calculated: true),
    ];
    final pillsProduto = <Widget>[
      InfoPill(icon: Icons.scale_rounded, label: 'Qtd no produto', value: comUnidade(qtdText)),
      if (custoNoProduto != null)
        InfoPill(
          icon: Icons.request_quote_rounded,
          label: 'Custo no produto',
          value: formatPtBrCurrency(custoNoProduto),
          // Total: qtd no produto × custo da receita ÷ qtd total da receita.
          total: true,
        ),
    ];

    final acoes = <Widget>[
      AppActionIconButton.edit(onPressed: widget.onEdit),
      const SizedBox(width: 6),
      AppActionIconButton.delete(onPressed: widget.onDelete),
    ];
    final posicao = widget.posicao;
    final total = widget.total;

    final acoesWidget = posicao != null && total != null
        ? AcoesComPosicao(acoes: acoes, posicao: posicao, total: total)
        : Row(mainAxisSize: MainAxisSize.min, children: acoes);
    final nome = Text(
      receitaName,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppDestaque.nomeRegistro(context, Theme.of(context).textTheme.titleMedium),
    );
    // Tela larga: as quatro etiquetas numa linha só (card mais baixo); nas
    // demais, uma linha para a receita e outra para o produto.
    Widget etiquetas({required bool umaLinha}) => umaLinha
        ? Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.xs, children: [...pillsReceita, ...pillsProduto])
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pillsReceita.isNotEmpty) Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.xs, children: pillsReceita),
              if (pillsReceita.isNotEmpty) const SizedBox(height: AppSpacing.xs),
              Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.xs, children: pillsProduto),
            ],
          );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      decoration: registroCardDecoration(context, destaque: widget.destaque),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm + AppSpacing.xs),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Tela estreita (celular): nome e botões em cima e os cards embaixo,
              // na largura toda do card (ao lado do ícone e dos botões eles estouravam).
              if (constraints.maxWidth < 600) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: Padding(padding: const EdgeInsets.only(top: 6), child: nome)),
                        const SizedBox(width: AppSpacing.sm),
                        acoesWidget,
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    etiquetas(umaLinha: false),
                  ],
                );
              }
              return Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                      border: Border.all(color: cs.primary.withValues(alpha: 0.18)),
                    ),
                    child: Padding(
                      padding: AppSpacing.paddingSm,
                      child: Icon(Icons.receipt_long_rounded, color: cs.primary),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        nome,
                        const SizedBox(height: AppSpacing.xs),
                        etiquetas(umaLinha: constraints.maxWidth >= 900),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  acoesWidget,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class ReceitaCascadePanel extends StatefulWidget {
  const ReceitaCascadePanel({super.key, required this.receitaId});

  final int receitaId;

  @override
  State<ReceitaCascadePanel> createState() => _ReceitaCascadePanelState();
}

class _ReceitaCascadePanelState extends State<ReceitaCascadePanel> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _ingredientes = const [];
  List<Map<String, dynamic>> _materiais = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final ing = await SupabaseService.select(
        'ingrediente',
        select: 'ingredienteid,receitaid,itemid,quantidadegrama,custoingrediente, item:itemid(nome, unidade:unidadeid(unidade))',
        filters: {'receitaid': widget.receitaId},
        orderBy: 'ingredienteid',
        ascending: true,
        limit: 500,
      );
      final mat = await SupabaseService.select(
        'material',
        select: 'materialid,receitaid,itemid,quantidade, item:itemid(nome, unidade:unidadeid(unidade))',
        filters: {'receitaid': widget.receitaId},
        orderBy: 'materialid',
        ascending: true,
        limit: 500,
      );

      ing.sort((a, b) {
        final ai = a['item'];
        final bi = b['item'];
        final an = (ai is Map ? (ai['nome']?.toString() ?? '') : '').toLowerCase();
        final bn = (bi is Map ? (bi['nome']?.toString() ?? '') : '').toLowerCase();
        return an.compareTo(bn);
      });
      mat.sort((a, b) {
        final ai = a['item'];
        final bi = b['item'];
        final an = (ai is Map ? (ai['nome']?.toString() ?? '') : '').toLowerCase();
        final bn = (bi is Map ? (bi['nome']?.toString() ?? '') : '').toLowerCase();
        return an.compareTo(bn);
      });

      if (!mounted) return;
      setState(() {
        _ingredientes = ing;
        _materiais = mat;
      });
    } catch (e) {
      debugPrint('Load receita cascade failed (receitaid=${widget.receitaId}): $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar ingredientes/materiais.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addIngrediente() async {
    final def = Cadastros.byKey('ingrediente');
    if (def == null) return;
    final res = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: def,
        forcedValues: {'receitaid': widget.receitaId},
        hiddenColumns: const {'receitaid'},
        readOnlyColumns: const {'receitaid'},
      ),
    );
    if (res != null) await _load();
  }

  Future<void> _editIngrediente(Map<String, dynamic> row) async {
    final def = Cadastros.byKey('ingrediente');
    if (def == null) return;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: def,
        initialRow: row,
        forcedValues: {'receitaid': widget.receitaId},
        hiddenColumns: const {'receitaid'},
        readOnlyColumns: const {'receitaid'},
      ),
    );
    if (ok == true) await _load();
  }

  Future<void> _deleteIngrediente(Map<String, dynamic> row) async {
    final cs = Theme.of(context).colorScheme;
    final id = row['ingredienteid'];
    if (id is! num) return;

    final itemNome = ((row['item'] as Map?)?['nome'] ?? '').toString().trim();
    final identifier = itemNome.isNotEmpty ? itemNome : '#${id.toInt()}';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir ingrediente?',
        recordIdentifier: identifier,
        message: 'Esta ação não poderá ser desfeita.',
        confirmLabel: 'Excluir',
        confirmColor: cs.error,
      ),
    );
    if (ok != true) return;

    try {
      await SupabaseService.delete('ingrediente', filters: {'ingredienteid': id});
      if (!mounted) return;
      await _load();
    } catch (e) {
      debugPrint('Delete ingrediente failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível excluir.')));
    }
  }

  Future<void> _addMaterial() async {
    final def = Cadastros.byKey('material');
    if (def == null) return;
    final res = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: def,
        forcedValues: {'receitaid': widget.receitaId},
        hiddenColumns: const {'receitaid'},
        readOnlyColumns: const {'receitaid'},
      ),
    );
    if (res != null) await _load();
  }

  Future<void> _editMaterial(Map<String, dynamic> row) async {
    final def = Cadastros.byKey('material');
    if (def == null) return;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(
        definition: def,
        initialRow: row,
        forcedValues: {'receitaid': widget.receitaId},
        hiddenColumns: const {'receitaid'},
        readOnlyColumns: const {'receitaid'},
      ),
    );
    if (ok == true) await _load();
  }

  Future<void> _deleteMaterial(Map<String, dynamic> row) async {
    final cs = Theme.of(context).colorScheme;
    final id = row['materialid'];
    if (id is! num) return;

    final itemNome = ((row['item'] as Map?)?['nome'] ?? '').toString().trim();
    final identifier = itemNome.isNotEmpty ? itemNome : '#${id.toInt()}';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir material?',
        recordIdentifier: identifier,
        message: 'Esta ação não poderá ser desfeita.',
        confirmLabel: 'Excluir',
        confirmColor: cs.error,
      ),
    );
    if (ok != true) return;

    try {
      await SupabaseService.delete('material', filters: {'materialid': id});
      if (!mounted) return;
      await _load();
    } catch (e) {
      debugPrint('Delete material failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível excluir.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    if (_loading) return const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()));
    if (_error != null) {
      return _InlineError(message: _error!, onRetry: _load);
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: AppCardBorder.registro(cs),
      ),
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Receita', style: Theme.of(context).textTheme.titleMedium)),
                IconButton(onPressed: _load, icon: Icon(Icons.refresh_rounded, color: cs.primary)),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            _SubsectionHeader(title: 'Ingredientes', onAdd: null),
            const SizedBox(height: AppSpacing.sm),
            if (_ingredientes.isEmpty)
              _EmptyInlineCard(message: 'Nenhum ingrediente.')
            else
              ..._ingredientes.map((r) => Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: _MiniRowCard(
                      title: ((r['item'] as Map?)?['nome'] ?? r['itemid'] ?? 'Item').toString(),
                      subtitle: () {
                        final qty = r['quantidadegrama'];
                        final custo = r['custoingrediente'];
                        final unidade = (((r['item'] as Map?)?['unidade']) as Map?)?['unidade']?.toString().trim();
                        final rotulo = (unidade == null || unidade.isEmpty) ? 'Qtd' : 'Qtd ($unidade)';
                        final qtyText = qty == null ? '$rotulo: —' : '$rotulo: $qty';
                        final custoNum = parsePtBrNumber(custo);
                        final custoText = custoNum == null ? 'Custo na receita (R\$): —' : 'Custo na receita (R\$): ${formatPtBrMoney(custoNum)}';
                        return '$qtyText • $custoText';
                      }(),
                      onEdit: null,
                      onDelete: null,
                    ),
                  )),
            const SizedBox(height: AppSpacing.md),
            _SubsectionHeader(title: 'Materiais/Embalagens', onAdd: null),
            const SizedBox(height: AppSpacing.sm),
            if (_materiais.isEmpty)
              _EmptyInlineCard(message: 'Nenhum material.')
            else
              ..._materiais.map((r) => Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                    child: _MiniRowCard(
                      title: ((r['item'] as Map?)?['nome'] ?? r['itemid'] ?? 'Item').toString(),
                      subtitle: () {
                        final unidade = (((r['item'] as Map?)?['unidade']) as Map?)?['unidade']?.toString().trim();
                        final rotulo = (unidade == null || unidade.isEmpty) ? 'Qtd' : 'Qtd ($unidade)';
                        return r['quantidade'] == null ? '$rotulo: —' : '$rotulo: ${r['quantidade']}';
                      }(),
                      onEdit: null,
                      onDelete: null,
                    ),
                  )),
          ],
        ),
      ),
    );
  }
}

class _ProdutoHeaderCard extends StatelessWidget {
  const _ProdutoHeaderCard({required this.produto, required this.custoProducao, required this.onEdit});

  final Map<String, dynamic> produto;
  final double custoProducao;
  final VoidCallback onEdit;

  String? _formatPtBrCompactNumber(Object? value) {
    if (value == null) return null;
    final n = value is num ? value : num.tryParse(value.toString().trim());
    if (n == null) return value.toString();
    final decimals = n % 1 == 0 ? 0 : 2;
    return n.toStringAsFixed(decimals).replaceAll('.', ',');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final nome = (produto['nome'] ?? 'Produto').toString();
    final codigo = (produto['codigo'] ?? '').toString();
    final descricao = (produto['descricao'] ?? '').toString().trim();

    final categoriaNome = ((produto['categoria'] as Map?)?['nome'] ?? '').toString().trim();
    final custoTotalReceitasRaw =
        produto['custototalreceita'] ?? produto['custototalreceitas'] ?? produto['custototaldasreceitas'];
    final custoTotalReceitasNum = parsePtBrNumber(custoTotalReceitasRaw);
    final revenda = ProdutoRevenda.ehRevenda(produto);
    final qtdProduzidaText = revenda ? null : _formatPtBrCompactNumber(produto['qtdproduzida']);
    final estreito = MediaQuery.sizeOf(context).width < 600;
    final editar = FilledButton.icon(
      onPressed: onEdit,
      icon: Icon(Icons.edit_rounded, color: cs.onPrimary),
      label: Text('Editar dados', style: TextStyle(color: cs.onPrimary)),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: AppCardBorder.registro(cs),
      ),
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Celular: o botão desce para baixo do nome (ao lado, ele
            // espremia o nome em várias linhas).
            if (estreito) ...[
              Text(nome, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.sm),
              editar,
            ] else
              Row(
                children: [
                  Expanded(child: Text(nome, style: Theme.of(context).textTheme.titleLarge)),
                  const SizedBox(width: AppSpacing.sm),
                  editar,
                ],
              ),
            // Descrição completa (mantém as quebras de linha digitadas).
            if (descricao.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                descricao,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.25),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: 6,
              children: [
                if (codigo.trim().isNotEmpty) InfoPill(icon: Icons.tag_rounded, label: 'Código', value: codigo.trim()),
                if (categoriaNome.isNotEmpty)
                  InfoPill(
                    icon: Icons.category_rounded,
                    label: 'Categoria',
                    value: categoriaNome,
                    backgroundColor: AppStatusColors.categoriaBackground,
                    foregroundColor: AppStatusColors.onCategoria,
                  ),
                if (revenda) const InfoPill(icon: Icons.storefront_rounded, label: 'Tipo', value: 'Revenda'),
                InfoPill(icon: Icons.request_quote_rounded, label: revenda ? 'Custo do item' : 'Custo de produção', value: formatPtBrCurrency(custoProducao), total: true),
                if (qtdProduzidaText != null && qtdProduzidaText.trim().isNotEmpty)
                  InfoPill(icon: Icons.inventory_rounded, label: 'Qtd produzida', value: qtdProduzidaText),
                if (custoTotalReceitasNum != null && !revenda)
                  InfoPill(icon: Icons.receipt_long_rounded, label: 'Custo total das receitas', value: formatPtBrCurrency(custoTotalReceitasNum), total: true),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.subtitle,
    required this.primaryActionLabel,
    required this.primaryActionIcon,
    required this.onPrimaryAction,
  });

  final String title;
  final String subtitle;
  final String primaryActionLabel;
  final IconData primaryActionIcon;
  final VoidCallback onPrimaryAction;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final titulo = Text(title, style: Theme.of(context).textTheme.titleLarge);
    final subtitulo = Text(subtitle, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35));
    final botao = FilledButton.icon(
      onPressed: onPrimaryAction,
      icon: Icon(primaryActionIcon, color: cs.onPrimary),
      label: Text(primaryActionLabel, style: TextStyle(color: cs.onPrimary)),
    );
    // Celular: título e botão na 1ª linha; o subtítulo ocupa a largura toda embaixo.
    if (MediaQuery.sizeOf(context).width < 600) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: titulo),
              const SizedBox(width: AppSpacing.sm),
              botao,
            ],
          ),
          const SizedBox(height: 4),
          subtitulo,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [titulo, const SizedBox(height: 4), subtitulo],
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        botao,
      ],
    );
  }
}

class _SubsectionHeader extends StatelessWidget {
  const _SubsectionHeader({required this.title, required this.onAdd});
  final String title;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
        if (onAdd != null)
          OutlinedButton.icon(
            onPressed: onAdd,
            icon: Icon(Icons.add_rounded, color: cs.primary),
            label: Text('Adicionar', style: TextStyle(color: cs.primary)),
          ),
      ],
    );
  }
}

class _MiniRowCard extends StatelessWidget {
  const _MiniRowCard({required this.title, required this.subtitle, required this.onEdit, required this.onDelete});

  final String title;
  final String subtitle;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: AppCardBorder.registro(cs),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(subtitle, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            if (onEdit != null) AppActionIconButton.edit(onPressed: onEdit),
            if (onEdit != null && onDelete != null) const SizedBox(width: 6),
            if (onDelete != null) AppActionIconButton.delete(onPressed: onDelete),
          ],
        ),
      ),
    );
  }
}

class _EmptyInlineCard extends StatelessWidget {
  const _EmptyInlineCard({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
      ),
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
      ),
    );
  }
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: cs.outline.withValues(alpha: 0.16)),
        ),
        child: Padding(
          padding: AppSpacing.paddingLg,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, color: cs.error),
              const SizedBox(height: AppSpacing.sm),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: AppSpacing.md),
              FilledButton(onPressed: onRetry, child: const Text('Tentar novamente')),
            ],
          ),
        ),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: cs.outline.withValues(alpha: 0.16)),
      ),
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, color: cs.error),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(message, style: Theme.of(context).textTheme.bodyMedium)),
            const SizedBox(width: AppSpacing.sm),
            OutlinedButton(onPressed: onRetry, child: const Text('Recarregar')),
          ],
        ),
      ),
    );
  }
}


/// "Produto: Bolo de cenoura" (ou só "Produto" enquanto o registro não carregou).
String _tituloComNome(String entidade, Map<String, dynamic>? row) {
  final nome = (row?['nome'] ?? '').toString().trim();
  if (nome.isEmpty) return entidade;
  // Nome que já começa com a entidade (ex.: "Kit Cannes"): só o nome, sem
  // repetir ("Kit: Kit Cannes").
  final n = nome.toLowerCase(), e = entidade.toLowerCase();
  if (n == e || n.startsWith('$e ')) return nome;
  return '$entidade: $nome';
}
