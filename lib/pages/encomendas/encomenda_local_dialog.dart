import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/services/area_entrega_service.dart';
import 'package:bakepro/services/cep_service.dart';
import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/geocoding_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// "87 km da confeitaria, em linha reta (aproximado: centro da cidade)", ou
/// null sem o ponto ou sem o local da confeitaria.
String? distanciaDoEvento(LocalEvento local, AreaEntrega area) {
  final km = area.distanciaKm(double.tryParse(local.latitude ?? ''), double.tryParse(local.longitude ?? ''));
  if (km == null) return null;
  final aproximado = switch (local.precisao) {
    GeoPrecisao.cep => ' (aproximado: centro do CEP)',
    GeoPrecisao.cidade => ' (aproximado: centro da cidade)',
    _ => '',
  };
  return '${AreaEntrega.formatarKm(km)} da confeitaria, em linha reta$aproximado';
}

/// Endereço do local do evento. Devolve o endereço (vazio = apagado), ou null
/// se desistiu. A localização é buscada no mapa ao confirmar.
Future<LocalEvento?> mostrarLocalEvento(BuildContext context, {required LocalEvento local, required AreaEntrega area}) =>
    showDialog<LocalEvento>(context: context, builder: (_) => _LocalDialog(local: local, area: area));

class _LocalDialog extends StatefulWidget {
  const _LocalDialog({required this.local, required this.area});

  final LocalEvento local;
  final AreaEntrega area;

  @override
  State<_LocalDialog> createState() => _LocalDialogState();
}

class _LocalDialogState extends State<_LocalDialog> {
  late final _cep = TextEditingController(text: CepService.formatar(widget.local.cep));
  late final _logradouro = TextEditingController(text: widget.local.logradouro);
  late final _numero = TextEditingController(text: widget.local.numero);
  late final _complemento = TextEditingController(text: widget.local.complemento);
  late final _bairro = TextEditingController(text: widget.local.bairro);
  late final _cidade = TextEditingController(text: widget.local.cidade);
  late final _observacao = TextEditingController(text: widget.local.observacao);
  final _logradouroFocus = FocusNode();
  final _numeroFocus = FocusNode();
  late int? _ufId = widget.local.ufId;
  late String _uf = widget.local.uf;
  List<Map<String, dynamic>> _ufs = const [];

  /// Último endereço localizado; só vale enquanto o endereço não mudar.
  late LocalEvento? _localizado = widget.local.temPonto ? widget.local : null;
  bool _localizando = false;

  bool _cepBuscando = false;
  String? _cepAviso;
  late String _cepBuscado = CepService.somenteDigitos(widget.local.cep);
  int _requisicao = 0;
  String? _aviso;
  String? _erro;

  @override
  void initState() {
    super.initState();
    _carregarUfs();
  }

  @override
  void dispose() {
    for (final c in [_cep, _logradouro, _numero, _complemento, _bairro, _cidade, _observacao]) {
      c.dispose();
    }
    _logradouroFocus.dispose();
    _numeroFocus.dispose();
    super.dispose();
  }

  Future<void> _carregarUfs() async {
    try {
      final ufs = await SupabaseService.select('uf', select: 'ufid,sigla', orderBy: 'sigla', limit: 100);
      if (!mounted) return;
      setState(() {
        _ufs = ufs;
        // O CEP pode ter respondido antes da lista de UFs.
        _ufId ??= _idDaUf(_uf);
      });
    } catch (e) {
      debugPrint('LocalEvento: UFs falharam: $e');
      if (mounted) setState(() => _erro = 'Não foi possível carregar as UFs. Feche e abra de novo.');
    }
  }

  int? _idDaUf(String sigla) => sigla.isEmpty
      ? null
      : (_ufs.where((r) => '${r['sigla'] ?? ''}'.toUpperCase() == sigla.toUpperCase()).firstOrNull?['ufid'] as num?)?.toInt();

  /// O que está nos campos, com o ponto do mapa se ainda for o do endereço.
  LocalEvento get _atual {
    String t(TextEditingController c) => normalizeCollapsedSpaces(c.text);
    final semPonto = LocalEvento(
      cep: CepService.somenteDigitos(_cep.text),
      logradouro: t(_logradouro),
      numero: t(_numero),
      complemento: t(_complemento),
      bairro: t(_bairro),
      cidade: t(_cidade),
      ufId: _ufId,
      uf: _uf,
      observacao: _observacao.text.trim(),
    );
    final l = _localizado;
    return l == null || l.assinaturaMapa != semPonto.assinaturaMapa ? semPonto : semPonto.comPonto(l.latitude, l.longitude, l.precisao);
  }

