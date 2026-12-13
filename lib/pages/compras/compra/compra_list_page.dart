import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/compras/compra/compra_nota_foto.dart';
import 'package:bakepro/pages/compras/compra/compra_pagamento.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_form_sheet.dart';
import 'package:bakepro/services/fk_delete_guard.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/components/stacked_list_actions.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/info_pill.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

class CompraListPage extends StatefulWidget {
  const CompraListPage({super.key});

  @override
  State<CompraListPage> createState() => _CompraListPageState();
}

class _CompraListPageState extends State<CompraListPage> with RegistroDestaqueMixin {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// [silent]: recarga "no lugar" (sem o indicador de carregamento, que fazia
  /// a lista piscar e voltar ao topo) — usada ao voltar de uma compra.
  Future<void> _load({bool silent = false}) async {
    final showSpinner = !silent || _rows.isEmpty || _error != null;
    setState(() {
      if (showSpinner) _loading = true;
      _error = null;
    });

    try {
      final session = context.read<AppSessionController>();
      final empresaId = session.empresaId;
      final filters = <String, dynamic>{};
      if (empresaId != null && !session.isSuperAdmin) {
        filters['empresaid'] = empresaId;
      }

      final rows = await SupabaseService.select(
        'compra',
        select: '*, fornecedor:fornecedorid(nomefantasia), cartao:cartaopagamentoid(bandeira,finalcartao,emissor)',
        filters: filters.isEmpty ? null : filters,
        orderBy: 'datacompra',
        ascending: false,
        limit: 200,
      );

      if (!mounted) return;
      setState(() => _rows = rows);
    } catch (e) {
      debugPrint('Load compra list failed: $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar as compras.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _create() async {
    final def = Cadastros.byKey('compra');
    if (def == null) return;

    final res = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(definition: def),
    );

    if (res is Map) {
      final id = res['compraid'];
      if (id is num && mounted) {
        context.push('/compras/compra/${id.toInt()}');
        return;
      }
    }

    if (res == true) await _load();
  }

  /// Compra nova pela foto da nota: o formulário abre preenchido e, ao salvar,
  /// a compra abre com os itens da nota prontos para o De/Para.
  Future<void> _criarPelaNota() async {
    final def = Cadastros.byKey('compra');
    if (def == null) return;
    final lida = await lerNotaParaNovaCompra(context);
    if (lida == null || !mounted) return;

    final res = await showModalBottomSheet<dynamic>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GenericCadastroFormSheet(definition: def, prefillValues: lida.prefill),
    );
    if (res is Map) {
      final id = res['compraid'];
      if (id is num && mounted) {
        await context.push('/compras/compra/${id.toInt()}', extra: lida);
        if (mounted) await _load(silent: true);
      }
    }
  }

  /// Abre a compra; ao voltar, recarrega no lugar e destaca a compra aberta.
  Future<void> _open(int compraId) async {
    marcarRegistroEditado(compraId);
    await context.push('/compras/compra/$compraId');
    if (!mounted) return;
    await _load(silent: true);
    mostrarRegistroEditado();
  }

