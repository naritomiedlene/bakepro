import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/pages/cadastros/cliente/cliente_endereco_sheet.dart';
import 'package:bakepro/services/area_entrega_service.dart';
import 'package:bakepro/services/cep_service.dart';
import 'package:bakepro/services/endereco_localizacao_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/documento_br.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Cadastro do cliente (dados + endereços de entrega).
///
/// [clienteId] null = novo cliente: os endereços ficam disponíveis depois de
/// salvar os dados.
class ClienteCascadePage extends StatefulWidget {
  const ClienteCascadePage({super.key, required this.clienteId, this.nomeInicial});

  final int? clienteId;

  /// Novo cliente: nome já preenchido (ex.: digitado na busca do pedido).
  final String? nomeInicial;

  @override
  State<ClienteCascadePage> createState() => _ClienteCascadePageState();
}

class _ClienteCascadePageState extends State<ClienteCascadePage> with RegistroDestaqueMixin {
  final _nome = TextEditingController();
  final _cpf = TextEditingController();
  final _cnpj = TextEditingController();
  final _email = TextEditingController();
  final _ddd = TextEditingController();
  final _cel = TextEditingController();

  int? _clienteId;
  int? _empresaId;
  String _tipo = 'F';
  Map<String, String> _salvo = const {};

  bool _loading = true;
  String? _loadError;
  bool _salvando = false;
  String? _erro;

  List<Map<String, dynamic>> _enderecos = const [];

  /// Cidades atendidas (Configurações). "Fora da área" é calculado na hora,
  /// então incluir uma cidade lá já corrige a marca dos endereços dela.
  AreaEntrega _area = const AreaEntrega([]);

  bool get _isNovo => _clienteId == null;

  @override
  void initState() {
    super.initState();
    _clienteId = widget.clienteId;
    if (_clienteId == null) {
      _nome.text = widget.nomeInicial?.trim() ?? '';
      // Atendimento em São Paulo: DDD 11 já preenchido (pode ser trocado).
      _ddd.text = '11';
    }
    for (final c in [_nome, _cpf, _cnpj, _email, _ddd, _cel]) {
      c.addListener(_onCampoMudou);
    }
    _load();
    // Localização do endereço roda em segundo plano depois de salvar:
    // ao terminar, recarrega os endereços para mostrar a latitude/longitude.
    EnderecoLocalizacaoService.concluidos.addListener(_onLocalizacaoConcluida);
    EnderecoLocalizacaoService.pendentes.addListener(_onLocalizacaoPendente);
  }

  void _onLocalizacaoConcluida() {
    if (!mounted || _clienteId == null) return;
    _load(silent: true);
  }

