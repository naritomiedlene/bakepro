import 'package:bakepro/services/relatorios/kit_pdf_report.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';

/// Tela "Valor unitário de venda" do kit: para o kit sem taxas, o Site e cada
/// delivery ativo, mostra o valor total do kit (valor de lista do canal), o
/// total de itens do kit (soma das quantidades dos produtos) e o valor
/// unitário do item (total ÷ itens).
Future<void> showKitValorUnitarioSheet(
  BuildContext context, {
  required int empresaId,
  required String nomeKit,
  required num? totalKit,
  required num? totalItens,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Fundo transparente: o card com borda é desenhado pela própria tela.
    backgroundColor: Colors.transparent,
    builder: (context) => _KitValorUnitarioSheet(
      empresaId: empresaId,
      nomeKit: nomeKit,
      totalKit: totalKit,
      totalItens: totalItens,
    ),
  );
}

class _Canal {
  const _Canal({required this.nome, required this.icon, this.taxaInfo, this.valorTotal});
  final String nome;
  final IconData icon;
  final String? taxaInfo;
  final num? valorTotal;
}

class _KitValorUnitarioSheet extends StatefulWidget {
  const _KitValorUnitarioSheet({
    required this.empresaId,
    required this.nomeKit,
    required this.totalKit,
    required this.totalItens,
  });

  final int empresaId;
  final String nomeKit;
  final num? totalKit;
  final num? totalItens;

  @override
  State<_KitValorUnitarioSheet> createState() => _KitValorUnitarioSheetState();
}

class _KitValorUnitarioSheetState extends State<_KitValorUnitarioSheet> {
  bool _loading = true;
  String? _error;
  List<_Canal> _canais = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _pct(num? v) => v == null ? '—' : '${formatPtBrMoney(v, decimalDigits: 2)}%';

  Future<void> _load() async {
    try {
      // Mesmas regras da lista de kits e do PDF "Ficha do kit".
      final setup = await SupabaseService.selectSingle('empresasetup', select: 'imposto,taxamotoboy', filters: {'empresaid': widget.empresaId});
      final imposto = parsePtBrNumber(setup?['imposto']);
      final taxaMotoboy = parsePtBrNumber(setup?['taxamotoboy']);
      final rows = await SupabaseService.select(
        'empresadelivery',
        select: 'deliveryid,taxadelivery, delivery:deliveryid(nome)',
        filters: {'empresaid': widget.empresaId, 'status': 'A'},
        limit: 100,
      );
      final deliveries = [
        for (final r in rows)
          (
            nome: ((r['delivery'] is Map ? (r['delivery'] as Map)['nome'] : null) ?? 'Delivery #${r['deliveryid']}').toString().trim(),
            taxa: parsePtBrNumber(r['taxadelivery']),
          ),
      ]..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));

      final total = widget.totalKit;
      final canais = <_Canal>[
        _Canal(nome: 'Kit (sem taxas)', icon: Icons.card_giftcard_rounded, valorTotal: total),
        _Canal(
          nome: 'Site',
          icon: Icons.storefront_rounded,
          taxaInfo: 'Imposto ${_pct(imposto)} + motoboy ${_pct(taxaMotoboy)}',
          valorTotal: calcularValorDeLista(total, [imposto, taxaMotoboy ?? 0]),
        ),
        for (final d in deliveries)
          _Canal(
            nome: d.nome,
            icon: Icons.delivery_dining_rounded,
            taxaInfo: 'Imposto ${_pct(imposto)} + taxa ${_pct(d.taxa)}',
            valorTotal: calcularValorDeLista(total, [d.taxa, imposto]),
          ),
      ];
      if (!mounted) return;
      setState(() {
        _canais = canais;
        _loading = false;
      });
    } catch (e) {
      debugPrint('KitValorUnitario: load failed: $e');
      if (!mounted) return;
      setState(() {
        _error = 'Não foi possível carregar as taxas dos canais.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    Widget corpo;
    if (_loading) {
      corpo = const Padding(padding: EdgeInsets.all(AppSpacing.xl), child: Center(child: CircularProgressIndicator()));
    } else if (_error != null) {
      corpo = Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: Text(_error!, style: theme.textTheme.bodyMedium?.copyWith(color: cs.error)),
      );
    } else {
      corpo = Flexible(
        child: SingleChildScrollView(
          child: Column(
            children: [
              for (var i = 0; i < _canais.length; i++) ...[
                if (i > 0) const SizedBox(height: AppSpacing.md),
                _linhaCanal(context, _canais[i]),
              ],
            ],
          ),
        ),
      );
    }

    final semItens = widget.totalItens == null || widget.totalItens! <= 0;

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: SafeArea(
        // Mesma borda leve dos diálogos (tema): sem ela a tela se confunde com o
        // fundo escuro.
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(AppRadius.xl),
            border: Border.all(color: cs.outline.withValues(alpha: 0.45)),
          ),
          child: Padding(
            padding: AppSpacing.paddingLg,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('Valor unitário de venda', style: AppDestaque.tituloTela(context, theme.textTheme.titleLarge)),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Fechar',
                    ),
                  ],
                ),
                Text(widget.nomeKit, style: theme.textTheme.titleMedium?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: AppSpacing.md),
                corpo,
                const SizedBox(height: AppSpacing.md),
                Text(
                  semItens
                      ? 'O kit não tem produtos com quantidade: não há como calcular o valor unitário.'
                      : 'Itens = soma das quantidades dos produtos do kit. '
                          'Valor unitário = valor total do kit no canal ÷ itens.',
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _linhaCanal(BuildContext context, _Canal canal) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final itens = widget.totalItens;
    final total = canal.valorTotal;
    final unitario = (total == null || itens == null || itens <= 0) ? null : total / itens;
    final itensTexto = itens == null
        ? '—'
        : (itens % 1 == 0 ? formatPtBrMoneyThousands(itens, decimalDigits: 0) : formatPtBrMoney(itens));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(canal.icon, size: 18, color: cs.primary),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              child: Text(canal.nome, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
        if (canal.taxaInfo != null)
          Padding(
            padding: const EdgeInsets.only(left: 22, top: 2),
            child: Text(canal.taxaInfo!, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _card(context, 'Valor total - R\$', total == null ? '—' : formatPtBrCurrency(total))),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: _card(context, 'Itens', itensTexto, calculado: false)),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: _card(context, 'Unitário - R\$', unitario == null ? '—' : formatPtBrCurrency(unitario), total: true)),
          ],
        ),
      ],
    );
  }

  /// Card de valor: calculado em ameixa; o unitário (conta sobre calculados)
  /// com a borda de total, como os demais totais calculados.
  Widget _card(BuildContext context, String label, String valor, {bool calculado = true, bool total = false}) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fundo = calculado ? AppStatusColors.calculatedValueBackground : cs.surfaceContainerHighest;
    final texto = calculado ? AppStatusColors.onCalculatedValue : cs.onSurface;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fundo,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: total
            ? Border.all(color: AppStatusColors.totalCalculadoBorder, width: AppStatusColors.totalCalculadoBorderWidth)
            : Border.all(color: cs.outline.withValues(alpha: 0.3)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.sm),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, style: theme.textTheme.labelSmall?.copyWith(color: texto.withValues(alpha: 0.85))),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(valor, style: theme.textTheme.titleMedium?.copyWith(color: texto, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
