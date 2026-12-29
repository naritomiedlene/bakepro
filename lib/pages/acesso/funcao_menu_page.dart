import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/services/acesso/acesso_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Funcionalidades do sistema: em qual menu cada uma aparece, com que nome,
/// grupo e ordem. Vale para todas as empresas (só administrador da plataforma).
class FuncaoMenuPage extends StatefulWidget {
  const FuncaoMenuPage({super.key});

  @override
  State<FuncaoMenuPage> createState() => _FuncaoMenuPageState();
}

class _FuncaoMenuPageState extends State<FuncaoMenuPage> {
  List<MenuAcesso> _menus = const [];
  bool _loading = true;
  bool _gravando = false;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    try {
      final menus = await AcessoService.carregarMenus();
      if (mounted) {
        setState(() {
          _menus = menus;
          _erro = null;
        });
      }
    } catch (e) {
      debugPrint('Funcionalidades: carregar falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar as funcionalidades.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Grava, relê a lista e atualiza o menu lateral de quem está usando.
  Future<void> _gravar(Future<void> Function() acao, String erro) async {
    if (_gravando) return;
    final session = context.read<AppSessionController>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _gravando = true);
    try {
      await acao();
      await session.reloadProfile();
    } catch (e) {
      debugPrint('Funcionalidades: gravar falhou: $e');
      messenger.showSnackBar(SnackBar(content: Text(erro)));
    }
    await _carregar();
    if (mounted) setState(() => _gravando = false);
  }

  Future<void> _editar(MenuAcesso menu, FuncaoAcesso f) async {
    final r = await showDialog<_Edicao>(
      context: context,
      builder: (_) => _FuncaoDialog(menus: _menus, menu: menu, funcao: f),
    );
    if (r == null || !mounted) return;
    // Mudou de menu ou de grupo: entra no fim do destino.
    final destino = _menus.firstWhere((m) => m.id == r.menuId);
    final mudouLugar = r.menuId != menu.id || r.grupo != f.grupo;
    final ordem = mudouLugar ? destino.funcoes.fold(0, (int a, x) => x.ordem > a ? x.ordem : a) + 10 : f.ordem;
    await _gravar(
      () => AcessoService.salvarFuncao(f.id, {
        'nome': r.nome,
        'menuid': r.menuId,
        'grupo': r.grupo,
        'exibirmenu': r.exibir,
        'ordem': ordem,
      }),
      'Não foi possível salvar a funcionalidade.',
    );
  }

  /// Troca de lugar com a vizinha do mesmo grupo e renumera o menu.
  Future<void> _mover(MenuAcesso menu, List<FuncaoAcesso> grupo, int i, int passo) async {
    final novo = [...grupo];
    final f = novo.removeAt(i);
    novo.insert(i + passo, f);
    final todas = [
      for (final g in menu.grupos.entries) ...(g.key == f.grupo ? novo : g.value),
    ];
    await _gravar(() async {
      for (final (n, x) in todas.indexed) {
        final ordem = (n + 1) * 10;
        if (x.ordem != ordem) await AcessoService.salvarFuncao(x.id, {'ordem': ordem});
      }
    }, 'Não foi possível mudar a ordem.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final total = _menus.fold(0, (int a, m) => a + m.funcoes.length);
    // Banco ainda sem as colunas desta tela.
    final semSql = _menus.any((m) => m.id < 0);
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
                  onPressed: () => context.canPop() ? context.pop() : context.go(context.read<AppSessionController>().rotaDoMenu('funcao')),
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: 'Voltar para o menu',
                ),
                const AjudaBotao('funcao'),
              ],
            ),
            Text('Funcionalidades e menus', style: AppDestaque.tituloTela(context, theme.textTheme.headlineSmall)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Defina em qual menu cada funcionalidade aparece, o nome e a ordem. Vale para todas as empresas; quem pode usar é definido em "Funções do perfil".',
              style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
            ),
            const SizedBox(height: AppSpacing.sm),
            if (!_loading && _erro == null) CountBadge('$total funcionalidades'),
            const SizedBox(height: AppSpacing.xs),
            SizedBox(height: 4, child: _gravando ? const LinearProgressIndicator() : null),
            const SizedBox(height: AppSpacing.xs),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _erro != null || semSql
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_erro ?? 'Rode o arquivo sql/menu_fixo.sql no Supabase para usar esta tela.', textAlign: TextAlign.center),
                              const SizedBox(height: AppSpacing.sm),
                              OutlinedButton(onPressed: _carregar, child: const Text('Tentar de novo')),
                            ],
                          ),
                        )
                      : ListView(children: [for (final m in _menus) _menu(context, m)]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _menu(BuildContext context, MenuAcesso m) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Material(
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: cs.outline.withValues(alpha: AppCardBorder.alpha)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
              child: Row(
                children: [
                  Icon(m.app?.icone ?? Icons.folder_outlined, color: cs.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(child: Text(m.nome, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                  Text('${m.funcoes.length}', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            if (m.funcoes.isEmpty)
              Padding(
                padding: AppSpacing.paddingMd,
                child: Text('Nenhuma funcionalidade: este menu não aparece.', style: theme.textTheme.bodySmall),
              ),
            for (final g in m.grupos.entries) ...[
              if (g.key != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, 0),
                  child: Text(g.key!, style: theme.textTheme.labelLarge?.copyWith(color: cs.primary)),
                ),
              for (final (i, f) in g.value.indexed) _funcao(context, m, g.value, i, f),
            ],
            const SizedBox(height: AppSpacing.xs),
          ],
        ),
      ),
    );
  }

  Widget _funcao(BuildContext context, MenuAcesso m, List<FuncaoAcesso> grupo, int i, FuncaoAcesso f) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return InkWell(
      onTap: _gravando ? null : () => _editar(m, f),
      child: Padding(
        padding: const EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.xs),
        child: Row(
          children: [
            Icon(f.app?.icone ?? Icons.help_outline_rounded, size: 20, color: f.exibir ? cs.onSurfaceVariant : cs.outline),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(f.nome, style: theme.textTheme.bodyMedium?.copyWith(color: f.exibir ? null : cs.outline)),
                  if (!f.exibir) Text('Não aparece no menu', style: theme.textTheme.bodySmall?.copyWith(color: cs.outline)),
                ],
              ),
            ),
            IconButton(
              onPressed: _gravando || i == 0 ? null : () => _mover(m, grupo, i, -1),
              icon: const Icon(Icons.arrow_upward_rounded, size: 20),
              tooltip: 'Subir',
            ),
            IconButton(
              onPressed: _gravando || i == grupo.length - 1 ? null : () => _mover(m, grupo, i, 1),
              icon: const Icon(Icons.arrow_downward_rounded, size: 20),
              tooltip: 'Descer',
            ),
            IconButton(
              onPressed: _gravando ? null : () => _editar(m, f),
              icon: Icon(Icons.edit_rounded, size: 20, color: cs.primary),
              tooltip: 'Alterar',
            ),
          ],
        ),
      ),
    );
  }
}

