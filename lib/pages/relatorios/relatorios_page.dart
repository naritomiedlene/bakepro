import 'package:bakepro/nav.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Menu de Relatórios (dentro do AppShell; sem Scaffold próprio).
class RelatoriosPage extends StatelessWidget {
  const RelatoriosPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // Relatórios com custos e lucro: só administradores.
    final admin = context.watch<AppSessionController>().isAdminEmpresa;
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                onPressed: () => Scaffold.of(context).openDrawer(),
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Voltar para o menu',
              ),
            ),
            Text('Relatórios', style: AppDestaque.tituloTela(context, theme.textTheme.headlineSmall)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Selecione um relatório.',
              style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
            ),
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  _RelatorioCard(
                    title: 'Composição de kits',
                    subtitle: 'Produtos, receitas e itens necessários para uma quantidade de kits',
                    icon: Icons.card_giftcard_rounded,
                    onTap: () => context.push(AppRoutes.relatorioComposicaoKits),
                  ),
                  _RelatorioCard(
                    title: 'Faturamento',
                    subtitle: 'Valor vendido no período, por dia, canal de venda e forma de pagamento',
                    icon: Icons.payments_rounded,
                    onTap: () => context.push(AppRoutes.relatorioFaturamento),
                  ),
                  if (admin)
                    _RelatorioCard(
                      title: 'Faturamento e Lucro',
                      subtitle: 'Pedidos do período com status, valor e lucro, do faturamento ao lucro líquido',
                      icon: Icons.trending_up_rounded,
                      onTap: () => context.push(AppRoutes.relatorioFaturamentoLucro),
                    ),
                  if (admin)
                    _RelatorioCard(
                      title: 'Custo, preço e lucro por produto',
                      subtitle: 'Custo de produção, preço calculado e definido, margem da categoria e lucro atual',
                      icon: Icons.price_check_rounded,
                      onTap: () => context.push(AppRoutes.relatorioCustoPrecoProdutos),
                    ),
                  _RelatorioCard(
                    title: 'Doces vendidos',
                    subtitle: 'Quantidade de cada doce e de cada kit vendidos no período',
                    icon: Icons.cookie_rounded,
                    onTap: () => context.push(AppRoutes.relatorioDocesVendidos),
                  ),
                  if (admin)
                    _RelatorioCard(
                      title: 'Variação do frete',
                      subtitle: 'Frete cotado e cobrado pela Lalamove ou Uber em cada entrega, com a variação média',
                      icon: Icons.two_wheeler_rounded,
                      onTap: () => context.push(AppRoutes.relatorioVariacaoFrete),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RelatorioCard extends StatelessWidget {
  const _RelatorioCard({required this.title, required this.subtitle, required this.icon, required this.onTap});

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Icon(icon, color: theme.colorScheme.onPrimaryContainer),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(subtitle, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Icon(Icons.chevron_right_rounded, color: theme.colorScheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
