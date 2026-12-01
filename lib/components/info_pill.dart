import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';

/// Card compacto "Rótulo: valor" (com ícone opcional) usado nas listas e telas
/// de edição para exibir dados em vez de texto corrido.
class InfoPill extends StatelessWidget {
  const InfoPill({
    super.key,
    this.icon,
    required this.label,
    required this.value,
    this.emphasize = false,
    this.backgroundColor,
    this.foregroundColor,
    this.calculated = false,
    this.total = false,
    this.borderColor,
    this.borderWidth,
    this.fontWeight,
    this.compacto = false,
  });

  /// Card mais baixo (menos espaço em cima e embaixo), como os chips da
  /// Precificação. Usado nos chips de Código/Categoria/dados da categoria.
  final bool compacto;

  /// Peso da fonte (padrão: normal). Ex.: w700 nos chips verde-água dos dados
  /// da categoria, iguais aos da Precificação (texto escuro fino perde nitidez).
  final FontWeight? fontWeight;

  final IconData? icon;
  final String label;
  final String value;
  final bool emphasize;

  /// Valor calculado pelo app (custos, totais, preço calculado...): card ameixa
  /// padrão ([AppStatusColors.calculatedValueBackground]) com texto branco.
  final bool calculated;

  /// Total calculado (conta sobre outros valores calculados): card ameixa com
  /// borda dourado-mel ([AppStatusColors.totalCalculadoBorder]). Implica [calculated].
  final bool total;

  /// Borda opcional (usada pelo destaque de [total]).
  final Color? borderColor;
  final double? borderWidth;

  /// Cores opcionais (ex.: categoria/classificação em azul-ardósia). Sobrepõem o padrão.
  final Color? backgroundColor;
  final Color? foregroundColor;

  /// Azul-ardósia padrão dos cards de Categoria/Classificação.
  static Color get categoria => AppStatusColors.categoriaBackground;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    if (calculated || total) {
      return InfoPill(
        // Valor calculado: sempre o mesmo ícone (papel com "$").
        icon: AppIcons.valorCalculado,
        label: label,
        value: value,
        backgroundColor: AppStatusColors.calculatedValueBackground,
        foregroundColor: AppStatusColors.onCalculatedValue,
        borderColor: total ? AppStatusColors.totalCalculadoBorder : null,
        borderWidth: total ? AppStatusColors.totalCalculadoBorderWidth : null,
      );
    }
    final bg = backgroundColor ??
        (emphasize ? colorScheme.primary.withValues(alpha: 0.10) : colorScheme.surfaceContainerHighest.withValues(alpha: 0.55));
    final fg = foregroundColor ?? (emphasize ? colorScheme.primary : colorScheme.onSurfaceVariant);
    final labelColor = foregroundColor ?? colorScheme.onSurfaceVariant;
    final valueColor = foregroundColor ?? colorScheme.onSurface;
    // Padronização: todos os cards (marrons e coloridos) com fonte de peso normal.
    // Antes w700 (rótulo) / w800 (valor), que ficavam carregados demais.
    final labelWeight = fontWeight ?? FontWeight.normal;
    final valueWeight = fontWeight ?? FontWeight.normal;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: borderColor ?? colorScheme.outlineVariant.withValues(alpha: 0.28),
          width: borderWidth ?? 1,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compacto ? 9 : 10, vertical: compacto ? 4 : 7),
        // Os cards também são usados dentro de FittedBox (largura ilimitada), onde
        // Flexible não é permitido. Com largura limitada (ex.: celular), o valor
        // encolhe com "…" em vez de estourar a borda do card.
        child: LayoutBuilder(
          builder: (context, constraints) {
            final valueText = Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: valueColor, fontWeight: valueWeight),
            );
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: compacto ? 14 : 16, color: fg),
                  SizedBox(width: compacto ? 6 : 8),
                ],
                // Rótulo vazio: só ícone + valor (ex.: celular, onde o rótulo
                // tomava o espaço do valor).
                if (label.isNotEmpty)
                  Text(
                    '$label: ',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(color: labelColor, fontWeight: labelWeight),
                  ),
                if (constraints.maxWidth.isFinite) Flexible(child: valueText) else valueText,
              ],
            );
          },
        ),
      ),
    );
  }
}
