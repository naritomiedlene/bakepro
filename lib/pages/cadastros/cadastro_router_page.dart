import 'package:bakepro/components/filtro_empresa.dart';
import 'package:bakepro/pages/acesso/menu_funcoes_page.dart';
import 'package:bakepro/pages/cadastros/generic_cadastro_list_page.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';

class CadastroRouterPage extends StatelessWidget {
  const CadastroRouterPage({super.key, this.entity, this.openForm = false});

  final String? entity;
  final bool openForm;

  @override
  Widget build(BuildContext context) {
    final resolved = (entity ?? '').trim();
    if (resolved.isEmpty) return const MenuFuncoesPage(chave: 'cadastros');

    final def = Cadastros.byKey(resolved);
    if (def == null) {
      return _UnknownCadastro(entity: resolved);
    }

    // Permissão: o redirect das rotas (nav.dart) já conferiu o perfil de acesso.
    final lista = GenericCadastroListPage(definition: def, openCreateOnLoad: openForm);
    // Tabelas gerais (iguais para todas as empresas) não têm filtro de empresa.
    if (const {'unidade', 'delivery'}.contains(def.keyName)) return lista;
    return FiltroEmpresa(
      // Estas listas trabalham sempre com uma empresa por vez.
      permiteTodas: !const {'classificacaokit', 'tipoendereco', 'tipoencomenda', 'localestoque'}.contains(def.keyName),
      child: lista,
    );
  }
}

class _UnknownCadastro extends StatelessWidget {
  const _UnknownCadastro({required this.entity});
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
            child: Text('Cadastro desconhecido: $entity', style: Theme.of(context).textTheme.bodyLarge),
          ),
        ),
      ),
    );
  }
}
