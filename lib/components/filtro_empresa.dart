import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Combo de empresa no topo da tela, só para o administrador da plataforma
/// (perfil tipo P). A escolha vale para todas as telas até ser trocada.
///
/// Ao trocar, [child] é remontado e carrega os dados da empresa escolhida.
class FiltroEmpresa extends StatelessWidget {
  const FiltroEmpresa({super.key, required this.child, this.permiteTodas = true});

  final Widget child;

  /// false = a tela trabalha com uma empresa por vez (relatórios,
  /// configurações...): sem a opção "Todas as empresas".
  final bool permiteTodas;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<AppSessionController>();
    if (!session.isSuperAdmin) return child;
    return Column(
      children: [
        _ComboEmpresa(permiteTodas: permiteTodas),
        Expanded(child: KeyedSubtree(key: ValueKey('empresa-${session.empresaFiltro}'), child: child)),
      ],
    );
  }
}

class _ComboEmpresa extends StatefulWidget {
  const _ComboEmpresa({required this.permiteTodas});
  final bool permiteTodas;

  @override
  State<_ComboEmpresa> createState() => _ComboEmpresaState();
}

class _ComboEmpresaState extends State<_ComboEmpresa> {
  List<SearchableOption<int?>> _empresas = const [];
  bool _falhou = false;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    try {
      final rows = await SupabaseService.select('empresa', select: 'empresaid,nomefantasia', orderBy: 'nomefantasia');
      if (!mounted) return;
      setState(() {
        _falhou = false;
        _empresas = [
          for (final r in rows)
            SearchableOption<int?>(value: (r['empresaid'] as num).toInt(), label: (r['nomefantasia'] ?? 'Empresa #${r['empresaid']}').toString()),
        ];
      });
    } catch (e) {
      debugPrint('Filtro de empresa: carregar falhou: $e');
      if (mounted) setState(() => _falhou = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<AppSessionController>();
    final todas = widget.permiteTodas && session.todasEmpresas;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SearchableSelectField<int?>(
            value: todas ? null : session.empresaId,
            options: [
              if (widget.permiteTodas) const SearchableOption<int?>(value: null, label: 'Todas as empresas'),
              ..._empresas,
            ],
            hint: _falhou ? 'Não foi possível carregar as empresas' : 'Carregando...',
            onChanged: (id) => session.filtrarEmpresa(
              id,
              nome: _empresas.where((o) => id != null && o.value == id).firstOrNull?.label,
            ),
            decoration: InputDecoration(
              labelText: 'Empresa',
              prefixIcon: const Icon(Icons.apartment_rounded),
              // Em "Todas", o que for incluído entra na empresa do próprio usuário.
              helperText: todas ? 'Para incluir ou alterar dados de uma empresa, escolha-a aqui antes.' : null,
              helperMaxLines: 2,
            ),
          ),
        ),
      ),
    );
  }
}
