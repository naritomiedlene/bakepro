import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/services/acesso/acesso_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Cadastro de um perfil de acesso ou, com [funcoes], as funções liberadas nele.
class PerfilPage extends StatefulWidget {
  const PerfilPage({super.key, this.perfilId, this.funcoes = false});

  /// true = marca as funções do perfil; false = nome, tipo e situação.
  final bool funcoes;

  /// null = perfil novo.
  final int? perfilId;

  @override
  State<PerfilPage> createState() => _PerfilPageState();
}

class _PerfilPageState extends State<PerfilPage> {
  final _nome = TextEditingController();
  String _tipo = PerfilTipo.usuario;
  bool _ativo = true;
  int? _empresaId;
  String? _empresaNome;

  /// Id gravado: o da rota ou o do perfil incluído nesta tela.
  int? _perfilId;

  List<MenuAcesso> _menus = const [];
  Set<int> _gravadas = const {};
  Set<int> _marcadas = {};

  bool _loading = true;
  bool _salvando = false;
  String? _erroCarga;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _perfilId = widget.perfilId;
    _carregar();
  }

  @override
  void dispose() {
    _nome.dispose();
    super.dispose();
  }

  Future<void> _carregar() async {
    setState(() {
      _loading = true;
      _erroCarga = null;
    });
    try {
      final session = context.read<AppSessionController>();
      final menus = await AcessoService.carregarMenus();
      Map<String, dynamic>? row;
      if (_perfilId != null) {
        row = await SupabaseService.selectSingle(
          'perfil',
          select: '*, empresa:empresaid(nomefantasia), perfilfuncao(funcaoid)',
          filters: {'perfilid': _perfilId},
        );
        if (row == null) throw Exception('Perfil não encontrado.');
      }
      if (!mounted) return;
      setState(() {
        _menus = menus;
        if (row == null) {
          _empresaId = session.empresaId;
          _empresaNome = session.empresaLabel;
        } else {
          _nome.text = row['nome'].toString();
          _tipo = row['tipo'].toString();
          _ativo = row['status'] != 'I';
          _empresaId = (row['empresaid'] as num).toInt();
          _empresaNome = (row['empresa'] as Map?)?['nomefantasia']?.toString();
          _gravadas = {for (final f in row['perfilfuncao'] as List) ((f as Map)['funcaoid'] as num).toInt()};
          _marcadas = {..._gravadas};
        }
      });
    } catch (e) {
      debugPrint('Perfil: carregar falhou: $e');
      if (mounted) setState(() => _erroCarga = 'Não foi possível carregar o perfil.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  bool _permite(FuncaoAcesso f) => PerfilTipo.permite(_tipo, f);
  bool _sempre(FuncaoAcesso f) => _tipo == PerfilTipo.plataforma && PerfilTipo.semprePlataforma.contains(f.chave);
  bool _marcada(FuncaoAcesso f) => _sempre(f) || (_permite(f) && _marcadas.contains(f.id));

  void _marcar(Iterable<FuncaoAcesso> funcoes, bool valor) => setState(() {
        for (final f in funcoes) {
          valor ? _marcadas.add(f.id) : _marcadas.remove(f.id);
        }
      });

  Future<void> _salvar() async {
    final nome = _nome.text.trim();
    if (nome.isEmpty) return setState(() => _erro = 'Preencha: Nome do perfil');
    final empresaId = _empresaId;
    if (empresaId == null) return setState(() => _erro = 'Não foi possível identificar a empresa.');
    final depois = {
      for (final m in _menus)
        for (final f in m.funcoes)
          if (_marcada(f)) f.id,
    };
    if (widget.funcoes && depois.isEmpty) return setState(() => _erro = 'Marque pelo menos uma função.');

    final session = context.read<AppSessionController>();
    setState(() {
      _salvando = true;
      _erro = null;
    });
    try {
      final dados = {'nome': nome, 'tipo': _tipo, 'status': _ativo ? 'A' : 'I'};
      final id = _perfilId;
      if (widget.funcoes) {
        // Só as funções mudam nesta tela.
      } else if (id == null) {
        final novo = await SupabaseConfig.client.from('perfil').insert({...dados, 'empresaid': empresaId}).select('perfilid').single();
        // Se as funções falharem, salvar de novo completa este mesmo perfil.
        _perfilId = (novo['perfilid'] as num).toInt();
      } else {
        final gravados = await SupabaseConfig.client.from('perfil').update(dados).eq('perfilid', id).select('perfilid');
        if (gravados.isEmpty) throw Exception('Nenhuma linha alterada (sem permissão).');
      }
      await AcessoService.salvarFuncoes(perfilId: _perfilId!, empresaId: empresaId, antes: _gravadas, depois: depois);
      // Mudou o próprio perfil: o menu já reflete.
      if (_perfilId == session.perfilId) await session.reloadProfile();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Perfil salvo. Os usuários dele veem a mudança ao entrar de novo ou recarregar a página.'),
      ));
      // Perfil novo: a lista recebe o id e abre as funções dele.
      if (widget.perfilId == null && context.canPop()) {
        context.pop(_perfilId);
      } else {
        _voltar();
      }
    } catch (e) {
      debugPrint('Perfil: salvar falhou: $e');
      if (!mounted) return;
      setState(() => _erro =
          e.toString().contains('uk_perfil_empresa') ? 'Já existe um perfil com este nome nesta empresa.' : 'Não foi possível salvar o perfil.');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  void _voltar() => context.canPop() ? context.pop() : context.go(widget.funcoes ? '/cadastros/perfilfuncao' : '/cadastros/perfil');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(onPressed: _voltar, icon: const Icon(Icons.arrow_back_rounded), tooltip: 'Voltar para os perfis'),
                AjudaBotao(widget.funcoes ? 'perfilfuncao' : 'perfil'),
              ],
            ),
            Text(
              widget.funcoes
                  ? 'Funções do perfil'
                  : widget.perfilId == null
                      ? 'Novo perfil de acesso'
                      : 'Perfil de acesso',
              style: AppDestaque.tituloTela(context, theme.textTheme.headlineSmall),
            ),
            if (_empresaNome != null)
              Text([if (widget.funcoes) _nome.text, _empresaNome!].join(' • '),
                  style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _erroCarga != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_erroCarga!),
                              const SizedBox(height: AppSpacing.sm),
                              OutlinedButton(onPressed: _carregar, child: const Text('Tentar de novo')),
                            ],
                          ),
                        )
                      : _formulario(context),
            ),
            if (!_loading && _erroCarga == null) ...[
              if (_erro != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(_erro!, style: theme.textTheme.bodyMedium?.copyWith(color: cs.error)),
                ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: _salvando ? null : _voltar, child: const Text('Cancelar')),
                  const SizedBox(width: AppSpacing.sm),
                  FilledButton.icon(
                    onPressed: _salvando ? null : _salvar,
                    icon: const Icon(Icons.check_rounded),
                    label: Text(_salvando ? 'Salvando...' : 'Salvar'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _formulario(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.funcoes) {
      return ListView(
        children: [
          Text(PerfilTipo.label(_tipo), style: theme.textTheme.bodyMedium),
          const SizedBox(height: AppSpacing.sm),
          for (final m in _menus)
            if (m.funcoes.isNotEmpty) _menu(context, m),
        ],
      );
    }
    final session = context.watch<AppSessionController>();
    // No próprio perfil, tipo e situação ficam travados: um engano aqui
    // tiraria o acesso de quem está alterando.
    final proprio = _perfilId != null && _perfilId == session.perfilId;
    return ListView(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      children: [
        TextField(
          controller: _nome,
          maxLength: 30,
          decoration: const InputDecoration(labelText: 'Nome do perfil *', prefixIcon: Icon(Icons.badge_rounded)),
        ),
        const SizedBox(height: AppSpacing.sm),
        DropdownButtonFormField<String>(
          value: _tipo,
          isExpanded: true,
          dropdownColor: AppDropdownStyle.menuColor(context),
          borderRadius: AppDropdownStyle.menuRadius,
          style: AppDropdownStyle.menuTextStyle(context),
          items: [
            for (final t in [PerfilTipo.usuario, PerfilTipo.empresa, if (session.isSuperAdmin) PerfilTipo.plataforma])
              DropdownMenuItem(value: t, child: Text(PerfilTipo.label(t), overflow: TextOverflow.ellipsis)),
          ],
          onChanged: proprio ? null : (v) => setState(() => _tipo = v ?? _tipo),
          decoration: InputDecoration(
            labelText: 'Tipo de perfil *',
            prefixIcon: const Icon(Icons.admin_panel_settings_rounded),
            helperText: _tipo == PerfilTipo.plataforma ? 'Enxerga os dados de todas as empresas.' : 'Enxerga só os dados da própria empresa.',
            helperMaxLines: 2,
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Perfil ativo'),
          subtitle: Text(proprio
              ? 'Este é o seu perfil: tipo e situação não podem ser alterados por você.'
              : 'Inativo: os usuários dele ficam sem nenhuma função.'),
          value: _ativo,
          onChanged: proprio ? null : (v) => setState(() => _ativo = v),
        ),
      ],
    );
  }

  Widget _menu(BuildContext context, MenuAcesso m) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final livres = m.funcoes.where((f) => _permite(f) && !_sempre(f)).toList();
    final marcadas = m.funcoes.where(_marcada).length;
    final possiveis = m.funcoes.where(_permite).length;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: cs.outline.withValues(alpha: AppCardBorder.alpha)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            // Marca/desmarca o menu inteiro.
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              tristate: true,
              value: marcadas == 0 ? false : (marcadas == possiveis ? true : null),
              onChanged: livres.isEmpty ? null : (_) => _marcar(livres, marcadas != possiveis),
              title: Text(m.nome, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              secondary: Text('$marcadas de ${m.funcoes.length}', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
            ),
            for (final g in m.grupos.entries) ...[
              if (g.key != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.xl, AppSpacing.sm, AppSpacing.md, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(g.key!, style: theme.textTheme.labelLarge?.copyWith(color: cs.primary)),
                  ),
                ),
              for (final f in g.value)
                CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  dense: true,
                  contentPadding: const EdgeInsets.only(left: AppSpacing.xl, right: AppSpacing.md),
                  value: _marcada(f),
                  onChanged: _permite(f) && !_sempre(f) ? (v) => _marcar([f], v ?? false) : null,
                  title: Text(f.nome, style: theme.textTheme.bodyMedium),
                  subtitle: _sempre(f)
                      ? const Text('Sempre liberada para a plataforma')
                      : _permite(f)
                          ? (f.exibir ? null : const Text('Não aparece no menu'))
                          : Text(PerfilTipo.permite(PerfilTipo.empresa, f) ? 'Só para perfis administrativos' : 'Só para perfis da plataforma'),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
