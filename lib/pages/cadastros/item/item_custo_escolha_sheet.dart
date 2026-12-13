import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/item_custo_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Escolha do custo que vai para as receitas, entre os três custos do item:
/// último (da compra), médio ponderado (N dias) e anterior (o que estava em
/// uso). Abre depois de lançar/alterar/excluir item de compra (só os itens
/// com "custo a revisar") e pela tela do Item (sempre).
/// Devolve true se algum custo foi aplicado ou confirmado.
class ItemCustoEscolhaSheet extends StatefulWidget {
  const ItemCustoEscolhaSheet({super.key, required this.itens, this.titulo});

  final List<Map<String, dynamic>> itens;
  final String? titulo;

  /// Depois de mexer em itens de compra: abre só se algum ficou "a revisar".
  static Future<bool> abrirSeHouverRevisao(BuildContext context, Iterable<int> itemIds) async {
    List<Map<String, dynamic>> itens;
    try {
      itens = await ItemCustoService.carregarARevisar(itemIds);
    } catch (e) {
      debugPrint('Carregar custos a revisar falhou: $e');
      return false;
    }
    if (itens.isEmpty || !context.mounted) return false;
    return abrir(context, itens, titulo: itens.length == 1 ? 'Custo do item mudou' : 'Custos dos itens mudaram');
  }

  /// Tela do Item: escolher o custo a qualquer momento.
  static Future<bool> abrirItem(BuildContext context, int itemId) async {
    List<Map<String, dynamic>> itens;
    try {
      itens = await ItemCustoService.carregar([itemId]);
    } catch (e) {
      debugPrint('Carregar custos do item $itemId falhou: $e');
      return false;
    }
    if (itens.isEmpty || !context.mounted) return false;
    return abrir(context, itens, titulo: 'Custo usado nas receitas');
  }

  static Future<bool> abrir(BuildContext context, List<Map<String, dynamic>> itens, {String? titulo}) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (_) => ItemCustoEscolhaSheet(itens: itens, titulo: titulo),
    );
    return ok == true;
  }

  @override
  State<ItemCustoEscolhaSheet> createState() => _ItemCustoEscolhaSheetState();
}

class _ItemCustoEscolhaSheetState extends State<ItemCustoEscolhaSheet> {
  /// Escolha por item: 'U', 'M', 'A' ou 'K' (manter o atual).
  final Map<int, String> _escolha = {};
  Map<int, int> _receitas = const {};
  int? _dias;
  bool _aplicando = false;
  String? _erro;

  @override
  void initState() {
    super.initState();
    for (final r in widget.itens) {
      final id = (r['itemid'] as num?)?.toInt();
      if (id == null) continue;
      // Item a revisar: sugere o último custo; senão, manter o atual.
      final revisar = r['custorevisar'] == true;
      _escolha[id] = (revisar && ItemCustoService.valor(r, 'custoultimo') != null) ? 'U' : 'K';
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _carregarExtras());
  }

