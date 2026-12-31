import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_contagem.dart';
import 'package:bakepro/pages/estoque/producao_lotes_dialog.dart';
import 'package:bakepro/pages/pedidos/autorizacao_admin.dart';
import 'package:bakepro/services/estoque_pedido_service.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show formatarDataBr;
import 'package:bakepro/services/producao_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Confirma que o pedido ou a encomenda foi embalado e baixa o estoque, com os lotes
/// escolhidos aqui. true = embalado.
Future<bool> mostrarEmbalar(
  BuildContext context, {
  required int pedidoId,
  required int empresaId,
  required DateTime? entrega,
  required String titulo,
  required String texto,
}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _Embalar(pedidoId: pedidoId, empresaId: empresaId, entrega: entrega, titulo: titulo, texto: texto),
    ) ??
    false;

/// Cancelamento do que já estava embalado: o que volta ao estoque e o que se perdeu.
/// Devolve os estoques perdidos; lista vazia = tudo volta. Null = desistiu.
Future<List<int>?> mostrarDevolucaoEstoque(BuildContext context, List<SaidaPedido> saidas) =>
    showDialog<List<int>>(context: context, barrierDismissible: false, builder: (_) => _Devolucao(saidas: saidas));

EdgeInsets _margem(BuildContext context) =>
    telaEstreita(context) ? const EdgeInsets.all(AppSpacing.md) : const EdgeInsets.symmetric(horizontal: 40, vertical: 24);

class _Embalar extends StatefulWidget {
  const _Embalar({required this.pedidoId, required this.empresaId, required this.entrega, required this.titulo, required this.texto});

  final int pedidoId;
  final int empresaId;
  final DateTime? entrega;
  final String titulo;
  final String texto;

  @override
  State<_Embalar> createState() => _EmbalarState();
}

class _EmbalarState extends State<_Embalar> {
  /// Null = carregando.
  List<UsoProducao>? _usos;
  List<LoteEstoque> _lotes = const [];
  ControleEstoque _controle = (itens: false, produtos: false);
  bool _falhou = false;
  bool _gravando = false;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  /// Também depois de uma contagem: as escolhas de lote recomeçam do automático.
  Future<void> _carregar() async {
    setState(() {
      _usos = null;
      _falhou = false;
      _erro = null;
    });
    try {
      final controle = await EstoquePedidoService.controle(widget.empresaId);
      final (usos, lotes) = await EstoquePedidoService.usos(widget.empresaId, widget.pedidoId);
      if (!mounted) return;
      setState(() {
        _controle = controle;
        _lotes = lotes;
        _usos = usos;
        usos.forEach(_calcular);
      });
    } catch (e) {
      debugPrint('Embalar: carregar estoque falhou: $e');
      if (mounted) setState(() => _falhou = true);
    }
  }

  void _calcular(UsoProducao u) {
    u.pede = u.necessario = arredondarQuantidade(u.porUnidade);
    u.partes = u.escolha ?? PlanoProducao.automatico(_lotesDe(u), u.pede, (l) => l.saldo);
    u.falta = arredondarQuantidade(u.pede - u.partes.fold<num>(0, (s, x) => s + x.quantidade));
  }

  /// Com os vencidos: nunca entram sozinhos, e só o administrador autoriza.
  List<LoteEstoque> _lotesDe(UsoProducao u) => [for (final l in _lotes) if (l.estoqueId == u.linha.id) l];

  bool _controlado(UsoProducao u) => EstoquePedidoService.controlado(_controle, u.linha);
  bool _impede(UsoProducao u) => u.falta > 0 && _controlado(u);

  Future<void> _trocarLotes(UsoProducao u) async {
    final r = await mostrarLotesDoUso(context, uso: u, lotes: _lotesDe(u), doPedido: true);
    if (r == null || !mounted) return;
    setState(() {
      _erro = null;
      u.escolha = r.escolha;
      _calcular(u);
    });
  }

