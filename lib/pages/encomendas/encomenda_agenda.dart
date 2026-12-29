import 'package:bakepro/pages/encomendas/encomenda_list_page.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

const _meses = ['Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho', 'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro'];

/// Agenda do mês: quantas encomendas aceitas cada dia tem e quantas cabem.
/// No computador é um calendário; no celular, a lista dos dias.
class EncomendaAgenda extends StatefulWidget {
  const EncomendaAgenda({super.key, required this.versao, required this.onAbrir, required this.onNova});

  /// Muda quando as encomendas mudam: a agenda lê de novo.
  final int versao;
  final void Function(int id) onAbrir;
  final void Function(DateTime dia) onNova;

  @override
  State<EncomendaAgenda> createState() => _EncomendaAgendaState();
}

class _EncomendaAgendaState extends State<EncomendaAgenda> {
  late DateTime _mes;
  bool _loading = true;
  bool _erro = false;
  int _limite = ConfiguracaoService.encomendaLimiteDiaPadrao;
  Map<String, DiaAgenda> _proprios = const {};
  Map<String, List<Encomenda>> _porDia = const {};

  @override
  void initState() {
    super.initState();
    final hoje = DateTime.now();
    _mes = DateTime(hoje.year, hoje.month);
    _load();
  }

  @override
  void didUpdateWidget(EncomendaAgenda old) {
    super.didUpdateWidget(old);
    if (old.versao != widget.versao) _load();
  }

