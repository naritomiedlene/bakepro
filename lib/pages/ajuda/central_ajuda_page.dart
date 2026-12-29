import 'package:bakepro/ajuda/ajuda_busca.dart';
import 'package:bakepro/ajuda/ajuda_tela.dart';
import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Uma ajuda da lista: a da própria função ou a de um formulário interno dela.
class _Entrada {
  const _Entrada({required this.nome, required this.ajuda, required this.icone, required this.tela, required this.rota});

  final String nome;
  final AjudaTela ajuda;
  final IconData icone;

  /// Tela que o botão "Abrir ..." do painel abre.
  final String tela;
  final String rota;
}

/// Central de Ajuda: todos os textos do botão "?" em um lugar só, com busca.
/// Mostra apenas a ajuda das telas liberadas no perfil do usuário.
class CentralAjudaPage extends StatefulWidget {
  const CentralAjudaPage({super.key});

  @override
  State<CentralAjudaPage> createState() => _CentralAjudaPageState();
}

class _CentralAjudaPageState extends State<CentralAjudaPage> {
  static const _maxTrechos = 3;

  final _buscaCtrl = TextEditingController();

  @override
  void dispose() {
    _buscaCtrl.dispose();
    super.dispose();
  }

  /// Ajudas separadas por menu (ou pelo grupo, quando o menu tem mais de um).
  List<(String, List<_Entrada>)> _secoes(AppSessionController session) {
    final menus = session.menus;
    final visiveis = {for (final m in menus) for (final f in m.funcoes) f.chave};
    // Formulários internos: aparecem logo abaixo da primeira tela liberada que os abre.
    final internas = <String, List<String>>{};
    for (final e in AjudaTextos.internas.entries) {
      final dona = e.value.where(visiveis.contains).firstOrNull;
      if (dona != null) (internas[dona] ??= []).add(e.key);
    }

    final secoes = <(String, List<_Entrada>)>[];
    for (final m in menus) {
      final geral = AjudaTextos.de(m.chave);
      if (geral != null && m.chave == 'cadastros') {
        // Primeiro da lista: é o que serve para quem está começando.
        secoes.insert(0, (geral.titulo, [_Entrada(nome: 'Ordem dos cadastros', ajuda: geral, icone: Icons.flag_rounded, tela: m.nome, rota: m.rota)]));
      }
      final grupos = <(String?, List<_Entrada>)>[];
      for (final g in m.grupos.entries) {
        final entradas = <_Entrada>[];
        for (final f in g.value) {
          final app = f.app!;
          final ajuda = AjudaTextos.de(f.chave);
          if (ajuda != null) entradas.add(_Entrada(nome: f.nome, ajuda: ajuda, icone: app.icone, tela: f.nome, rota: app.rota));
          for (final chave in internas[f.chave] ?? const <String>[]) {
            final interna = AjudaTextos.de(chave);
            if (interna != null) entradas.add(_Entrada(nome: interna.titulo, ajuda: interna, icone: app.icone, tela: f.nome, rota: app.rota));
          }
        }
        if (entradas.isNotEmpty) grupos.add((g.key, entradas));
      }
      // Ajuda geral dos outros menus: no alto da seção do próprio menu.
      if (geral != null && m.chave != 'cadastros' && grupos.isNotEmpty) {
        grupos.first.$2.insert(0, _Entrada(nome: geral.titulo, ajuda: geral, icone: m.app!.icone, tela: m.nome, rota: m.rota));
      }
      for (final (grupo, entradas) in grupos) {
        secoes.add((grupos.length > 1 ? grupo ?? m.nome : m.nome, entradas));
      }
    }
    return secoes;
  }

