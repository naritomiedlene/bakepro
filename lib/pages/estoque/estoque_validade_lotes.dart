import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr;
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';

/// Depois de salvar os prazos em Configurar: oferece acertar a validade dos lotes que já
/// existem, e avisa dos que estão em uma conservação sem prazo. Não abre nada quando todos
/// seguem o prazo novo ([dias], por conservação).
Future<void> oferecerAtualizarValidades(
  BuildContext context, {
  required int empresaId,
  required List<EstoqueLinha> linhas,
  required Map<String, int?> dias,
}) async {
  final grupos = <_Grupo>[];
  try {
    final lidos = await Future.wait([for (final e in linhas) EstoqueService.lotesForaDoPrazo(empresaId, e, dias)]);
    for (final (i, (fora: lotes, :semPrazo)) in lidos.indexed) {
      final linha = linhas[i];
      // Prazo igual e só lotes com a data corrigida à mão: não pergunta de novo a cada gravação.
      bool mudou(LoteValidade l) => dias[l.lote.local.conservacao] != linha.dias[l.lote.local.conservacao];
      final mudouPrazo = lotes.any(mudou);
      // Sem nenhum prazo preenchido, a falta de validade é escolha do usuário.
      final avisar = semPrazo.isNotEmpty && dias.values.any((d) => d != null);
      if (!avisar && !mudouPrazo && lotes.every((l) => l.corrigida)) continue;
      grupos.add((
        linha: linha,
        lotes: lotes,
        semPrazo: avisar ? semPrazo : const [],
        // Já marcados: os do prazo que mudou agora ou, se nenhum mudou, todos. A data corrigida à mão só muda se o usuário marcar.
        marcados: {for (final l in lotes) if (!l.corrigida && (!mudouPrazo || mudou(l))) l.lote.id},
      ));
    }
  } catch (e) {
    debugPrint('Estoque: conferir a validade dos lotes falhou: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Configuração salva, mas não foi possível conferir a validade dos lotes. Veja em Lotes.')));
    }
    return;
  }
  if (!context.mounted || grupos.isEmpty) return;
  await showDialog<void>(context: context, barrierDismissible: false, builder: (_) => _ValidadeLotes(grupos));
}

/// Os lotes de um item ou produto. `semPrazo`: continuam sem validade, porque a
/// conservação do local deles não tem prazo.
typedef _Grupo = ({EstoqueLinha linha, List<LoteValidade> lotes, List<LoteEstoque> semPrazo, Set<int> marcados});

class _ValidadeLotes extends StatefulWidget {
  const _ValidadeLotes(this.grupos);

  final List<_Grupo> grupos;

  @override
  State<_ValidadeLotes> createState() => _ValidadeLotesState();
}

class _ValidadeLotesState extends State<_ValidadeLotes> {
  late final _pendentes = [for (final g in widget.grupos) ...g.lotes];
  late final _marcados = {for (final g in widget.grupos) ...g.marcados};
  bool _gravando = false;
  String? _erro;

  Future<void> _atualizar() async {
    setState(() {
      _gravando = true;
      _erro = null;
    });
    try {
      for (final l in _pendentes.where((l) => _marcados.contains(l.lote.id)).toList()) {
        await EstoqueService.corrigirLote(l.lote.id, validade: l.nova, localId: l.lote.local.id);
        _pendentes.remove(l);
      }
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      debugPrint('Estoque: atualizar a validade dos lotes falhou: $e');
      if (!mounted) return;
      setState(() {
        _gravando = false;
        _erro = EstoqueService.mensagem(e, 'Não foi possível atualizar os lotes desta lista. Tente de novo.');
      });
    }
  }

  Widget _lote(EstoqueLinha linha, LoteValidade l) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final atual = l.lote.validade;
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: _marcados.contains(l.lote.id),
      onChanged: _gravando ? null : (v) => setState(() => v == true ? _marcados.add(l.lote.id) : _marcados.remove(l.lote.id)),
      title: Text('Lote ${l.lote.id} • ${linha.qtd(l.lote.saldo)} • ${l.lote.local.nome}', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Feito em ${formatarDataBr(l.lote.fabricacao!)}', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          Text('Validade: ${atual == null ? 'sem data' : formatarDataBr(atual)} → ${formatarDataBr(l.nova)}', style: t.bodyMedium),
          if (l.corrigida) Text('A validade deste lote já foi corrigida antes.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          if (l.nova.isBefore(hojeSemHora()))
            Text('Vai ficar vencido.', style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  /// "Lote 11 • 20 casquinha • Geladeira" e o que fazer.
  Widget _semPrazo(_Grupo g, String conservacao) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final nome = EstoqueCodigos.conservacoes[conservacao]!;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final l in g.semPrazo.where((l) => l.local.conservacao == conservacao))
            Text('Lote ${l.id} • ${g.linha.qtd(l.saldo)} • ${l.local.rotulo}', style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          Text(
            'Continua sem validade: o prazo de $nome está vazio. Preencha esse prazo em Configurar ou, se o local estiver errado, corrija no lápis, em Lotes.',
            style: t.bodySmall?.copyWith(color: cs.error),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final soAviso = widget.grupos.every((g) => g.lotes.isEmpty);
    Widget nome(_Grupo g) => Text(g.linha.nome, style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700));
    final varios = widget.grupos.length > 1;
    return AlertDialog(
      title: Text(soAviso ? 'Há lote sem validade' : 'Atualizar a validade dos lotes?'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!varios) ...[nome(widget.grupos.single), const SizedBox(height: AppSpacing.sm)],
              Text(
                soAviso
                    ? 'A configuração foi salva. A validade segue o prazo do lugar onde o lote está guardado.'
                    : 'O prazo foi salvo e vale para os próximos lotes. Estes já estão no estoque com outra validade. Marque os que devem seguir o prazo novo.',
                style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final g in widget.grupos) ...[
                if (varios) Padding(padding: const EdgeInsets.only(top: AppSpacing.sm), child: nome(g)),
                for (final l in g.lotes)
                  if (_pendentes.contains(l)) _lote(g.linha, l),
                for (final c in {for (final l in g.semPrazo) l.local.conservacao}) _semPrazo(g, c),
              ],
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _gravando ? null : () => Navigator.of(context).pop(), child: Text(soAviso ? 'Entendi' : 'Não mudar')),
        if (!soAviso)
          FilledButton(onPressed: _gravando || _marcados.isEmpty ? null : _atualizar, child: Text(_gravando ? 'Gravando…' : 'Atualizar')),
      ],
    );
  }
}
