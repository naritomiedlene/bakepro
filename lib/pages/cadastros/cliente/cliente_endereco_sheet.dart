import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/services/area_entrega_service.dart';
import 'package:bakepro/services/cep_service.dart';
import 'package:bakepro/services/endereco_localizacao_service.dart';
import 'package:bakepro/services/geocoding_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:bakepro/services/state/app_session_controller.dart';

/// Inclusão/edição de um endereço de entrega do cliente (`clienteendereco`).
///
/// - CEP com máscara: ao completar 8 dígitos busca o endereço (ViaCEP, com
///   BrasilAPI de reserva) e preenche logradouro, bairro, cidade e UF. Cidade,
///   UF e bairro vindos do CEP ficam travados (para mudar, troca-se o CEP).
/// - Latitude/longitude: buscadas no mapa (OpenStreetMap) em segundo plano
///   depois de salvar (EnderecoLocalizacaoService), quando
///   ainda não há coordenadas ou o endereço mudou; também pelo botão Localizar.
///
/// Devolve `true` quando salvou.
class ClienteEnderecoSheet extends StatefulWidget {
  const ClienteEnderecoSheet({
    super.key,
    required this.clienteId,
    required this.empresaId,
    required this.clienteNome,
    this.initialRow,
    this.sobreOutraTela = false,
  });

  final int clienteId;
  final int empresaId;
  final String clienteNome;
  final Map<String, dynamic>? initialRow;

  /// Aberto por cima de outro formulário (ex.: pedido): borda em destaque,
  /// como nos cadastros abertos de dentro de outro.
  final bool sobreOutraTela;

  @override
  State<ClienteEnderecoSheet> createState() => _ClienteEnderecoSheetState();
}

class _ClienteEnderecoSheetState extends State<ClienteEnderecoSheet> {
  final _cep = TextEditingController();
  final _logradouro = TextEditingController();
  final _numero = TextEditingController();
  final _complemento = TextEditingController();
  final _bairro = TextEditingController();
  final _cidade = TextEditingController();
  final _nomeContato = TextEditingController();
  final _logradouroFocus = FocusNode(debugLabel: 'endereco_logradouro');
  final _numeroFocus = FocusNode(debugLabel: 'endereco_numero');

  int? _tipoEnderecoId;
  int? _ufId;
  String _status = 'A';

  List<Map<String, dynamic>> _tipos = const [];
  List<Map<String, dynamic>> _ufs = const [];
  bool _carregandoOpcoes = true;
  AreaEntrega _area = const AreaEntrega([]);

  // Busca do CEP.
  bool _cepBuscando = false;
  String? _cepErro;
  String? _cepAviso;
  String _cepUltimoBuscado = '';
  int _cepRequisicao = 0;
  bool _travaCidadeUf = false;
  bool _travaBairro = false;

  // Coordenadas.
  String? _latitude;
  String? _longitude;
  String? _precisaoTexto;
  bool _localizando = false;
  String? _localizacaoErro;

  /// Endereço (rua, número, bairro, cidade, UF, CEP) das coordenadas atuais:
  /// se mudar, as coordenadas são buscadas de novo depois de salvar.
  String? _assinaturaLocalizada;

  bool _salvando = false;
  String? _erro;

  bool get _isEdit => widget.initialRow != null;

  @override
  void initState() {
    super.initState();
    final row = widget.initialRow;
    if (row != null) {
      _cep.text = CepService.formatar(row['cep']?.toString() ?? '');
      _logradouro.text = row['logradouro']?.toString() ?? '';
      _numero.text = row['numero']?.toString() ?? '';
      _complemento.text = row['complemento']?.toString() ?? '';
      _bairro.text = row['bairro']?.toString() ?? '';
      _cidade.text = row['cidade']?.toString() ?? '';
      _nomeContato.text = row['nomecontato']?.toString() ?? '';
      _tipoEnderecoId = (row['tipoenderecoid'] as num?)?.toInt();
      _ufId = (row['ufid'] as num?)?.toInt();
      final st = row['status']?.toString().trim().toUpperCase();
      _status = st == 'I' ? 'I' : 'A';
      final lat = row['latitude']?.toString().trim();
      final lon = row['longitude']?.toString().trim();
      if (lat != null && lat.isNotEmpty && lon != null && lon.isNotEmpty) {
        _latitude = lat;
        _longitude = lon;
      }
      final cepDigits = CepService.somenteDigitos(_cep.text);
      if (cepDigits.length == 8) {
        _cepUltimoBuscado = cepDigits;
        _travaCidadeUf = _cidade.text.trim().isNotEmpty && _ufId != null;
        _travaBairro = _bairro.text.trim().isNotEmpty;
      }
    }
    _carregarOpcoes().then((_) {
      if (!mounted) return;
      _assinaturaLocalizada = _latitude == null ? null : _assinaturaEndereco();
    });
  }

