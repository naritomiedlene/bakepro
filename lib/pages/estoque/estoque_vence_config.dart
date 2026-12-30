import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

/// Configurações > Controle de estoque: antecedência do aviso de validade.
class EstoqueVenceConfig extends StatefulWidget {
  const EstoqueVenceConfig({super.key});

  @override
  State<EstoqueVenceConfig> createState() => _EstoqueVenceConfigState();
}

class _EstoqueVenceConfigState extends State<EstoqueVenceConfig> {
  final _dias = TextEditingController();
  int? _salvo;
  bool _salvando = false;
  String? _aviso;
  bool _erro = false;

  @override
  void initState() {
    super.initState();
    ConfiguracaoService.lerEstoqueVenceDias(context.read<AppSessionController>().empresaId).then((n) {
      if (!mounted) return;
      setState(() {
        _salvo = n;
        _dias.text = '$n';
      });
    });
  }

  @override
  void dispose() {
    _dias.dispose();
    super.dispose();
  }

  Future<void> _salvar() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    final n = int.tryParse(_dias.text.trim());
    if (empresaId == null) return;
    if (n == null || n < 1 || n > 99) {
      setState(() {
        _aviso = 'Informe de 1 a 99 dias.';
        _erro = true;
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _salvando = true);
    String aviso;
    var erro = false;
    try {
      await ConfiguracaoService.gravarTexto(empresaId, ConfiguracaoService.estoqueVenceDias, '$n');
      _salvo = n;
      aviso = 'Salvo: avisar $n ${n == 1 ? 'dia' : 'dias'} antes.';
    } catch (e) {
      debugPrint('Configurações: gravar aviso de validade falhou: $e');
      aviso = 'Não foi possível salvar o prazo.';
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
          const Text('Avisar que vai vencer', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(
            'Quantos dias antes da validade um lote aparece em "Vence em breve", nas telas de estoque. '
            'Padrão: ${ConfiguracaoService.estoqueVenceDiasPadrao} dias.',
            style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 140,
                child: TextField(
                  controller: _dias,
                  enabled: _salvo != null && !_salvando,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
                  onChanged: (_) => setState(() => _aviso = null),
                  onSubmitted: (_) => _salvar(),
                  decoration: const InputDecoration(labelText: 'Antes', suffixText: 'dias'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: FilledButton.tonal(
                  onPressed: _salvando || _salvo == null || _dias.text.trim() == '$_salvo' ? null : _salvar,
                  child: const Text('Salvar prazo'),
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