typedef _Edicao = ({String nome, int menuId, String? grupo, bool exibir});

class _FuncaoDialog extends StatefulWidget {
  const _FuncaoDialog({required this.menus, required this.menu, required this.funcao});

  final List<MenuAcesso> menus;
  final MenuAcesso menu;
  final FuncaoAcesso funcao;

  @override
  State<_FuncaoDialog> createState() => _FuncaoDialogState();
}

class _FuncaoDialogState extends State<_FuncaoDialog> {
  late final _nome = TextEditingController(text: widget.funcao.nome);
  late final _grupo = TextEditingController(text: widget.funcao.grupo ?? '');
  late int _menuId = widget.menu.id;
  late bool _exibir = widget.funcao.exibir;
  String? _erro;

  @override
  void dispose() {
    _nome.dispose();
    _grupo.dispose();
    super.dispose();
  }

  Iterable<String> get _gruposDoMenu => widget.menus.firstWhere((m) => m.id == _menuId).grupos.keys.nonNulls;

  void _salvar() {
    final nome = _nome.text.trim();
    if (nome.isEmpty) return setState(() => _erro = 'Informe o nome.');
    final grupo = _grupo.text.trim();
    Navigator.of(context).pop<_Edicao>((nome: nome, menuId: _menuId, grupo: grupo.isEmpty ? null : grupo, exibir: _exibir));
  }

  @override
  Widget build(BuildContext context) {
    // Escondida, ninguém mais chegaria a esta tela para desfazer.
    final propria = widget.funcao.chave == 'funcao';
    return AlertDialog(
      scrollable: true,
      title: const Text('Funcionalidade no menu'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nome,
              maxLength: 40,
              decoration: InputDecoration(labelText: 'Nome *', errorText: _erro),
            ),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<int>(
              value: _menuId,
              isExpanded: true,
              dropdownColor: AppDropdownStyle.menuColor(context),
              borderRadius: AppDropdownStyle.menuRadius,
              style: AppDropdownStyle.menuTextStyle(context),
              items: [
                for (final m in widget.menus) DropdownMenuItem(value: m.id, child: Text(m.nome, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() {
                if (v == null || v == _menuId) return;
                _menuId = v;
                // O grupo é do menu: no outro menu, começa sem grupo.
                _grupo.text = v == widget.menu.id ? widget.funcao.grupo ?? '' : '';
              }),
              decoration: const InputDecoration(labelText: 'Menu *'),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _grupo,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: 'Grupo',
                helperText: 'Subtítulo dentro do menu (opcional).',
                counterText: '',
              ),
            ),
            if (_gruposDoMenu.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final g in _gruposDoMenu) ActionChip(label: Text(g), onPressed: () => setState(() => _grupo.text = g)),
                  ],
                ),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Exibir no menu'),
              subtitle: propria ? const Text('Esta tela precisa ficar visível.') : null,
              value: _exibir,
              onChanged: propria ? null : (v) => setState(() => _exibir = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        FilledButton(onPressed: _salvar, child: const Text('Salvar')),
      ],
    );
  }
}
