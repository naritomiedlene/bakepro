import 'package:bakepro/pages/cadastros/kit/kit_precos_praticados_sheet.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';

/// Tela "Valor unitário de venda" do kit: para o kit sem taxas, o Site e cada
/// delivery ativo, mostra o valor total do kit (no Site e nos deliveries, o
/// preço praticado do canal — tabela `kitpreco`), o total de itens do kit (soma
/// das quantidades dos produtos) e o valor unitário do item (total ÷ itens).
Future<void> showKitValorUnitarioSheet(
  BuildContext context, {
  required int kitId,
  required int empresaId,
  required String nomeKit,
  required num? totalKit,
  required num? totalItens,
  bool somenteDelivery = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Fundo transparente: o card com borda é desenhado pela própria tela.
    backgroundColor: Colors.transparent,
    builder: (context) => _KitValorUnitarioSheet(
      kitId: kitId,
      empresaId: empresaId,
      nomeKit: nomeKit,
      totalKit: totalKit,
      totalItens: totalItens,
      somenteDelivery: somenteDelivery,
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
    required this.kitId,
    required this.empresaId,
    required this.nomeKit,
    required this.totalKit,
    required this.totalItens,
    required this.somenteDelivery,
  });

  final int kitId;
  final int empresaId;
  final String nomeKit;
  final num? totalKit;
  final num? totalItens;

  /// Kit só delivery: sem as linhas do Site.
  final bool somenteDelivery;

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

  String _data(DateTime? dt) {
    if (dt == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.day)}/${two(dt.month)}/${dt.year}';
  }

  /// Linha de informação do canal: data do preço praticado, ou aviso se não houver.
  String _infoPraticado(KitPrecoPraticado? p) {
    if (p == null) return 'Sem preço praticado';
    final d = _data(p.atualizadoEm);
    return d.isEmpty ? 'Preço praticado' : 'Preço praticado em $d';
  }

  Future<void> _load() async {
    try {
      final rows = await SupabaseService.select(
        'empresadelivery',
        select: 'deliveryid, delivery:deliveryid(nome)',
        filters: {'empresaid': widget.empresaId, 'status': 'A'},
        limit: 100,
      );
      final deliveries = [
        for (final r in rows)
          if (r['deliveryid'] is num)
            (
              id: (r['deliveryid'] as num).toInt(),
              nome: ((r['delivery'] is Map ? (r['delivery'] as Map)['nome'] : null) ?? 'Delivery #${r['deliveryid']}').toString().trim(),
            ),
      ]..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));

      // Preços praticados deste kit por canal (Site = deliveryid nulo) e forma de pagamento.
      final precoRows = await SupabaseService.select(
        'kitpreco',
        select: kitPrecoSelect,
        filters: {'empresaid': widget.empresaId, 'kitid': widget.kitId},
        limit: 200,
      );
      final praticados = <String, KitPrecoPraticado>{};
      for (final r in precoRows) {
        final p = KitPrecoPraticado.fromRow(r);
        if (p != null) praticados[p.chave] = p;
      }

      final canais = <_Canal>[
        _Canal(nome: 'Kit (sem taxas)', icon: Icons.card_giftcard_rounded, valorTotal: widget.totalKit),
        // Site: uma linha por forma de pagamento (PIX e cartão); cada app: um preço só.
        if (!widget.somenteDelivery)
          for (final f in KitFormaPagamento.site)
          _Canal(
            nome: 'Site · ${f.nome}',
            icon: Icons.storefront_rounded,
            taxaInfo: _infoPraticado(praticados[kitPrecoChave(null, f)]),
            valorTotal: praticados[kitPrecoChave(null, f)]?.valor,
          ),
        for (final d in deliveries)
          for (final f in kitFormasDoCanal(d.id))
            _Canal(
              nome: d.nome,
              icon: Icons.delivery_dining_rounded,
              taxaInfo: _infoPraticado(praticados[kitPrecoChave(d.id, f)]),
              valorTotal: praticados[kitPrecoChave(d.id, f)]?.valor,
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
        _error = 'Não foi possível carregar os preços praticados.';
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
                          'Valor unitário = preço praticado do canal ÷ itens '
                          '(no "Kit (sem taxas)", valor total do kit ÷ itens).',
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
