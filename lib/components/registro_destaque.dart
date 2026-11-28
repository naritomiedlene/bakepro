import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';

/// Comportamento padrão das listas do app para o registro editado:
///
/// - Ao abrir um registro para edição ([marcarRegistroEditado]) ele passa a
///   ficar em destaque (borda laranja) ao voltar para a lista — salvando ou
///   cancelando — até a próxima ação do usuário na lista (clique, toque ou
///   rolagem), quando o destaque sai só redesenhando ([envolverListaComLimpeza]).
/// - O card do último registro editado recebe uma chave estável
///   ([chaveDoRegistro]): ela não muda quando o destaque sai (trocar a chave no
///   meio de um clique recria o card e o clique se perde) e permite rolar até
///   ele depois de recarregar ([mostrarRegistroEditado]).
///
/// Mesma regra da lista genérica de cadastros (GenericCadastroListPage).
mixin RegistroDestaqueMixin<T extends StatefulWidget> on State<T> {
  Object? _registroEmDestaqueId;
  Object? _ultimoRegistroEditadoId;
  final GlobalKey _registroEditadoKey = GlobalKey(debugLabel: 'registroEditado');

  /// Marca o registro aberto para edição (chame no clique em editar/abrir).
  void marcarRegistroEditado(Object? id) {
    if (id == null || !mounted) return;
    setState(() {
      _registroEmDestaqueId = id;
      _ultimoRegistroEditadoId = id;
    });
  }

  /// Tira o destaque sem recarregar a lista.
  void limparDestaque() {
    if (!mounted || _registroEmDestaqueId == null) return;
    setState(() => _registroEmDestaqueId = null);
  }

  bool registroEmDestaque(Object? id) => id != null && id == _registroEmDestaqueId;

  /// Chave do card do registro [id] (só o último editado recebe chave).
  Key? chaveDoRegistro(Object? id) => id != null && id == _ultimoRegistroEditadoId ? _registroEditadoKey : null;

  /// Depois de voltar/recarregar: rola até o registro editado se ele não
  /// estiver todo visível (por exemplo, mudou de lugar na ordem).
  void mostrarRegistroEditado() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _registroEditadoKey.currentContext;
      if (!mounted || ctx == null || _registroEmDestaqueId == null) return;
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      Scrollable.ensureVisible(ctx, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
    });
  }

  /// Envolve a lista: o primeiro clique/toque/rolagem tira o destaque.
  /// Cliques dentro de formulários sobrepostos não chegam aqui.
  Widget envolverListaComLimpeza(Widget child) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => limparDestaque(),
        onPointerSignal: (_) => limparDestaque(),
        onPointerPanZoomStart: (_) => limparDestaque(),
        child: child,
      );
}

/// Visual padrão do card de registro nas listas, com o destaque do registro
/// editado (borda laranja [AppDestaque] e fundo levemente tingido).
BoxDecoration registroCardDecoration(BuildContext context, {bool destaque = false, Color? color}) {
  final cs = Theme.of(context).colorScheme;
  final base = color ?? cs.surface;
  final laranja = AppDestaque.cor(context);
  return BoxDecoration(
    color: destaque ? Color.alphaBlend(laranja.withValues(alpha: 0.10), base) : base,
    borderRadius: BorderRadius.circular(AppRadius.xl),
    border: destaque ? Border.all(color: laranja, width: 1.5) : Border.all(color: cs.outline.withValues(alpha: 0.14)),
  );
}

/// Posição do registro na lista exibida ("12 de 35"): card contornado no
/// estilo do contador, para não competir com ele.
class PosicaoBadge extends StatelessWidget {
  const PosicaoBadge({super.key, required this.posicao, required this.total});

  /// Posição a partir de 1.
  final int posicao;
  final int total;

  @override
  Widget build(BuildContext context) => CountBadge('$posicao de $total', dense: true, outlined: true);
}

/// Botões de ação (editar/excluir...) com a posição logo abaixo, alinhados à
/// direita — padrão das listas em que o registro tem mais de uma linha.
class AcoesComPosicao extends StatelessWidget {
  const AcoesComPosicao({super.key, required this.acoes, required this.posicao, required this.total});

  final List<Widget> acoes;
  final int posicao;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: acoes),
        const SizedBox(height: 6),
        PosicaoBadge(posicao: posicao, total: total),
      ],
    );
  }
}