  /// Muitas vezes o produto existe e só não foi lançado.
  Future<void> _contar(UsoProducao u) async {
    if (await mostrarContagemEstoque(context, empresaId: widget.empresaId, linhas: [u.linha]) && mounted) await _carregar();
  }

  Future<void> _confirmar() async {
    final vencidos = [
      for (final u in _usos!)
        for (final p in u.partes)
          if (p.lote!.vencido)
            '${u.linha.nome}: ${quantidadeCurta(p.quantidade, u.linha.unidade)} do lote ${p.lote!.id}, que venceu em ${formatarDataBr(p.lote!.validade!)}.',
    ];
    if (vencidos.isNotEmpty) {
      const titulo = 'Usar lote vencido?';
      final texto = vencidos.join('\n');
      if (!context.read<AppSessionController>().isAdminEmpresa) return _pedirAutorizacao(titulo, texto);
      if (!await confirmarEncomenda(context,
              titulo: titulo, texto: '$texto\n\nFica anotado no histórico do estoque que você autorizou.', confirmar: 'Autorizar') ||
          !mounted) {
        return;
      }
    }
    setState(() {
      _gravando = true;
      _erro = null;
    });
    try {
      await EstoquePedidoService.embalar(widget.pedidoId, _usos!);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Embalar: gravar falhou: $e');
      if (!mounted) return;
      setState(() {
        _gravando = false;
        _erro = EstoqueService.mensagem(e, 'Não foi possível embalar. Nada foi alterado. Tente de novo.');
      });
    }
  }

  /// O banco confere a senha do administrador e embala na mesma operação.
  Future<void> _pedirAutorizacao(String titulo, String texto) async {
    setState(() {
      _gravando = true;
      _erro = null;
    });
    final sugerido = await emailDoUnicoAdministrador(widget.empresaId);
    if (!mounted) return;
    Future<bool>? gravacao;
    final nome = await mostrarAutorizacaoAdmin(
      context,
      titulo: titulo,
      texto: '$texto\n\nUm administrador da empresa precisa autorizar. Fica anotado no histórico do estoque.',
      confirmar: 'Autorizar',
      emailSugerido: sugerido,
      autorizar: (email, senha) async {
        if (email.trim().isEmpty || senha.isEmpty) {
          throw const AutorizacaoAdminException('Informe o e-mail e a senha de um administrador para autorizar.');
        }
        final envio = EstoquePedidoService.embalar(widget.pedidoId, _usos!, autorizacao: (email: email, senha: senha));
        gravacao = envio.then((_) => true, onError: (_) => false);
        try {
          await envio;
        } catch (e) {
          debugPrint('Embalar com lote vencido: gravar falhou.');
          throw AutorizacaoAdminException(EstoqueService.mensagem(e, 'Não foi possível embalar. Nada foi alterado. Tente de novo.'));
        }
        return email;
      },
    );
    // A janela da senha pode ter sido fechada com a gravação em andamento.
    final embalou = nome != null || (await gravacao ?? false);
    if (!mounted) return;
    if (embalou) return Navigator.of(context).pop(true);
    setState(() => _gravando = false);
  }