  void _mudou([String? _]) => setState(() {
        _erro = null;
        _aviso = null;
      });

  Future<void> _onCep(String texto) async {
    _mudou();
    final digitos = CepService.somenteDigitos(texto);
    if (digitos.length < 8) {
      _requisicao++;
      setState(() {
        _cepBuscado = '';
        _cepBuscando = false;
        _cepAviso = null;
      });
      return;
    }
    if (digitos == _cepBuscado) return;
    _cepBuscado = digitos;
    final req = ++_requisicao;
    setState(() {
      _cepBuscando = true;
      _cepAviso = null;
    });
    String? aviso;
    try {
      final e = await CepService.buscar(digitos);
      if (!mounted || req != _requisicao) return;
      _logradouro.text = e.logradouro;
      _bairro.text = e.bairro;
      // O número e o complemento eram do endereço anterior.
      _numero.clear();
      _complemento.clear();
      if (e.cidade.isNotEmpty) _cidade.text = e.cidade;
      if (e.uf.isNotEmpty) {
        _uf = e.uf;
        _ufId = _idDaUf(e.uf);
      }
      if (e.isCepGeralDaCidade) {
        aviso = 'CEP geral da cidade: preencha a rua ou a estrada.';
        _logradouroFocus.requestFocus();
      } else {
        _numeroFocus.requestFocus();
      }
    } on CepNaoEncontradoException {
      aviso = 'CEP não encontrado. Confira ou preencha o endereço.';
    } catch (e) {
      debugPrint('LocalEvento: CEP falhou: $e');
      _cepBuscado = '';
      aviso = 'Não foi possível consultar o CEP. Preencha o endereço.';
    }
    if (!mounted || req != _requisicao) return;
    setState(() {
      _cepBuscando = false;
      _cepAviso = aviso;
    });
  }

  /// Busca o ponto no mapa; sem achar a rua, vale o centro da cidade.
  Future<void> _localizar() async {
    final local = _atual;
    setState(() {
      _localizando = true;
      _aviso = null;
    });
    GeoCoordenadas? geo;
    try {
      geo = await GeocodingService.buscar(
        logradouro: local.logradouro,
        numero: local.numero,
        bairro: local.bairro,
        cidade: local.cidade,
        uf: local.uf,
        cep: local.cep,
        aceitarCidade: true,
      ).timeout(const Duration(seconds: 20));
    } catch (e) {
      debugPrint('LocalEvento: localização falhou: $e');
    }
    if (!mounted) return;
    setState(() {
      _localizando = false;
      if (geo == null) {
        _aviso = 'Local não encontrado no mapa. Confira a cidade e a rua.';
      } else {
        _localizado = local.comPonto(geo.latitudeTexto, geo.longitudeTexto, geo.precisao);
      }
    });
  }

  bool get _podeLocalizar => _atual.cidade.isNotEmpty && _ufId != null;

  Future<void> _confirmar() async {
    FocusScope.of(context).unfocus();
    void falhar(String m) => setState(() => _erro = m);
    final local = _atual;
    if (!local.semEndereco) {
      if (local.cep.isNotEmpty && local.cep.length != 8) return falhar('O CEP deve ter 8 números. Se não souber, deixe vazio.');
      if (local.cidade.isEmpty) return falhar('Informe a cidade.');
      if (local.ufId == null) return falhar('Selecione a UF.');
      if (!local.temPonto) await _localizar();
      if (!mounted) return;
    }
    Navigator.of(context).pop(_atual);
  }

  Future<void> _verNoMapa(LocalEvento l) async {
    if (!await launchUrl(GeocodingService.linkMapa(l.latitude!, l.longitude!), mode: LaunchMode.externalApplication, webOnlyWindowName: '_blank') && mounted) {
      setState(() => _aviso = 'Não foi possível abrir o mapa.');
    }
  }

  Widget _campo(TextEditingController c, String rotulo, int tamanho, {FocusNode? foco, String? dica}) => TextField(
        controller: c,
        focusNode: foco,
        maxLength: tamanho,
        enabled: !_localizando,
        textCapitalization: TextCapitalization.sentences,
        onChanged: _mudou,
        decoration: InputDecoration(labelText: rotulo, hintText: dica, counterText: ''),
      );

