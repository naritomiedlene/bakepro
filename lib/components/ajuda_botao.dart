import 'package:bakepro/ajuda/ajuda_tela.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';

/// Botão "?" que abre a ajuda da tela [chave] (ver [AjudaTextos]).
/// Sem texto para a chave, não ocupa espaço.
class AjudaBotao extends StatelessWidget {
  const AjudaBotao(this.chave, {super.key, this.abrir});

  final String chave;

  /// Envolve a abertura, para a tela que precisa saber que a ajuda está aberta.
  final Future<void> Function(Future<void> Function() mostrar)? abrir;

  @override
  Widget build(BuildContext context) {
    final ajuda = AjudaTextos.de(chave);
    if (ajuda == null) return const SizedBox.shrink();
    Future<void> mostrar() => showAjuda(context, ajuda);
    return IconButton(
      tooltip: 'Ajuda',
      onPressed: () => abrir == null ? mostrar() : abrir!(mostrar),
      icon: Icon(Icons.help_outline_rounded, color: Theme.of(context).colorScheme.primary),
    );
  }
}

/// Ajuda da tela: painel à direita no computador (a tela continua visível ao
/// lado) e painel que sobe de baixo no celular.
Future<void> showAjuda(BuildContext context, AjudaTela ajuda) {
  final cs = Theme.of(context).colorScheme;
  if (MediaQuery.sizeOf(context).width < 600) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: cs.surface,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl))),
      builder: (_) => FractionallySizedBox(heightFactor: 0.92, child: _AjudaPainel(ajuda)),
    );
  }
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Fechar ajuda',
    barrierColor: Colors.black.withValues(alpha: 0.18),
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (_, __, ___) => Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        width: 420,
        height: double.infinity,
        child: Material(color: cs.surface, elevation: 8, child: SafeArea(child: _AjudaPainel(ajuda))),
      ),
    ),
    transitionBuilder: (_, animacao, __, child) => SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(CurvedAnimation(parent: animacao, curve: Curves.easeOut)),
      child: child,
    ),
  );
}

class _AjudaPainel extends StatelessWidget {
  const _AjudaPainel(this.ajuda);

  final AjudaTela ajuda;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final corpo = t.bodyMedium?.copyWith(height: 1.45);

    Widget secao(String titulo) => Padding(
          padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.sm),
          child: Text(titulo, style: t.titleMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
        );
    Widget topico(AjudaTopico a) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(a.titulo, style: corpo?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(a.texto, style: corpo),
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.sm, AppSpacing.sm),
          child: Row(
            children: [
              Icon(Icons.help_outline_rounded, color: cs.primary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(ajuda.titulo, style: AppDestaque.tituloTela(context, t.titleLarge))),
              IconButton(
                tooltip: 'Fechar',
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: cs.outline.withValues(alpha: 0.18)),
        Expanded(
          child: SelectionArea(
            child: SingleChildScrollView(
              padding: AppSpacing.paddingLg,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(ajuda.resumo, style: corpo),
                  if (ajuda.passos.isNotEmpty) ...[
                    secao('Passo a passo'),
                    for (final (i, p) in ajuda.passos.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 24, child: Text('${i + 1}.', style: corpo?.copyWith(color: cs.primary, fontWeight: FontWeight.w700))),
                            Expanded(child: Text(p, style: corpo)),
                          ],
                        ),
                      ),
                  ],
                  if (ajuda.campos.isNotEmpty) ...[
                    secao('Entenda os campos'),
                    for (final c in ajuda.campos) topico(c),
                  ],
                  if (ajuda.duvidas.isNotEmpty) ...[
                    secao('Dúvidas comuns'),
                    for (final d in ajuda.duvidas) topico(d),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
