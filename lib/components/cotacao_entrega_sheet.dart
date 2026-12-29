import 'package:bakepro/services/entrega_app_service.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';

/// Opções cotadas no app de entrega (moto, carro...); toque em "Usar no frete".
class CotacaoEntregaSheet extends StatelessWidget {
  const CotacaoEntregaSheet({super.key, required this.app, required this.futuro, this.destino, this.podeUsar = true});

  final AppEntrega app;
  final Future<ResultadoCotacaoEntrega> futuro;

  /// Para onde é a cotação, quando a tela tem mais de um endereço.
  final String? destino;

  /// Mostra "Usar no frete".
  final bool podeUsar;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    // Moldura padrão dos formulários do app: cartão com borda, afastado das bordas da tela.
    return Padding(
      padding: EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.md, top: AppSpacing.md, bottom: AppSpacing.md + MediaQuery.paddingOf(context).bottom),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: cs.outline.withValues(alpha: 0.16)),
        ),
        child: Padding(
          padding: AppSpacing.paddingLg,
          child: FutureBuilder<ResultadoCotacaoEntrega>(
            future: futuro,
            builder: (context, snap) {
              final Widget corpo;
              if (snap.connectionState != ConnectionState.done) {
                corpo = const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
                  child: Center(child: CircularProgressIndicator()),
                );
              } else if (snap.hasError) {
                corpo = Text(snap.error.toString(), style: t.bodyMedium?.copyWith(color: cs.error));
              } else {
                final r = snap.data!;
                corpo = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      [
                        r.agendado ? 'Cotação para a data/hora da entrega.' : 'Cotação para entrega imediata.',
                        'É uma estimativa: ao chamar o entregador o valor é cotado de novo.',
                        if (r.sandbox) 'Ambiente de TESTE (sandbox): valores fictícios.',
                      ].join(' '),
                      style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    for (final c in r.cotacoes)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                            border: Border.all(color: cs.outline.withValues(alpha: 0.3)),
                          ),
                          child: Padding(
                            padding: AppSpacing.paddingMd,
                            child: Row(
                              children: [
                                Icon(
                                  AppEntrega.servicoIcon(c.servico),
                                  color: cs.primary,
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(c.servicoLabel, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                                      Text(
                                        c.erro ??
                                            [
                                              formatPtBrCurrency(c.total ?? 0),
                                              if ((c.distanciaMetros ?? 0) > 0) '${formatPtBrMoney(c.distanciaMetros! / 1000, decimalDigits: 1)} km',
                                              if (!r.agendado && (c.duracaoMinutos ?? 0) > 0) '~${c.duracaoMinutos!.round()} min',
                                            ].join(' • '),
                                        style: t.bodyMedium?.copyWith(color: c.erro == null ? cs.onSurface : cs.error),
                                      ),
                                    ],
                                  ),
                                ),
                                if (podeUsar && c.erro == null && c.total != null)
                                  FilledButton(onPressed: () => Navigator.of(context).pop(c), child: const Text('Usar no frete')),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.request_quote_rounded, color: cs.primary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(child: Text('Cotação ${app.nome}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
                      IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded), tooltip: 'Fechar'),
                    ],
                  ),
                  if (destino != null) Text('Até: $destino', style: t.bodyMedium),
                  const SizedBox(height: AppSpacing.sm),
                  corpo,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