  Future<void> _carregarExtras() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    try {
      final dias = await ConfiguracaoService.lerCustoMedioDias(empresaId);
      final receitas = await ItemCustoService.contarReceitas(_escolha.keys);
      if (!mounted) return;
      setState(() {
        _dias = dias;
        _receitas = receitas;
      });
    } catch (e) {
      debugPrint('Carregar dados da escolha de custo falhou: $e');
    }
  }

  Future<void> _aplicar() async {
    setState(() {
      _aplicando = true;
      _erro = null;
    });
    var algum = false;
    try {
      for (final r in widget.itens) {
        final id = (r['itemid'] as num?)?.toInt();
        final escolha = id == null ? null : _escolha[id];
        if (id == null || escolha == null) continue;
        // Manter sem nada a revisar: não há o que gravar.
        if (escolha == 'K' && r['custorevisar'] != true) continue;
        await ItemCustoService.aplicar(id, escolha);
        algum = true;
      }
      if (!mounted) return;
      Navigator.of(context).pop(algum);
    } catch (e) {
      debugPrint('Aplicar custo falhou: $e');
      if (!mounted) return;
      setState(() => _erro = kDebugMode ? 'Não foi possível aplicar o custo.\n$e' : 'Não foi possível aplicar o custo.');
    } finally {
      if (mounted) setState(() => _aplicando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final varios = widget.itens.length > 1;

    return Padding(
      padding: EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.md, bottom: viewInsets.bottom + AppSpacing.md, top: AppSpacing.md),
      child: DecoratedBox(
        decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(AppRadius.xl)),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.titulo ?? 'Custo usado nas receitas',
                      style: AppDestaque.tituloTela(context, t.titleLarge)?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    onPressed: _aplicando ? null : () => Navigator.of(context).pop(false),
                    icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
                    tooltip: 'Fechar',
                  ),
                ],
              ),
              Text(
                varios
                    ? 'Escolha, para cada item, o custo que vai para as receitas.'
                    : 'Escolha o custo que vai para as receitas.',
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3),
              ),
              const SizedBox(height: AppSpacing.md),
              if (_erro != null) ...[
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error)),
                const SizedBox(height: AppSpacing.sm),
              ],
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final r in widget.itens)
                        if ((r['itemid'] as num?)?.toInt() case final id?)
                          Padding(
                            padding: const EdgeInsets.only(bottom: AppSpacing.md),
                            child: _ItemCustoCard(
                              row: r,
                              dias: _dias,
                              receitas: _receitas[id],
                              escolha: _escolha[id] ?? 'K',
                              onEscolha: _aplicando ? null : (v) => setState(() => _escolha[id] = v),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _aplicando ? null : () => Navigator.of(context).pop(false),
                      // Tela estreita: o texto longo quebrava em duas linhas.
                      child: Text(MediaQuery.sizeOf(context).width < 600 ? 'Depois' : 'Decidir depois'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _aplicando ? null : _aplicar,
                      icon: _aplicando
                          ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                          : Icon(Icons.check_rounded, color: cs.onPrimary),
                      label: Text('Aplicar', style: TextStyle(color: cs.onPrimary)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ItemCustoCard extends StatelessWidget {
  const _ItemCustoCard({required this.row, required this.dias, required this.receitas, required this.escolha, required this.onEscolha});

  final Map<String, dynamic> row;
  final int? dias;
  final int? receitas;
  final String escolha;
  final ValueChanged<String>? onEscolha;

  static String _data(dynamic v) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(v?.toString() ?? '');
    return m == null ? '' : '${m.group(3)}/${m.group(2)}/${m.group(1)}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final un = ItemCustoService.unidade(row);
    final atual = ItemCustoService.valor(row, 'custounitario');
    final ultimo = ItemCustoService.valor(row, 'custoultimo');
    final medio = ItemCustoService.valor(row, 'customedio');
    final anterior = ItemCustoService.valor(row, 'custoanterior');
    final origem = row['custoorigem']?.toString();
    final dataUltima = _data(row['dataultimacompra']);
    final n = receitas;

    final opcoes = <({String id, String titulo, String detalhe, num? valor})>[
      (id: 'U', titulo: 'Último', detalhe: dataUltima.isEmpty ? 'Última compra' : 'Compra de $dataUltima', valor: ultimo),
      (id: 'M', titulo: 'Médio', detalhe: dias == null ? 'Médio ponderado' : 'Compras dos últimos $dias dias', valor: medio),
      (id: 'K', titulo: 'Atual', detalhe: 'Manter o que está nas receitas', valor: atual),
      // Voltar ao anterior: só quando existe e é diferente do atual.
      if (anterior != null && anterior != atual) (id: 'A', titulo: 'Anterior', detalhe: 'Custo antes da última troca', valor: anterior),
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: AppCardBorder.registro(cs),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text((row['nome'] ?? '').toString(), style: AppDestaque.nomeRegistro(context, t.titleSmall)),
            const SizedBox(height: 2),
            Text(
              [
                'Em uso: ${ItemCustoService.moeda(atual, un)} (${ItemCustoService.origemLabel(origem)})',
                if (n != null) n == 1 ? 'usado em 1 receita' : 'usado em $n receitas',
              ].join(' · '),
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3),
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final o in opcoes)
              _OpcaoCusto(
                titulo: o.titulo,
                detalhe: o.detalhe,
                valor: ItemCustoService.moeda(o.valor, un),
                variacao: o.id == 'K' ? null : ItemCustoService.variacao(o.valor, atual),
                selecionada: escolha == o.id,
                // Sem valor calculado (ex.: sem compras): não dá para escolher.
                onTap: (onEscolha == null || o.valor == null) ? null : () => onEscolha!(o.id),
              ),
          ],
        ),
      ),
    );
  }
}

class _OpcaoCusto extends StatelessWidget {
  const _OpcaoCusto({required this.titulo, required this.detalhe, required this.valor, required this.variacao, required this.selecionada, required this.onTap});

  final String titulo;
  final String detalhe;
  final String valor;
  final String? variacao;
  final bool selecionada;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final ativa = onTap != null;
    final cor = ativa ? cs.onSurface : cs.onSurfaceVariant.withValues(alpha: 0.6);
    final v = variacao;
    final corVariacao = v == null || v == '=' ? cs.onSurfaceVariant : (v.startsWith('+') ? cs.error : AppStatusColors.sellingPriceDefinedDark);

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.md),
            color: selecionada ? cs.primary.withValues(alpha: 0.12) : null,
            border: Border.all(color: selecionada ? cs.primary : cs.outline.withValues(alpha: 0.3), width: selecionada ? 1.6 : 1),
          ),
          child: Row(
            children: [
              Icon(selecionada ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, size: 20, color: selecionada ? cs.primary : cor),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(titulo, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: cor)),
                    Text(detalhe, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.2)),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(valor, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700, color: cor)),
                  if (v != null && ativa) Text(v == '=' ? 'igual' : v, style: t.bodySmall?.copyWith(color: corVariacao, fontWeight: FontWeight.w700)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