  void _abrir(_Entrada e, {Object? destaque}) {
    FocusManager.instance.primaryFocus?.unfocus();
    showAjuda(context, e.ajuda, destaque: destaque, rotuloAbrir: 'Abrir ${e.tela}', abrirTela: () => context.push(e.rota));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final secoes = _secoes(context.watch<AppSessionController>());
    final busca = AjudaBusca(_buscaCtrl.text);

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconButton(
              onPressed: () => context.canPop() ? context.pop() : Scaffold.of(context).openDrawer(),
              icon: const Icon(Icons.arrow_back_rounded),
              tooltip: 'Voltar para o menu',
            ),
            Text('Central de Ajuda', style: AppDestaque.tituloTela(context, theme.textTheme.headlineSmall)),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _buscaCtrl,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Qual é a sua dúvida?',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _buscaCtrl.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Limpar busca',
                        onPressed: () => setState(_buscaCtrl.clear),
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: ListView(
                // Volta ao topo quando troca entre a lista e os resultados.
                key: ValueKey(busca.vazia),
                padding: EdgeInsets.zero,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                children: busca.vazia ? _lista(theme, cs, secoes) : _resultados(theme, cs, busca, secoes),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _aviso(ThemeData theme, ColorScheme cs, String texto) =>
      Text(texto, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.4));

  List<Widget> _lista(ThemeData theme, ColorScheme cs, List<(String, List<_Entrada>)> secoes) => [
        if (secoes.isEmpty) _aviso(theme, cs, 'Ainda não há ajuda para as telas liberadas no seu perfil de acesso.'),
        for (final (i, (titulo, entradas)) in secoes.indexed) ...[
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : AppSpacing.md, bottom: AppSpacing.sm),
            child: Text(titulo, style: theme.textTheme.titleMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
          ),
          for (final e in entradas) _AjudaCard(entrada: e, onAbrir: () => _abrir(e)),
        ],
      ];

  List<Widget> _resultados(ThemeData theme, ColorScheme cs, AjudaBusca busca, List<(String, List<_Entrada>)> secoes) {
    final achados = <(_Entrada, AjudaAchado)>[];
    // Nada com todas as palavras: aceita faltar uma, depois duas...
    var faltando = 0;
    for (; faltando <= busca.maxFaltando; faltando++) {
      for (final (_, entradas) in secoes) {
        for (final e in entradas) {
          final a = busca.em(e.nome, e.ajuda, faltando: faltando);
          if (a != null) achados.add((e, a));
        }
      }
      if (achados.isNotEmpty) break;
    }
    final ordem = achados.indexed.toList()..sort((a, b) => a.$2.$2.pontos != b.$2.$2.pontos ? b.$2.$2.pontos - a.$2.$2.pontos : a.$1 - b.$1);
    if (ordem.isEmpty) return [_aviso(theme, cs, 'Nada encontrado. Tente com menos palavras ou com o nome da tela.')];
    return [
      if (faltando > 0)
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: _aviso(theme, cs, 'Nada com todas as palavras. Veja os resultados mais próximos:'),
        ),
      for (final (_, (e, a)) in ordem)
        _AjudaCard(
          entrada: e,
          trechos: a.trechos.take(_maxTrechos).toList(),
          onAbrir: () => _abrir(e),
          onTrecho: (t) => _abrir(e, destaque: t.alvo),
        ),
    ];
  }
}

class _AjudaCard extends StatelessWidget {
  const _AjudaCard({required this.entrada, required this.onAbrir, this.trechos = const [], this.onTrecho});

  final _Entrada entrada;
  final VoidCallback onAbrir;

  /// Só na busca: os trechos encontrados, cada um com o próprio toque.
  final List<AjudaTrecho> trechos;
  final ValueChanged<AjudaTrecho>? onTrecho;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: DecoratedBox(
        decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(AppRadius.xl), border: AppCardBorder.registro(cs)),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: onAbrir,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 12),
                    child: Row(
                      children: [
                        Icon(entrada.icone, color: cs.primary, size: 24),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(entrada.nome, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                              if (trechos.isEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  entrada.ajuda.resumo,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                      ],
                    ),
                  ),
                ),
                for (final a in trechos) ...[
                  Divider(height: 1, color: cs.outline.withValues(alpha: 0.18)),
                  InkWell(
                    onTap: () => onTrecho?.call(a),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(a.titulo, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(a.texto, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.35)),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
