import 'package:bakepro/pages/compras/compra/compra_list_page.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class ComprasRouterPage extends StatelessWidget {
  const ComprasRouterPage({super.key, this.entity});

  final String? entity;

  @override
  Widget build(BuildContext context) {
    final resolved = (entity ?? '').trim();
    // Compras tem uma só rotina: o menu entra direto na lista de compras.
    if (resolved.isEmpty) return const CompraListPage();

    // Fornecedor passou para Cadastros básicos; link antigo leva para lá.
    if (resolved == 'fornecedor') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.go('/cadastros/fornecedor');
      });
      return const SizedBox.shrink();
    }

    if (resolved == 'compra') {
      return const CompraListPage();
    }

    return _UnknownCompras(entity: resolved);
  }
}

class _UnknownCompras extends StatelessWidget {
  const _UnknownCompras({required this.entity});
  final String entity;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(AppRadius.xl),
            border: Border.all(color: cs.outline.withValues(alpha: 0.18)),
          ),
          child: Padding(
            padding: AppSpacing.paddingLg,
            child: Text('Área desconhecida: $entity', style: Theme.of(context).textTheme.bodyLarge),
          ),
        ),
      ),
    );
  }
}
