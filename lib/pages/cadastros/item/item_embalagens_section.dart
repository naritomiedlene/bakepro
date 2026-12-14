import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/info_pill.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_form_sheet.dart';
import 'package:bakepro/services/embalagem_compra_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:bakepro/utils/number_parsing.dart';

/// Seção "Embalagens de compra" do formulário de edição do Item: as formas de
/// comprar o item (fornecedor, marca e tamanho), cada uma convertida para a
/// unidade de uso do item. Inclui, edita e exclui sem sair do formulário.
/// Tabela `embalagemcompra` (sql/compras_4_embalagem_compra.sql).
class ItemEmbalagensSection extends StatefulWidget {
  const ItemEmbalagensSection({super.key, required this.itemId, required this.itemNome, this.onAlterada});

  final int itemId;
  final String itemNome;

  /// Chamado depois de incluir, editar ou excluir: o preço da embalagem muda o
  /// custo do cadastro do item (calculado pelo banco).
  final VoidCallback? onAlterada;

  @override
  State<ItemEmbalagensSection> createState() => _ItemEmbalagensSectionState();
}

class _ItemEmbalagensSectionState extends State<ItemEmbalagensSection> {
  bool _carregando = true;
  String? _erro;
  List<Map<String, dynamic>> _embalagens = const [];

  /// Unidade de uso do item (ex.: g), para "1 embalagem = 10.000 g".
  String _unidadeUso = '';

