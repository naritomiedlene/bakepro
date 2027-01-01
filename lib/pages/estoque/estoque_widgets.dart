import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Janela grande do estoque: tela cheia no celular.
class JanelaEstoque extends StatelessWidget {
  const JanelaEstoque({super.key, required this.titulo, this.subtitulo, required this.corpo, this.rodape, this.largura = 720});

  final String titulo;
  final String? subtitulo;
  final Widget corpo;
  final Widget? rodape;
  final double largura;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final conteudo = Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(titulo, style: t.titleLarge),
                    if (subtitulo != null) Text(subtitulo!, style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                  ],
                ),
              ),
              IconButton(tooltip: 'Fechar', icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.of(context).maybePop()),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Expanded(child: corpo),
          if (rodape != null) ...[const SizedBox(height: AppSpacing.sm), rodape!],
        ],
      ),
    );
    if (telaEstreita(context)) return Dialog.fullscreen(child: SafeArea(child: conteudo));
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: largura, maxHeight: MediaQuery.sizeOf(context).height * 0.88),
        child: conteudo,
      ),
    );
  }
}

/// Quantidade com até 4 casas, na unidade do item.
class CampoQuantidade extends StatelessWidget {
  const CampoQuantidade({super.key, required this.controller, required this.rotulo, this.unidade, this.ajuda, this.enabled = true, this.onChanged});

  final TextEditingController controller;
  final String rotulo;
  final String? unidade;

  /// Texto pequeno abaixo do campo.
  final String? ajuda;
  final bool enabled;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        enabled: enabled,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(14)],
        decoration: InputDecoration(labelText: (unidade ?? '').isEmpty ? rotulo : '$rotulo ($unidade)', helperText: ajuda, helperMaxLines: 2),
        onChanged: onChanged,
      );
}

/// Escolhe uma data de validade ou de fabricação. Null = desistiu.
Future<DateTime?> escolherDataEstoque(BuildContext context, {DateTime? inicial, required String titulo, bool futuro = true}) {
  final hoje = DateTime.now();
  final ultima = futuro ? DateTime(hoje.year + 10, 12, 31) : hoje;
  return showDatePicker(
    context: context,
    initialDate: inicial == null || inicial.isAfter(ultima) ? hoje : inicial,
    firstDate: DateTime(hoje.year - 5),
    lastDate: ultima,
    helpText: titulo,
  );
}

/// Carregando, erro com "Tentar novamente" ou o conteúdo.
class CarregandoOuErro extends StatelessWidget {
  const CarregandoOuErro({super.key, required this.carregando, required this.erro, required this.onTentar, required this.child});

  final bool carregando;
  final String? erro;
  final VoidCallback onTentar;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (carregando) return const Center(child: CircularProgressIndicator());
    if (erro == null) return child;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(erro!, textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton(onPressed: onTentar, child: const Text('Tentar novamente')),
        ],
      ),
    );
  }
}
