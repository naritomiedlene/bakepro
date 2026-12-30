import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';

/// Tela estreita (celular), como no resto do app.
bool telaEstreita(BuildContext context) => MediaQuery.sizeOf(context).width < 600;

/// "sáb, 14/03/2027".
String dataComSemana(DateTime d) =>
    '${const ['seg', 'ter', 'qua', 'qui', 'sex', 'sáb', 'dom'][d.weekday - 1]}, ${formatarDataBr(d)}';

/// Cor dos avisos (laranja, legível no tema claro e no escuro).
Color corAviso(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? AppStatusColors.materiaisActionDark : AppStatusColors.materiaisActionLight;

/// Cor do lembrete que não impede nada (verde).
Color corLembrete(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? AppStatusColors.sellingPriceDefinedDark : AppStatusColors.sellingPriceDefinedLight;

/// Cor do que está atrasado.
Color corAtraso(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? AppStatusColors.receberAtrasadoDark : AppStatusColors.receberAtrasadoLight;

/// Selo pequeno com contorno (status, situação do pagamento).
class SeloEncomenda extends StatelessWidget {
  const SeloEncomenda({super.key, required this.icon, required this.texto, required this.cor});

  /// Status da encomenda.
  SeloEncomenda.status(BuildContext context, String? status, {super.key})
      : icon = EncomendaCodigos.statusIcon(status),
        texto = EncomendaCodigos.statusLabel(status),
        cor = EncomendaCodigos.statusColor(context, status);

  final IconData icon;
  final String texto;
  final Color cor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: cor.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: cor),
          const SizedBox(width: 4),
          Flexible(
            child: Text(texto, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cor, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

/// Faixa de aviso: não impede de continuar.
class AvisoEncomenda extends StatelessWidget {
  const AvisoEncomenda(this.texto, {super.key, this.icon = Icons.warning_amber_rounded, this.acao});

  final String texto;
  final IconData icon;
  final Widget? acao;

  @override
  Widget build(BuildContext context) {
    final cor = corAviso(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.sm),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: cor.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          Icon(icon, color: cor, size: 20),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(texto, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cor))),
          if (acao != null) acao!,
        ],
      ),
    );
  }
}

/// Campo de data (toque abre o calendário).
class CampoDataEncomenda extends StatelessWidget {
  const CampoDataEncomenda({super.key, required this.rotulo, required this.texto, required this.onTap, this.onLimpar});

  final String rotulo;

  /// Vazio = sem data.
  final String texto;
  final VoidCallback? onTap;
  final VoidCallback? onLimpar;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InputDecorator(
          isEmpty: texto.isEmpty,
          decoration: InputDecoration(
            labelText: rotulo,
            enabled: onTap != null,
            suffixIcon: onLimpar != null && texto.isNotEmpty && onTap != null
                ? IconButton(tooltip: 'Limpar data', icon: const Icon(Icons.close_rounded), onPressed: onLimpar)
                : const Icon(Icons.event_rounded),
          ),
          child: texto.isEmpty ? null : Text(texto, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );
}

/// Escolhe o dia e, em seguida, a hora. Null = desistiu.
Future<DateTime?> escolherDataHora(BuildContext context, {DateTime? inicial, required String assunto}) async {
  final agora = DateTime.now();
  final dia = await showDatePicker(
    context: context,
    initialDate: inicial ?? agora,
    firstDate: DateTime(agora.year - 1),
    lastDate: DateTime(agora.year + 3, 12, 31),
    helpText: 'Data $assunto',
  );
  if (dia == null || !context.mounted) return null;
  final hora = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(inicial ?? DateTime(agora.year, 1, 1, 14)),
    helpText: 'Hora $assunto • ${dataComSemana(dia)}',
  );
  return hora == null ? null : DateTime(dia.year, dia.month, dia.day, hora.hour, hora.minute);
}

/// Pergunta de sim ou não.
Future<bool> confirmarEncomenda(BuildContext context, {required String titulo, required String texto, String confirmar = 'Confirmar'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(titulo),
        content: Text(texto),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(confirmar)),
        ],
      ),
    ) ??
    false;
