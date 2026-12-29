import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

/// Configurações > Encomendas: limite padrão de encomendas por dia.
class EncomendaLimiteConfig extends StatefulWidget {
  const EncomendaLimiteConfig({super.key});

  @override
  State<EncomendaLimiteConfig> createState() => _EncomendaLimiteConfigState();
}

class _EncomendaLimiteConfigState extends State<EncomendaLimiteConfig> {
  final _limite = TextEditingController();
  int? _salvo;
  bool _salvando = false;
  String? _aviso;
  bool _erro = false;

  @override
  void initState() {
    super.initState();
    ConfiguracaoService.lerEncomendaLimiteDia(context.read<AppSessionController>().empresaId).then((n) {
      if (!mounted) return;
      setState(() {
        _salvo = n;
        _limite.text = '$n';
      });
    });
  }

  @override
  void dispose() {
    _limite.dispose();
    super.dispose();
  }

  Future<void> _salvar() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    final n = int.tryParse(_limite.text.trim());
    if (empresaId == null) return;
    if (n == null || n < 1 || n > 99) {
      setState(() {
        _aviso = 'Informe de 1 a 99 encomendas por dia.';
        _erro = true;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _salvando = true);
    String aviso;
    var erro = false;
    try {
      await ConfiguracaoService.gravarTexto(empresaId, ConfiguracaoService.encomendaLimiteDia, '$n');
      _salvo = n;
      aviso = 'Limite salvo: $n ${n == 1 ? 'encomenda' : 'encomendas'} por dia.';
    } catch (e) {
      debugPrint('Configurações: gravar limite de encomendas falhou: $e');
      aviso = 'Não foi possível salvar o limite.';
      erro = true;
    }
    if (!mounted) return;
    setState(() {
      _salvando = false;
      _aviso = aviso;
      _erro = erro;
    });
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
          const Text('Limite de encomendas por dia', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            'Quantas encomendas cabem em cada dia de entrega. Passando disto, o app avisa, mas deixa salvar. '
            'Para mudar ou bloquear um dia só, use a Agenda, na tela de Encomendas. '
            'Padrão: ${ConfiguracaoService.encomendaLimiteDiaPadrao}.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _limite,
                  enabled: _salvo != null && !_salvando,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
                  onChanged: (_) => setState(() => _aviso = null),
                  onSubmitted: (_) => _salvar(),
                  decoration: const InputDecoration(labelText: 'Por dia'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: FilledButton.tonal(
                  onPressed: _salvando || _salvo == null || _limite.text.trim() == '$_salvo' ? null : _salvar,
                  child: const Text('Salvar limite'),
                ),
              ),
            ],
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
