import 'package:bakepro/components/info_pill.dart';
import 'package:bakepro/pages/cadastros/item/item_custo_escolha_sheet.dart';
import 'package:bakepro/pages/cadastros/item/item_custos_ver_sheet.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/item_custo_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Formulário do Item (edição): os três custos (último, médio e anterior),
/// o custo em uso nas receitas e o botão para escolher outro.
/// A troca grava na hora (função app_item_aplicar_custo), sem depender do
/// "Salvar" do item; [onAplicado] avisa o formulário.
class ItemCustosSection extends StatefulWidget {
  const ItemCustosSection({super.key, required this.itemId, this.onAplicado});

  final int itemId;
  final VoidCallback? onAplicado;

  @override
  State<ItemCustosSection> createState() => _ItemCustosSectionState();
}

class _ItemCustosSectionState extends State<ItemCustosSection> {
  Map<String, dynamic>? _row;
  int? _dias;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    try {
      final rows = await ItemCustoService.carregar([widget.itemId]);
      final dias = await ConfiguracaoService.lerCustoMedioDias(empresaId);
      if (!mounted) return;
      setState(() {
        _row = rows.isEmpty ? null : rows.first;
        _dias = dias;
      });
    } catch (e) {
      debugPrint('Carregar custos do item ${widget.itemId} falhou: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _escolher() async {
    final aplicou = await ItemCustoEscolhaSheet.abrirItem(context, widget.itemId);
    if (!mounted) return;
    await _load();
    if (aplicou) widget.onAplicado?.call();
  }

  Future<void> _verCustos() => ItemCustosVerSheet.abrir(context, widget.itemId);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final row = _row;
    if (_loading || row == null) return const SizedBox.shrink();

    final un = ItemCustoService.unidade(row);
    final atual = ItemCustoService.valor(row, 'custounitario');
    final ultimo = ItemCustoService.valor(row, 'custoultimo');
    final medio = ItemCustoService.valor(row, 'customedio');
    final anterior = ItemCustoService.valor(row, 'custoanterior');
    final revisar = row['custorevisar'] == true;
    final temCompras = ultimo != null;
    final estreito = MediaQuery.sizeOf(context).width < 600;

    final botao = estreito
        ? IconButton.filledTonal(onPressed: _escolher, icon: const Icon(Icons.price_change_rounded), tooltip: 'Escolher custo')
        : FilledButton.tonalIcon(onPressed: _escolher, icon: const Icon(Icons.price_change_rounded), label: const Text('Escolher custo'));
    final verCustos = estreito
        ? IconButton.outlined(onPressed: _verCustos, icon: const Icon(Icons.query_stats_rounded), tooltip: 'Ver custos')
        : OutlinedButton.icon(onPressed: _verCustos, icon: const Icon(Icons.query_stats_rounded), label: const Text('Ver custos'));

    return Padding(
      // O campo de cima já deixa folga embaixo: sem espaço extra antes do título.
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Custos', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
              verCustos,
              if (temCompras || anterior != null) ...[const SizedBox(width: AppSpacing.xs), botao],
            ],
          ),
          const SizedBox(height: 2),
          Text(
            temCompras
                ? 'O custo em uso vai para as receitas. Escolha entre o último, o médio ou o anterior.'
                : 'Ainda não há compras deste item com embalagem. O custo em uso vem do cadastro.',
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              InfoPill(
                label: 'Em uso (${ItemCustoService.origemLabel(row['custoorigem']?.toString())})',
                value: ItemCustoService.moeda(atual, un),
                total: true,
              ),
              if (revisar)
                const InfoPill(
                  icon: Icons.warning_amber_rounded,
                  label: '',
                  value: 'Custo a revisar',
                  backgroundColor: AppStatusColors.lucroAtencaoBackground,
                  foregroundColor: Colors.white,
                ),
              if (ultimo != null) InfoPill(icon: Icons.receipt_long_rounded, label: 'Último', value: ItemCustoService.moeda(ultimo, un)),
              if (medio != null)
                InfoPill(icon: Icons.functions_rounded, label: _dias == null ? 'Médio' : 'Médio $_dias d', value: ItemCustoService.moeda(medio, un)),
              if (anterior != null) InfoPill(icon: Icons.history_rounded, label: 'Anterior', value: ItemCustoService.moeda(anterior, un)),
            ],
          ),
        ],
      ),
    );
  }
}