  Future<void> _delete(Map<String, dynamic> row) async {
    final cs = Theme.of(context).colorScheme;
    final id = row['compraid'];
    if (id is! num) return;

    final decision = await FkDeleteGuard.checkBeforeDelete(keyName: 'compra', table: 'compra', id: id);
    if (decision.type == FkDeleteDecisionType.unknown) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'O registro não pode ser excluído, pois está associado a outras informações.',
          ),
        ),
      );
      return;
    }
    if (decision.type == FkDeleteDecisionType.blocked) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Não é possível excluir esta compra porque ela está associada a outro cadastro (${decision.block!.reference.referencingTitle}).',
          ),
        ),
      );
      return;
    }

    final fornecedorNome = ((row['fornecedor'] as Map?)?['nomefantasia'] ?? '').toString().trim();
    final identifier = fornecedorNome.isNotEmpty ? 'Compra • $fornecedorNome' : 'Compra • #${id.toInt()}';

    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir compra?',
        recordIdentifier: identifier,
        message: 'Esta ação excluirá também os itens da compra.\n\nEsta ação não poderá ser desfeita.',
        confirmLabel: 'Excluir',
        confirmColor: cs.error,
      ),
    );
    if (ok != true) return;

    try {
      await SupabaseService.delete('compra', filters: {'compraid': id});
      if (!mounted) return;
      await _load(silent: true);
    } catch (e) {
      debugPrint('Delete compra failed: $e');
      if (!mounted) return;

      final msg = e.toString().toLowerCase();
      final isFkViolation = msg.contains('foreign key') || msg.contains('violates foreign key') || msg.contains('23503');
      if (isFkViolation) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não é possível excluir porque este registro está associado a outros dados.')),
        );
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível excluir.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(builder: (context, constraints) {
              final titulo = [
                IconButton(onPressed: () => context.go('/'), icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface), tooltip: 'Voltar para Home'),
                const SizedBox(width: AppSpacing.sm),
              ];
              final textoTitulo = Text('Compras', style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.headlineSmall));
              final acoes = StackedListActions(
                isLoading: _loading,
                onRefresh: _load,
                onCreate: _create,
                leadingActions: [
                  // Compra nova já preenchida pela foto da nota.
                  FilledButton.icon(
                    onPressed: _loading ? null : _criarPelaNota,
                    icon: Icon(Icons.document_scanner_rounded, color: cs.onPrimary),
                    label: Text('Nova compra - Ler nota', style: TextStyle(color: cs.onPrimary)),
                  ),
                ],
              );
              // Tela larga: título e os três botões na mesma linha.
              if (constraints.maxWidth >= 760) {
                return Row(children: [...titulo, Expanded(child: textoTitulo), acoes]);
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [...titulo, Expanded(child: textoTitulo)]),
                  const SizedBox(height: AppSpacing.sm),
                  Align(alignment: Alignment.centerRight, child: acoes),
                ],
              );
            }),
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? _ErrorPanel(message: _error!, onRetry: _load)
                  : _rows.isEmpty
                  ? const _EmptyPanel()
                  : ListView.separated(
                        itemCount: _rows.length,
                        separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.xs),
                        itemBuilder: (context, i) {
                          final row = _rows[i];
                          return _CompraCard(
                            key: chaveDoRegistro(row['compraid']),
                            row: row,
                            posicao: i + 1,
                            total: _rows.length,
                            destaque: registroEmDestaque(row['compraid']),
                            onOpen: _open,
                            onDelete: () => _delete(row),
                          );
                        },
                      ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompraCard extends StatelessWidget {
  const _CompraCard({
    super.key,
    required this.row,
    required this.posicao,
    required this.total,
    required this.destaque,
    required this.onOpen,
    required this.onDelete,
  });

  final Map<String, dynamic> row;
  final int posicao;
  final int total;
  final bool destaque;
  final void Function(int compraId) onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {

    final t = Theme.of(context).textTheme;

    final id = row['compraid'];
    final fornecedor = row['fornecedor'];
    final fornecedorNome = (fornecedor is Map ? fornecedor['nomefantasia'] : null)?.toString().trim() ?? '';
    final numeroNf = row['numeronf']?.toString().trim() ?? '';
    final data = _formatBrDate(row['datacompra']);
    final valor = _formatPtBrCurrency(row['valorcompra']);
    final forma = compraFormaPagamentoNome(row['formapagamento']);
    final parcelas = compraParcelasResumo(row);
    final cartao = row['cartao'];
    final cartaoTexto = cartao is Map ? cartaoPagamentoRotulo(Map<String, dynamic>.from(cartao)) : '';

    final estreito = MediaQuery.sizeOf(context).width < 600;

    // Cards: NF e pagamento; o Total fica à parte (padrão dos totais).
    final cardNf = numeroNf.isEmpty ? null : InfoPill(icon: Icons.receipt_long_rounded, label: 'NF', value: numeroNf);
    final cardsPagamento = <Widget>[
      if (forma != null) InfoPill(icon: Icons.account_balance_wallet_rounded, label: 'Pagamento', value: forma),
      if (parcelas != null) InfoPill(icon: Icons.calendar_view_month_rounded, label: 'Parcelas', value: parcelas),
      if (cartaoTexto.isNotEmpty) InfoPill(icon: Icons.credit_card_rounded, label: 'Cartão', value: cartaoTexto),
    ];
    // Total no padrão (ameixa com borda dourada). Celular: só o valor, sem
    // rótulo e sem ícone, para caber na mesma linha da NF ao lado dos ícones.
    final chipTotal = estreito
        ? InfoPill(
            label: '',
            value: valor,
            backgroundColor: AppStatusColors.calculatedValueBackground,
            foregroundColor: AppStatusColors.onCalculatedValue,
            borderColor: AppStatusColors.totalCalculadoBorder,
            borderWidth: AppStatusColors.totalCalculadoBorderWidth,
          )
        : InfoPill(label: 'Total', value: valor, total: true);

    Widget cards(List<Widget> children) => Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: children,
        );

    // Para caber mais compras na tela sem rolar, os cards sobem para o lado
    // dos ícones, logo abaixo do título.
    // Computador: todos os cards ali, com o Total na mesma linha da NF.
    // Celular: ao lado dos ícones só NF e Total (cards curtos, para não cortar);
    // pagamento, parcelas e cartão embaixo, na largura do card.
    final Widget aoLadoDosIcones = estreito
        ? cards([if (cardNf != null) cardNf, chipTotal])
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: cards([if (cardNf != null) cardNf, ...cardsPagamento])),
              const SizedBox(width: AppSpacing.sm),
              chipTotal,
            ],
          );

    return InkWell(
      onTap: (id is num) ? () => onOpen(id.toInt()) : null,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 400),
        decoration: registroCardDecoration(context, destaque: destaque),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Data da compra (identificador, laranja) e fornecedor na mesma linha.
                        Text(
                          [data, if (fornecedorNome.isNotEmpty) fornecedorNome].join(' • '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        aoLadoDosIcones,
                      ],
                    ),
                  ),
                  // Celular: sem folga extra, para NF e Total caberem ao lado dos ícones.
                  SizedBox(width: estreito ? 2 : AppSpacing.sm),
                  AcoesComPosicao(
                    posicao: posicao,
                    total: total,
                    acoes: [
                      // Lápis (abrir/editar) e lixeira, no padrão das outras listas.
                      AppActionIconButton.edit(onPressed: (id is num) ? () => onOpen(id.toInt()) : null),
                      const SizedBox(width: 4),
                      AppActionIconButton.delete(onPressed: onDelete),
                    ],
                  ),
                ],
              ),
              if (estreito && cardsPagamento.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                cards(cardsPagamento),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _formatBrDate(dynamic v) {
  if (v == null) return '';
  final raw = v.toString().trim();
  if (raw.isEmpty) return '';
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(raw);
  if (m == null) return raw;
  final yyyy = m.group(1)!;
  final mm = m.group(2)!;
  final dd = m.group(3)!;
  return '$dd/$mm/$yyyy';
}

String _formatPtBrMoney(dynamic v) {
  num? n;
  if (v is num) n = v;
  if (n == null) n = num.tryParse(v?.toString() ?? '');
  n ??= 0;

  final fixed = n.toStringAsFixed(2);
  final parts = fixed.split('.');
  final intPart = parts.first;
  final dec = parts.length > 1 ? parts.last : '00';

  final sb = StringBuffer();
  for (int i = 0; i < intPart.length; i += 1) {
    sb.write(intPart[i]);
    final remaining = intPart.length - i - 1;
    if (remaining > 0 && remaining % 3 == 0) sb.write('.');
  }
  return '${sb.toString()},$dec';
}

String _formatPtBrCurrency(dynamic v) => 'R\$ ${_formatPtBrMoney(v)}';

class _EmptyPanel extends StatelessWidget {
  const _EmptyPanel();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Text('Nenhuma compra cadastrada.', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        ),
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
          border: Border.all(color: cs.outline.withValues(alpha: 0.14)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: AppSpacing.md),
              FilledButton.icon(
                onPressed: onRetry,
                icon: Icon(Icons.refresh_rounded, color: cs.onPrimary),
                label: Text('Tentar novamente', style: TextStyle(color: cs.onPrimary)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
