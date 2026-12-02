import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Configurações: setup do comportamento das funcionalidades, por empresa
/// (menu de Cadastros operacionais; somente administradores A/E).
/// Cada opção é gravada ao ligar/desligar.
class ConfiguracoesPage extends StatefulWidget {
  const ConfiguracoesPage({super.key});

  @override
  State<ConfiguracoesPage> createState() => _ConfiguracoesPageState();
}

class _ConfiguracoesPageState extends State<ConfiguracoesPage> {
  bool _carregando = true;
  final Map<String, bool> _valores = {};
  final Set<String> _salvando = {};

  static const _chaves = [
    ConfiguracaoService.fornecedorCnpjObrigatorio,
    ConfiguracaoService.fornecedorRazaoSocialObrigatoria,
  ];

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    // A primeira leitura recarrega do banco; as demais usam o cache já atualizado.
    final valores = <String, bool>{};
    for (final (i, chave) in _chaves.indexed) {
      valores[chave] = await ConfiguracaoService.lerBool(empresaId, chave, forcar: i == 0);
    }
    if (!mounted) return;
    setState(() {
      _valores.addAll(valores);
      _carregando = false;
    });
  }

  Future<void> _alterar(String chave, bool valor) async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final anterior = _valores[chave];
    setState(() {
      _valores[chave] = valor;
      _salvando.add(chave);
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ConfiguracaoService.gravarBool(empresaId, chave, valor);
      messenger.showSnackBar(const SnackBar(content: Text('Configuração salva.')));
    } catch (e) {
      debugPrint('ConfiguracoesPage: falha ao gravar $chave=$valor: $e');
      if (mounted) setState(() => _valores[chave] = anterior ?? !valor);
      messenger.showSnackBar(const SnackBar(content: Text('Não foi possível salvar a configuração.')));
    } finally {
      if (mounted) setState(() => _salvando.remove(chave));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final session = context.watch<AppSessionController>();

    Widget corpo;
    if (!session.isAdminEmpresa) {
      corpo = Text(
        'Somente administradores podem alterar as configurações.',
        style: Theme.of(context).textTheme.bodyLarge,
      );
    } else if (_carregando) {
      corpo = const Center(child: Padding(padding: AppSpacing.paddingLg, child: CircularProgressIndicator()));
    } else {
      corpo = ListView(
        padding: EdgeInsets.zero,
        children: [
          _SecaoConfiguracao(
            icon: Icons.local_shipping_rounded,
            titulo: 'Cadastro de Fornecedor',
            opcoes: [
              _opcao(
                ConfiguracaoService.fornecedorCnpjObrigatorio,
                'CNPJ obrigatório',
                'Ligado: o campo CNPJ aparece no cadastro e na edição do fornecedor (pessoa jurídica) e precisa ser preenchido. '
                    'Desligado: o campo não aparece.',
              ),
              _opcao(
                ConfiguracaoService.fornecedorRazaoSocialObrigatoria,
                'Razão social obrigatória',
                'Ligado: o campo Razão social aparece no cadastro e na edição do fornecedor e precisa ser preenchido. '
                    'Desligado: o campo não aparece.',
              ),
            ],
          ),
        ],
      );
    }

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                onPressed: () => context.canPop() ? context.pop() : context.go('/cadastros-operacional'),
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Voltar para o menu de Cadastros operacionais',
              ),
            ),
            Text('Configurações', style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.headlineSmall)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Defina como as funcionalidades se comportam para a sua empresa. As alterações são salvas na hora.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
            ),
            const SizedBox(height: AppSpacing.md),
            Expanded(child: corpo),
          ],
        ),
      ),
    );
  }

  Widget _opcao(String chave, String titulo, String descricao) {
    final salvando = _salvando.contains(chave);
    return SwitchListTile(
      value: _valores[chave] ?? true,
      onChanged: salvando ? null : (v) => _alterar(chave, v),
      title: Text(titulo, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Padding(padding: const EdgeInsets.only(top: 2), child: Text(descricao)),
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
    );
  }
}

class _SecaoConfiguracao extends StatelessWidget {
  const _SecaoConfiguracao({required this.icon, required this.titulo, required this.opcoes});

  final IconData icon;
  final String titulo;
  final List<Widget> opcoes;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Material (e não DecoratedBox) para o efeito de toque dos SwitchListTile aparecer.
    return Material(
      color: cs.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
        side: BorderSide(color: cs.outline.withValues(alpha: AppCardBorder.alpha), width: AppCardBorder.width),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.xs, AppSpacing.md, AppSpacing.xs),
              child: Row(
                children: [
                  Icon(icon, color: cs.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      titulo,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            for (final (i, o) in opcoes.indexed) ...[
              if (i > 0) Divider(height: 1, indent: AppSpacing.md, endIndent: AppSpacing.md, color: cs.outline.withValues(alpha: 0.2)),
              o,
            ],
          ],
        ),
      ),
    );
  }
}
