import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/services/acesso/acesso_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Tela de um menu: as funções dele que o perfil do usuário libera
/// (Controle de Acesso, Cadastros, Operacional, Estoque, Relatórios).
class MenuFuncoesPage extends StatelessWidget {
  const MenuFuncoesPage({super.key, required this.chave});

  /// `menu.chave`.
  final String chave;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final menu = context.watch<AppSessionController>().menus.where((m) => m.chave == chave).firstOrNull;
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  // Volta para o menu "Módulos do sistema" (menu lateral).
                  onPressed: () => Scaffold.of(context).openDrawer(),
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: 'Voltar para o menu',
                ),
                AjudaBotao(chave),
              ],
            ),
            Text(menu?.nome ?? 'Menu', style: AppDestaque.tituloTela(context, theme.textTheme.headlineSmall)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              menu == null ? 'Nenhuma função deste menu está liberada no seu perfil de acesso.' : 'Selecione uma opção.',
              style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
            ),
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  if (menu != null)
                    for (final (i, g) in menu.grupos.entries.indexed) ...[
                      if (g.key != null)
                        Padding(
                          padding: EdgeInsets.only(top: i == 0 ? 0 : AppSpacing.md, bottom: AppSpacing.sm),
                          child: Text(
                            g.key!,
                            style: theme.textTheme.titleMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700),
                          ),
                        ),
                      for (final f in g.value)
                        Padding(padding: const EdgeInsets.only(bottom: AppSpacing.sm), child: FuncaoCard(funcao: f)),
                    ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Cartão que abre uma função do sistema.
class FuncaoCard extends StatelessWidget {
  const FuncaoCard({super.key, required this.funcao});

  final FuncaoAcesso funcao;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final app = funcao.app!;
    return InkWell(
      // push(): o voltar (do app e do sistema) retorna a este menu.
      onTap: () => context.push(app.rota),
      borderRadius: BorderRadius.circular(AppRadius.xl),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: AppCardBorder.registro(cs),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 10),
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  border: Border.all(color: cs.primary.withValues(alpha: 0.18)),
                ),
                child: Padding(padding: const EdgeInsets.all(10), child: Icon(app.icone, color: cs.primary, size: 28)),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(funcao.nome, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                    if (app.subtitulo != null) ...[
                      const SizedBox(height: 2),
                      Text(app.subtitulo!, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// Endereço aberto direto sem a função estar liberada no perfil.
class SemAcessoPage extends StatelessWidget {
  const SemAcessoPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Align(
          alignment: Alignment.topCenter,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(AppRadius.xl),
              border: Border.all(color: cs.outline.withValues(alpha: 0.18)),
            ),
            child: Padding(
              padding: AppSpacing.paddingLg,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.lock_rounded, color: cs.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: Text(
                      'Seu perfil de acesso não libera esta função. Fale com o administrador da empresa.',
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