  Future<void> _load() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final mes = _mes;
    final fim = DateTime(mes.year, mes.month + 1, 0);
    try {
      final (limite, proprios, encomendas) = await (
        ConfiguracaoService.lerEncomendaLimiteDia(empresaId, forcar: true),
        EncomendaService.diasProprios(empresaId, mes, fim),
        EncomendaService.listar(empresaId, de: mes, ate: fim),
      ).wait;
      if (!mounted || mes != _mes) return;
      final porDia = <String, List<Encomenda>>{};
      for (final e in encomendas) {
        if (!e.cancelada) porDia.putIfAbsent(EncomendaService.chaveDia(e.entrega!), () => []).add(e);
      }
      for (final l in porDia.values) {
        l.sort((a, b) => a.entrega!.compareTo(b.entrega!));
      }
      setState(() {
        _limite = limite;
        _proprios = proprios;
        _porDia = porDia;
        _loading = false;
        _erro = false;
      });
    } catch (e) {
      debugPrint('Agenda: falha ao carregar: $e');
      if (mounted && mes == _mes) {
        setState(() {
          _loading = false;
          _erro = true;
        });
      }
    }
  }

  void _irPara(DateTime mes) {
    setState(() {
      _mes = DateTime(mes.year, mes.month);
      _loading = true;
    });
    _load();
  }

  DiaAgenda _regra(DateTime d) => _proprios[EncomendaService.chaveDia(d)] ?? DiaAgenda(limite: _limite);
  List<Encomenda> _doDia(DateTime d) => _porDia[EncomendaService.chaveDia(d)] ?? const [];

  Future<void> _abrirDia(DateTime d) async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final r = await showDialog<Object>(
      context: context,
      builder: (_) => _DiaDialog(
        dia: d,
        regra: _regra(d),
        limitePadrao: _limite,
        encomendas: _doDia(d),
        empresaId: empresaId,
        admin: context.read<AppSessionController>().isAdminEmpresa,
      ),
    );
    if (!mounted) return;
    if (r is int) widget.onAbrir(r);
    if (r is DateTime) widget.onNova(r);
    if (r == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final hoje = DateTime.now();
    final esteMes = _mes.year == hoje.year && _mes.month == hoje.month;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Mês anterior',
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: () => _irPara(DateTime(_mes.year, _mes.month - 1)),
            ),
            Expanded(
              child: Text('${_meses[_mes.month - 1]} de ${_mes.year}',
                  textAlign: TextAlign.center, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
            if (!esteMes) TextButton(onPressed: () => _irPara(hoje), child: const Text('Hoje')),
            IconButton(
              tooltip: 'Próximo mês',
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: () => _irPara(DateTime(_mes.year, _mes.month + 1)),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _erro
                  ? Center(child: OutlinedButton(onPressed: _load, child: const Text('Não carregou. Tentar novamente')))
                  : telaEstreita(context)
                      ? _dias()
                      : _calendario(),
        ),
      ],
    );
  }

  bool _hoje(DateTime d) => EncomendaContas.diasAte(d, DateTime.now()) == 0;

  /// "2 de 3", "Bloqueado"; cor de aviso no dia cheio.
  (String, Color) _ocupacao(DateTime d) {
    final cs = Theme.of(context).colorScheme;
    final regra = _regra(d);
    final n = _doDia(d).where((e) => EncomendaCodigos.ocupaAgenda(e.status)).length;
    if (regra.bloqueado) return (n == 0 ? 'Bloqueado' : 'Bloqueado • $n', cs.onSurfaceVariant);
    final cor = n > regra.limite ? corAtraso(context) : (n == regra.limite ? corAviso(context) : (n == 0 ? cs.onSurfaceVariant : cs.primary));
    return ('$n de ${regra.limite}', cor);
  }

  int _orcamentos(DateTime d) => _doDia(d).where((e) => e.status == EncomendaCodigos.orcamento).length;

  Widget _calendario() {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final diasNoMes = DateTime(_mes.year, _mes.month + 1, 0).day;
    // Semana começando no domingo.
    final antes = _mes.weekday % 7;
    final semanas = ((antes + diasNoMes) / 7).ceil();
    return LayoutBuilder(builder: (context, c) {
      final altura = ((c.maxHeight - 28) / semanas).clamp(84.0, 140.0);
      return SingleChildScrollView(
        child: Column(
          children: [
            SizedBox(
              height: 24,
              child: Row(
                children: [
                  for (final s in const ['dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb'])
                    Expanded(child: Text(s, textAlign: TextAlign.center, style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant))),
                ],
              ),
            ),
            for (var s = 0; s < semanas; s++)
              SizedBox(
                height: altura,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < 7; i++)
                      Expanded(
                        child: switch (s * 7 + i - antes + 1) {
                          final n when n >= 1 && n <= diasNoMes => _celula(DateTime(_mes.year, _mes.month, n), altura),
                          _ => const SizedBox.shrink(),
                        },
                      ),
                  ],
                ),
              ),
          ],
        ),
      );
    });
  }

  Widget _celula(DateTime d, double altura) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final regra = _regra(d);
    final (texto, cor) = _ocupacao(d);
    final lista = _doDia(d);
    // Quantas cabem: cabeçalho de ~50px e 18px por linha.
    final cabem = ((altura - 50) / 18).floor().clamp(1, 5);
    final mostrar = lista.length <= cabem ? lista.length : cabem - 1;
    final passado = EncomendaContas.diasAte(d, DateTime.now()) < 0;
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: regra.bloqueado ? cs.surfaceContainerHighest.withValues(alpha: 0.8) : cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: _hoje(d) ? BorderSide(color: cs.primary, width: 2) : BorderSide(color: cs.outline.withValues(alpha: 0.2)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _abrirDia(d),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('${d.day}',
                        style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800, color: passado ? cs.onSurfaceVariant : cs.onSurface)),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(texto,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: t.labelSmall?.copyWith(color: cor, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                for (final e in lista.take(mostrar))
                  Text(
                    '${TimeOfDay.fromDateTime(e.entrega!).format(context)} ${e.cliente}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.labelSmall?.copyWith(color: EncomendaCodigos.statusColor(context, e.status)),
                  ),
                if (mostrar < lista.length)
                  Text('mais ${lista.length - mostrar}', style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                if (lista.isEmpty && regra.bloqueado && (regra.motivo ?? '').isNotEmpty)
                  Text(regra.motivo!, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _dias() {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final hoje = DateTime.now();
    final esteMes = _mes.year == hoje.year && _mes.month == hoje.month;
    final diasNoMes = DateTime(_mes.year, _mes.month + 1, 0).day;
    // No mês atual começa em hoje; os dias passados ficam nos outros meses.
    final primeiro = esteMes ? hoje.day : 1;
    return ListView.separated(
      itemCount: diasNoMes - primeiro + 1,
      separatorBuilder: (_, __) => const SizedBox(height: 4),
      itemBuilder: (context, i) {
        final d = DateTime(_mes.year, _mes.month, primeiro + i);
        final (texto, cor) = _ocupacao(d);
        final regra = _regra(d);
        final lista = _doDia(d);
        final orcamentos = _orcamentos(d);
        return Material(
          color: regra.bloqueado ? cs.surfaceContainerHighest.withValues(alpha: 0.8) : cs.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            side: _hoje(d) ? BorderSide(color: cs.primary, width: 2) : BorderSide(color: cs.outline.withValues(alpha: 0.2)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _abrirDia(d),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
              child: Row(
                children: [
                  SizedBox(
                    width: 40,
                    child: Column(
                      children: [
                        Text('${d.day}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                        Text(dataComSemana(d).substring(0, 3), style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final e in lista)
                          Text(
                            '${TimeOfDay.fromDateTime(e.entrega!).format(context)} ${e.cliente}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t.bodyMedium?.copyWith(color: EncomendaCodigos.statusColor(context, e.status)),
                          ),
                        if (lista.isEmpty)
                          Text((regra.motivo ?? '').isEmpty ? 'Sem encomendas' : regra.motivo!,
                              style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                        if (orcamentos > 0)
                          Text(orcamentos == 1 ? '1 ainda é orçamento' : '$orcamentos ainda são orçamentos',
                              style: t.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(texto, style: t.labelLarge?.copyWith(color: cor, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Encomendas do dia e, para administradores, o limite. Devolve o número da
/// encomenda a abrir, o dia (nova encomenda) ou true se o limite mudou.
class _DiaDialog extends StatefulWidget {
  const _DiaDialog({
    required this.dia,
    required this.regra,
    required this.limitePadrao,
    required this.encomendas,
    required this.empresaId,
    required this.admin,
  });

  final DateTime dia;
  final DiaAgenda regra;
  final int limitePadrao;
  final List<Encomenda> encomendas;
  final int empresaId;
  final bool admin;

  @override
  State<_DiaDialog> createState() => _DiaDialogState();
}

class _DiaDialogState extends State<_DiaDialog> {
  late bool _bloqueado = widget.regra.bloqueado;
  late final _limite = TextEditingController(text: '${widget.regra.bloqueado ? widget.limitePadrao : widget.regra.limite}');
  late final _motivo = TextEditingController(text: widget.regra.motivo ?? '');
  bool _gravando = false;
  String? _erro;

  @override
  void dispose() {
    _limite.dispose();
    _motivo.dispose();
    super.dispose();
  }

  Future<void> _gravar({bool padrao = false}) async {
    final n = int.tryParse(_limite.text.trim());
    if (!padrao && !_bloqueado && (n == null || n < 1)) return setState(() => _erro = 'Informe o limite do dia.');
    setState(() {
      _gravando = true;
      _erro = null;
    });
    try {
      final motivo = _motivo.text.trim();
      padrao
          ? await EncomendaService.limparDia(widget.empresaId, widget.dia)
          : await EncomendaService.gravarDia(widget.empresaId, widget.dia,
              limite: _bloqueado ? 0 : n!, motivo: motivo.isEmpty ? null : motivo);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('Agenda: gravar dia falhou: $e');
      if (!mounted) return;
      setState(() {
        _gravando = false;
        _erro = 'Não foi possível gravar o dia.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final ocupadas = widget.encomendas.where((e) => EncomendaCodigos.ocupaAgenda(e.status)).length;
    final motivo = (widget.regra.motivo ?? '').trim();
    return AlertDialog(
      title: Text(dataComSemana(widget.dia)),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                [
                  widget.regra.bloqueado ? 'Dia bloqueado' : '$ocupadas de ${widget.regra.limite} encomendas aceitas',
                  if (motivo.isNotEmpty) motivo,
                ].join(' • '),
                style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final e in widget.encomendas)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                  child: EncomendaCard(encomenda: e, onAbrir: () => Navigator.of(context).pop(e.id)),
                ),
              if (widget.admin) ...[
                const Divider(height: AppSpacing.lg),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Bloquear o dia'),
                  subtitle: const Text('Feriado, folga ou agenda fechada'),
                  value: _bloqueado,
                  onChanged: _gravando ? null : (v) => setState(() => _bloqueado = v),
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!_bloqueado) ...[
                      SizedBox(
                        width: 100,
                        child: TextField(
                          controller: _limite,
                          keyboardType: TextInputType.number,
                          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
                          decoration: const InputDecoration(labelText: 'Limite'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    Expanded(
                      child: TextField(
                        controller: _motivo,
                        maxLength: 100,
                        decoration: const InputDecoration(labelText: 'Motivo', counterText: ''),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    FilledButton.tonal(onPressed: _gravando ? null : _gravar, child: const Text('Gravar o dia')),
                    if (widget.regra.proprio)
                      TextButton(
                        onPressed: _gravando ? null : () => _gravar(padrao: true),
                        child: Text('Voltar ao limite padrão (${widget.limitePadrao})'),
                      ),
                  ],
                ),
              ],
              if (_erro != null) Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Fechar')),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).pop(widget.dia),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Nova encomenda'),
        ),
      ],
    );
  }
}
