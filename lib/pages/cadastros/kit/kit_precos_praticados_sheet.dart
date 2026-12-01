import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Preço praticado de um kit em um canal (tabela `kitpreco`).
/// [deliveryId] nulo = Site.
class KitPrecoPraticado {
  const KitPrecoPraticado({this.id, this.deliveryId, required this.valor, this.atualizadoEm});
  final int? id;
  final int? deliveryId;
  final num valor;
  final DateTime? atualizadoEm;

  static KitPrecoPraticado? fromRow(Map row) {
    final valor = parsePtBrNumber(row['valorpraticado']);
    if (valor == null) return null;
    final id = row['kitprecoid'];
    final did = row['deliveryid'];
    return KitPrecoPraticado(
      id: id is num ? id.toInt() : null,
      deliveryId: did is num ? did.toInt() : null,
      valor: valor,
      atualizadoEm: DateTime.tryParse(row['dataatualizacao']?.toString() ?? ''),
    );
  }
}

/// Canal de venda do kit (Site ou um delivery ativo) com o valor de lista calculado.
class KitCanal {
  const KitCanal({required this.deliveryId, required this.nome, this.valorLista});

  /// Nulo = Site.
  final int? deliveryId;
  final String nome;
  final num? valorLista;
}

/// Preços praticados do kit, por canal: carrega da tabela `kitpreco`.
/// Retorna um mapa kitid -> (deliveryid -> preço). O Site usa a chave nula.
Future<Map<int, Map<int?, KitPrecoPraticado>>> carregarPrecosPraticados(int empresaId) async {
  final mapa = <int, Map<int?, KitPrecoPraticado>>{};
  try {
    final rows = await SupabaseService.select(
      'kitpreco',
      select: 'kitprecoid,kitid,deliveryid,valorpraticado,dataatualizacao',
      filters: {'empresaid': empresaId},
      limit: 5000,
    );
    for (final r in rows) {
      final kitId = r['kitid'];
      final preco = KitPrecoPraticado.fromRow(r);
      if (kitId is! num || preco == null) continue;
      (mapa[kitId.toInt()] ??= {})[preco.deliveryId] = preco;
    }
  } catch (e) {
    debugPrint('Load kitpreco failed: $e');
  }
  return mapa;
}

/// Tela "Preços praticados" do kit: um campo por canal (Site e deliveries
/// ativos), ao lado do valor de lista calculado. Só muda por digitação; em
/// branco grava o valor de lista atual. Retorna true se gravou.
Future<bool?> showKitPrecosPraticadosSheet(
  BuildContext context, {
  required int kitId,
  required int empresaId,
  required String nomeKit,
  required List<KitCanal> canais,
  required Map<int?, KitPrecoPraticado> atuais,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Fundo transparente: o card com borda é desenhado pela própria tela.
    backgroundColor: Colors.transparent,
    builder: (context) => _KitPrecosPraticadosSheet(
      kitId: kitId,
      empresaId: empresaId,
      nomeKit: nomeKit,
      canais: canais,
      atuais: atuais,
    ),
  );
}

class _KitPrecosPraticadosSheet extends StatefulWidget {
  const _KitPrecosPraticadosSheet({
    required this.kitId,
    required this.empresaId,
    required this.nomeKit,
    required this.canais,
    required this.atuais,
  });

  final int kitId;
  final int empresaId;
  final String nomeKit;
  final List<KitCanal> canais;
  final Map<int?, KitPrecoPraticado> atuais;

  @override
  State<_KitPrecosPraticadosSheet> createState() => _KitPrecosPraticadosSheetState();
}