  Widget _uso(UsoProducao u) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final cor = _impede(u) ? corAtraso(context) : corLembrete(context);
    String qtd(num v) => quantidadeCurta(v, u.linha.unidade);
    final baixa = arredondarQuantidade(u.pede - u.falta);
    final vencidos = [
      if (u.falta > 0)
        for (final l in _lotesDe(u))
          if (l.vencido && !u.partes.any((p) => p.lote?.id == l.id)) l,
    ];
    return Container(
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.xs, AppSpacing.xs, AppSpacing.sm),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: u.falta > 0 ? cor : cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(u.linha.nome, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700))),
              const SizedBox(width: AppSpacing.sm),
              Text(qtd(u.pede).replaceAll(' ', '\u00A0'), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
              if (_lotesDe(u).isNotEmpty)
                IconButton(
                  tooltip: 'Trocar lotes',
                  icon: const Icon(Icons.edit_rounded, size: 20),
                  onPressed: _gravando ? null : () => _trocarLotes(u),
                )
              else
                const SizedBox(width: AppSpacing.xs, height: 40),
            ],
          ),
          for (final ParteUso(lote: l!, :quantidade) in u.partes) ...[
            Text(
              [
                'Lote ${l.id}: ${qtd(quantidade)}',
                l.local.nome,
                l.validade == null ? 'sem validade' : '${l.vencido ? 'venceu' : 'vence'} em ${formatarDataBr(l.validade!)}',
              ].join(' • '),
              style: l.vencido ? leve?.copyWith(color: corAtraso(context), fontWeight: FontWeight.w700) : leve,
            ),
            if (!l.vencido && EstoquePedidoService.venceAntesDaEntrega(l, widget.entrega))
              Text(
                'O lote ${l.id} vence antes da entrega (${formatarDataBr(widget.entrega!)}).',
                style: t.bodySmall?.copyWith(color: corAviso(context), fontWeight: FontWeight.w700),
              ),
          ],
          if (u.falta > 0) ...[
            Text(
              _impede(u)
                  ? 'Faltam ${qtd(u.falta)} no estoque.'
                  : baixa > 0
                      ? 'Serão baixados ${qtd(baixa)}. Faltam ${qtd(u.falta)} no estoque.'
                      : 'Nada será baixado. Faltam ${qtd(u.falta)} no estoque.',
              style: t.bodySmall?.copyWith(color: cor, fontWeight: FontWeight.w700),
            ),
            for (final l in vencidos)
              Text(
                'O lote ${l.id} tem ${qtd(l.saldo)}, mas venceu em ${formatarDataBr(l.validade!)}.',
                style: t.bodySmall?.copyWith(color: corAtraso(context)),
              ),
            if (vencidos.isNotEmpty) Text('Para usar o vencido, informe a quantidade no lápis. Um administrador precisa autorizar.', style: leve),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _gravando ? null : () => _contar(u),
                icon: const Icon(Icons.fact_check_rounded, size: 18),
                label: const Text('Contar agora'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Sem nenhum estoque lançado nem controlado, a janela é só a confirmação.
  List<Widget> _estoque(List<UsoProducao> usos) {
    final t = Theme.of(context).textTheme;
    final mostra = [for (final u in usos) if (_controlado(u) || _lotesDe(u).isNotEmpty || u.escolha != null) u];
    if (mostra.isEmpty) return const [];
    final resto = [for (final u in usos) if (!mostra.contains(u)) u.linha.nome];
    return [
      const SizedBox(height: AppSpacing.md),
      Text('Sai do estoque', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
      for (final u in mostra) _uso(u),
      if (resto.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: Text(
            'Sem saldo no estoque, nada será baixado de: ${resto.join(', ')}.',
            style: t.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ),
      if (mostra.any(_impede))
        const Padding(
          padding: EdgeInsets.only(top: AppSpacing.md),
          child: AvisoEncomenda('Com o estoque COM CONTROLE, só dá para embalar quando não faltar nada. '
              'Se o que falta existe de fato, use "Contar agora".'),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final usos = _usos;
    return AlertDialog(
      insetPadding: _margem(context),
      title: Text(widget.titulo),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.texto),
              if (_falhou) ...[
                const SizedBox(height: AppSpacing.md),
                Text('Não foi possível ler o estoque.', style: t.bodyMedium?.copyWith(color: cs.error)),
                Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _carregar, child: const Text('Tentar novamente'))),
              ] else if (usos == null)
                const Padding(padding: EdgeInsets.only(top: AppSpacing.md), child: Center(child: CircularProgressIndicator()))
              else
                ..._estoque(usos),
              if (_erro != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.md),
                  child: Text(_erro!, style: t.bodyMedium?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _gravando ? null : () => Navigator.of(context).pop(false), child: const Text('Voltar')),
        FilledButton(
          onPressed: usos == null || _gravando || usos.any(_impede) ? null : _confirmar,
          child: Text(_gravando ? 'Gravando...' : 'Confirmar'),
        ),
      ],
    );
  }
}

class _Devolucao extends StatefulWidget {
  const _Devolucao({required this.saidas});

  final List<SaidaPedido> saidas;

  @override
  State<_Devolucao> createState() => _DevolucaoState();
}

class _DevolucaoState extends State<_Devolucao> {
  final _perdas = <int>{};

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      insetPadding: _margem(context),
      title: const Text('O que volta ao estoque?'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Já estava embalado. O que ficar marcado volta aos mesmos lotes. O que você desmarcar entra como perda.'),
              const SizedBox(height: AppSpacing.sm),
              for (final SaidaPedido(:linha, :quantidade) in widget.saidas)
                CheckboxListTile(
                  value: !_perdas.contains(linha.id),
                  onChanged: (v) => setState(() => v == true ? _perdas.remove(linha.id) : _perdas.add(linha.id)),
                  controlAffinity: ListTileControlAffinity.leading,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text('${linha.nome} • ${linha.qtd(quantidade).replaceAll(' ', '\u00A0')}', style: t.bodyMedium),
                  subtitle: Text(
                    _perdas.contains(linha.id) ? 'Perda' : 'Volta ao estoque',
                    style: t.bodySmall?.copyWith(color: _perdas.contains(linha.id) ? corAtraso(context) : cs.tertiary),
                  ),
                ),
              if (widget.saidas.length > 1)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => setState(() {
                      if (_perdas.isEmpty) {
                        _perdas.addAll([for (final s in widget.saidas) s.linha.id]);
                      } else {
                        _perdas.clear();
                      }
                    }),
                    child: Text(_perdas.isEmpty ? 'Desmarcar tudo' : 'Marcar tudo'),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(onPressed: () => Navigator.of(context).pop(_perdas.toList()), child: const Text('Confirmar cancelamento')),
      ],
    );
  }
}

