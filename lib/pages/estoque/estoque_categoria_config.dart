import 'package:bakepro/pages/estoque/estoque_configurar_dialog.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Configurações > Controle de estoque: mínimo, conservação e prazos de todos os
/// produtos de uma categoria de uma vez.
class EstoqueCategoriaConfig extends StatefulWidget {
  const EstoqueCategoriaConfig({super.key});

  @override
  State<EstoqueCategoriaConfig> createState() => _EstoqueCategoriaConfigState();
}

class _EstoqueCategoriaConfigState extends State<EstoqueCategoriaConfig> {
  bool _abrindo = false;
  String? _aviso;
  bool _erro = false;

  static String _produtos(int n) => n == 1 ? '1 produto' : '$n produtos';

  Future<void> _abrir() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null || _abrindo) return;
    setState(() {
      _abrindo = true;
      _aviso = null;
    });
    final categorias = <String, List<EstoqueLinha>>{};
    var falhou = false;
    try {
      for (final e in await EstoqueService.listar(empresaId, produtos: true)) {
        if (e.ativo) (categorias[e.grupo] ??= []).add(e);
      }
    } catch (e) {
      debugPrint('Configurações: carregar as categorias do estoque falhou: $e');
      falhou = true;
    }
    if (!mounted) return;
    setState(() {
      _abrindo = false;
      _erro = falhou;
      if (falhou) {
        _aviso = 'Não foi possível carregar os produtos agora.';
      } else if (categorias.isEmpty) {
        _aviso = 'Nenhum produto fabricado ativo.';
      }
    });
    if (categorias.isEmpty) return;

    final nomes = categorias.keys.toList()..sort((a, b) => semAcentoMinusculo(a).compareTo(semAcentoMinusculo(b)));
    final categoria = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Qual categoria?'),
        children: [
          for (final c in nomes)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(c),
              subtitle: Text('${_produtos(categorias[c]!.length)} • '
                  '${{for (final e in categorias[c]!) e.conservacaoComPrazo}.length == 1 ? categorias[c]!.first.conservacaoComPrazo : 'Conservação ou prazo diferente'}'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).pop(c),
            ),
        ],
      ),
    );
    if (categoria == null || !mounted) return;
    final linhas = categorias[categoria]!..sort((a, b) => semAcentoMinusculo(a.nome).compareTo(semAcentoMinusculo(b.nome)));
    if (await mostrarConfigurarCategoria(context, empresaId: empresaId, categoria: categoria, linhas: linhas) && mounted) {
      setState(() => _aviso = '$categoria: configuração salva em ${_produtos(linhas.length)}.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.md, AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Configurar produtos por categoria', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            'Define de uma vez o estoque mínimo, a conservação e os prazos de validade de todos os produtos de uma categoria, como Macaron. '
            'Depois, dá para mudar um produto só em Estoque de Produtos.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: _abrindo ? null : _abrir,
            icon: const Icon(Icons.tune_rounded),
            label: Text(_abrindo ? 'Carregando…' : 'Escolher categoria'),
          ),
          if (_aviso != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_aviso!, style: t.bodySmall?.copyWith(color: _erro ? cs.error : cs.primary, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }
}
