import 'package:bakepro/pages/acesso/menu_funcoes_page.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Tela inicial: saudação e atalhos para o trabalho do dia a dia.
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  /// Funções com atalho, na ordem da tela; só aparecem as liberadas no perfil.
  static const _atalhos = ['pedido', 'encomenda', 'compra', 'precificacao_produtos'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final session = context.watch<AppSessionController>();
    final menus = session.menus;
    final funcoes = {
      for (final m in menus)
        for (final f in m.funcoes) f.chave: f,
    };
    final atalhos = [for (final chave in _atalhos) if (funcoes[chave] case final f?) f];
    final nome = session.profile?.nome.trim() ?? '';
    final texto = menus.isEmpty
        ? 'Nenhuma função está liberada para você. Peça ao administrador da empresa para conferir o seu perfil de acesso.'
        : atalhos.isEmpty
            ? 'Abra o menu, no alto da tela, para começar.'
            : 'O que você quer fazer agora? As outras telas estão no menu, no alto.';

    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: AppSpacing.paddingLg,
            children: [
              Text(nome.isEmpty ? 'Olá!' : 'Olá, $nome!', style: AppDestaque.tituloTela(context, theme.textTheme.headlineSmall)),
              const SizedBox(height: AppSpacing.xs),
              Text(texto, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35)),
              const SizedBox(height: AppSpacing.lg),
              for (final f in atalhos) Padding(padding: const EdgeInsets.only(bottom: AppSpacing.sm), child: FuncaoCard(funcao: f)),
            ],
          ),
        ),
      ),
    );
  }
}