  @override
  void dispose() {
    for (final c in [_cep, _logradouro, _numero, _complemento, _bairro, _cidade, _nomeContato]) {
      c.dispose();
    }
    _logradouroFocus.dispose();
    _numeroFocus.dispose();
    super.dispose();
  }

  Future<void> _carregarOpcoes() async {
    try {
      final tiposQuery = SupabaseConfig.client
          .from('tipoendereco')
          .select('tipoenderecoid,nome,status')
          .eq('empresaid', widget.empresaId);
      // Só tipos ativos; na edição, mantém o tipo atual mesmo se inativo.
      final atual = _tipoEnderecoId;
      final tipos = await (atual == null
              ? tiposQuery.eq('status', 'A')
              : tiposQuery.or('status.eq.A,tipoenderecoid.eq.$atual'))
          .order('nome');
      final ufs = await SupabaseService.select('uf', select: 'ufid,sigla', orderBy: 'sigla', limit: 100);
      final area = await AreaEntrega.carregar(widget.empresaId, forcar: true);
      if (!mounted) return;
      setState(() {
        _area = area;
        _tipos = List<Map<String, dynamic>>.from(tipos);
        _ufs = ufs;
        _carregandoOpcoes = false;
        // Um único tipo cadastrado: já vem selecionado.
        if (_tipoEnderecoId == null && _tipos.length == 1) _tipoEnderecoId = (_tipos.first['tipoenderecoid'] as num?)?.toInt();
      });
    } catch (e) {
      debugPrint('ClienteEndereco: falha ao carregar opções: $e');
      if (!mounted) return;
      setState(() {
        _carregandoOpcoes = false;
        _erro = 'Não foi possível carregar os tipos de endereço e as UFs.';
      });
    }
  }

  String? _ufSigla(int? ufId) {
    if (ufId == null) return null;
    for (final r in _ufs) {
      if ((r['ufid'] as num?)?.toInt() == ufId) return r['sigla']?.toString();
    }
    return null;
  }

  int? _ufIdPorSigla(String sigla) {
    if (sigla.isEmpty) return null;
    for (final r in _ufs) {
      if ((r['sigla'] ?? '').toString().toUpperCase() == sigla.toUpperCase()) return (r['ufid'] as num?)?.toInt();
    }
    return null;
  }

  String _assinaturaEndereco() => [
        _logradouro.text,
        _numero.text,
        _bairro.text,
        _cidade.text,
        _ufSigla(_ufId) ?? '',
        CepService.somenteDigitos(_cep.text),
      ].map((s) => normalizeCollapsedSpaces(s).toLowerCase()).join('|');

  // ---------------------------------------------------------------- CEP

  void _onCepChanged(String text) {
    _limparErro();
    final digits = CepService.somenteDigitos(text);
    if (digits.length < 8) {
      _cepUltimoBuscado = '';
      _cepRequisicao++; // descarta resposta pendente
      if (_cepBuscando || _cepErro != null || _cepAviso != null || _travaCidadeUf || _travaBairro) {
        setState(() {
          _cepBuscando = false;
          _cepErro = null;
          _cepAviso = null;
          _travaCidadeUf = false;
          _travaBairro = false;
        });
      }
      return;
    }
    if (digits == _cepUltimoBuscado) return;
    _buscarCep(digits);
  }

