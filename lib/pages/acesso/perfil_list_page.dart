import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/stacked_list_actions.dart';
import 'package:bakepro/services/acesso/acesso_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Perfis de acesso da empresa (de todas, para o administrador da plataforma
/// sem empresa escolhida no filtro).
class PerfilListPage extends StatefulWidget {
  const PerfilListPage({super.key, this.funcoes = false});

  /// true = tela "Funções do perfil": só escolhe o perfil para marcar as
  /// funções dele; false = cadastro de perfil.
  final bool funcoes;

  @override
  State<PerfilListPage> createState() => _PerfilListPageState();
}

class _PerfilListPageState extends State<PerfilListPage> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final session = context.read<AppSessionController>();
      var q = SupabaseConfig.client
          .from('perfil')
          .select('*, empresa:empresaid(nomefantasia), perfilfuncao(perfilfuncaoid), usuario(usuarioid)');
      if (!session.todasEmpresas) q = q.eq('empresaid', session.empresaId ?? -1);
      final rows = await q.order('empresaid').order('nome');
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      debugPrint('Perfis: carregar falhou: $e');
      if (mounted) setState(() => _error = 'Não foi possível carregar os perfis.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _rota => widget.funcoes ? '/cadastros/perfilfuncao' : '/cadastros/perfil';

  Future<void> _abrir(Object id) async {
    final novo = await context.push<int>('$_rota/$id');
    // Perfil recém-incluído: segue para marcar as funções dele.
    if (novo != null && mounted && context.read<AppSessionController>().podeAcessar('perfilfuncao')) {
      await context.push('/cadastros/perfilfuncao/$novo');
    }
    if (mounted) await _load();
  }

  static int _contagem(Object? v) => v is List ? v.length : 0;

  Future<void> _excluir(Map<String, dynamic> row) async {
    final messenger = ScaffoldMessenger.of(context);
    final usuarios = _contagem(row['usuario']);
    if (usuarios > 0) {
      messenger.showSnackBar(SnackBar(
        content: Text('Perfil em uso por $usuarios ${usuarios == 1 ? 'usuário' : 'usuários'}. Troque o perfil deles antes de excluir.'),
      ));
      return;
    }
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir perfil?',
        recordIdentifier: row['nome'].toString(),
        message: 'O perfil e a lista de funções dele serão excluídos.',
        confirmColor: Theme.of(context).colorScheme.error,
      ),
    );
    if (ok != true) return;
    try {
      await SupabaseService.delete('perfil', filters: {'perfilid': row['perfilid']});
    } catch (e) {
      debugPrint('Perfis: excluir falhou: $e');
      messenger.showSnackBar(const SnackBar(content: Text('Não foi possível excluir o perfil.')));
    }
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final session = context.watch<AppSessionController>();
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
                  onPressed: () => context.canPop() ? context.pop() : context.go(session.rotaDoMenu(widget.funcoes ? 'perfilfuncao' : 'perfil')),
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: 'Voltar para o menu',
                ),
                AjudaBotao(widget.funcoes ? 'perfilfuncao' : 'perfil'),
              ],
            ),
            Text(widget.funcoes ? 'Funções do perfil' : 'Perfil de acesso', style: AppDestaque.tituloTela(context, theme.textTheme.headlineSmall)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              widget.funcoes
                  ? 'Escolha o perfil para marcar as funcionalidades que os usuários dele podem usar.'
                  : 'Cadastro dos perfis. As funcionalidades de cada um são marcadas em "Funções do perfil".',
              style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.funcoes)
                  OutlinedButton.icon(
                    onPressed: _loading ? null : _load,
                    icon: Icon(Icons.refresh_rounded, color: cs.primary),
                    label: Text('Atualizar', style: TextStyle(color: cs.primary)),
                  )
                else
                  StackedListActions(isLoading: _loading, onRefresh: _load, onCreate: () => _abrir('novo')),
                if (!_loading && _error == null) CountBadge(_rows.length == 1 ? '1 perfil' : '${_rows.length} perfis'),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null || _rows.isEmpty
                      ? Center(child: Text(_error ?? 'Nenhum perfil cadastrado.'))
                      : ListView.separated(
                          itemCount: _rows.length,
                          separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
                          itemBuilder: (context, i) => _card(context, _rows[i], session),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> row, AppSessionController session) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tipo = row['tipo']?.toString();
    final usuarios = _contagem(row['usuario']);
    final funcoes = _contagem(row['perfilfuncao']);
    // Perfil da plataforma: só quem é da plataforma altera (regra do banco).
    final podeAlterar = tipo != PerfilTipo.plataforma || session.isSuperAdmin;
    return InkWell(
      onTap: podeAlterar ? () => _abrir(row['perfilid'] as Object) : null,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: AppCardBorder.registro(cs),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(row['nome'].toString(), style: AppDestaque.nomeRegistro(context, theme.textTheme.titleMedium)),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (session.todasEmpresas) ((row['empresa'] as Map?)?['nomefantasia'] ?? 'Empresa #${row['empresaid']}').toString(),
                        PerfilTipo.label(tipo),
                        '$funcoes ${funcoes == 1 ? 'função' : 'funções'}',
                        '$usuarios ${usuarios == 1 ? 'usuário' : 'usuários'}',
                        if (row['status'] == 'I') 'Inativo',
                      ].join(' • '),
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (podeAlterar && widget.funcoes)
                Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant)
              else if (podeAlterar)
                IconButton(
                  onPressed: () => _excluir(row),
                  icon: Icon(Icons.delete_outline_rounded, color: cs.error),
                  tooltip: 'Excluir',
                )
              else
                const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.lock_rounded, size: 20)),
            ],
          ),
        ),
      ),
    );
  }
}