class _KitPrecosPraticadosSheetState extends State<_KitPrecosPraticadosSheet> {
  late final List<TextEditingController> _ctrls;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ctrls = [
      for (final c in widget.canais)
        TextEditingController(
          text: widget.atuais[c.deliveryId] == null ? '' : formatPtBrMoney(widget.atuais[c.deliveryId]!.valor),
        ),
    ];
  }

  @override
  void dispose() {
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  /// Valor de lista em centavos (o que fica gravado quando o campo está em branco).
  num? _listaArredondada(KitCanal c) => c.valorLista == null ? null : (c.valorLista! * 100).roundToDouble() / 100;

  String _dataHora(DateTime? dt) {
    if (dt == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.day)}/${two(dt.month)}/${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
  }

  Future<void> _salvar() async {
    // Valida tudo antes de gravar qualquer canal.
    final valores = <num?>[];
    for (var i = 0; i < widget.canais.length; i++) {
      final raw = _ctrls[i].text.trim();
      if (raw.isEmpty) {
        valores.add(_listaArredondada(widget.canais[i]));
        continue;
      }
      final v = parsePtBrNumber(raw);
      if (v == null || v.isNaN || v.isInfinite || v <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Informe um valor válido para ${widget.canais[i].nome}.')),
        );
        return;
      }
      valores.add(v);
    }

    setState(() => _saving = true);
    try {
      // Coluna "timestamp" (sem fuso): gravar a data/hora local pura.
      final agora = DateTime.now().toIso8601String();
      for (var i = 0; i < widget.canais.length; i++) {
        final canal = widget.canais[i];
        final valor = valores[i];
        // Sem valor digitado e sem valor de lista calculado: nada a gravar.
        if (valor == null) continue;
        final atual = widget.atuais[canal.deliveryId];
        // Mesmo valor de antes: mantém a data da última atualização.
        if (atual != null && (atual.valor - valor).abs() < 0.005) continue;
        if (atual?.id != null) {
          await SupabaseConfig.client.from('kitpreco').update({'valorpraticado': valor, 'dataatualizacao': agora}).eq('kitprecoid', atual!.id!);
        } else {
          await SupabaseConfig.client.from('kitpreco').insert({
            'empresaid': widget.empresaId,
            'kitid': widget.kitId,
            'deliveryid': canal.deliveryId,
            'valorpraticado': valor,
            'dataatualizacao': agora,
          });
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('KitPrecosPraticados: save failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Falha ao salvar: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.md, top: AppSpacing.md, bottom: bottomInset + AppSpacing.md),
      child: SafeArea(
        // Mesma borda leve dos diálogos (tema): sem ela a tela se confunde com o
        // fundo escuro.
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(AppRadius.xl),
            border: Border.all(color: cs.outline.withValues(alpha: 0.45)),
          ),
          child: Padding(
            padding: AppSpacing.paddingLg,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('Preços praticados', style: AppDestaque.tituloTela(context, theme.textTheme.titleLarge)),
                    ),
                    IconButton(
                      onPressed: _saving ? null : () => Navigator.of(context).pop(false),
                      icon: const Icon(Icons.close_rounded),
                      tooltip: 'Fechar',
                    ),
                  ],
                ),
                Text(widget.nomeKit, style: theme.textTheme.titleMedium?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: AppSpacing.md),
                Flexible(
                  child: SingleChildScrollView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    child: Column(
                      children: [
                        for (var i = 0; i < widget.canais.length; i++) ...[
                          if (i > 0) const SizedBox(height: AppSpacing.md),
                          _linhaCanal(context, i),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Em branco grava o valor de lista atual. O preço praticado não muda sozinho; '
                  'o valor de lista pode mudar quando os custos ou as taxas mudarem.',
                  style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _saving ? null : () => Navigator.of(context).pop(false),
                        child: const Text('Cancelar'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _salvar,
                        icon: _saving
                            ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                            : const Icon(Icons.save_rounded),
                        label: Text(_saving ? 'Salvando...' : 'Salvar'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _linhaCanal(BuildContext context, int i) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final canal = widget.canais[i];
    final atual = widget.atuais[canal.deliveryId];
    final lista = canal.valorLista == null ? '—' : formatPtBrCurrency(canal.valorLista!);

    final campo = TextField(
      controller: _ctrls[i],
      enabled: !_saving,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      textInputAction: i == widget.canais.length - 1 ? TextInputAction.done : TextInputAction.next,
      onSubmitted: (_) => i == widget.canais.length - 1 && !_saving ? _salvar() : null,
      decoration: InputDecoration(
        // Rótulo curto (cabe no celular); o "R$" fica dentro do campo.
        labelText: 'Preço praticado',
        prefixText: 'R\$ ',
        hintText: 'Em branco: $lista',
        hintStyle: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant.withValues(alpha: 0.6), fontStyle: FontStyle.italic),
        helperText: atual?.atualizadoEm == null ? null : 'Atualizado em ${_dataHora(atual!.atualizadoEm)}',
      ),
    );

    // Valor de lista (calculado): card ameixa, como os demais valores calculados.
    final cardLista = DecoratedBox(
      decoration: BoxDecoration(
        color: AppStatusColors.calculatedValueBackground,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppStatusColors.totalCalculadoBorder, width: AppStatusColors.totalCalculadoBorderWidth),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Valor de lista - R\$',
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(color: AppStatusColors.onCalculatedValue.withValues(alpha: 0.85)),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  lista,
                  style: theme.textTheme.titleMedium?.copyWith(color: AppStatusColors.onCalculatedValue, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(canal.deliveryId == null ? Icons.storefront_rounded : Icons.delivery_dining_rounded, size: 18, color: cs.primary),
            const SizedBox(width: AppSpacing.xs),
            Text(canal.nome, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: cardLista),
            const SizedBox(width: AppSpacing.md),
            Expanded(child: campo),
          ],
        ),
      ],
    );
  }
}
