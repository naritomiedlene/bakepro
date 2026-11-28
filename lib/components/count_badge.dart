import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';

/// Card padrão para contadores de lista ("22 itens", "5 itens filtrados") e
/// indicadores de posição ("1/5", "1–10 de 22").
///
/// Fundo abóbora (terracota da marca, [AppBrandColors.terracotta]) com texto
/// branco em fonte leve. Use sempre este widget em vez de Text solto.
///
/// [outlined]: só a borda terracota, sem fundo — para indicadores repetidos em
/// cada registro (ex.: "12 de 35"), que não devem competir com o contador
/// sólido da lista.
class CountBadge extends StatelessWidget {
  const CountBadge(this.text, {super.key, this.dense = false, this.outlined = false});

  final String text;

  /// Versão menor (ex.: dentro do cabeçalho de um card).
  final bool dense;

  /// Versão contornada (sem fundo).
  final bool outlined;

  /// Texto da versão contornada: terracota mais claro no tema escuro, para
  /// leitura sobre o fundo escuro do card.
  static const _outlinedTextDark = Color(0xFFF38B74);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = outlined ? (isDark ? _outlinedTextDark : AppBrandColors.terracotta) : AppBrandColors.onTerracotta;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: outlined ? null : AppBrandColors.terracotta,
        border: outlined ? Border.all(color: AppBrandColors.terracotta) : null,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? (outlined ? 2 : 4) : 6),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: (dense ? t.labelSmall : t.labelMedium)?.copyWith(
            color: textColor,
            fontWeight: FontWeight.normal,
          ),
        ),
      ),
    );
  }
}
