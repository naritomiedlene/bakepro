import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/services/relatorios/composicao_kits_report.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Relatório "Composição de kits": escolher a classificação, informar a
/// quantidade de cada kit e gerar o PDF.
class ComposicaoKitsPage extends StatefulWidget {
  const ComposicaoKitsPage({super.key});

  @override
  State<ComposicaoKitsPage> createState() => _ComposicaoKitsPageState();
}

/// Valor do filtro "Todas as classificações".
const int _todas = -1;

class _ComposicaoKitsPageState extends State<ComposicaoKitsPage> {
  bool _carregando = true;
  bool _gerando = false;
  String? _erro;
  List<Map<String, dynamic>> _classificacoes = const [];
  List<Map<String, dynamic>> _kits = const [];
  int? _classificacaoId;
  final Map<int, TextEditingController> _qtds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _carregar());
  }

  @override
  void dispose() {
    for (final c in _qtds.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _carregar() async {
    final session = context.read<AppSessionController>();
    final empresaId = session.empresaId;
    setState(() {
      _carregando = true;
      _erro = null;
    });
    try {
      var qc = SupabaseConfig.client.from('classificacaokit').select('classificacaokitid,nome');
      var qk = SupabaseConfig.client.from('kit').select('kitid,nome,classificacaokitid').eq('status', 'A');
      if (empresaId != null) {
        qc = qc.eq('empresaid', empresaId);
        qk = qk.eq('empresaid', empresaId);
      }
      final res = await Future.wait([qc.order('nome', ascending: true), qk.order('nome', ascending: true)]);
      if (!mounted) return;
      setState(() {
        _classificacoes = res[0].cast<Map<String, dynamic>>();
        _kits = res[1].cast<Map<String, dynamic>>();
        for (final k in _kits) {
          final id = (k['kitid'] as num?)?.toInt();
          if (id != null) _qtds.putIfAbsent(id, () => TextEditingController()..addListener(_aoMudarQtd));
        }
        _classificacaoId ??= _classificacoes.length == 1 ? (_classificacoes.first['classificacaokitid'] as num).toInt() : null;
      });
    } catch (e) {
      debugPrint('ComposicaoKitsPage: carregar falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar os kits.');
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  void _aoMudarQtd() => setState(() {});

  List<Map<String, dynamic>> get _kitsDaClassificacao {
    final c = _classificacaoId;
    if (c == null) return const [];
    if (c == _todas) return _kits;
    return _kits.where((k) => (k['classificacaokitid'] as num?)?.toInt() == c).toList();
  }

  int _qtd(int kitId) => int.tryParse(_qtds[kitId]?.text.trim() ?? '') ?? 0;

  List<ComposicaoKitPedido> get _pedidos => [
        for (final k in _kitsDaClassificacao)
          if (k['kitid'] is num && _qtd((k['kitid'] as num).toInt()) > 0)
            ComposicaoKitPedido(
              kitId: (k['kitid'] as num).toInt(),
              nome: (k['nome'] ?? '').toString().trim(),
              quantidade: _qtd((k['kitid'] as num).toInt()),
            ),
      ];

  void _zerar() {
    for (final k in _kitsDaClassificacao) {
      _qtds[(k['kitid'] as num?)?.toInt()]?.clear();
    }
  }

  Future<void> _gerar() async {
    final pedidos = _pedidos;
    if (pedidos.isEmpty || _gerando) return;
    final session = context.read<AppSessionController>();
    final c = _classificacaoId;
    final classificacao = c == null || c == _todas
        ? null
        : _classificacoes.where((r) => (r['classificacaokitid'] as num?)?.toInt() == c).map((r) => (r['nome'] ?? '').toString()).firstOrNull;
    setState(() => _gerando = true);
    try {
      final dados = await ComposicaoKitsReport.carregar(pedidos);
      if (!mounted) return;
      await showPdfPreviewDialog(
        context,
        titulo: 'Composição de kits',
        arquivo: 'composicao_kits',
        build: (format) => ComposicaoKitsReport.build(
          format: format,
          empresa: session.empresaLabel,
          classificacao: classificacao,
          dados: dados,
        ),
      );
    } catch (e) {
      debugPrint('ComposicaoKitsPage: gerar falhou: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível gerar o relatório.')));
      }
    } finally {
      if (mounted) setState(() => _gerando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final kits = _kitsDaClassificacao;
    final pedidos = _pedidos;
    final totalKits = pedidos.fold<num>(0, (a, p) => a + p.quantidade);

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                onPressed: () => context.canPop() ? context.pop() : null,
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Voltar',
              ),
            ),
            Text('Composição de kits', style: AppDestaque.tituloTela(context, theme.textTheme.headlineSmall)),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Escolha a classificação e informe quantos kits de cada serão produzidos.',
              style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant, height: 1.35),
            ),
            const SizedBox(height: AppSpacing.md),
            if (_carregando)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (_erro != null)
              Expanded(child: Center(child: Text(_erro!)))
            else ...[
              DropdownButtonFormField<int>(
                value: _classificacaoId,
                isExpanded: true,
                dropdownColor: AppDropdownStyle.menuColor(context),
                borderRadius: AppDropdownStyle.menuRadius,
                hint: const Text('Selecione...'),
                decoration: const InputDecoration(
                  labelText: 'Classificação do kit',
                  prefixIcon: Icon(Icons.label_rounded),
                ),
                items: [
                  for (final c in _classificacoes)
                    DropdownMenuItem(
                      value: (c['classificacaokitid'] as num).toInt(),
                      child: Text((c['nome'] ?? '').toString(), overflow: TextOverflow.ellipsis),
                    ),
                  const DropdownMenuItem(value: _todas, child: Text('Todas as classificações')),
                ],
                onChanged: (v) => setState(() => _classificacaoId = v),
              ),
              const SizedBox(height: AppSpacing.md),
              Expanded(
                child: _classificacaoId == null
                    ? Center(
                        child: Text('Selecione a classificação para ver os kits.',
                            style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                      )
                    : kits.isEmpty
                        ? Center(
                            child: Text('Nenhum kit ativo nesta classificação.',
                                style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                          )
                        : ListView.separated(
                            padding: EdgeInsets.zero,
                            itemCount: kits.length,
                            separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
                            itemBuilder: (context, i) {
                              final k = kits[i];
                              final id = (k['kitid'] as num).toInt();
                              final ativo = _qtd(id) > 0;
                              return Card(
                                margin: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(AppRadius.lg),
                                  side: BorderSide(color: ativo ? cs.primary : cs.outlineVariant),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          (k['nome'] ?? '').toString(),
                                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                      const SizedBox(width: AppSpacing.sm),
                                      SizedBox(
                                        width: 96,
                                        child: TextField(
                                          controller: _qtds[id],
                                          keyboardType: TextInputType.number,
                                          textAlign: TextAlign.right,
                                          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                                          decoration: const InputDecoration(labelText: 'Qtde', hintText: '0', isDense: true),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
              ),
              const SizedBox(height: AppSpacing.md),
              Container(
                width: double.infinity,
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      pedidos.isEmpty ? 'Nenhum kit informado' : '${pedidos.length} kit(s), $totalKits no total',
                      style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    OutlinedButton.icon(
                      onPressed: pedidos.isEmpty ? null : _zerar,
                      icon: const Icon(Icons.clear_rounded),
                      label: const Text('Zerar'),
                    ),
                    FilledButton.icon(
                      onPressed: pedidos.isEmpty || _gerando ? null : _gerar,
                      icon: _gerando
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.picture_as_pdf_rounded),
                      label: const Text('Gerar relatório'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
