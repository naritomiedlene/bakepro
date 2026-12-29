import 'package:bakepro/services/nfce_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

/// Configurações > Cupom fiscal (NFC-e pela Focus NFe): liga a emissão,
/// ambiente, CFOP/CSOSN e os tokens da Focus (só gravação; o app não lê).
class CupomFiscalConfig extends StatefulWidget {
  const CupomFiscalConfig({super.key});

  @override
  State<CupomFiscalConfig> createState() => _CupomFiscalConfigState();
}

class _CupomFiscalConfigState extends State<CupomFiscalConfig> {
  bool _carregando = true;
  bool _semTabela = false;
  bool _salvando = false;
  NfceConfig _config = NfceConfig.padrao;

  bool _ativo = false;
  String _ambiente = 'H';
  final _cfop = TextEditingController();
  final _csosn = TextEditingController();
  final _tokenH = TextEditingController();
  final _tokenP = TextEditingController();
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _cfop.dispose();
    _csosn.dispose();
    _tokenH.dispose();
    _tokenP.dispose();
    super.dispose();
  }

  Future<void> _carregar() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    final cfg = await NfceService.carregarConfig(empresaId, comTokens: true);
    if (!mounted) return;
    setState(() {
      _semTabela = cfg == null;
      _config = cfg ?? NfceConfig.padrao;
      _ativo = _config.ativo;
      _ambiente = _config.ambiente;
      _cfop.text = _config.cfop;
      _csosn.text = _config.csosn;
      _tokenH.clear();
      _tokenP.clear();
      _carregando = false;
    });
  }

  Future<void> _salvar() async {
    final empresaId = context.read<AppSessionController>().empresaId;
    if (empresaId == null) return;
    final cfop = _cfop.text.trim();
    final csosn = _csosn.text.trim();
    if (cfop.length != 4) return setState(() => _erro = 'CFOP deve ter 4 dígitos.');
    if (csosn.length != 3) return setState(() => _erro = 'CSOSN deve ter 3 dígitos.');
    final temToken = _ambiente == 'P'
        ? (_config.temTokenProducao || _tokenP.text.trim().isNotEmpty)
        : (_config.temTokenHomologacao || _tokenH.text.trim().isNotEmpty);
    if (_ativo && !temToken) {
      return setState(() => _erro = 'Informe o token de ${_ambiente == 'P' ? 'produção' : 'homologação'} para ligar a emissão.');
    }
    setState(() {
      _erro = null;
      _salvando = true;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await NfceService.salvarConfig(
        empresaId,
        ativo: _ativo,
        ambiente: _ambiente,
        cfop: cfop,
        csosn: csosn,
        tokenHomologacao: _tokenH.text,
        tokenProducao: _tokenP.text,
      );
      messenger.showSnackBar(const SnackBar(content: Text('Configuração do cupom fiscal salva.')));
      await _carregar();
    } catch (e) {
      debugPrint('CupomFiscalConfig: falha ao salvar: $e');
      if (mounted) setState(() => _erro = 'Não foi possível salvar a configuração do cupom fiscal.');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Widget _token(TextEditingController c, String rotulo, bool cadastrado) => TextField(
        controller: c,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: rotulo,
          helperText: cadastrado ? 'Cadastrado. Deixe em branco para manter.' : 'Não cadastrado.',
          prefixIcon: Icon(cadastrado ? Icons.check_circle_rounded : Icons.key_rounded),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    if (_carregando) {
      return const Padding(padding: AppSpacing.paddingMd, child: LinearProgressIndicator());
    }
    if (_semTabela) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
        child: Text(
          'Para usar o cupom fiscal, rode no Supabase o SQL sql/nfce_focus.sql (veja supabase/functions/nfce/LEIA-ME.md).',
          style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
        ),
      );
    }
    final digitos = [FilteringTextInputFormatter.digitsOnly];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            value: _ativo,
            onChanged: _salvando ? null : (v) => setState(() => _ativo = v),
            title: const Text('Emitir cupom fiscal (NFC-e)', style: TextStyle(fontWeight: FontWeight.w600)),
            subtitle: const Text('Ligado: os pedidos embalados mostram o botão "Cupom fiscal". Emissão pela Focus NFe.'),
            contentPadding: EdgeInsets.zero,
          ),
          const SizedBox(height: AppSpacing.sm),
          Text('Ambiente', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: AppSpacing.xs),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'H', label: Text('HOMOLOGAÇÃO', maxLines: 1, softWrap: false)),
              ButtonSegment(value: 'P', label: Text('PRODUÇÃO', maxLines: 1, softWrap: false)),
            ],
            selected: {_ambiente},
            showSelectedIcon: false,
            onSelectionChanged: _salvando ? null : (v) => setState(() => _ambiente = v.first),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            _ambiente == 'P'
                ? 'Produção: o cupom tem valor fiscal e vai para a SEFAZ.'
                : 'Homologação: cupons de teste, sem valor fiscal.',
            style: t.bodySmall?.copyWith(color: _ambiente == 'P' ? cs.error : cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _cfop,
                  keyboardType: TextInputType.number,
                  inputFormatters: digitos,
                  maxLength: 4,
                  decoration: const InputDecoration(labelText: 'CFOP', counterText: ''),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: TextField(
                  controller: _csosn,
                  keyboardType: TextInputType.number,
                  inputFormatters: digitos,
                  maxLength: 3,
                  decoration: const InputDecoration(labelText: 'CSOSN', counterText: ''),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Valem para os produtos sem CFOP e CSOSN próprios no cadastro. Confira com o contador.',
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.md),
          _token(_tokenH, 'Token Focus (homologação)', _config.temTokenHomologacao),
          const SizedBox(height: AppSpacing.sm),
          _token(_tokenP, 'Token Focus (produção)', _config.temTokenProducao),
          if (_erro != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(_erro!, style: t.bodyMedium?.copyWith(color: cs.error)),
          ],
          const SizedBox(height: AppSpacing.md),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _salvando ? null : _salvar,
              icon: _salvando
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_rounded),
              label: const Text('Salvar'),
            ),
          ),
        ],
      ),
    );
  }
}
