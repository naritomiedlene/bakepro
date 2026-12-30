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
///
/// Na Central de Ajuda: [destaque] é o tópico ou passo em que o painel abre, e
/// [abrirTela] mostra no rodapé o botão [rotuloAbrir].
Future<void> showAjuda(BuildContext context, AjudaTela ajuda, {Object? destaque, String? rotuloAbrir, VoidCallback? abrirTela}) {
  final painel = _AjudaPainel(ajuda, destaque: destaque, rotuloAbrir: rotuloAbrir, abrirTela: abrirTela);
  final cs = Theme.of(context).colorScheme;
  if (MediaQuery.sizeOf(context).width < 600) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: cs.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
        side: AppAjudaBorda.lado(context),
      ),
      builder: (_) => FractionallySizedBox(heightFactor: 0.92, child: painel),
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
      // Solto da beirada, para a borda aparecer nos quatro lados.
      child: Padding(
        padding: AppSpacing.paddingSm,
        child: SizedBox(
          width: 420,
          height: double.infinity,
          child: Material(
            color: cs.surface,
            elevation: 8,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.xl), side: AppAjudaBorda.lado(context)),
            child: SafeArea(child: painel),
          ),
        ),
      ),
    ),
    transitionBuilder: (_, animacao, __, child) => SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(CurvedAnimation(parent: animacao, curve: Curves.easeOut)),
      child: child,
    ),
  );
}

class _AjudaPainel extends StatefulWidget {
  const _AjudaPainel(this.ajuda, {this.destaque, this.rotuloAbrir, this.abrirTela});

  final AjudaTela ajuda;
  final Object? destaque;
  final String? rotuloAbrir;
  final VoidCallback? abrirTela;

  @override
  State<_AjudaPainel> createState() => _AjudaPainelState();
}

class _AjudaPainelState extends State<_AjudaPainel> {
  final _destaqueKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.destaque == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final alvo = _destaqueKey.currentContext;
      if (alvo != null) Scrollable.ensureVisible(alvo, alignment: 0.15);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ajuda = widget.ajuda;
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final corpo = t.bodyMedium?.copyWith(height: 1.45);

    Widget secao(String titulo) => Padding(
          padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.sm),
          child: Text(titulo, style: t.titleMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
        );
    // Fundo colorido no trecho que veio da busca.
    Widget marcar(Object alvo, Widget child) => !identical(alvo, widget.destaque)
        ? child
        : Container(
            key: _destaqueKey,
            width: double.infinity,
            padding: AppSpacing.paddingSm,
            decoration: BoxDecoration(color: cs.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(AppRadius.sm)),
            child: child,
          );
    Widget topico(AjudaTopico a) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: marcar(
            a,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a.titulo, style: corpo?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(a.texto, style: corpo),
              ],
            ),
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
                        child: marcar(p, Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 24, child: Text('${i + 1}.', style: corpo?.copyWith(color: cs.primary, fontWeight: FontWeight.w700))),
                            Expanded(child: Text(p, style: corpo)),
                          ],
                        )),
                      ),
                  ],
                  if (ajuda.casos.isNotEmpty) ...[
                    secao(ajuda.tituloCasos),
                    for (final c in ajuda.casos) topico(c),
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
        if (widget.abrirTela != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
            child: OutlinedButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                widget.abrirTela!();
              },
              icon: const Icon(Icons.open_in_new_rounded),
              label: Text(widget.rotuloAbrir ?? 'Abrir a tela'),
            ),
          ),
      ],
    );
  }
}