  Widget _linha(List<Widget> campos, List<int> flex) => telaEstreita(context)
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, c) in campos.indexed) ...[if (i > 0) const SizedBox(height: AppSpacing.md), c],
          ],
        )
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, c) in campos.indexed) ...[if (i > 0) const SizedBox(width: AppSpacing.md), Expanded(flex: flex[i], child: c)],
          ],
        );

  Widget _localizacao() {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final local = _atual;
    final leve = t.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final distancia = distanciaDoEvento(local, widget.area);
    return Container(
      padding: AppSpacing.paddingMd,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outline.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.location_on_rounded, color: local.temPonto ? cs.primary : cs.onSurfaceVariant),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text('Localização', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
              TextButton.icon(
                onPressed: _localizando || !_podeLocalizar ? null : _localizar,
                icon: _localizando
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.my_location_rounded, size: 18),
                label: const Text('Localizar'),
              ),
            ],
          ),
          if (_localizando)
            Text('Buscando no mapa…', style: leve)
          else if (!local.temPonto)
            Text(_aviso ?? 'A latitude, a longitude e a distância são buscadas ao confirmar.',
                style: _aviso == null ? leve : leve?.copyWith(color: cs.error))
          else ...[
            if (distancia != null)
              Text(distancia, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700))
            else
              Text('Para ver a distância, defina o local da confeitaria em Configurações > Área de entrega.', style: leve),
            Text('Lat. ${local.latitude} • Long. ${local.longitude}', style: leve),
            if (local.precisao != null) Text(local.precisao!.descricao, style: leve),
            if (_aviso != null) Text(_aviso!, style: leve?.copyWith(color: cs.error)),
            TextButton.icon(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => _verNoMapa(local),
              icon: const Icon(Icons.map_rounded, size: 18),
              label: const Text('Ver no mapa'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    const espaco = SizedBox(height: AppSpacing.md);
    return AlertDialog(
      title: const Text('Endereço do evento'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Espaço para o rótulo flutuante do primeiro campo.
              const SizedBox(height: 6),
              _linha([
                TextField(
                  controller: _cep,
                  enabled: !_localizando,
                  keyboardType: TextInputType.number,
                  inputFormatters: const [CepInputFormatter()],
                  onChanged: _onCep,
                  decoration: InputDecoration(
                    labelText: 'CEP',
                    hintText: '00000-000',
                    helperText: _cepBuscando ? 'Buscando CEP…' : _cepAviso ?? 'Preenche o endereço',
                    helperMaxLines: 3,
                  ),
                ),
                _campo(_logradouro, 'Rua ou estrada', 60, foco: _logradouroFocus),
              ], const [2, 3]),
              espaco,
              _linha([
                _campo(_numero, 'Número', 20, foco: _numeroFocus, dica: 'Ex.: 120 ou km 14'),
                _campo(_complemento, 'Complemento', 30),
              ], const [2, 3]),
              espaco,
              _campo(_bairro, 'Bairro', 50),
              espaco,
              _linha([
                _campo(_cidade, 'Cidade *', 50),
                SearchableSelectField<int>(
                  options: [
                    for (final r in _ufs) SearchableOption(value: (r['ufid'] as num).toInt(), label: '${r['sigla'] ?? ''}'),
                  ],
                  value: _ufId,
                  onChanged: _localizando
                      ? null
                      : (v) {
                          _ufId = v;
                          _uf = '${_ufs.where((r) => (r['ufid'] as num).toInt() == v).firstOrNull?['sigla'] ?? ''}';
                          _mudou();
                        },
                  decoration: const InputDecoration(labelText: 'UF *'),
                ),
              ], const [3, 2]),
              espaco,
              TextField(
                controller: _observacao,
                enabled: !_localizando,
                maxLength: 500,
                minLines: 2,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                onChanged: _mudou,
                decoration: const InputDecoration(
                  labelText: 'Observação do local',
                  hintText: 'Ex.: ponto de referência, portão de entrada, horário de montagem',
                  hintMaxLines: 2,
                ),
              ),
              espaco,
              _localizacao(),
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(_erro!, style: t.bodySmall?.copyWith(color: cs.error, fontWeight: FontWeight.w600)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        Row(
          children: [
            if (!widget.local.vazio)
              IconButton(
                tooltip: 'Apagar endereço',
                onPressed: _localizando ? null : () => Navigator.of(context).pop(const LocalEvento()),
                icon: Icon(Icons.delete_outline_rounded, color: cs.error),
              ),
            const Spacer(),
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Voltar')),
            const SizedBox(width: AppSpacing.xs),
            FilledButton(onPressed: _localizando || _cepBuscando ? null : _confirmar, child: const Text('Confirmar')),
          ],
        ),
      ],
    );
  }
}