  Future<void> _buscarCep(String digits) async {
    _cepUltimoBuscado = digits;
    final req = ++_cepRequisicao;
    setState(() {
      _cepBuscando = true;
      _cepErro = null;
      _cepAviso = null;
      _travaCidadeUf = false;
      _travaBairro = false;
    });
    try {
      final end = await CepService.buscar(digits);
      if (!mounted || req != _cepRequisicao) return;
      // Sempre substitui rua e bairro: vazio limpa o que veio de um CEP anterior.
      _logradouro.text = end.logradouro;
      _bairro.text = end.bairro;
      if (end.cidade.isNotEmpty) _cidade.text = end.cidade;
      final ufId = _ufIdPorSigla(end.uf);
      setState(() {
        if (ufId != null) _ufId = ufId;
        _cepBuscando = false;
        _travaCidadeUf = end.cidade.isNotEmpty && ufId != null;
        _travaBairro = end.bairro.isNotEmpty;
        _cepAviso = end.isCepGeralDaCidade
            ? 'CEP geral da cidade: preencha o logradouro e o bairro.'
            : (ufId == null && end.uf.isNotEmpty ? 'UF ${end.uf} não encontrada: selecione manualmente.' : null);
      });
      if (end.isCepGeralDaCidade) {
        _logradouroFocus.requestFocus();
      } else {
        _numeroFocus.requestFocus();
      }
    } on CepNaoEncontradoException {
      if (!mounted || req != _cepRequisicao) return;
      setState(() {
        _cepBuscando = false;
        _cepErro = 'CEP não encontrado. Confira o número ou preencha o endereço manualmente.';
      });
    } catch (e) {
      debugPrint('ClienteEndereco: busca de CEP falhou: $e');
      if (!mounted || req != _cepRequisicao) return;
      setState(() {
        _cepBuscando = false;
        _cepErro = 'Não foi possível consultar o CEP (sem conexão?). Preencha o endereço manualmente.';
        _cepUltimoBuscado = '';
      });
    }
  }

  // ---------------------------------------------------------- Localização

  bool get _enderecoCompletoParaLocalizar =>
      _logradouro.text.trim().isNotEmpty && _cidade.text.trim().isNotEmpty && _ufId != null;

  /// Busca latitude/longitude do endereço atual. Devolve se encontrou.
  Future<bool> _localizar() async {
    if (_localizando) return false;
    setState(() {
      _localizando = true;
      _localizacaoErro = null;
    });
    try {
      final geo = await GeocodingService.buscar(
        logradouro: _logradouro.text,
        numero: _numero.text,
        bairro: _bairro.text,
        cidade: _cidade.text,
        uf: _ufSigla(_ufId) ?? '',
        cep: _cep.text,
      );
      if (!mounted) return false;
      setState(() {
        _localizando = false;
        if (geo == null) {
          _localizacaoErro = 'Endereço não encontrado no mapa. Confira a rua e o número.';
        } else {
          _latitude = geo.latitudeTexto;
          _longitude = geo.longitudeTexto;
          _precisaoTexto = geo.descricaoPrecisao;
          _assinaturaLocalizada = _assinaturaEndereco();
        }
      });
      return geo != null;
    } catch (e) {
      debugPrint('ClienteEndereco: localização falhou: $e');
      if (!mounted) return false;
      setState(() {
        _localizando = false;
        _localizacaoErro = 'Não foi possível consultar o mapa agora.';
      });
      return false;
    }
  }

  /// Cidade/UF preenchidas e fora das cidades atendidas (Configurações).
  bool get _foraDaArea {
    final cidade = _texto(_cidade);
    final uf = _ufSigla(_ufId);
    if (cidade.isEmpty || uf == null) return false;
    return !_area.atende(cidade, uf);
  }

  String get _mensagemForaDaArea => _area.mensagemFora(_texto(_cidade), _ufSigla(_ufId) ?? '');

  /// Distância (km) do endereço até a confeitaria, quando há coordenadas
  /// atualizadas e raio configurado.
  double? get _distanciaKm {
    if (!_area.temRaio || _latitude == null || _localizacaoDesatualizada) return null;
    return _area.distanciaKm(double.tryParse(_latitude!), double.tryParse(_longitude ?? ''));
  }