  static const _select = '*, fornecedor:fornecedorid(nomefantasia), marca:marcaid(nome), '
      'compraunidade:compraunidadeid(unidade), conteudounidade:conteudounidadeid(unidade)';

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  static double? _num(dynamic v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');

  String _preco(Map<String, dynamic> row) {
    final p = _num(row['precoembalagem']);
    return p == null || p <= 0 ? '' : 'R\$ ${formatPtBrMoneyThousands(p)}';
  }

  /// Custo por unidade de uso: preço ÷ quantidade de uso em 1 embalagem.
  String _custo(Map<String, dynamic> row) {
    final p = _num(row['precoembalagem']);
    final q = _num(row['qtdusoporembalagem']);
    if (p == null || q == null || p <= 0 || q <= 0) return '';
    final v = (p / q).toStringAsFixed(4).replaceAll('.', ',');
    return 'R\$ $v${_unidadeUso.isEmpty ? '' : '/$_unidadeUso'}';
  }

  Future<void> _carregar() async {
    setState(() {
      _erro = null;
      if (_embalagens.isEmpty) _carregando = true;
    });
    try {
      final client = SupabaseConfig.client;
      final rows = await client.from('embalagemcompra').select(_select).eq('itemid', widget.itemId).order('embalagemcompraid');
      final item = await client.from('item').select('unidade:unidadeid(unidade)').eq('itemid', widget.itemId).maybeSingle();
      if (!mounted) return;
      final unidade = item?['unidade'];
      setState(() {
        _embalagens = List<Map<String, dynamic>>.from(rows);
        _unidadeUso = (unidade is Map ? unidade['unidade'] : null)?.toString().trim() ?? '';
      });
    } catch (e) {
      debugPrint('ItemEmbalagensSection: falha ao carregar item=${widget.itemId}: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar as embalagens.');
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  /// Abre o formulário da embalagem por cima do formulário do item.
  Future<void> _abrirFormulario({Map<String, dynamic>? row}) async {
    final def = Cadastros.byKey('embalagemcompra');
    if (def == null) return;
    // Só as colunas da própria tabela (sem os dados de fornecedor/marca embutidos).
    final initialRow = row == null ? null : (Map<String, dynamic>.from(row)..removeWhere((_, v) => v is Map));
    final res = await showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 560),
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => GenericCadastroFormSheet(
        definition: def,
        initialRow: initialRow,
        forcedValues: {'itemid': widget.itemId},
        hiddenColumns: const {'itemid'},
        subtitulo: widget.itemNome.isEmpty ? null : 'Item: ${widget.itemNome}',
      ),
    );
    if (!mounted) return;
    if (res == true || res is Map) {
      await _carregar();
      widget.onAlterada?.call();
    }
  }

  Future<void> _excluir(Map<String, dynamic> row) async {
    final id = row['embalagemcompraid'];
    if (id is! num) return;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ConfirmDeleteSheet(
        title: 'Excluir embalagem?',
        message: 'A embalagem deixa de aparecer para novas compras deste item.',
        recordIdentifier: EmbalagemCompraService.titulo(row),
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await SupabaseConfig.client.from('embalagemcompra').delete().eq('embalagemcompraid', id);
      messenger.showSnackBar(const SnackBar(content: Text('Embalagem excluída.')));
      await _carregar();
      widget.onAlterada?.call();
    } on PostgrestException catch (e) {
      debugPrint('ItemEmbalagensSection: falha ao excluir $id: $e');
      // 23503: já usada em itens de compra (FK RESTRICT).
      messenger.showSnackBar(SnackBar(
        content: Text(e.code == '23503'
            ? 'Esta embalagem já foi usada em compras e não pode ser excluída. Edite e marque como Inativa.'
            : 'Não foi possível excluir a embalagem.'),
      ));
    } catch (e) {
      debugPrint('ItemEmbalagensSection: falha ao excluir $id: $e');
      messenger.showSnackBar(const SnackBar(content: Text('Não foi possível excluir a embalagem.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;

    Widget corpo;
    if (_carregando) {
      corpo = const Padding(padding: EdgeInsets.all(AppSpacing.md), child: Center(child: CircularProgressIndicator()));
    } else if (_erro != null) {
      corpo = Row(
        children: [
          Expanded(child: Text(_erro!, style: t.bodyMedium?.copyWith(color: cs.error))),
          TextButton(onPressed: _carregar, child: const Text('Tentar novamente')),
        ],
      );
    } else if (_embalagens.isEmpty) {
      corpo = Text(
        'Nenhuma embalagem cadastrada. Inclua as formas de comprar este item (fornecedor, marca e tamanho).',
        style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
      );
    } else {
      corpo = Column(
        children: [
          for (final (i, row) in _embalagens.indexed) ...[
            if (i > 0) const SizedBox(height: AppSpacing.xs),
            _EmbalagemCard(
              titulo: EmbalagemCompraService.tamanho(row),
              observacao: row['descricao']?.toString().trim() ?? '',
              fornecedor: EmbalagemCompraService.fornecedorNome(row),
              marca: EmbalagemCompraService.marcaNome(row),
              equivale: [EmbalagemCompraService.numero(row['qtdusoporembalagem']), _unidadeUso].where((s) => s.isNotEmpty).join(' '),
              codigoBarras: row['codigobarras']?.toString().trim() ?? '',
              preco: _preco(row),
              custo: _custo(row),
              inativa: (row['status'] ?? 'A').toString().trim().toUpperCase() == 'I',
              onEditar: () => _abrirFormulario(row: row),
              onExcluir: () => _excluir(row),
            ),
          ],
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: cs.outline.withValues(alpha: 0.18)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.inventory_2_rounded, size: 20, color: cs.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      _embalagens.isEmpty ? 'Embalagens de compra' : 'Embalagens de compra (${_embalagens.length})',
                      style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  // Celular: só o ícone, para o título não quebrar em duas linhas.
                  if (MediaQuery.sizeOf(context).width < 600)
                    IconButton.filledTonal(
                      tooltip: 'Adicionar embalagem',
                      onPressed: _carregando ? null : () => _abrirFormulario(),
                      icon: const Icon(Icons.add_rounded),
                    )
                  else
                    FilledButton.tonalIcon(
                      onPressed: _carregando ? null : () => _abrirFormulario(),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Adicionar'),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                'Formas de comprar o item. As receitas usam só o item; cada embalagem diz quanto ela rende na unidade de uso.',
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.sm),
              corpo,
            ],
          ),
        ),
      ),
    );
  }
}

class _EmbalagemCard extends StatelessWidget {
  const _EmbalagemCard({
    required this.titulo,
    this.observacao = '',
    required this.fornecedor,
    required this.marca,
    required this.equivale,
    required this.codigoBarras,
    this.preco = '',
    this.custo = '',
    required this.inativa,
    required this.onEditar,
    required this.onExcluir,
  });

  final String titulo;

  /// Descrição da embalagem (observação), mostrada discreta abaixo do tamanho.
  final String observacao;
  final String fornecedor;
  final String marca;
  final String equivale;
  final String codigoBarras;
  final String preco;
  final String custo;
  final bool inativa;
  final VoidCallback onEditar;
  final VoidCallback onExcluir;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final tituloTexto = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          titulo.isEmpty ? 'Embalagem' : titulo,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: t.bodyMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: inativa ? cs.onSurfaceVariant : cs.onSurface,
            decoration: inativa ? TextDecoration.lineThrough : null,
          ),
        ),
        if (observacao.isNotEmpty)
          Text(
            observacao,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontStyle: FontStyle.italic),
          ),
      ],
    );
    final cards = Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        if (equivale.isNotEmpty) InfoPill(icon: Icons.scale_rounded, label: '1 emb.', value: equivale, emphasize: true),
        if (preco.isNotEmpty) InfoPill(icon: Icons.payments_rounded, label: 'Preço', value: preco),
        if (custo.isNotEmpty) InfoPill(icon: Icons.calculate_rounded, label: 'Custo', value: custo, emphasize: true),
        if (preco.isEmpty && !inativa) InfoPill(icon: Icons.info_outline_rounded, label: 'Preço', value: 'não informado'),
        if (fornecedor.isNotEmpty) InfoPill(icon: Icons.local_shipping_rounded, label: 'Fornecedor', value: fornecedor),
        if (marca.isNotEmpty) InfoPill(icon: Icons.sell_rounded, label: 'Marca', value: marca),
        if (codigoBarras.isNotEmpty) InfoPill(icon: Icons.qr_code_rounded, label: 'Cód.', value: codigoBarras),
        if (inativa) InfoPill(icon: Icons.block_rounded, label: 'Status', value: 'Inativa'),
      ],
    );
    final acoes = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppActionIconButton.edit(onPressed: onEditar),
        const SizedBox(width: 4),
        AppActionIconButton.delete(onPressed: onExcluir),
      ],
    );
    // Celular: os cards descem para baixo do título e dos botões, na largura
    // toda (ao lado dos botões o texto ficava cortado).
    final estreito = MediaQuery.sizeOf(context).width < 600;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: cs.outline.withValues(alpha: 0.18)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.xs, AppSpacing.xs, AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        tituloTexto,
                        if (!estreito) ...[const SizedBox(height: AppSpacing.xs), cards],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                acoes,
              ],
            ),
            if (estreito) ...[
              const SizedBox(height: AppSpacing.xs),
              Padding(padding: const EdgeInsets.only(right: AppSpacing.xs), child: cards),
            ],
          ],
        ),
      ),
    );
  }
}