/// Aviso no card do pedido confirmado: falta produzir ou comprar. O toque mostra o quê.
class SeloFaltaEstoque extends StatelessWidget {
  const SeloFaltaEstoque(this.faltas, {super.key});

  final List<FaltaPedido> faltas;

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: () => _mostrar(context),
        child: SeloEncomenda(
          icon: Icons.production_quantity_limits_rounded,
          texto: faltas.any((f) => f.linha.ehProduto || f.linha.ehBase) ? 'A produzir • ver o que falta' : 'A comprar • ver o que falta',
          cor: corAviso(context),
        ),
      );

  void _mostrar(BuildContext context) => showDialog<void>(
        context: context,
        builder: (ctx) {
          final t = Theme.of(ctx).textTheme;
          final leve = t.bodySmall?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant);
          return AlertDialog(
            insetPadding: _margem(ctx),
            title: const Text('O que falta no estoque'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final f in faltas)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(f.linha.nome, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                            Text('${f.linha.ehProduto || f.linha.ehBase ? 'Produzir' : 'Comprar'} ${quantidadeCurta(f.falta, f.linha.unidade)}'),
                            if (f.venceAntes > 0)
                              Text(
                                'Há ${quantidadeCurta(f.venceAntes, f.linha.unidade)} no estoque, mas vence antes da entrega.',
                                style: t.bodySmall?.copyWith(color: corAviso(ctx)),
                              ),
                          ],
                        ),
                      ),
                    Text('O saldo atende primeiro os pedidos e encomendas com entrega mais próxima.', style: leve),
                  ],
                ),
              ),
            ),
            actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Fechar'))],
          );
        },
      );
}