  bool get _foraDoRaio {
    final d = _distanciaKm;
    return d != null && d > _area.raioKm!;
  }

  Future<bool> _confirmarForaDaArea(String mensagem, String marca) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.wrong_location_rounded),
        title: const Text('Endereço fora da área de entrega'),
        content: Text('$mensagem\n\nComo administrador, você pode salvar mesmo assim. '
            'O endereço ficará marcado como "$marca".'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Salvar mesmo assim')),
        ],
      ),
    );
    return ok == true;
  }

  bool get _localizacaoDesatualizada => _latitude != null && _assinaturaLocalizada != _assinaturaEndereco();

  // ---------------------------------------------------------------- Salvar

  void _limparErro() {
    if (_erro != null) setState(() => _erro = null);
  }

  void _falhar(String msg) {
    if (!mounted) return;
    setState(() => _erro = msg);
  }

  String _texto(TextEditingController c) => normalizeCollapsedSpaces(c.text);

  Future<void> _salvar() async {
    if (_salvando) return;
    FocusScope.of(context).unfocus();

    final cep = CepService.somenteDigitos(_cep.text);
    if (_tipoEnderecoId == null) return _falhar('Selecione o tipo de endereço.');
    if (cep.length != 8) return _falhar('Informe o CEP com 8 dígitos.');
    if (_texto(_logradouro).isEmpty) return _falhar('Informe o logradouro.');
    if (_texto(_numero).isEmpty) return _falhar('Informe o número (ou "s/n").');
    if (_texto(_bairro).isEmpty) return _falhar('Informe o bairro.');
    if (_texto(_cidade).isEmpty) return _falhar('Informe a cidade.');
    if (_ufId == null) return _falhar('Selecione a UF.');
    final isAdmin = context.read<AppSessionController>().isAdminEmpresa;

    setState(() {
      _salvando = true;
      _erro = null;
    });
    try {
      // Raio de entrega configurado: precisa do ponto para conferir a distância.
      // Espera o mapa no máximo 5s; sem resposta, salva e a distância fica
      // "não verificada" até a busca em segundo plano terminar.
      final precisaPonto = _latitude == null || _localizacaoDesatualizada;
      if (precisaPonto && _area.temRaio && !_foraDaArea) {
        final geo = await GeocodingService.buscar(
          logradouro: _texto(_logradouro),
          numero: _texto(_numero),
          bairro: _texto(_bairro),
          cidade: _texto(_cidade),
          uf: _ufSigla(_ufId) ?? '',
          cep: cep,
        ).timeout(const Duration(seconds: 5), onTimeout: () => null);
        if (!mounted) return;
        if (geo != null) {
          setState(() {
            _latitude = geo.latitudeTexto;
            _longitude = geo.longitudeTexto;
            _precisaoTexto = geo.descricaoPrecisao;
            _assinaturaLocalizada = _assinaturaEndereco();
          });
        }
      }

      // Fora da área (cidade ou raio): bloqueia; administrador pode salvar.
      String? foraMsg;
      var marca = '';
      if (_foraDaArea) {
        foraMsg = _mensagemForaDaArea;
        marca = 'Fora da área';
      } else if (_foraDoRaio) {
        foraMsg = _area.mensagemForaDoRaio(_distanciaKm!);
        marca = 'Fora do raio';
      }
      if (foraMsg != null) {
        if (!isAdmin) {
          return _falhar('$foraMsg Somente um administrador pode cadastrar endereço fora da área.');
        }
        if (!await _confirmarForaDaArea(foraMsg, marca)) return;
        if (!mounted) return;
      }

      // Coordenadas que faltarem: grava sem elas e busca em segundo plano.
      final localizarDepois = _latitude == null || _localizacaoDesatualizada;
      if (localizarDepois) {
        _latitude = null;
        _longitude = null;
      }

      final data = <String, dynamic>{
        'empresaid': widget.empresaId,
        'clienteid': widget.clienteId,
        'tipoenderecoid': _tipoEnderecoId,
        'cep': cep,
        'logradouro': _texto(_logradouro),
        'numero': _texto(_numero),
        // NOT NULL no banco: vazio grava ''.
        'complemento': _texto(_complemento),
        'bairro': _texto(_bairro),
        'cidade': _texto(_cidade),
        'ufid': _ufId,
        'nomecontato': _texto(_nomeContato).isEmpty ? null : _texto(_nomeContato),
        'status': _status,
        'latitude': _latitude,
        'longitude': _longitude,
      };

      int? id;
      if (_isEdit) {
        id = (widget.initialRow!['clienteenderecoid'] as num?)?.toInt();
        await SupabaseService.update('clienteendereco', data, filters: {'clienteenderecoid': id});
      } else {
        final rows = await SupabaseService.insert('clienteendereco', data);
        id = rows.isEmpty ? null : (rows.first['clienteenderecoid'] as num?)?.toInt();
      }
      if (localizarDepois && id != null) {
        EnderecoLocalizacaoService.localizar(
          clienteEnderecoId: id,
          logradouro: data['logradouro'] as String,
          numero: data['numero'] as String,
          bairro: data['bairro'] as String,
          cidade: data['cidade'] as String,
          uf: _ufSigla(_ufId) ?? '',
          cep: cep,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('ClienteEndereco: salvar falhou: $e');
      _falhar('Não foi possível salvar o endereço. Tente novamente.');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  // ------------------------------------------------------------------- UI

  InputDecoration _decoracao(String label, {bool obrigatorio = false, bool travado = false, String? helper, String? erro, Widget? sufixo, String? hint}) {
    return InputDecoration(
      labelText: obrigatorio ? '$label *' : label,
      hintText: hint,
      helperText: helper,
      helperMaxLines: 2,
      errorText: erro,
      errorMaxLines: 4,
      suffixIcon: sufixo ?? (travado ? const Icon(Icons.lock_rounded) : null),
    );
  }

  Widget _campo(
    TextEditingController c,
    String label, {
    bool obrigatorio = false,
    bool travado = false,
    int? maxLength,
    FocusNode? focusNode,
  }) {
    return TextField(
      controller: c,
      focusNode: focusNode,
      readOnly: travado,
      maxLength: maxLength,
      textCapitalization: TextCapitalization.sentences,
      onChanged: (_) {
        _limparErro();
        // Atualiza o aviso de "endereço mudou" e o de fora da área de entrega.
        setState(() {});
      },
      decoration: _decoracao(label, obrigatorio: obrigatorio, travado: travado),
    );
  }

  Widget _linha(BuildContext context, List<Widget> campos, {List<int>? flex}) {
    // Celular: um campo por linha; tela larga: lado a lado.
    if (MediaQuery.sizeOf(context).width < 600) {
      return Column(children: [
        for (var i = 0; i < campos.length; i++) ...[if (i > 0) const SizedBox(height: AppSpacing.md), campos[i]],
      ]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < campos.length; i++) ...[
          if (i > 0) const SizedBox(width: AppSpacing.md),
          Expanded(flex: flex?[i] ?? 1, child: campos[i]),
        ],
      ],
    );
  }

  Widget _cardLocalizacao(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final temPonto = _latitude != null && _longitude != null;
    final desatualizada = _localizacaoDesatualizada;

    final String descricao;
    if (_localizando) {
      descricao = 'Buscando a localização no mapa…';
    } else if (_localizacaoErro != null) {
      descricao = _localizacaoErro!;
    } else if (!temPonto) {
      descricao = _area.temRaio
          ? 'A latitude e a longitude são buscadas ao salvar, para conferir o raio de entrega (até 5 segundos).'
          : 'A latitude e a longitude são buscadas no mapa (OpenStreetMap) depois de salvar, sem precisar esperar.';
    } else if (desatualizada) {
      descricao = 'O endereço mudou: a localização será atualizada depois de salvar.';
    } else {
      descricao = _precisaoTexto ?? 'Localização gravada.';
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: (_localizacaoErro != null ? cs.error : cs.outline).withValues(alpha: 0.25)),
      ),
      child: Padding(
        padding: AppSpacing.paddingMd,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.location_on_rounded, color: temPonto && !desatualizada ? cs.primary : cs.onSurfaceVariant),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text('Localização', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
                TextButton.icon(
                  onPressed: _localizando || _salvando || !_enderecoCompletoParaLocalizar ? null : _localizar,
                  icon: _localizando
                      ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary))
                      : const Icon(Icons.my_location_rounded, size: 18),
                  label: const Text('Localizar'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.xs,
              children: [
                Text('Latitude: ${_latitude ?? '—'}', style: t.bodyMedium),
                Text('Longitude: ${_longitude ?? '—'}', style: t.bodyMedium),
              ],
            ),
            if (_distanciaKm != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Icon(_foraDoRaio ? Icons.wrong_location_rounded : Icons.route_rounded, size: 16, color: _foraDoRaio ? cs.error : cs.primary),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      _foraDoRaio
                          ? _area.mensagemForaDoRaio(_distanciaKm!)
                          : '${AreaEntrega.formatarKm(_distanciaKm!)} da confeitaria (limite: ${AreaEntrega.formatarKm(_area.raioKm!)}).',
                      style: t.bodySmall?.copyWith(color: _foraDoRaio ? cs.error : cs.onSurface, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.xs),
            Text(
              descricao,
              style: t.bodySmall?.copyWith(color: _localizacaoErro != null ? cs.error : cs.onSurfaceVariant, height: 1.3),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final t = Theme.of(context).textTheme;

    final tipoDropdown = SearchableSelectField<int>(
      options: [
        for (final r in _tipos)
          SearchableOption<int>(value: (r['tipoenderecoid'] as num).toInt(), label: r['nome']?.toString() ?? ''),
      ],
      value: _tipoEnderecoId,
      onChanged: _salvando
          ? null
          : (v) {
              _limparErro();
              setState(() => _tipoEnderecoId = v);
            },
      emptyText: 'Nenhum tipo de endereço ativo',
      decoration: _decoracao(
        'Tipo de endereço',
        obrigatorio: true,
        helper: !_carregandoOpcoes && _tipos.isEmpty ? 'Nenhum tipo ativo: cadastre em Cadastros básicos > Tipo de Endereço.' : null,
      ),
    );

    // Travada pelo CEP: mostra a sigla como texto (mesmo visual de Cidade/Bairro),
    // em vez do seletor desabilitado, que fica apagado e parece vazio.
    final ufSigla = _ufs.where((r) => (r['ufid'] as num?)?.toInt() == _ufId).map((r) => r['sigla']?.toString() ?? '').firstOrNull ?? '';
    final ufDropdown = _travaCidadeUf
        ? InputDecorator(
            decoration: _decoracao('UF', obrigatorio: true, travado: true),
            child: Text(ufSigla, style: Theme.of(context).textTheme.bodyLarge),
          )
        : SearchableSelectField<int>(
      options: [
        for (final r in _ufs) SearchableOption<int>(value: (r['ufid'] as num).toInt(), label: r['sigla']?.toString() ?? ''),
      ],
      value: _ufId,
      onChanged: _travaCidadeUf || _salvando
          ? null
          : (v) {
              _limparErro();
              setState(() => _ufId = v);
            },
      decoration: _decoracao('UF', obrigatorio: true, travado: _travaCidadeUf),
    );

    final cepField = TextField(
      controller: _cep,
      keyboardType: const TextInputType.numberWithOptions(decimal: false, signed: false),
      inputFormatters: const [CepInputFormatter()],
      onChanged: _onCepChanged,
      decoration: _decoracao(
        'CEP',
        obrigatorio: true,
        hint: '00000-000',
        helper: _cepBuscando
            ? 'Buscando CEP...'
            : (_cepAviso ??
                ((_travaCidadeUf || _travaBairro) ? 'Campos com cadeado vêm do CEP; para mudar, troque o CEP.' : 'Digite o CEP para preencher o endereço')),
        erro: _cepErro ?? (!_cepBuscando && _foraDaArea ? _mensagemForaDaArea : null),
        sufixo: _cepBuscando
            ? Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
              )
            : null,
      ),
    );

    final statusField = SearchableSelectField<String>(
      options: const [
        SearchableOption(value: 'A', label: 'Ativo'),
        SearchableOption(value: 'I', label: 'Inativo'),
      ],
      value: _status,
      onChanged: _salvando ? null : (v) => setState(() => _status = v),
      decoration: _decoracao('Status', obrigatorio: true),
    );

    return Padding(
      padding: EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.md, bottom: viewInsets.bottom + AppSpacing.md, top: AppSpacing.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: widget.sobreOutraTela
              ? Border.all(color: AppDestaque.cor(context), width: 1.5)
              : Border.all(color: cs.outline.withValues(alpha: 0.16)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      'Cliente: ${widget.clienteNome}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.labelMedium?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(child: Text(_isEdit ? 'Editar Endereço' : 'Novo Endereço', style: t.titleLarge)),
                  const AjudaBotao('clienteendereco'),
                  IconButton(
                    tooltip: 'Fechar',
                    onPressed: _salvando ? null : () => Navigator.of(context).pop(false),
                    icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Flexible(
                child: FocusTraversalGroup(
                  child: SingleChildScrollView(
                    child: _carregandoOpcoes
                        ? const Padding(padding: EdgeInsets.all(AppSpacing.lg), child: Center(child: CircularProgressIndicator()))
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SizedBox(height: AppSpacing.xs),
                              _linha(context, [tipoDropdown, cepField]),
                              const SizedBox(height: AppSpacing.md),
                              _linha(context, [
                                _campo(_logradouro, 'Logradouro', obrigatorio: true, maxLength: 60, focusNode: _logradouroFocus),
                                _campo(_numero, 'Número', obrigatorio: true, maxLength: 20, focusNode: _numeroFocus),
                              ], flex: const [3, 1]),
                              const SizedBox(height: AppSpacing.sm),
                              _linha(context, [
                                _campo(_complemento, 'Complemento', maxLength: 30),
                                _campo(_bairro, 'Bairro', obrigatorio: true, travado: _travaBairro, maxLength: 50),
                              ]),
                              const SizedBox(height: AppSpacing.sm),
                              _linha(context, [
                                _campo(_cidade, 'Cidade', obrigatorio: true, travado: _travaCidadeUf, maxLength: 50),
                                ufDropdown,
                              ], flex: const [3, 1]),
                              const SizedBox(height: AppSpacing.md),
                              _linha(context, [
                                _campo(_nomeContato, 'Nome do contato', maxLength: 30),
                                if (_isEdit) statusField,
                              ]),
                              const SizedBox(height: AppSpacing.sm),
                              _cardLocalizacao(context),
                            ],
                          ),
                  ),
                ),
              ),
              if (_erro != null) ...[
                const SizedBox(height: AppSpacing.md),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: cs.errorContainer.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    border: Border.all(color: cs.error.withValues(alpha: 0.25)),
                  ),
                  child: Padding(
                    padding: AppSpacing.paddingMd,
                    child: Row(
                      children: [
                        Icon(Icons.error_outline_rounded, color: cs.onErrorContainer),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(child: Text(_erro!, style: t.bodyMedium?.copyWith(color: cs.onErrorContainer))),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _salvando ? null : () => Navigator.of(context).pop(false),
                      child: Text('Cancelar', style: TextStyle(color: cs.primary)),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _salvando || _carregandoOpcoes ? null : _salvar,
                      icon: _salvando
                          ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                          : Icon(Icons.save_rounded, color: cs.onPrimary),
                      label: Text(_salvando ? 'Salvando…' : 'Salvar', style: TextStyle(color: cs.onPrimary)),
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

/// Deixa só dígitos (usado em campos numéricos simples, ex.: DDD).
class SomenteDigitosFormatter extends TextInputFormatter {
  const SomenteDigitosFormatter(this.max);
  final int max;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    var d = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (d.length > max) d = d.substring(0, max);
    return TextEditingValue(text: d, selection: TextSelection.collapsed(offset: d.length));
  }
}