  void _onLocalizacaoPendente() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    EnderecoLocalizacaoService.concluidos.removeListener(_onLocalizacaoConcluida);
    EnderecoLocalizacaoService.pendentes.removeListener(_onLocalizacaoPendente);
    for (final c in [_nome, _cpf, _cnpj, _email, _ddd, _cel]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onCampoMudou() {
    if (!mounted) return;
    // Atualiza o botão Salvar (habilita só com alteração) e limpa o erro.
    setState(() => _erro = null);
  }

  Map<String, String> _snapshot() => {
        'tipo': _tipo,
        'nome': _nome.text,
        'cpf': _cpf.text,
        'cnpj': _cnpj.text,
        'email': _email.text,
        'ddd': _ddd.text,
        'cel': _cel.text,
      };

  bool get _alterado {
    final atual = _snapshot();
    return atual.entries.any((e) => (_salvo[e.key] ?? '') != e.value);
  }

  Future<void> _load({bool silent = false}) async {
    final session = context.read<AppSessionController>();
    if (!silent) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final id = _clienteId;
      if (id == null) {
        _empresaId = session.empresaId;
        // Nome vindo da busca conta como alteração (habilita Salvar).
        _salvo = {..._snapshot(), 'nome': ''};
        if (mounted) setState(() => _loading = false);
        return;
      }
      final row = await SupabaseService.selectSingle('cliente', filters: {'clienteid': id});
      if (row == null) throw Exception('Cliente $id não encontrado');
      final enderecos = await SupabaseConfig.client
          .from('clienteendereco')
          .select('*, tipoendereco:tipoenderecoid(nome), uf:ufid(sigla)')
          .eq('clienteid', id)
          .order('clienteenderecoid');
      final area = await AreaEntrega.carregar((row['empresaid'] as num?)?.toInt() ?? session.empresaId, forcar: !silent);
      if (!mounted) return;
      if (!silent) {
        _empresaId = (row['empresaid'] as num?)?.toInt() ?? session.empresaId;
        _tipo = row['tipo']?.toString().toUpperCase() == 'J' ? 'J' : 'F';
        _nome.text = row['nome']?.toString() ?? '';
        _cpf.text = DocumentoBr.formatarCpf(row['cpf']?.toString());
        _cnpj.text = DocumentoBr.formatarCnpj(row['cnpj']?.toString());
        _email.text = row['email']?.toString() ?? '';
        _ddd.text = DocumentoBr.somenteDigitos(row['dddcel']?.toString());
        _cel.text = DocumentoBr.formatarCelular(row['cel']?.toString());
        _salvo = _snapshot();
      }
      setState(() {
        _enderecos = List<Map<String, dynamic>>.from(enderecos);
        _area = area;
        _loading = false;
      });
      if (silent) mostrarRegistroEditado();
    } catch (e) {
      debugPrint('Cliente: falha ao carregar: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'Não foi possível carregar o cliente.';
      });
    }
  }

  // ---------------------------------------------------------------- Salvar

  void _falhar(String msg) {
    if (mounted) setState(() => _erro = msg);
  }

  Future<void> _salvar() async {
    if (_salvando) return;
    FocusScope.of(context).unfocus();
    final empresaId = _empresaId;
    if (empresaId == null) return _falhar('Não foi possível identificar a empresa do usuário logado.');

    final nome = normalizeCollapsedSpaces(_nome.text);
    final cpf = DocumentoBr.somenteDigitos(_cpf.text);
    final cnpj = DocumentoBr.somenteDigitos(_cnpj.text);
    final email = _email.text.trim().toLowerCase();
    final ddd = DocumentoBr.somenteDigitos(_ddd.text);
    final cel = DocumentoBr.somenteDigitos(_cel.text);

    if (nome.isEmpty) return _falhar('Informe o nome do cliente.');
    if (_tipo == 'F') {
      // CPF é opcional (muitos clientes não informam), mas se vier precisa ser válido.
      if (cpf.isNotEmpty && !DocumentoBr.cpfValido(cpf)) return _falhar('CPF inválido. Confira os números ou deixe em branco.');
    } else {
      if (cnpj.isEmpty) return _falhar('Informe o CNPJ (pessoa jurídica).');
      if (!DocumentoBr.cnpjValido(cnpj)) return _falhar('CNPJ inválido. Confira os números.');
    }
    if (email.isNotEmpty && !DocumentoBr.emailValido(email)) return _falhar('Informe um email válido.');
    if (ddd.length != 2) return _falhar('Informe o DDD com 2 dígitos.');
    if (cel.length < 8) return _falhar('Informe o celular com 8 ou 9 dígitos.');

    setState(() {
      _salvando = true;
      _erro = null;
    });
    try {
      // Documento único por empresa (o banco também garante). Sem CPF, não confere.
      final docColuna = _tipo == 'F' ? 'cpf' : 'cnpj';
      final docValor = _tipo == 'F' ? cpf : cnpj;
      if (docValor.isNotEmpty) {
        final existentes = await SupabaseService.select(
          'cliente',
          select: 'clienteid,nome',
          filters: {'empresaid': empresaId, docColuna: docValor},
          limit: 5,
        );
        final outro = existentes.where((r) => (r['clienteid'] as num?)?.toInt() != _clienteId).firstOrNull;
        if (outro != null) {
          return _falhar('Já existe um cliente com este ${_tipo == 'F' ? 'CPF' : 'CNPJ'}: ${outro['nome']}.');
        }
      }

      final data = <String, dynamic>{
        'empresaid': empresaId,
        'nome': nome,
        'tipo': _tipo,
        // Só o documento do tipo escolhido; o outro fica vazio.
        'cpf': _tipo == 'F' && cpf.isNotEmpty ? cpf : null,
        'cnpj': _tipo == 'J' ? cnpj : null,
        'email': email.isEmpty ? null : email,
        'dddcel': ddd,
        'cel': cel,
      };

      if (_isNovo) {
        final inserted = await SupabaseService.insert('cliente', data);
        final novoId = inserted.isEmpty ? null : (inserted.first['clienteid'] as num?)?.toInt();
        if (novoId == null) throw Exception('insert sem clienteid');
        _clienteId = novoId;
      } else {
        await SupabaseService.update('cliente', data, filters: {'clienteid': _clienteId});
      }
      if (!mounted) return;
      _nome.text = nome;
      _email.text = email;
      if (_tipo == 'F') {
        _cnpj.clear();
      } else {
        _cpf.clear();
      }
      _salvo = _snapshot();
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_enderecos.isEmpty ? 'Cliente salvo. Agora cadastre os endereços de entrega.' : 'Cliente salvo.'),
      ));
    } catch (e) {
      debugPrint('Cliente: salvar falhou: $e');
      _falhar('Não foi possível salvar o cliente. Tente novamente.');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  // ------------------------------------------------------------ Endereços

  Future<void> _abrirEndereco({Map<String, dynamic>? row}) async {
    final clienteId = _clienteId;
    final empresaId = _empresaId;
    if (clienteId == null || empresaId == null) return;
    if (row != null) marcarRegistroEditado(row['clienteenderecoid']);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ClienteEnderecoSheet(
        clienteId: clienteId,
        empresaId: empresaId,
        clienteNome: normalizeCollapsedSpaces(_nome.text),
        initialRow: row,
      ),
    );
    if (ok == true && mounted) await _load(silent: true);
  }

  Future<void> _excluirEndereco(Map<String, dynamic> row) async {
    final cs = Theme.of(context).colorScheme;
    final id = row['clienteenderecoid'];
    if (id is! num) return;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir endereço?',
        recordIdentifier: _linhaRua(row),
        message: 'Esta ação não poderá ser desfeita.',
        confirmLabel: 'Excluir',
        confirmColor: cs.error,
      ),
    );
    if (ok != true) return;
    try {
      // Endereço usado em pedido não pode ser excluído (o banco também bloqueia).
      final usados = await SupabaseService.select('pedido', select: 'pedidoid', filters: {'clienteenderecoid': id}, limit: 1);
      if (usados.isNotEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Este endereço está em um pedido e não pode ser excluído. Se não for mais usado, deixe-o Inativo.'),
        ));
        return;
      }
      await SupabaseService.delete('clienteendereco', filters: {'clienteenderecoid': id});
      if (mounted) await _load(silent: true);
    } catch (e) {
      debugPrint('Cliente: excluir endereço falhou: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível excluir o endereço.')));
    }
  }

  static String _linhaRua(Map<String, dynamic> row) {
    final rua = row['logradouro']?.toString().trim() ?? '';
    final numero = row['numero']?.toString().trim() ?? '';
    final compl = row['complemento']?.toString().trim() ?? '';
    return [
      [rua, numero].where((s) => s.isNotEmpty).join(', '),
      if (compl.isNotEmpty) compl,
    ].join(' – ');
  }

  static String _linhaCidade(Map<String, dynamic> row) {
    final bairro = row['bairro']?.toString().trim() ?? '';
    final cidade = row['cidade']?.toString().trim() ?? '';
    final uf = (row['uf'] as Map?)?['sigla']?.toString().trim() ?? '';
    final cep = CepService.formatar(row['cep']?.toString() ?? '');
    return [
      if (bairro.isNotEmpty) bairro,
      [cidade, uf].where((s) => s.isNotEmpty).join('/'),
      if (cep.isNotEmpty) 'CEP $cep',
    ].where((s) => s.isNotEmpty).join(' • ');
  }

  // ------------------------------------------------------------------- UI

  bool _estreito(BuildContext context) => MediaQuery.sizeOf(context).width < 600;

  InputDecoration _decoracao(String label, {bool obrigatorio = false, String? hint, String? helper}) => InputDecoration(
        labelText: obrigatorio ? '$label *' : label,
        hintText: hint,
        helperText: helper,
        helperMaxLines: 2,
      );

  Widget _linha(BuildContext context, List<Widget> campos, {List<int>? flex}) {
    if (_estreito(context)) {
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

  Widget _cardDados(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final podeSalvar = !_salvando && (_isNovo || _alterado);

    // Celular: rótulos curtos para não quebrar a linha.
    final curto = _estreito(context);
    final tipoSelector = SegmentedButton<String>(
      segments: [
        ButtonSegment(value: 'F', label: Text(curto ? 'Física' : 'Pessoa física'), icon: const Icon(Icons.person_rounded)),
        ButtonSegment(value: 'J', label: Text(curto ? 'Jurídica' : 'Pessoa jurídica'), icon: const Icon(Icons.business_rounded)),
      ],
      selected: {_tipo},
      showSelectedIcon: false,
      onSelectionChanged: _salvando ? null : (s) => setState(() => _tipo = s.first),
    );

    final documento = _tipo == 'F'
        ? TextField(
            key: const ValueKey('cpf'),
            controller: _cpf,
            keyboardType: TextInputType.number,
            inputFormatters: const [MascaraInputFormatter.cpf()],
            decoration: _decoracao('CPF', hint: '000.000.000-00'),
          )
        : TextField(
            key: const ValueKey('cnpj'),
            controller: _cnpj,
            keyboardType: TextInputType.number,
            inputFormatters: const [MascaraInputFormatter.cnpj()],
            decoration: _decoracao('CNPJ', obrigatorio: true, hint: '00.000.000/0000-00'),
          );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outline.withValues(alpha: 0.16)),
      ),
      child: Padding(
        padding: AppSpacing.paddingMd,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.badge_rounded, color: cs.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text('Dados do cliente', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Align(alignment: Alignment.centerLeft, child: tipoSelector),
            const SizedBox(height: AppSpacing.md),
            _linha(context, [
              TextField(
                controller: _nome,
                autofocus: _isNovo,
                maxLength: 50,
                textCapitalization: TextCapitalization.words,
                decoration: _decoracao('Nome', obrigatorio: true),
              ),
              documento,
            ], flex: const [3, 2]),
            const SizedBox(height: AppSpacing.sm),
            _linha(context, [
              TextField(
                controller: _email,
                maxLength: 50,
                keyboardType: TextInputType.emailAddress,
                autocorrect: false,
                enableSuggestions: false,
                decoration: _decoracao('Email'),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 84,
                    child: TextField(
                      controller: _ddd,
                      keyboardType: TextInputType.number,
                      inputFormatters: const [SomenteDigitosFormatter(2)],
                      decoration: _decoracao('DDD', obrigatorio: true),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: TextField(
                      controller: _cel,
                      keyboardType: TextInputType.phone,
                      inputFormatters: const [MascaraInputFormatter.celular()],
                      decoration: _decoracao('Celular', obrigatorio: true, hint: '99999-9999'),
                    ),
                  ),
                ],
              ),
            ], flex: const [3, 2]),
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
            Wrap(
              alignment: WrapAlignment.end,
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              children: [
                // Sai sem salvar (ex.: cadastro aberto pelo pedido com dados incompletos).
                OutlinedButton.icon(
                  onPressed: _salvando ? null : _voltar,
                  icon: const Icon(Icons.close_rounded),
                  label: Text(_isNovo || _alterado ? 'Cancelar' : 'Voltar'),
                ),
                FilledButton.icon(
                  onPressed: podeSalvar ? _salvar : null,
                  icon: _salvando
                      ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                      : const Icon(Icons.save_rounded),
                  label: Text(_salvando ? 'Salvando…' : (_isNovo ? 'Salvar cliente' : 'Salvar alterações')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _cabecalhoEnderecos(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Row(
      children: [
        Icon(Icons.local_shipping_rounded, color: cs.primary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Row(
            children: [
              Flexible(child: Text('Endereços de entrega', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              if (_enderecos.isNotEmpty) ...[
                const SizedBox(width: AppSpacing.sm),
                CountBadge('${_enderecos.length}', dense: true),
              ],
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        FilledButton.icon(
          onPressed: _isNovo || _salvando ? null : () => _abrirEndereco(),
          icon: const Icon(Icons.add_rounded),
          label: const Text('Adicionar'),
        ),
      ],
    );
  }

  Widget _cardEndereco(BuildContext context, int i, Map<String, dynamic> row) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final id = row['clienteenderecoid'];
    final destaque = registroEmDestaque(id);
    final tipo = (row['tipoendereco'] as Map?)?['nome']?.toString().trim();
    final inativo = row['status']?.toString().toUpperCase() == 'I';
    final contato = row['nomecontato']?.toString().trim() ?? '';
    final lat = row['latitude']?.toString().trim() ?? '';
    final lon = row['longitude']?.toString().trim() ?? '';
    final temLocal = lat.isNotEmpty && lon.isNotEmpty;
    final corSemLocal = Theme.of(context).brightness == Brightness.dark ? AppStatusColors.materiaisActionDark : AppStatusColors.materiaisActionLight;
    final localizando = !temLocal && EnderecoLocalizacaoService.pendentes.value.contains((id as num?)?.toInt());
    final latNum = double.tryParse(lat);
    final lonNum = double.tryParse(lon);
    final situacao = _area.situacao(
      cidade: row['cidade']?.toString(),
      uf: (row['uf'] as Map?)?['sigla']?.toString(),
      lat: latNum,
      lon: lonNum,
    );
    final distancia = _area.temRaio ? _area.distanciaKm(latNum, lonNum) : null;
    // Marca da área de entrega (calculada na hora com a configuração atual).
    final (String, String, IconData, Color)? marcaArea = switch (situacao) {
      SituacaoEntrega.foraDaCidade => (
          'Fora da área',
          'Cidade fora da área de entrega (atendemos: ${_area.descricao}).',
          Icons.wrong_location_rounded,
          cs.error,
        ),
      SituacaoEntrega.foraDoRaio => (
          'Fora do raio',
          distancia == null ? 'Fora do raio de entrega.' : _area.mensagemForaDoRaio(distancia),
          Icons.wrong_location_rounded,
          cs.error,
        ),
      SituacaoEntrega.distanciaNaoVerificada when !localizando => (
          'Distância não verificada',
          'Sem latitude/longitude: não foi possível conferir o raio de entrega. Edite o endereço e use "Localizar".',
          Icons.help_outline_rounded,
          corSemLocal,
        ),
      _ => null,
    };

    final botoes = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppActionIconButton.edit(onPressed: () => _abrirEndereco(row: row)),
        const SizedBox(width: 4),
        AppActionIconButton.delete(onPressed: () => _excluirEndereco(row)),
      ],
    );

    return Padding(
      key: chaveDoRegistro(id),
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: destaque ? AppSelecao.fundo(context, cs.surface) : cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(
            color: destaque ? AppSelecao.cor(context) : cs.outline.withValues(alpha: 0.16),
            width: destaque ? AppSelecao.largura : 1,
          ),
        ),
        child: Padding(
          padding: AppSpacing.paddingMd,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          (tipo == null || tipo.isEmpty) ? 'Endereço' : tipo,
                          style: AppDestaque.nomeRegistro(context, t.titleSmall),
                        ),
                        if (inativo) const CountBadge('Inativo', dense: true, outlined: true),
                        if (marcaArea != null)
                          Tooltip(
                            message: marcaArea.$2,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: marcaArea.$4.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(AppRadius.sm),
                                border: Border.all(color: marcaArea.$4.withValues(alpha: 0.6)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(marcaArea.$3, size: 14, color: marcaArea.$4),
                                  const SizedBox(width: 4),
                                  Text(marcaArea.$1, style: t.labelSmall?.copyWith(color: marcaArea.$4, fontWeight: FontWeight.w700)),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(_linhaRua(row), style: t.bodyMedium),
                    Text(_linhaCidade(row), style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3)),
                    if (contato.isNotEmpty)
                      Text('Contato: $contato', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, height: 1.3)),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (localizando)
                          SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary))
                        else
                          Icon(
                            temLocal ? Icons.location_on_rounded : Icons.location_off_rounded,
                            size: 16,
                            color: temLocal ? cs.primary : corSemLocal,
                          ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            temLocal
                                ? 'Lat. $lat • Long. $lon${distancia == null ? '' : ' • ${AreaEntrega.formatarKm(distancia)} da confeitaria'}'
                                : (localizando ? 'Localizando no mapa…' : 'Sem localização no mapa'),
                            style: t.bodySmall?.copyWith(color: temLocal || localizando ? cs.onSurfaceVariant : corSemLocal),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  botoes,
                  const SizedBox(height: 6),
                  CountBadge('${i + 1} de ${_enderecos.length}', dense: true, outlined: true),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _voltar() async {
    if (_alterado && !_isNovo) {
      final sair = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Descartar alterações?'),
          content: const Text('Os dados do cliente foram alterados e ainda não foram salvos.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Continuar editando')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Descartar')),
          ],
        ),
      );
      if (sair != true) return;
    }
    // Devolve o id para quem abriu o cadastro (ex.: pedido seleciona o cliente criado).
    if (!mounted) return;
    if (context.canPop()) {
      context.pop(_clienteId);
    } else {
      // Aberto direto pelo endereço (sem tela anterior): vai para a lista de clientes.
      context.go('/cadastros/cliente');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final nomeSalvo = normalizeCollapsedSpaces(_salvo['nome'] ?? '');
    final titulo = _isNovo ? 'Novo cliente' : (nomeSalvo.isEmpty ? 'Cliente' : 'Cliente: $nomeSalvo');

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: _voltar,
                  icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface),
                  tooltip: 'Voltar',
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    titulo,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.titleLarge)?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                const AjudaBotao('cliente'),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _loadError != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_loadError!),
                              const SizedBox(height: AppSpacing.sm),
                              OutlinedButton(onPressed: _load, child: const Text('Tentar novamente')),
                            ],
                          ),
                        )
                      : SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _cardDados(context),
                              const SizedBox(height: AppSpacing.lg),
                              _cabecalhoEnderecos(context),
                              const SizedBox(height: AppSpacing.md),
                              if (_isNovo)
                                _aviso(context, 'Salve os dados do cliente para cadastrar os endereços de entrega.')
                              else if (_enderecos.isEmpty)
                                _aviso(context, 'Nenhum endereço cadastrado. Use "Adicionar".')
                              else
                                for (final (i, row) in _enderecos.indexed) _cardEndereco(context, i, row),
                            ],
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _aviso(BuildContext context, String texto) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outline.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: AppSpacing.paddingMd,
        child: Row(
          children: [
            Icon(Icons.info_outline_rounded, color: cs.onSurfaceVariant),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(texto, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant))),
          ],
        ),
      ),
    );
  }
}
