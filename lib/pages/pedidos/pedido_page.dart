import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/info_pill.dart';
import 'package:bakepro/components/pdf_preview_dialog.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart';
import 'package:bakepro/pages/cadastros/cliente/cliente_endereco_sheet.dart';
import 'package:bakepro/pages/cadastros/kit/kit_precos_praticados_sheet.dart';
import 'package:bakepro/services/area_entrega_service.dart';
import 'package:bakepro/services/cep_service.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/entrega_app_service.dart';
import 'package:bakepro/services/kit_service.dart';
import 'package:bakepro/pages/pedidos/pedido_comanda.dart';
import 'package:bakepro/pages/pedidos/pedido_cupom_fiscal.dart';
import 'package:bakepro/services/nfce_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/pedido_pdf_report.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:provider/provider.dart';

/// Fundo dos cards de informação do rodapé (tipo, pagamento, kits): azul-ardósia do app.
const Color _kCorInfo = AppStatusColors.categoriaBackground;

/// Um kit do pedido (linha de `pedidokit`).
class _ItemPedido {
  _ItemPedido({this.id, this.kitId, String quantidade = '1', String preco = '', this.precoManual = false})
      : quantidade = TextEditingController(text: quantidade),
        preco = TextEditingController(text: preco);

  /// pedidokitid (null = novo).
  final int? id;
  int? kitId;
  final TextEditingController quantidade;
  final TextEditingController preco;

  /// Preço digitado/gravado: não é trocado pelo preço sugerido da tabela.
  bool precoManual;

  num get qtd => parsePtBrNumber(quantidade.text) ?? 0;
  num get valor => parsePtBrNumber(preco.text) ?? 0;
  num get subtotal => qtd * valor;

  void dispose() {
    quantidade.dispose();
    preco.dispose();
  }
}

/// Aplicativo de delivery da empresa (`empresadelivery` + `delivery`).
class _AppDelivery {
  const _AppDelivery({required this.id, required this.deliveryId, required this.nome, required this.taxa, required this.ativo});
  final int id;
  final int deliveryId;
  final String nome;
  final num taxa;
  final bool ativo;
}

/// Empresa de entrega rápida da empresa (`entregarapida`), ex.: Lalamove, Uber Direct.
class _EntregaRapida {
  const _EntregaRapida({required this.id, required this.nome, required this.ativo});
  final int id;
  final String nome;
  final bool ativo;
}

/// Tela do pedido (novo ou edição): tipo, cliente, entrega, kits e total.
///
/// [pedidoId] null = novo pedido.
class PedidoPage extends StatefulWidget {
  const PedidoPage({super.key, required this.pedidoId});

  final int? pedidoId;

  @override
  State<PedidoPage> createState() => _PedidoPageState();
}

class _PedidoPageState extends State<PedidoPage> {
  int? _pedidoId;
  int? _empresaId;

  bool _loading = true;
  String? _loadError;
  bool _salvando = false;
  String? _erro;

  /// Aviso de "salvo" na barra de baixo (some ao alterar algo).

  // Dados do pedido.
  String _tipo = PedidoCodigos.tipoBalcao;
  String _status = PedidoCodigos.statusAguardandoPagamento;

  /// Status gravado no banco: pedido já pago fica só para visualização.
  String? _statusSalvo;

  /// Pagar depois (pedidos de amigos): segue sem o pagamento e fica a receber
  /// até [_dataRecebimento]. Muda pela lista de pedidos, não por esta tela.
  bool _pagarDepois = false;
  DateTime? _dataRecebimento;
  bool get _aReceber => PedidoCodigos.aReceber(_pagarDepois, _dataRecebimento, _statusSalvo);

  /// Pagar depois ainda não recebido: editável por inteiro até embalar
  /// (recebido, trava como um pedido pago).
  bool get _pagarDepoisAberto => _pagarDepois && _dataRecebimento == null;

  /// Mostra a opção "Pagar depois": Balcão com Retirada ou Entrega própria,
  /// ainda aguardando pagamento (ou já pagar depois, a receber, não embalado).
  bool get _mostraPagarDepois =>
      PedidoCodigos.podePagarDepois(_tipo, _formaEntrega) &&
      (_isNovo ||
          _statusSalvo == PedidoCodigos.statusAguardandoPagamento ||
          (_statusSalvo == PedidoCodigos.statusAguardandoEmbalar && _pagarDepoisAberto));

  /// Marca/desmarca "Pagar depois": o pedido segue para Aguardando embalar
  /// (a receber) ou volta para Aguardando pagamento.
  void _setPagarDepois(bool v) {
    _pagarDepois = v;
    if (!v) _dataRecebimento = null;
    _status = v ? PedidoCodigos.statusAguardandoEmbalar : PedidoCodigos.statusAguardandoPagamento;
  }

  /// Mudou o tipo ou a forma de entrega: "Pagar depois" só vale no Balcão com
  /// Retirada ou Entrega própria; fora disso, desmarca (aguarda o pagamento).
  void _ajustarPagarDepois() {
    if (!_pagarDepois || !_pagarDepoisAberto) return;
    if (PedidoCodigos.podePagarDepois(_tipo, _formaEntrega)) {
      _status = PedidoCodigos.statusAguardandoEmbalar;
    } else {
      _pagarDepois = false;
      if (_tipo == PedidoCodigos.tipoBalcao) _status = PedidoCodigos.statusAguardandoPagamento;
    }
  }
  String? _tipoSalvo;

  /// Dados do cancelamento (pedido cancelado), para o aviso no alto.
  DateTime? _dataCancelamento;
  String _motivoCancelamento = '';
  double? _valorReembolso;
  DateTime? _dataReembolso;
  String? _statusCancelamento;
  String _formaEntrega = PedidoCodigos.entregaRetirada;
  String? _formaPagamento;

  /// Cupom fiscal ligado nas Configurações da empresa (mostra o botão).
  bool _nfceAtivo = false;
  int? _clienteId;
  int? _enderecoId;
  int? _empresaDeliveryId;

  /// Empresa de entrega rápida (forma "Entregador de app").
  int? _entregaRapidaId;

  /// Tipo de veículo da cotação do app usada no frete (ex.: LALAGO, UBER).
  String? _entregaServico;

  /// Veículo gravado no pedido (para apagar no banco se a cotação foi limpa).
  String? _entregaServicoSalvo;
  num? _taxaGravada;

  /// Percentuais de `empresasetup` que entram no preço dos kits (imposto,
  /// taxa motoboy, taxa PIX e taxa do cartão): usados para estimar o líquido.
  num? _impostoPct;
  num? _taxaMotoboyPct;
  num? _taxaPixPct;
  num? _taxaCartaoPct;

  /// "Valor total do kit" (produtos + embalagens com taxa adm), o mesmo do PDF
  /// "Preços dos kits", por kitid. Carregado sob demanda; null = sem valor.
  final Map<int, num?> _valorKit = {};
  final Set<int> _valorKitCarregando = {};
  int? _empresaDeliveryGravado;
  DateTime? _dataEntrega;
  DateTime? _dataPedido;
  DateTime? _dataEnvio;
  final _frete = TextEditingController();

  /// Margem de segurança (%) somada ao frete cotado no app de entrega.
  final _freteMargem = TextEditingController();

  /// Valor cotado no app (`fretecotado`; null = sem cotação) e o texto que o
  /// cálculo pôs em [_frete]: se for diferente, o frete foi digitado à mão.
  num? _freteCotado;
  String? _freteCalculado;
  final _codigoExterno = TextEditingController();

  /// Nome do cliente como aparece no app (pedido Delivery com o cliente genérico).
  final _nomeClienteApp = TextEditingController();
  final _observacao = TextEditingController();
  final List<_ItemPedido> _itens = [];
  final Set<int> _itensExcluidos = {};

  // Listas de apoio.
  List<Map<String, dynamic>> _clientes = const [];
  List<Map<String, dynamic>> _enderecos = const [];
  bool _carregandoEnderecos = false;
  Map<int, String> _kitNomes = const {};
  Map<int, String> _kitDescricoes = const {};
  Set<int> _kitsAtivos = const {};

  /// Kits vendidos só no delivery: não aparecem em pedido do Site/balcão.
  Set<int> _kitsSoDelivery = const {};

  /// Classificação de cada kit (null = sem classificação) e as classificações
  /// usadas pelos kits ativos, para filtrar o combo de kits.
  Map<int, int?> _kitClassificacao = const {};
  Map<int, String> _classificacoes = const {};

  /// Classificação escolhida da última vez na janela "Adicionar kit"
  /// ([_classifTodas], [_classifNenhuma] ou o id); a janela abre com ela.
  int _filtroClassificacao = _classifTodas;
  static const _classifTodas = 0;
  static const _classifNenhuma = -1;
  Map<int, Map<String, KitPrecoPraticado>> _precos = const {};
  List<_AppDelivery> _apps = const [];
  List<_EntregaRapida> _entregas = const [];
  AreaEntrega _area = const AreaEntrega([]);

  String _salvo = '';
  bool _ajustandoPreco = false;

  bool get _isNovo => _pedidoId == null;

  /// Nº da entrega/pedido no app como está gravado (para travar o endereço).
  String _codigoExternoSalvo = '';
  bool get _isDelivery => _tipo == PedidoCodigos.tipoDelivery;

  /// Pago e ainda não despachado: edição parcial (data/hora prevista,
  /// endereço, nº da entrega, nome no app e observação).
  bool get _edicaoParcial => !_isNovo && PedidoCodigos.podeEditarParcial(_statusSalvo, tipo: _tipoSalvo, pagarDepois: _pagarDepoisAberto);

  /// Despachado ou cancelado: só visualização.
  bool get _somenteLeitura =>
      !_isNovo && !PedidoCodigos.podeEditar(_statusSalvo, tipo: _tipoSalvo, pagarDepois: _pagarDepoisAberto) && !_edicaoParcial;

  /// Edição parcial: o campo não responde e, ao tocar, explica por quê.
  /// [frase]: "A forma de pagamento não pode ser alterada" (concordância certa).
  Widget _travado(Widget campo, String frase) {
    if (!_edicaoParcial) return campo;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _avisarTravado(frase),
      child: IgnorePointer(child: campo),
    );
  }

  void _avisarTravado(String frase) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text(
          '$frase: o pagamento já foi confirmado. '
          'Para mudar, volte o pedido para "Aguardando pagamento" pela lista de pedidos.',
        ),
      ));
  }

  /// Entregador de app já chamado (há nº da entrega gravado): o endereço não muda.
  bool get _entregaJaChamada => _entregadorApp && _codigoExternoSalvo.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _pedidoId = widget.pedidoId;
    for (final c in [_frete, _codigoExterno, _nomeClienteApp, _observacao]) {
      c.addListener(_onCampoMudou);
    }
    _load();
    _carregarNfce();
  }

  Future<void> _carregarNfce() async {
    final cfg = await NfceService.carregarConfig(context.read<AppSessionController>().empresaId);
    if (mounted && (cfg?.ativo ?? false)) setState(() => _nfceAtivo = true);
  }

  @override
  void dispose() {
    for (final c in [_frete, _codigoExterno, _nomeClienteApp, _observacao]) {
      c.dispose();
    }
    _freteMargem.dispose();
    for (final i in _itens) {
      i.dispose();
    }
    super.dispose();
  }

  void _onCampoMudou() {
    if (mounted) setState(() => _erro = null);
  }

  /// Retrato do que está na tela, para saber se há alteração não salva.
  String _snapshot() => [
        _tipo,
        _status,
        _formaEntrega,
        _formaPagamento,
        _clienteId,
        _enderecoId,
        _empresaDeliveryId,
        _entregaRapidaId,
        _dataEntrega?.toIso8601String(),
        _frete.text,
        _freteCotado,
        _freteMargem.text,
        _codigoExterno.text,
        _nomeClienteApp.text,
        _observacao.text,
        for (final i in _itens) '${i.id}|${i.kitId}|${i.quantidade.text}|${i.preco.text}',
        _itensExcluidos.length,
      ].join('§');

  bool get _alterado => _snapshot() != _salvo;

  // ------------------------------------------------------------------ Load

  Future<void> _load() async {
    final session = context.read<AppSessionController>();
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      Map<String, dynamic>? pedido;
      List<Map<String, dynamic>> kitsPedido = const [];
      final id = _pedidoId;
      if (id != null) {
        pedido = await SupabaseService.selectSingle('pedido', filters: {'pedidoid': id});
        if (pedido == null) throw Exception('Pedido $id não encontrado');
        kitsPedido = await SupabaseService.select('pedidokit', filters: {'pedidoid': id}, orderBy: 'pedidokitid', ascending: true);
      }
      final empresaId = (pedido?['empresaid'] as num?)?.toInt() ?? session.empresaId;
      if (empresaId == null) throw Exception('Empresa não identificada');
      _empresaId = empresaId;

      final results = await Future.wait([
        SupabaseService.select('cliente',
            select: 'clienteid,nome,dddcel,cel', filters: {'empresaid': empresaId}, orderBy: 'nome', ascending: true, limit: 5000),
        SupabaseService.select('kit',
            select: 'kitid,nome,descricao,status,classificacaokitid,canalvenda', filters: {'empresaid': empresaId}, orderBy: 'nome', ascending: true, limit: 1000),
        SupabaseConfig.client
            .from('empresadelivery')
            .select('empresadeliveryid,deliveryid,taxadelivery,status,delivery:deliveryid(nome,status)')
            .eq('empresaid', empresaId),
        SupabaseService.select('entregarapida', filters: {'empresaid': empresaId}, orderBy: 'nome', ascending: true),
        SupabaseService.select('classificacaokit',
            select: 'classificacaokitid,nome', filters: {'empresaid': empresaId}, orderBy: 'nome', ascending: true),
      ]);
      final precos = await carregarPrecosPraticados(empresaId);
      Map<String, dynamic>? setup;
      try {
        setup = await SupabaseService.selectSingle(
          'empresasetup',
          select: 'imposto,taxamotoboy,taxapix,taxacartaocredito',
          filters: {'empresaid': empresaId},
        );
      } catch (e) {
        debugPrint('Pedido: load empresasetup failed: $e');
      }
      final area = await AreaEntrega.carregar(empresaId, forcar: true);
      final margemFrete = await ConfiguracaoService.lerFreteMargemPct(empresaId, forcar: true);

      final kits = List<Map<String, dynamic>>.from(results[1] as List);
      final apps = <_AppDelivery>[];
      for (final r in List<Map<String, dynamic>>.from(results[2] as List)) {
        final d = r['delivery'] as Map?;
        final eid = (r['empresadeliveryid'] as num?)?.toInt();
        final did = (r['deliveryid'] as num?)?.toInt();
        if (eid == null || did == null) continue;
        apps.add(_AppDelivery(
          id: eid,
          deliveryId: did,
          nome: (d?['nome'] ?? 'Delivery').toString().trim(),
          taxa: parsePtBrNumber(r['taxadelivery']) ?? 0,
          ativo: r['status']?.toString().toUpperCase() == 'A' && d?['status']?.toString().toUpperCase() == 'A',
        ));
      }
      apps.sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
      final entregas = <_EntregaRapida>[
        for (final r in List<Map<String, dynamic>>.from(results[3] as List))
          if (r['entregarapidaid'] is num)
            _EntregaRapida(
              id: (r['entregarapidaid'] as num).toInt(),
              nome: (r['nome'] ?? 'Entrega').toString().trim(),
              ativo: r['status']?.toString().toUpperCase() == 'A',
            ),
      ];

      if (!mounted) return;
      _clientes = List<Map<String, dynamic>>.from(results[0] as List);
      _kitNomes = {for (final k in kits) (k['kitid'] as num).toInt(): (k['nome'] ?? '').toString()};
      _kitDescricoes = {
        for (final k in kits)
          if ((k['descricao']?.toString().trim() ?? '').isNotEmpty) (k['kitid'] as num).toInt(): k['descricao'].toString().trim(),
      };
      _kitsAtivos = {
        for (final k in kits)
          if (k['status']?.toString().toUpperCase() == 'A') (k['kitid'] as num).toInt()
      };
      _kitsSoDelivery = {
        for (final k in kits)
          if (kitSomenteDelivery(k)) (k['kitid'] as num).toInt()
      };
      _kitClassificacao = {for (final k in kits) (k['kitid'] as num).toInt(): (k['classificacaokitid'] as num?)?.toInt()};
      // Só as classificações que têm algum kit ativo.
      final usadas = {for (final id in _kitsAtivos) _kitClassificacao[id]};
      _classificacoes = {
        for (final c in List<Map<String, dynamic>>.from(results[4] as List))
          if (usadas.contains((c['classificacaokitid'] as num).toInt()))
            (c['classificacaokitid'] as num).toInt(): (c['nome'] ?? '').toString().trim(),
      };
      _precos = precos;
      _impostoPct = parsePtBrNumber(setup?['imposto']);
      _taxaMotoboyPct = parsePtBrNumber(setup?['taxamotoboy']);
      _taxaPixPct = parsePtBrNumber(setup?['taxapix']);
      _taxaCartaoPct = parsePtBrNumber(setup?['taxacartaocredito']);
      _apps = apps;
      _entregas = entregas;
      _area = area;
      _freteMargem.text = _numeroCurto(margemFrete);
      _freteCotado = null;
      _freteCalculado = null;

      if (pedido != null) {
        _tipo = pedido['tipopedido']?.toString() ?? PedidoCodigos.tipoBalcao;
        _tipoSalvo = _tipo;
        _status = pedido['status']?.toString() ?? PedidoCodigos.statusAguardandoPagamento;
        _statusSalvo = _status;
        _pagarDepois = pedido['pagardepois'] == true;
        _dataRecebimento = lerDataHora(pedido['datarecebimento']);
        _dataCancelamento = lerDataHora(pedido['datacancelamento']);
        _motivoCancelamento = pedido['motivocancelamento']?.toString().trim() ?? '';
        _valorReembolso = parsePtBrNumber(pedido['valorreembolso']);
        _dataReembolso = lerDataHora(pedido['datareembolso']);
        _statusCancelamento = pedido['statuscancelamento']?.toString();
        _formaEntrega = pedido['formaentrega']?.toString() ?? PedidoCodigos.entregaRetirada;
        _formaPagamento = pedido['formapagamento']?.toString();
        _clienteId = (pedido['clienteid'] as num?)?.toInt();
        _enderecoId = (pedido['clienteenderecoid'] as num?)?.toInt();
        _empresaDeliveryId = (pedido['empresadeliveryid'] as num?)?.toInt();
        _entregaRapidaId = (pedido['entregarapidaid'] as num?)?.toInt();
        _entregaServico = pedido['entregaservico']?.toString();
        _entregaServicoSalvo = _entregaServico;
        _empresaDeliveryGravado = _empresaDeliveryId;
        _taxaGravada = parsePtBrNumber(pedido['taxadelivery']);
        _dataEntrega = lerDataHora(pedido['dataentrega']);
        _dataPedido = lerDataHora(pedido['datapedido']);
        _dataEnvio = lerDataHora(pedido['dataenvio']);
        final frete = parsePtBrNumber(pedido['valorfrete']);
        _frete.text = frete == null ? '' : formatPtBrMoney(frete);
        _freteCotado = parsePtBrNumber(pedido['fretecotado']);
        final margemGravada = parsePtBrNumber(pedido['fretemargem']);
        if (margemGravada != null) _freteMargem.text = _numeroCurto(margemGravada);
        // Só mostra a composição se a conta ainda dá o frete gravado: ele pode
        // ter sido digitado à mão, ou o imposto da empresa ter mudado depois.
        final conta = _contaFrete;
        if (conta != null && formatPtBrMoney(conta.total) == _frete.text) _freteCalculado = _frete.text;
        _codigoExterno.text = pedido['codigoexterno']?.toString() ?? '';
        _codigoExternoSalvo = _codigoExterno.text.trim();
        _nomeClienteApp.text = pedido['nomeclienteapp']?.toString() ?? '';
        _observacao.text = pedido['observacao']?.toString() ?? '';
        for (final i in _itens) {
          i.dispose();
        }
        _itens
          ..clear()
          ..addAll(kitsPedido.map((k) => _ItemPedido(
                id: (k['pedidokitid'] as num?)?.toInt(),
                kitId: (k['kitid'] as num?)?.toInt(),
                quantidade: _formatarQtd(parsePtBrNumber(k['quantidade']) ?? 1),
                preco: formatPtBrMoney(parsePtBrNumber(k['precounitario']) ?? 0),
                precoManual: true,
              )));
        _itensExcluidos.clear();
      }
      // Delivery: pagamento sempre na plataforma do app.
      if (_isDelivery) _formaPagamento = PedidoCodigos.pagamentoApp;
      if (_clienteId != null) await _carregarEnderecos();
      if (!mounted) return;
      _salvo = _snapshot();
      setState(() => _loading = false);
      _carregarValoresKits();
    } catch (e) {
      debugPrint('Pedido: falha ao carregar: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'Não foi possível carregar o pedido.';
      });
    }
  }

  Future<void> _carregarEnderecos() async {
    final clienteId = _clienteId;
    if (clienteId == null) {
      setState(() => _enderecos = const []);
      return;
    }
    setState(() => _carregandoEnderecos = true);
    try {
      final rows = await SupabaseConfig.client
          .from('clienteendereco')
          .select('*, tipoendereco:tipoenderecoid(nome), uf:ufid(sigla)')
          .eq('clienteid', clienteId)
          .order('clienteenderecoid');
      if (!mounted) return;
      setState(() => _enderecos = List<Map<String, dynamic>>.from(rows));
    } catch (e) {
      debugPrint('Pedido: falha ao carregar endereços: $e');
    } finally {
      if (mounted) setState(() => _carregandoEnderecos = false);
    }
  }

  /// Percentual sem casas decimais desnecessárias (35% / 12,5%).
  static String _pct(num v) => '${_numeroCurto(v)}%';

  /// Número sem zeros à toa: 5 -> "5", 2.5 -> "2,5".
  static String _numeroCurto(num v) => formatPtBrMoney(v).replaceFirst(RegExp(r',?0+$'), '');

  static String _formatarQtd(num v) => v == v.roundToDouble() ? v.toInt().toString() : formatPtBrMoney(v);

  // ----------------------------------------------------------- Regras

  _AppDelivery? get _app => _apps.where((a) => a.id == _empresaDeliveryId).firstOrNull;

  _EntregaRapida? get _entregaRapida => _entregas.where((e) => e.id == _entregaRapidaId).firstOrNull;

  /// Preço sugerido do kit pela tabela de preços praticados: canal (Site para
  /// Balcão; o aplicativo para Delivery) + forma de pagamento (no Delivery,
  /// sempre "Pago no app": um preço só por app).
  num? _precoSugerido(int? kitId) =>
      _precoTabela(kitId, delivery: _isDelivery, formaPagamento: _formaPagamento, empresaDeliveryId: _empresaDeliveryId);

  /// Preço da tabela para uma combinação de canal/pagamento/aplicativo (a
  /// atual ou uma que o usuário está para escolher).
  num? _precoTabela(int? kitId, {required bool delivery, required String? formaPagamento, required int? empresaDeliveryId}) {
    if (kitId == null) return null;
    // Dinheiro usa o preço praticado de PIX (os kits não têm preço em dinheiro).
    final forma = KitFormaPagamento.fromCodigo(
      formaPagamento == PedidoCodigos.pagamentoDinheiro ? PedidoCodigos.pagamentoPix : formaPagamento,
    );
    if (forma == null) return null;
    int? deliveryId;
    if (delivery) {
      final app = _apps.where((a) => a.id == empresaDeliveryId).firstOrNull;
      if (app == null) return null;
      deliveryId = app.deliveryId;
    }
    return _precos[kitId]?[kitPrecoChave(deliveryId, forma)]?.valor;
  }

  /// Antes de mudar canal, pagamento ou aplicativo: se o preço de algum kit
  /// vai mudar, mostra de quanto para quanto e pede confirmação.
  /// Retorna false se o usuário cancelar (a mudança não é feita).
  Future<bool> _confirmarNovosPrecos({required bool delivery, required String? formaPagamento, required int? empresaDeliveryId}) async {
    final mudancas = <({String kit, num? de, num? para})>[];
    for (final i in _itens) {
      if (i.kitId == null) continue;
      final novo = _precoTabela(i.kitId, delivery: delivery, formaPagamento: formaPagamento, empresaDeliveryId: empresaDeliveryId);
      final atual = parsePtBrNumber(i.preco.text);
      final kit = _kitNomes[i.kitId] ?? 'Kit';
      if (novo == null) {
        // Sem preço na tabela: o digitado/gravado fica; o automático some.
        if (!i.precoManual && atual != null) mudancas.add((kit: kit, de: atual, para: null));
      } else if (atual == null || (atual - novo).abs() > 0.004) {
        mudancas.add((kit: kit, de: atual, para: novo));
      }
    }
    if (mudancas.isEmpty) return true;
    final semPreco = mudancas.any((m) => m.para == null);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final t = Theme.of(ctx).textTheme;
        final cs = Theme.of(ctx).colorScheme;
        String valor(num? v) => v == null ? 'sem preço' : formatPtBrCurrency(v);
        return AlertDialog(
          title: const Text('Os preços dos kits vão mudar'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460, maxHeight: 360),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    mudancas.length == 1
                        ? 'Com essa mudança, 1 kit passa ao preço da tabela:'
                        : 'Com essa mudança, ${mudancas.length} kits passam ao preço da tabela:',
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  for (final m in mudancas)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Builder(builder: (_) {
                        final nome = Text(m.kit, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600));
                        final precos = Text(
                          '${valor(m.de)}  →  ${valor(m.para)}',
                          style: t.bodyMedium?.copyWith(color: m.para == null ? cs.error : null, fontWeight: FontWeight.w600),
                        );
                        // Tela estreita: preços embaixo do nome do kit.
                        if (_estreito(context)) {
                          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [nome, precos]);
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [Expanded(child: nome), const SizedBox(width: AppSpacing.sm), precos],
                        );
                      }),
                    ),
                  if (semPreco) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      '"Sem preço": a tabela não tem preço para essa combinação (ex.: falta escolher o aplicativo). '
                      'O preço fica em branco até você escolher ou digitar.',
                      style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Alterar preços')),
          ],
        );
      },
    );
    return ok == true && mounted;
  }

  /// Atualiza o preço dos kits pela tabela de preços praticados.
  ///
  /// [todos]: usado quando muda o canal (Balcão/Delivery, aplicativo) ou a
  /// forma de pagamento — todos os kits passam ao preço da tabela, inclusive
  /// os digitados à mão e os de um pedido já salvo. Kit sem preço na tabela
  /// para a nova combinação mantém o preço atual. Sem [todos], só os kits com
  /// preço automático são atualizados.
  ///
  /// Retorna quantos preços digitados/gravados foram trocados.
  int _aplicarPrecosSugeridos({bool todos = false}) {
    var trocados = 0;
    _ajustandoPreco = true;
    for (final i in _itens) {
      if (i.kitId == null) continue;
      final p = _precoSugerido(i.kitId);
      if (!i.precoManual) {
        i.preco.text = p == null ? '' : formatPtBrMoney(p);
      } else if (todos && p != null) {
        if ((i.valor - p).abs() > 0.004) trocados++;
        i.preco.text = formatPtBrMoney(p);
        i.precoManual = false;
      }
    }
    _ajustandoPreco = false;
    return trocados;
  }

  /// Mudou o canal ou a forma de pagamento (já confirmado em
  /// [_confirmarNovosPrecos]): reprecifica todos os kits pela tabela.
  void _reprecificarKits() => _aplicarPrecosSugeridos(todos: true);

  Future<void> _setTipo(String tipo) async {
    // Mesma regra do setState abaixo, para mostrar antes os preços que mudam.
    final delivery = tipo == PedidoCodigos.tipoDelivery;
    final ativos = _apps.where((a) => a.ativo).toList();
    final ok = await _confirmarNovosPrecos(
      delivery: delivery,
      formaPagamento: delivery
          ? PedidoCodigos.pagamentoApp
          : (_formaPagamento == PedidoCodigos.pagamentoApp ? null : _formaPagamento),
      empresaDeliveryId: delivery ? (_empresaDeliveryId ?? (ativos.length == 1 ? ativos.first.id : null)) : null,
    );
    if (!ok) return;
    setState(() {
      _tipo = tipo;
      // Antes de embalar, o status acompanha o tipo: Delivery já vem pago
      // (Aguardando embalar); Balcão aguarda o pagamento.
      if (_status == PedidoCodigos.statusAguardandoPagamento || _status == PedidoCodigos.statusAguardandoEmbalar) {
        _status = PedidoCodigos.statusInicial(tipo);
      }
      _erro = null;
      if (tipo == PedidoCodigos.tipoDelivery) {
        _formaEntrega = PedidoCodigos.entregaDelivery;
        _formaPagamento = PedidoCodigos.pagamentoApp;
        _enderecoId = null;
        _entregaRapidaId = null;
        final ativos = _apps.where((a) => a.ativo).toList();
        if (_empresaDeliveryId == null && ativos.length == 1) _empresaDeliveryId = ativos.first.id;
        // Pedido de app: usa o cliente genérico se ainda não escolheu cliente
        // (criado logo abaixo, se ainda não existir).
        if (_clienteId == null) {
          final generico = _clienteAplicativo;
          if (generico != null) _clienteId = (generico['clienteid'] as num).toInt();
        }
      } else {
        if (_formaEntrega == PedidoCodigos.entregaDelivery) _formaEntrega = PedidoCodigos.entregaRetirada;
        if (_formaPagamento == PedidoCodigos.pagamentoApp) _formaPagamento = null;
        _empresaDeliveryId = null;
      }
      _ajustarPagarDepois();
      _reprecificarKits();
    });
    if (_clienteId != null) {
      _carregarEnderecos();
    } else if (tipo == PedidoCodigos.tipoDelivery && _clienteAplicativo == null) {
      // Delivery sem o cliente genérico na empresa: cria sozinho e já seleciona.
      _criarClienteAplicativo();
    }
  }

  Map<String, dynamic>? get _clienteAplicativo => _clientes.where((c) => ehClienteAplicativo(c['nome'])).firstOrNull;

  /// Evita criar o cliente genérico duas vezes (cliques seguidos em Delivery).
  bool _criandoClienteAplicativo = false;

  Future<void> _criarClienteAplicativo() async {
    final empresaId = _empresaId;
    if (empresaId == null || _criandoClienteAplicativo) return;
    _criandoClienteAplicativo = true;
    try {
      // Cliente genérico: sem documento; celular é obrigatório na tabela.
      final inserted = await SupabaseService.insert('cliente', {
        'empresaid': empresaId,
        'nome': kNomeClienteAplicativo,
        'tipo': 'F',
        'dddcel': '00',
        'cel': '00000000',
      });
      final id = inserted.isEmpty ? null : (inserted.first['clienteid'] as num?)?.toInt();
      if (id == null) throw Exception('insert sem clienteid');
      await _recarregarClientes();
      if (!mounted) return;
      // Só seleciona se o pedido ainda é Delivery e nenhum cliente foi escolhido.
      if (_isDelivery && _clienteId == null) setState(() => _clienteId = id);
    } catch (e) {
      debugPrint('Pedido: criar cliente de aplicativo falhou: $e');
      if (mounted) setState(() => _erro = 'Não foi possível criar o "$kNomeClienteAplicativo".');
    } finally {
      _criandoClienteAplicativo = false;
    }
  }

  Future<void> _recarregarClientes() async {
    final empresaId = _empresaId;
    if (empresaId == null) return;
    final rows = await SupabaseService.select('cliente',
        select: 'clienteid,nome,dddcel,cel', filters: {'empresaid': empresaId}, orderBy: 'nome', ascending: true, limit: 5000);
    if (mounted) setState(() => _clientes = rows);
  }

  /// "Cadastrar cliente": abre o cadastro e volta com o cliente criado.
  Future<int?> _novoCliente(String nome) async {
    final res = await context.push<Object?>('/cadastros/cliente/novo', extra: {'nome': nome});
    await _recarregarClientes();
    if (res is int && _clientes.any((c) => (c['clienteid'] as num?)?.toInt() == res)) return res;
    return null;
  }

  /// Troca o endereço de entrega. Se já havia outro, o frete e a empresa de
  /// entrega eram dele: limpa tudo, como se fosse cotar pela primeira vez.
  /// Pago (edição parcial): frete e empresa estão travados e ficam como estão.
  void _trocarEndereco(int? id) {
    if (id == _enderecoId) return;
    final limpar = _enderecoId != null && !_edicaoParcial;
    final tinha = _frete.text.trim().isNotEmpty || _entregaServico != null || _entregaRapidaId != null;
    setState(() {
      _enderecoId = id;
      if (limpar) {
        _frete.clear();
        _freteCotado = null;
        _freteCalculado = null;
        _entregaServico = null;
        _entregaRapidaId = null;
      }
      _erro = null;
    });
    if (!limpar || !tinha) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(_entregadorApp
            ? 'Endereço alterado: escolha a empresa de entrega e cote o frete de novo.'
            : 'Endereço alterado: informe o frete de novo.'),
      ));
  }

  void _setCliente(int? id) {
    if (id == _clienteId) return;
    _trocarEndereco(null);
    setState(() {
      _clienteId = id;
      _erro = null;
    });
    _carregarEnderecos().then((_) {
      if (!mounted) return;
      // Um único endereço ativo: já seleciona.
      final ativos = _enderecosAtivos;
      if (PedidoCodigos.usaEndereco(_formaEntrega) && ativos.length == 1) {
        setState(() => _enderecoId = (ativos.first['clienteenderecoid'] as num).toInt());
      }
    });
  }

  List<Map<String, dynamic>> get _enderecosAtivos =>
      _enderecos.where((e) => e['status']?.toString().toUpperCase() != 'I' || (e['clienteenderecoid'] as num?)?.toInt() == _enderecoId).toList();

  /// Cadastra um endereço do cliente sem sair do pedido e já o seleciona.
  /// Devolve o id criado (null = cancelado).
  Future<int?> _novoEndereco() async {
    final clienteId = _clienteId;
    final empresaId = _empresaId;
    if (clienteId == null || empresaId == null) return null;
    final antes = _enderecos.map((e) => (e['clienteenderecoid'] as num).toInt()).toSet();
    final nome = (_clientes.where((c) => (c['clienteid'] as num?)?.toInt() == clienteId).firstOrNull?['nome'] ?? '').toString();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ClienteEnderecoSheet(clienteId: clienteId, empresaId: empresaId, clienteNome: nome, sobreOutraTela: true),
    );
    if (ok != true || !mounted) return null;
    await _carregarEnderecos();
    final novo = _enderecos
        .map((e) => (e['clienteenderecoid'] as num).toInt())
        .where((id) => !antes.contains(id))
        .fold<int?>(null, (a, b) => a == null || b > a ? b : a);
    if (novo != null && mounted) _trocarEndereco(novo);
    return novo;
  }

  Future<void> _adicionarKit() async {
    // O preço do kit depende da forma de pagamento (e do app, no delivery).
    if (_formaPagamento == null) {
      setState(() => _erro = 'Escolha a forma de pagamento antes de adicionar kits.');
      return;
    }
    if (_isDelivery && _empresaDeliveryId == null) {
      setState(() => _erro = 'Escolha o aplicativo antes de adicionar kits.');
      return;
    }
    // Escolhe classificação, kit e quantidade numa janela; a linha já entra com o kit
    // (antes entrava em branco no fim da lista e era preciso rolar até ela).
    final semClassificacao = _kitsAtivos.any((id) => _kitClassificacao[id] == null);
    final escolha = await showDialog<({int classificacao, int kitId, int quantidade})>(
      context: context,
      builder: (_) => _AdicionarKitDialog(
        classificacoes: [
          const SearchableOption(value: _classifTodas, label: 'Todas'),
          for (final e in _classificacoes.entries) SearchableOption(value: e.key, label: e.value),
          if (semClassificacao) const SearchableOption(value: _classifNenhuma, label: 'Sem classificação'),
        ],
        classificacaoInicial: _filtroClassificacao,
        kitsDaClassificacao: (c) => [
          for (final e in _kitNomes.entries)
            if (_kitsAtivos.contains(e.key) && _kitVendidoNoTipo(e.key) && _kitNaClassificacao(e.key, c))
              SearchableOption(value: e.key, label: e.value),
        ],
      ),
    );
    if (escolha == null || !mounted) return;
    final item = _ItemPedido(quantidade: '${escolha.quantidade}');
    setState(() {
      _filtroClassificacao = escolha.classificacao;
      _itens.add(item);
    });
    _setKit(item, escolha.kitId);
  }

  void _removerKit(_ItemPedido item) {
    setState(() {
      _itens.remove(item);
      if (item.id != null) _itensExcluidos.add(item.id!);
      _erro = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => item.dispose());
  }

  void _setKit(_ItemPedido item, int kitId) {
    setState(() {
      item.kitId = kitId;
      item.precoManual = false;
      _ajustandoPreco = true;
      final p = _precoSugerido(kitId);
      item.preco.text = p == null ? '' : formatPtBrMoney(p);
      _ajustandoPreco = false;
      _erro = null;
    });
    _carregarValoresKits();
  }

  /// Busca o "Valor total do kit" dos kits do pedido que ainda não foram lidos.
  Future<void> _carregarValoresKits() async {
    final faltam = {
      for (final i in _itens)
        if (i.kitId != null && !_valorKit.containsKey(i.kitId) && !_valorKitCarregando.contains(i.kitId)) i.kitId!,
    };
    if (faltam.isEmpty) return;
    _valorKitCarregando.addAll(faltam);
    final valores = await Future.wait(faltam.map((id) async {
      try {
        return (await KitService().loadTotals(id, empresaId: _empresaId)).totalKitComTaxa;
      } catch (e) {
        debugPrint('Pedido: loadTotals kit $id failed: $e');
        return null;
      }
    }));
    if (!mounted) return;
    setState(() {
      var n = 0;
      for (final id in faltam) {
        _valorKit[id] = valores[n++];
      }
      _valorKitCarregando.removeAll(faltam);
    });
  }

  /// Soma de quantidade x "Valor total do kit". Null enquanto carrega ou se
  /// algum kit não tem valor.
  num? get _valorTotalKits {
    num soma = 0;
    for (final i in _itens) {
      if (i.kitId == null) continue;
      final v = _valorKit[i.kitId];
      if (v == null) return null;
      soma += i.qtd * v;
    }
    return soma;
  }

  Future<void> _escolherDataEntrega() async {
    final agora = DateTime.now();
    final base = _dataEntrega ?? agora;
    final dia = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime(agora.year - 1),
      lastDate: DateTime(agora.year + 2, 12, 31),
      helpText: 'Data da entrega/retirada',
    );
    if (dia == null || !mounted) return;
    final hora = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_dataEntrega ?? DateTime(agora.year, agora.month, agora.day, 14)),
      // Mostra o dia escolhido no passo anterior (ex.: "seg, 15/12/2026").
      helpText: 'Hora da entrega/retirada • ${const ['seg', 'ter', 'qua', 'qui', 'sex', 'sáb', 'dom'][dia.weekday - 1]}, ${formatarDataBr(dia)}',
    );
    if (hora == null || !mounted) return;
    setState(() {
      _dataEntrega = DateTime(dia.year, dia.month, dia.day, hora.hour, hora.minute);
      _erro = null;
    });
  }

  // ----------------------------------------------------------- Totais

  num get _totalKits => _itens.fold<num>(0, (s, i) => s + i.subtotal);
  num get _qtdKits => _itens.where((i) => i.kitId != null).fold<num>(0, (s, i) => s + i.qtd);
  num get _valorFrete => !_isDelivery && PedidoCodigos.usaEndereco(_formaEntrega) ? (parsePtBrNumber(_frete.text) ?? 0) : 0;

  /// Conta do frete cotado no app: cotação + margem de segurança, com o
  /// imposto e a taxa do PIX/cartão embutidos "por dentro" (dividindo), porque
  /// eles incidem também sobre o acréscimo. Descontados, sobra cotação + margem.
  /// Null sem cotação.
  ({num cotado, num margemPct, num margem, num taxasPct, num taxas, num total})? get _contaFrete {
    final cotado = _freteCotado;
    if (cotado == null || _appEntrega == null) return null;
    num centavos(num v) => (v * 100).round() / 100;
    final margemPct = (parsePtBrNumber(_freteMargem.text) ?? 0).clamp(0, 100);
    final margem = centavos(cotado * margemPct / 100);
    final taxaPagamento = switch (KitFormaPagamento.fromCodigo(_formaPagamento)) {
      KitFormaPagamento.pix => _taxaPixPct ?? 0,
      KitFormaPagamento.cartao => _taxaCartaoPct ?? 0,
      _ => 0,
    };
    final soma = (_impostoPct ?? 0) + taxaPagamento;
    final taxasPct = soma > 0 && soma < 100 ? soma : 0;
    final base = centavos(cotado + margem);
    final total = centavos(base / (1 - taxasPct / 100));
    return (cotado: cotado, margemPct: margemPct, margem: margem, taxasPct: taxasPct, taxas: centavos(total - base), total: total);
  }

  /// O "Frete cobrado" é o calculado pela cotação (não foi alterado à mão).
  bool get _freteEhCalculado => _contaFrete != null && _freteCalculado != null && _frete.text == _freteCalculado;

  /// Põe no "Frete cobrado" o valor calculado pela cotação.
  void _aplicarFreteCalculado() {
    final conta = _contaFrete;
    if (conta == null) return;
    _freteCalculado = formatPtBrMoney(conta.total);
    _frete.text = _freteCalculado!;
  }

  /// Composição do frete: "Lalamove R$ 32,64 + margem 10% R$ 3,26 + ...".
  String? get _freteDetalhe {
    final c = _contaFrete;
    if (c == null || !_freteEhCalculado) return null;
    final temTaxaPagamento = c.taxasPct > (_impostoPct ?? 0);
    return [
      '${_appEntrega!.nome} ${formatPtBrCurrency(c.cotado)}',
      if (c.margem > 0) 'margem ${_pct(c.margemPct)} ${formatPtBrCurrency(c.margem)}',
      if (c.taxas > 0) '${temTaxaPagamento ? 'imposto e taxa de pagamento' : 'imposto'} ${_pct(c.taxasPct)} ${formatPtBrCurrency(c.taxas)}',
    ].join(' + ');
  }

  /// Pedido do balcão com entregador de aplicativo.
  bool get _entregadorApp => !_isDelivery && _formaEntrega == PedidoCodigos.entregaApp;

  /// Delivery com o cliente genérico: pede o nome do cliente como está no app.
  bool get _usaNomeClienteApp {
    if (!_isDelivery || _clienteId == null) return false;
    final c = _clientes.where((c) => (c['clienteid'] as num?)?.toInt() == _clienteId).firstOrNull;
    return c != null && ehClienteAplicativo(c['nome']);
  }

  /// Entregador de app integrado (Lalamove, Uber Direct): cota e chama pelo app.
  AppEntrega? get _appEntrega => _entregadorApp ? AppEntrega.doNome(_entregaRapida?.nome) : null;
  num get _total => _totalKits + _valorFrete;

  /// Taxa do app: a gravada no pedido, se o app não mudou; senão a atual.
  num? get _taxaApp {
    if (!_isDelivery) return null;
    if (_empresaDeliveryId != null && _empresaDeliveryId == _empresaDeliveryGravado && _taxaGravada != null) return _taxaGravada;
    return _app?.taxa;
  }

  // ------------------------------------------------------------ Salvar

  void _falhar(String msg) {
    if (mounted) setState(() => _erro = msg);
  }

  Future<void> _salvar() async {
    if (_salvando) return;
    FocusScope.of(context).unfocus();
    final session = context.read<AppSessionController>();
    final empresaId = _empresaId;
    final usuarioId = session.profile?.usuarioId;
    if (empresaId == null || usuarioId == null) return _falhar('Não foi possível identificar a empresa/usuário logado.');

    if (_clienteId == null) return _falhar('Escolha o cliente.');
    if (_formaPagamento == null) return _falhar('Escolha a forma de pagamento.');
    // Pagar depois só vale no Balcão com Retirada ou Entrega própria.
    final pagarDepois = _pagarDepois && _status != PedidoCodigos.statusAguardandoPagamento;
    if (pagarDepois && !PedidoCodigos.podePagarDepois(_tipo, _isDelivery ? PedidoCodigos.entregaDelivery : _formaEntrega)) {
      return _falhar('Pedido "Pagar depois" só pode ser Balcão/WhatsApp com Retirada ou Entrega própria. '
          'Para mudar, volte a etapa para "Aguardando pagamento" na lista de pedidos.');
    }
    if (_usaNomeClienteApp && normalizeCollapsedSpaces(_nomeClienteApp.text).isEmpty) {
      return _falhar('Informe o nome do cliente no app (sai na comanda).');
    }
    if (_isDelivery) {
      if (_empresaDeliveryId == null) return _falhar('Escolha o aplicativo de delivery.');
    } else if (PedidoCodigos.usaEndereco(_formaEntrega)) {
      if (_entregadorApp && _entregaRapidaId == null) return _falhar('Escolha a empresa de entrega.');
      if (_enderecoId == null) return _falhar('Escolha o endereço de entrega.');
      final frete = _frete.text.trim();
      if (frete.isNotEmpty && (parsePtBrNumber(frete) == null || parsePtBrNumber(frete)! < 0)) {
        return _falhar('Frete inválido.');
      }
    }
    if (_itens.isEmpty) return _falhar('Inclua pelo menos um kit.');
    for (final (n, i) in _itens.indexed) {
      if (i.kitId == null) return _falhar('Escolha o kit da linha ${n + 1}.');
      if (!_kitVendidoNoTipo(i.kitId!)) {
        return _falhar('O kit "${_kitNomes[i.kitId] ?? ''}" (linha ${n + 1}) é vendido somente no delivery.');
      }
      final q = parsePtBrNumber(i.quantidade.text);
      if (q == null || q <= 0 || q != q.roundToDouble()) return _falhar('Quantidade inválida na linha ${n + 1} (use número inteiro maior que zero).');
      final p = parsePtBrNumber(i.preco.text);
      if (p == null || p < 0) return _falhar('Informe o preço do kit na linha ${n + 1}.');
    }

    setState(() {
      _salvando = true;
      _erro = null;
    });
    try {
      final entregaPropria = !_isDelivery && PedidoCodigos.usaEndereco(_formaEntrega);
      final comApp = _isDelivery || _entregadorApp;
      final codigo = normalizeCollapsedSpaces(_codigoExterno.text);
      final obs = _observacao.text.trim();
      final nomeApp = normalizeCollapsedSpaces(_nomeClienteApp.text);
      // Despachado pela primeira vez: registra a hora do despacho.
      var dataEnvio = _dataEnvio;
      if (_status == PedidoCodigos.statusDespachado && dataEnvio == null) dataEnvio = DateTime.now();

      final data = <String, dynamic>{
        'empresaid': empresaId,
        'clienteid': _clienteId,
        'tipopedido': _tipo,
        'status': _status,
        'formaentrega': _isDelivery ? PedidoCodigos.entregaDelivery : _formaEntrega,
        'formapagamento': _formaPagamento,
        'pagardepois': pagarDepois,
        if (!pagarDepois) 'datarecebimento': null,
        'clienteenderecoid': entregaPropria ? _enderecoId : null,
        'valorfrete': entregaPropria && _frete.text.trim().isNotEmpty ? parsePtBrNumber(_frete.text) : null,
        'fretecotado': _contaFrete?.cotado,
        'fretemargem': _contaFrete?.margemPct,
        'empresadeliveryid': _isDelivery ? _empresaDeliveryId : null,
        'entregarapidaid': _entregadorApp ? _entregaRapidaId : null,
        'codigoexterno': comApp && codigo.isNotEmpty ? codigo : null,
        'nomeclienteapp': _isDelivery && nomeApp.isNotEmpty ? nomeApp : null,
        'taxadelivery': _isDelivery ? _taxaApp : null,
        'dataentrega': _dataEntrega == null ? null : gravarDataHora(_dataEntrega!),
        'dataenvio': dataEnvio == null ? null : gravarDataHora(dataEnvio),
        'observacao': obs.isEmpty ? null : obs,
      };
      // Veículo da cotação do app (só grava quando houve cotação do mesmo app,
      // ou para apagar a gravada quando o endereço mudou).
      if (_entregaServico != null || _entregaServicoSalvo != null) {
        final app = _appEntrega;
        data['entregaservico'] = comApp && app != null && app.servicos.contains(_entregaServico) ? _entregaServico : null;
      }

      if (_isNovo) {
        data['datapedido'] = gravarDataHora(DateTime.now());
        data['usuarioid'] = usuarioId;
        final inserted = await SupabaseService.insert('pedido', data);
        final novoId = inserted.isEmpty ? null : (inserted.first['pedidoid'] as num?)?.toInt();
        if (novoId == null) throw Exception('insert sem pedidoid');
        _pedidoId = novoId;
      } else {
        await SupabaseService.update('pedido', data, filters: {'pedidoid': _pedidoId});
      }
      final pedidoId = _pedidoId!;

      for (final id in _itensExcluidos) {
        await SupabaseService.delete('pedidokit', filters: {'pedidokitid': id});
      }
      for (final i in _itens) {
        final linha = {
          'empresaid': empresaId,
          'pedidoid': pedidoId,
          'kitid': i.kitId,
          'quantidade': i.qtd,
          'precounitario': i.valor,
        };
        if (i.id == null) {
          await SupabaseService.insert('pedidokit', linha);
        } else {
          await SupabaseService.update('pedidokit', linha, filters: {'pedidokitid': i.id});
        }
      }
      // Lista recarrega; volta para ela com o aviso de salvo.
      pedidosAlterados.value++;
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text('Pedido nº $pedidoId salvo.')));
      _fechar();
      return;
    } catch (e) {
      debugPrint('Pedido: salvar falhou: $e');
      _falhar('Não foi possível salvar o pedido. Tente novamente.');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Future<void> _voltar() async {
    if (_alterado) {
      final sair = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Descartar alterações?'),
          content: const Text('O pedido foi alterado e ainda não foi salvo.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Continuar editando')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Descartar')),
          ],
        ),
      );
      if (sair != true) return;
    }
    if (mounted) _fechar();
  }

  void _fechar() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/pedidos');
    }
  }

  // ---------------------------------------------------------------- UI

  bool _estreito(BuildContext context) => MediaQuery.sizeOf(context).width < 600;

  Widget _linha(BuildContext context, List<Widget> campos, {List<int>? flex}) {
    if (_estreito(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < campos.length; i++) ...[if (i > 0) const SizedBox(height: AppSpacing.md), campos[i]],
        ],
      );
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

  Widget _card(BuildContext context, {required IconData icon, required String titulo, Widget? acao, required List<Widget> children}) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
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
                Icon(icon, color: cs.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(titulo, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                if (acao != null) acao,
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            ...children,
          ],
        ),
      ),
    );
  }

  /// Data e hora prevista da entrega/retirada (usada também para agendar a
  /// cotação do app de entrega).
  Widget _campoDataEntrega(BuildContext context) {
    return InkWell(
      onTap: _salvando ? null : _escolherDataEntrega,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: _formaEntrega == PedidoCodigos.entregaRetirada && !_isDelivery ? 'Retirada prevista (data e hora)' : 'Entrega prevista (data e hora)',
          suffixIcon: _dataEntrega == null
              ? const Icon(Icons.event_rounded)
              : IconButton(
                  tooltip: 'Limpar',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => setState(() => _dataEntrega = null),
                ),
        ),
        child: Text(_dataEntrega == null ? 'Não definida' : formatarDataHoraBr(_dataEntrega)),
      ),
    );
  }

  /// No computador o campo ocupa metade da linha; no celular, a linha toda.
  Widget _meiaLargura(BuildContext context, Widget campo) {
    if (_estreito(context)) return campo;
    return Row(
      children: [
        Expanded(child: campo),
        const SizedBox(width: AppSpacing.md),
        const Spacer(),
      ],
    );
  }

  Widget _cardPedido(BuildContext context) {
    final curto = _estreito(context);
    // Tipo e pagamento na mesma linha: botões compactos; no celular sem ícone.
    final estilo = SegmentedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
      textStyle: Theme.of(context).textTheme.labelMedium,
    );
    Widget? icone(IconData i) => curto ? null : Icon(i, size: 16);
    final tipo = SegmentedButton<String>(
      style: estilo,
      segments: [
        ButtonSegment(value: PedidoCodigos.tipoBalcao, label: Text(curto ? 'Balcão' : 'Balcão/WhatsApp'), icon: icone(Icons.chat_rounded)),
        ButtonSegment(value: PedidoCodigos.tipoDelivery, label: const Text('Delivery'), icon: icone(Icons.delivery_dining_rounded)),
      ],
      selected: {_tipo},
      showSelectedIcon: false,
      onSelectionChanged: _salvando ? null : (s) => _setTipo(s.first),
    );
    // Delivery: o cliente paga na plataforma do app (sem escolha de PIX/cartão).
    final pagamento = _isDelivery
        ? SegmentedButton<String>(
            style: estilo,
            segments: [
              ButtonSegment(
                value: PedidoCodigos.pagamentoApp,
                label: Text(curto ? 'No app' : 'Pago no app'),
                icon: icone(Icons.phone_iphone_rounded),
              ),
            ],
            selected: const {PedidoCodigos.pagamentoApp},
            showSelectedIcon: false,
            // Única opção: fica com a cor de selecionada (null deixaria apagada).
            onSelectionChanged: _salvando ? null : (_) {},
          )
        : SegmentedButton<String>(
            style: estilo,
            segments: [
              ButtonSegment(value: PedidoCodigos.pagamentoPix, label: const Text('PIX'), icon: icone(Icons.pix_rounded)),
              ButtonSegment(value: PedidoCodigos.pagamentoCartao, label: const Text('Cartão'), icon: icone(Icons.credit_card_rounded)),
              ButtonSegment(
                value: PedidoCodigos.pagamentoDinheiro,
                label: const Text('Dinheiro'),
                icon: icone(Icons.payments_rounded),
              ),
            ],
            selected: {if (_formaPagamento != null) _formaPagamento!},
            emptySelectionAllowed: true,
            showSelectedIcon: false,
            onSelectionChanged: _salvando
                ? null
                : (s) async {
                    if (s.isEmpty) return;
                    final ok = await _confirmarNovosPrecos(
                      delivery: _isDelivery,
                      formaPagamento: s.first,
                      empresaDeliveryId: _empresaDeliveryId,
                    );
                    if (!ok) return;
                    setState(() {
                      // A taxa do PIX/cartão entra no frete cotado: recalcula
                      // (menos se o frete foi alterado à mão).
                      final recalcular = _freteEhCalculado;
                      _formaPagamento = s.first;
                      if (recalcular) _aplicarFreteCalculado();
                      _erro = null;
                      _reprecificarKits();
                    });
                  },
          );
    // Status só exibido: muda pelos ícones da lista (pago, embalado,
    // despachado, voltar etapa, cancelar).
    final corStatus = PedidoCodigos.statusColor(context, _status);
    final status = Tooltip(
      message: 'O status muda pelos ícones da lista de pedidos.',
      child: InputDecorator(
        decoration: const InputDecoration(labelText: 'Status'),
        child: Row(
          children: [
            Icon(PedidoCodigos.statusIcon(_status), size: 18, color: corStatus),
            const SizedBox(width: AppSpacing.xs),
            Flexible(
              child: Text(
                PedidoCodigos.statusLabel(_status),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: corStatus, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
    // Pagar depois (pedidos de amigos): segue sem o pagamento e fica a receber.
    // Material transparente: o ListTile precisa dele para o efeito do toque.
    final pagarDepois = Material(
      type: MaterialType.transparency,
      child: SwitchListTile(
        value: _pagarDepois,
        onChanged: _salvando ? null : (v) => setState(() => _setPagarDepois(v)),
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: const Text('Pagar depois'),
        subtitle: const Text('O cliente paga depois da entrega: o pedido segue para embalar e fica "A receber".'),
      ),
    );
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return _card(
      context,
      icon: Icons.receipt_long_rounded,
      titulo: 'Pedido',
      children: [
        // Celular: tipo e pagamento um embaixo do outro (com PIX, Cartão e
        // Dinheiro, lado a lado os rótulos quebravam).
        if (curto) ...[
          SizedBox(width: double.infinity, child: _travado(tipo, 'O tipo do pedido não pode ser alterado')),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(width: double.infinity, child: _travado(pagamento, 'A forma de pagamento não pode ser alterada')),
        ] else
          Row(
            children: [
              Expanded(flex: 3, child: _travado(tipo, 'O tipo do pedido não pode ser alterado')),
              const SizedBox(width: AppSpacing.md),
              Expanded(flex: 2, child: _travado(pagamento, 'A forma de pagamento não pode ser alterada')),
            ],
          ),
        const SizedBox(height: AppSpacing.md),
        if (!_mostraPagarDepois)
          _meiaLargura(context, status)
        else if (curto) ...[
          status,
          const SizedBox(height: AppSpacing.sm),
          pagarDepois,
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: status),
              const SizedBox(width: AppSpacing.md),
              Expanded(child: pagarDepois),
            ],
          ),
        if (_dataPedido != null || _dataEnvio != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            [
              if (_dataPedido != null) 'Registrado em ${formatarDataHoraBr(_dataPedido)}',
              if (_dataEnvio != null) 'Despachado em ${formatarDataHoraBr(_dataEnvio)}',
            ].join(' • '),
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ],
    );
  }

  Widget _cardCliente(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    String rotulo(Map<String, dynamic> c) {
      final nome = (c['nome'] ?? '').toString().trim();
      final ddd = (c['dddcel'] ?? '').toString().trim();
      final cel = (c['cel'] ?? '').toString().trim();
      final generico = ehClienteAplicativo(nome);
      return generico || cel.isEmpty ? nome : '$nome • ($ddd) $cel';
    }

    final semGenerico = _isDelivery && _clienteAplicativo == null;
    return _card(
      context,
      icon: Icons.person_rounded,
      titulo: 'Cliente',
      children: [
        _travado(
          SearchableSelectField<int>(
            options: [
              for (final c in _clientes)
                if (c['clienteid'] is num) SearchableOption(value: (c['clienteid'] as num).toInt(), label: rotulo(c)),
            ],
            value: _clienteId,
            onChanged: _salvando ? null : _setCliente,
            decoration: const InputDecoration(labelText: 'Cliente *'),
            hint: 'Selecione o cliente',
            // Busca sempre visível: o texto digitado vira o nome em "Cadastrar cliente".
            searchThreshold: 0,
            createLabel: 'Cadastrar cliente',
            onCreate: _novoCliente,
          ),
          'O cliente não pode ser alterado',
        ),
        if (_isDelivery) ...[
          if (_usaNomeClienteApp) ...[
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _nomeClienteApp,
              enabled: !_salvando,
              maxLength: 100,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Nome do cliente no app *',
                helperText: 'Como aparece no pedido do iFood/Keeta/99. Sai na comanda de embalagem.',
                helperMaxLines: 3,
                counterText: '',
                prefixIcon: Icon(Icons.badge_rounded),
              ),
            ),
          ] else ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Pedido de aplicativo: use o "$kNomeClienteAplicativo" e informe o nome do cliente como aparece no app.',
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
          if (semGenerico) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _salvando ? null : _criarClienteAplicativo,
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: const Text('Criar "$kNomeClienteAplicativo"'),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _cardEntrega(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;

    if (_isDelivery) {
      final opcoes = _apps.where((a) => a.ativo || a.id == _empresaDeliveryId).toList();
      final app = _app;
      return _card(
        context,
        icon: Icons.delivery_dining_rounded,
        titulo: 'Entrega pelo aplicativo',
        children: [
          if (opcoes.isEmpty)
            Text(
              'Nenhum aplicativo de delivery ativo para a empresa. Cadastre em "Delivery da Empresa".',
              style: t.bodyMedium?.copyWith(color: cs.error),
            )
          else
            _linha(context, [
              _travado(
                SearchableSelectField<int>(
                  options: [for (final a in opcoes) SearchableOption(value: a.id, label: a.nome)],
                  value: _empresaDeliveryId,
                  onChanged: _salvando
                      ? null
                      : (v) async {
                          final ok = await _confirmarNovosPrecos(
                            delivery: true,
                            formaPagamento: _formaPagamento,
                            empresaDeliveryId: v,
                          );
                          if (!ok) return;
                          setState(() {
                            _empresaDeliveryId = v;
                            _erro = null;
                            _reprecificarKits();
                          });
                        },
                  decoration: const InputDecoration(labelText: 'Aplicativo *'),
                  hint: 'Selecione',
                ),
                'O aplicativo não pode ser alterado',
              ),
              TextField(
                controller: _codigoExterno,
                maxLength: 30,
                decoration: const InputDecoration(labelText: 'Nº do pedido no app', counterText: ''),
              ),
            ]),
          if (app != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'A entrega é feita pelo entregador do ${app.nome}. Taxa total do app: ${_pct(_taxaApp ?? app.taxa)}.',
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          _meiaLargura(context, _campoDataEntrega(context)),
        ],
      );
    }

    final curto = _estreito(context);
    final forma = SegmentedButton<String>(
      style: SegmentedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
        textStyle: t.labelMedium,
      ),
      segments: [
        ButtonSegment(
          value: PedidoCodigos.entregaRetirada,
          label: const Text('Retirada'),
          icon: curto ? null : const Icon(Icons.storefront_rounded, size: 16),
        ),
        ButtonSegment(
          value: PedidoCodigos.entregaPropria,
          label: Text(curto ? 'Própria' : 'Entrega própria'),
          icon: curto ? null : const Icon(Icons.local_shipping_rounded, size: 16),
        ),
        ButtonSegment(
          value: PedidoCodigos.entregaApp,
          label: Text(curto ? 'Por app' : 'Entregador de app'),
          icon: curto ? null : const Icon(Icons.two_wheeler_rounded, size: 16),
        ),
      ],
      selected: {_formaEntrega},
      showSelectedIcon: false,
      onSelectionChanged: _salvando
          ? null
          : (s) => setState(() {
                _formaEntrega = s.first;
                _erro = null;
                _ajustarPagarDepois();
                if (_formaEntrega == PedidoCodigos.entregaApp) {
                  final ativos = _entregas.where((e) => e.ativo).toList();
                  if (_entregaRapidaId == null && ativos.length == 1) _entregaRapidaId = ativos.first.id;
                } else {
                  _entregaRapidaId = null;
                }
                if (PedidoCodigos.usaEndereco(_formaEntrega) && _enderecoId == null && _enderecosAtivos.length == 1) {
                  _enderecoId = (_enderecosAtivos.first['clienteenderecoid'] as num).toInt();
                }
              }),
    );

    final children = <Widget>[
      SizedBox(width: double.infinity, child: _travado(forma, 'A forma de entrega não pode ser alterada')),
      const SizedBox(height: AppSpacing.xs),
      Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 14, color: cs.onSurfaceVariant),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              'Pedido feito no iFood/Keeta? Escolha Delivery no alto.',
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpacing.md),
      _meiaLargura(context, _campoDataEntrega(context)),
    ];
    if (_formaEntrega == PedidoCodigos.entregaRetirada) {
      children.addAll([
        const SizedBox(height: AppSpacing.sm),
        Text('O cliente retira o pedido na confeitaria.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
      ]);
    } else {
      if (_formaEntrega == PedidoCodigos.entregaApp) {
        final opcoes = _entregas.where((e) => e.ativo || e.id == _entregaRapidaId).toList();
        children.addAll([
          const SizedBox(height: AppSpacing.md),
          Text(
            'Pedido do balcão levado por um entregador de empresa de entrega rápida (ex.: Lalamove) até o endereço do cliente.',
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (opcoes.isEmpty)
            Text('Nenhuma entrega rápida ativa para a empresa. Cadastre em "Entrega Rápida".', style: t.bodyMedium?.copyWith(color: cs.error))
          else
            _linha(context, [
              _travado(
                SearchableSelectField<int>(
                  options: [for (final e in opcoes) SearchableOption(value: e.id, label: e.nome)],
                  value: _entregaRapidaId,
                  onChanged: _salvando
                      ? null
                      : (v) => setState(() {
                            // A cotação era da outra empresa: precisa cotar de novo.
                            if (v != _entregaRapidaId) {
                              if (_freteEhCalculado) _frete.clear();
                              _freteCotado = null;
                              _freteCalculado = null;
                            }
                            _entregaRapidaId = v;
                            _erro = null;
                          }),
                  decoration: const InputDecoration(labelText: 'Empresa de entrega *'),
                  hint: 'Selecione',
                ),
                'A empresa de entrega não pode ser alterada',
              ),
              TextField(
                controller: _codigoExterno,
                maxLength: 30,
                decoration: const InputDecoration(labelText: 'Nº da entrega', counterText: ''),
              ),
            ]),
        ]);
      }
      final ativos = _enderecosAtivos;
      final endereco = ativos.where((e) => (e['clienteenderecoid'] as num?)?.toInt() == _enderecoId).firstOrNull;
      final novoEndereco = OutlinedButton.icon(
        onPressed: _clienteId == null || _salvando ? null : _novoEndereco,
        icon: const Icon(Icons.add_location_alt_rounded),
        label: const Text('Novo endereço'),
      );
      children.add(const SizedBox(height: AppSpacing.md));
      if (_clienteId == null) {
        children.add(Text('Escolha o cliente para ver os endereços de entrega.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)));
      } else if (_carregandoEnderecos) {
        children.add(const LinearProgressIndicator());
      } else if (ativos.isEmpty) {
        children.addAll([
          Text('Este cliente não tem endereço de entrega cadastrado.', style: t.bodyMedium?.copyWith(color: cs.error)),
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: _salvando ? null : _novoEndereco,
              icon: const Icon(Icons.add_location_alt_rounded),
              label: const Text('Cadastrar endereço'),
            ),
          ),
        ]);
      } else {
        // Pago: o endereço ainda muda (o frete não), salvo se o entregador
        // de app já foi chamado para o endereço atual.
        final campoEndereco = (_entregaJaChamada ? _travado : (Widget w, String _) => w)(
          SearchableSelectField<int>(
            options: [
              for (final e in ativos) SearchableOption(value: (e['clienteenderecoid'] as num).toInt(), label: _rotuloEndereco(e)),
            ],
            value: _enderecoId,
            onChanged: _salvando
                ? null
                : _trocarEndereco,
            decoration: const InputDecoration(labelText: 'Endereço de entrega *'),
            hint: 'Selecione o endereço',
            createLabel: 'Cadastrar endereço',
            onCreate: (_) => _novoEndereco(),
          ),
          'O endereço não pode ser alterado (o entregador já foi chamado para ele)',
        );
        final campoFrete = _travado(
          TextField(
            controller: _frete,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            decoration: const InputDecoration(labelText: 'Frete cobrado (R\$)', hintText: '0,00'),
          ),
          'O frete não pode ser alterado',
        );
        children.addAll([
          if (_appEntrega == null)
            _linha(context, [campoEndereco, campoFrete], flex: const [3, 1])
          else
            campoEndereco,
          if (endereco != null) ...[
            const SizedBox(height: AppSpacing.sm),
            _detalheEndereco(context, endereco),
          ],
          // Entregador já chamado: o endereço não muda mais.
          if (!_entregaJaChamada) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(alignment: Alignment.centerLeft, child: novoEndereco),
          ],
          if (_appEntrega != null) ...[
            const SizedBox(height: AppSpacing.sm),
            _travado(_cotacaoApp(context, _appEntrega!), 'O frete não pode ser alterado'),
            const SizedBox(height: AppSpacing.md),
            // Na ordem da conta: cotado + margem (+ imposto) = cobrado.
            _linha(context, [
              InputDecorator(
                decoration: InputDecoration(labelText: 'Frete cotado (${_appEntrega!.nome})'),
                child: Text(
                  // Pedidos de antes de 23/12/2026 não têm o valor cotado gravado.
                  _freteCotado != null
                      ? formatPtBrCurrency(_freteCotado!)
                      : (_entregaServico != null ? 'Não gravado' : 'Não cotado'),
                  style: t.bodyLarge?.copyWith(color: _freteCotado == null ? cs.onSurfaceVariant : null),
                ),
              ),
              _travado(
                TextField(
                  controller: _freteMargem,
                  enabled: !_salvando,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(5)],
                  onChanged: (_) => setState(_aplicarFreteCalculado),
                  decoration: const InputDecoration(labelText: 'Margem de segurança (%)', hintText: '0'),
                ),
                'A margem do frete não pode ser alterada',
              ),
              campoFrete,
            ]),
          ],
        ]);
      }
    }

    return _card(context, icon: Icons.local_shipping_rounded, titulo: 'Entrega', children: children);
  }

  /// Botão "Cotar Lalamove" / "Cotar Uber Direct" (estimativa do frete para passar ao cliente).
  Widget _cotacaoApp(BuildContext context, AppEntrega app) {
    final cotado = _entregaServico != null && app.servicos.contains(_entregaServico);
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.tonalIcon(
          onPressed: _enderecoId == null || _salvando ? null : () => _cotarApp(app),
          icon: const Icon(Icons.request_quote_rounded),
          label: Text('Cotar ${app.nome}'),
        ),
        Text(
          !cotado
              ? 'Estimativa do frete para informar ao cliente. A margem e o imposto entram no frete cobrado.'
              : 'Frete cotado (${app.servicoLabel(_entregaServico)}). O valor final é cotado de novo ao chamar o entregador.',
          style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    );
  }

  Future<void> _cotarApp(AppEntrega app) async {
    final empresaId = _empresaId;
    final enderecoId = _enderecoId;
    if (empresaId == null || enderecoId == null) return;
    final escolha = await showModalBottomSheet<CotacaoEntrega>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CotacaoEntregaSheet(
        app: app,
        futuro: EntregaAppService.cotar(app, empresaId: empresaId, clienteEnderecoId: enderecoId, entregaEm: _dataEntrega),
      ),
    );
    if (escolha == null || escolha.total == null || !mounted) return;
    setState(() {
      _freteCotado = escolha.total;
      _aplicarFreteCalculado();
      _entregaServico = escolha.servico;
      _erro = null;
    });
  }

  static String _rotuloEndereco(Map<String, dynamic> e) {
    final tipo = ((e['tipoendereco'] as Map?)?['nome'] ?? '').toString().trim();
    final rua = [e['logradouro'], e['numero']].map((v) => v?.toString().trim() ?? '').where((s) => s.isNotEmpty).join(', ');
    final bairro = e['bairro']?.toString().trim() ?? '';
    return [if (tipo.isNotEmpty) tipo, rua, if (bairro.isNotEmpty) bairro].join(' • ');
  }

  Widget _detalheEndereco(BuildContext context, Map<String, dynamic> e) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final lat = double.tryParse(e['latitude']?.toString() ?? '');
    final lon = double.tryParse(e['longitude']?.toString() ?? '');
    final situacao = _area.situacao(cidade: e['cidade']?.toString(), uf: (e['uf'] as Map?)?['sigla']?.toString(), lat: lat, lon: lon);
    final distancia = _area.temRaio ? _area.distanciaKm(lat, lon) : null;
    final compl = e['complemento']?.toString().trim() ?? '';
    final contato = e['nomecontato']?.toString().trim() ?? '';
    final cidade = [
      e['cidade']?.toString().trim() ?? '',
      (e['uf'] as Map?)?['sigla']?.toString().trim() ?? '',
    ].where((s) => s.isNotEmpty).join('/');
    final cep = CepService.formatar(e['cep']?.toString() ?? '');

    // Entregador de app não depende da nossa área de entrega: sem aviso de raio/cidade.
    final (String, Color)? aviso = _entregadorApp
        ? null
        : switch (situacao) {
            SituacaoEntrega.foraDaCidade => ('Fora da área de entrega (atendemos: ${_area.descricao}).', cs.error),
            SituacaoEntrega.foraDoRaio => (distancia == null ? 'Fora do raio de entrega.' : _area.mensagemForaDoRaio(distancia), cs.error),
            SituacaoEntrega.distanciaNaoVerificada => (
                'Distância não verificada (endereço sem localização no mapa).',
                Theme.of(context).brightness == Brightness.dark ? AppStatusColors.materiaisActionDark : AppStatusColors.materiaisActionLight,
              ),
            _ => null,
          };

    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: (aviso?.$2 ?? cs.outline).withValues(alpha: aviso == null ? 0.16 : 0.6)),
      ),
      child: Padding(
        padding: AppSpacing.paddingSm,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Informações lado a lado (quebram linha só se não couberem).
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: 2,
              children: [
                if (compl.isNotEmpty) _infoEndereco(context, Icons.home_work_outlined, compl, tooltip: 'Complemento'),
                if (cidade.isNotEmpty || cep.isNotEmpty)
                  _infoEndereco(
                    context,
                    Icons.location_city_rounded,
                    [cidade, if (cep.isNotEmpty) 'CEP $cep'].where((s) => s.isNotEmpty).join(' • '),
                  ),
                if (contato.isNotEmpty) _infoEndereco(context, Icons.person_outline_rounded, contato, tooltip: 'Contato'),
                if (distancia != null && aviso == null) _infoEndereco(context, Icons.straighten_rounded, '${AreaEntrega.formatarKm(distancia)} da confeitaria'),
              ],
            ),
            if (aviso != null) ...[
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.wrong_location_rounded, size: 16, color: aviso.$2),
                  const SizedBox(width: 4),
                  Expanded(child: Text(aviso.$1, style: t.bodySmall?.copyWith(color: aviso.$2, fontWeight: FontWeight.w600))),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _infoEndereco(BuildContext context, IconData icon, String texto, {String? tooltip}) {
    final cs = Theme.of(context).colorScheme;
    final w = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: cs.onSurfaceVariant),
        const SizedBox(width: 4),
        Flexible(child: Text(texto, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
      ],
    );
    return tooltip == null ? w : Tooltip(message: tooltip, child: w);
  }

  Widget _cardKits(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final semTabela = _formaPagamento == null || (_isDelivery && _empresaDeliveryId == null);

    return _card(
      context,
      icon: Icons.card_giftcard_rounded,
      titulo: 'Kits',
      acao: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_itens.isNotEmpty) ...[CountBadge('${_itens.length}', dense: true), const SizedBox(width: AppSpacing.sm)],
          FilledButton.icon(
            onPressed: _salvando ? null : _adicionarKit,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Adicionar'),
          ),
        ],
      ),
      children: [
        if (semTabela)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              _formaPagamento == null ? 'Escolha a forma de pagamento no alto para adicionar kits.' : 'Escolha o aplicativo para adicionar kits.',
              style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        if (_itens.isEmpty)
          Text('Nenhum kit no pedido. Use "Adicionar".', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant))
        else
          for (final (n, item) in _itens.indexed) _linhaKit(context, n, item),
      ],
    );
  }

  /// O kit [id] passa no filtro de classificação do card Kits.
  /// Kit só delivery só entra em pedido delivery.
  bool _kitVendidoNoTipo(int id) => _isDelivery || !_kitsSoDelivery.contains(id);

  /// O kit [id] é da classificação [c] ([_classifTodas] = qualquer uma).
  bool _kitNaClassificacao(int id, int c) => switch (c) {
        _classifTodas => true,
        _classifNenhuma => _kitClassificacao[id] == null,
        _ => _kitClassificacao[id] == c,
      };

  Widget _linhaKit(BuildContext context, int n, _ItemPedido item) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final sugerido = _precoSugerido(item.kitId);
    final descricao = item.kitId == null ? null : _kitDescricoes[item.kitId];
    final classifId = item.kitId == null ? null : _kitClassificacao[item.kitId];
    final classificacao = classifId == null ? null : _classificacoes[classifId];
    final diferente = item.kitId != null && sugerido != null && (item.valor - sugerido).abs() > 0.004;

    final kit = SearchableSelectField<int>(
      options: [
        for (final e in _kitNomes.entries)
          if ((_kitsAtivos.contains(e.key) && _kitVendidoNoTipo(e.key)) || e.key == item.kitId)
            SearchableOption(value: e.key, label: e.value),
      ],
      value: item.kitId,
      onChanged: _salvando ? null : (v) => _setKit(item, v),
      decoration: const InputDecoration(labelText: 'Kit *'),
      hint: 'Selecione o kit',
    );
    final qtd = TextField(
      controller: item.quantidade,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: const InputDecoration(labelText: 'Qtde *'),
      onChanged: (_) => setState(() => _erro = null),
    );
    final preco = TextField(
      controller: item.preco,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
      decoration: InputDecoration(
        labelText: 'Preço unit. (R\$) *',
        helperText: diferente ? 'Tabela: ${formatPtBrMoney(sugerido)}' : null,
        suffixIcon: diferente
            ? IconButton(
                tooltip: 'Usar preço da tabela',
                icon: const Icon(Icons.restart_alt_rounded),
                onPressed: () => setState(() {
                  _ajustandoPreco = true;
                  item.preco.text = formatPtBrMoney(sugerido);
                  _ajustandoPreco = false;
                  item.precoManual = false;
                }),
              )
            : null,
      ),
      onChanged: (_) => setState(() {
        if (!_ajustandoPreco) item.precoManual = true;
        _erro = null;
      }),
    );
    // Total do kit (quantidade × preço unitário), só leitura, em destaque.
    final estiloTotal = t.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: cs.primary);
    final conta = '${_formatarQtd(item.qtd)} × ${formatPtBrCurrency(item.valor)}';
    final lixeira = AppActionIconButton.delete(onPressed: _salvando ? null : () => _removerKit(item));

    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: cs.outline.withValues(alpha: 0.16)),
        ),
        child: Padding(
          padding: AppSpacing.paddingSm,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _estreito(context)
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        kit,
                        const SizedBox(height: AppSpacing.sm),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 88, child: qtd),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(child: preco),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Row(
                          children: [
                            Expanded(
                              child: Text.rich(
                                TextSpan(
                                  text: '$conta = ',
                                  style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                                  children: [TextSpan(text: formatPtBrCurrency(item.subtotal), style: estiloTotal)],
                                ),
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            lixeira,
                          ],
                        ),
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: kit),
                        const SizedBox(width: AppSpacing.sm),
                        SizedBox(width: 90, child: qtd),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(flex: 2, child: preco),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          flex: 2,
                          child: Tooltip(
                            message: '$conta = ${formatPtBrCurrency(item.subtotal)}',
                            child: InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Total do kit',
                                floatingLabelBehavior: FloatingLabelBehavior.always,
                              ),
                              child: Text(formatPtBrCurrency(item.subtotal), maxLines: 1, overflow: TextOverflow.ellipsis, style: estiloTotal),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        lixeira,
                      ],
                    ),
              if (classificacao != null && classificacao.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                Align(
                  alignment: Alignment.centerLeft,
                  child: InfoPill(
                    icon: Icons.label_rounded,
                    label: 'Classificação',
                    value: classificacao,
                    compacto: true,
                    backgroundColor: InfoPill.categoria,
                    foregroundColor: AppStatusColors.onCategoria,
                  ),
                ),
              ],
              if (descricao != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.notes_rounded, size: 16, color: cs.onSurfaceVariant),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        descricao,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontStyle: FontStyle.italic),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Taxas e imposto descontados do pedido (mesma regra da tabela de
  /// preços): Balcão = imposto + taxa motoboy + taxa do PIX/cartão;
  /// Delivery = taxa total do app + imposto. Motoboy sobre os kits; imposto,
  /// taxa de pagamento e do app sobre o total cobrado (com o frete), como no
  /// relatório Faturamento. Usado na tela e no PDF.
  List<PedidoPdfDesconto> get _descontosDoPedido {
    final descontos = <PedidoPdfDesconto>[];
    void desconto(String nome, num? pct, {required bool sobreTotal}) {
      final base = sobreTotal ? _total : _totalKits;
      if (pct == null || pct <= 0 || base <= 0) return;
      // Em centavos: a soma das linhas bate com o total de taxas e imposto.
      descontos.add(PedidoPdfDesconto(nome: nome, pct: pct, base: base, sobreTotal: sobreTotal, valor: (base * pct).round() / 100));
    }

    if (_isDelivery) {
      desconto('Taxa total do app', _taxaApp, sobreTotal: true);
    } else {
      final forma = KitFormaPagamento.fromCodigo(_formaPagamento);
      if (forma == KitFormaPagamento.pix) desconto('Taxa do PIX', _taxaPixPct, sobreTotal: true);
      if (forma == KitFormaPagamento.cartao) desconto('Taxa do cartão', _taxaCartaoPct, sobreTotal: true);
      desconto('Taxa motoboy', _taxaMotoboyPct, sobreTotal: false);
    }
    desconto('Imposto', _impostoPct, sobreTotal: true);
    return descontos;
  }

  /// PDF do pedido: dados, kits, totais, taxas e valor líquido com as fórmulas.
  Future<void> _abrirPdf() async {
    final id = _pedidoId;
    if (id == null) return;
    final empresa = context.read<AppSessionController>().empresaLabel;
    final cli = _clientes.where((c) => (c['clienteid'] as num?)?.toInt() == _clienteId).firstOrNull;
    var cliente = (cli?['nome'] ?? '').toString().trim();
    if (ehClienteAplicativo(cliente) && _nomeClienteApp.text.trim().isNotEmpty) cliente = _nomeClienteApp.text.trim();
    final canal = _isDelivery ? (_app?.nome ?? 'Delivery') : PedidoCodigos.tipoLabel(_tipo);
    final codigo = _codigoExterno.text.trim();
    final dados = [
      [
        'Cliente: ${cliente.isEmpty ? '-' : cliente}',
        'Canal: $canal${codigo.isEmpty ? '' : ' nº $codigo'}',
        'Status: ${PedidoCodigos.statusLabel(_status)}',
      ].join('   |   '),
      [
        if (_dataPedido != null) 'Pedido em: ${formatarDataHoraBr(_dataPedido)}',
        'Entrega: ${PedidoCodigos.entregaLabel(_formaEntrega)}'
            '${_dataEntrega == null ? '' : ' em ${formatarDataHoraBr(_dataEntrega)}'}',
        if (!_isDelivery) 'Pagamento: ${PedidoCodigos.pagamentoLabel(_formaPagamento)}',
      ].join('   |   '),
    ];
    final kits = [
      for (final i in _itens)
        if (i.kitId != null)
          PedidoPdfKit(nome: _kitNomes[i.kitId] ?? 'Kit', qtd: i.qtd, preco: i.valor, valorTotalKit: _valorKit[i.kitId]),
    ];
    final descontos = _descontosDoPedido;
    final temFrete = !_isDelivery && PedidoCodigos.usaEndereco(_formaEntrega);
    final frete = _valorFrete;
    final observacao = _observacao.text;
    await showPdfPreviewDialog(
      context,
      titulo: 'Pedido nº $id',
      arquivo: 'pedido_$id',
      build: (PdfPageFormat format) => PedidoPdfReport.build(
        format: format,
        empresa: empresa,
        titulo: 'Pedido nº $id',
        dados: dados,
        kits: kits,
        frete: frete,
        temFrete: temFrete,
        descontos: descontos,
        observacao: observacao,
      ),
    );
  }

  Widget _cardTotais(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    // Descontos considerados no preço dos kits (mesma regra da tabela de
    // preços): Balcão = imposto + taxa motoboy + taxa do PIX/cartão;
    // Delivery = taxa total do app + imposto. Motoboy sobre os kits; imposto,
    // taxa de pagamento e do app sobre o total cobrado.
    final descontos = [
      for (final d in _descontosDoPedido) (rotulo: '${d.nome} (${_pct(d.pct)})', valor: d.valor),
    ];
    final totalDescontos = descontos.fold<num>(0, (s, d) => s + d.valor);
    Widget linha(String label, String valor, {bool forte = false, Color? cor}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Expanded(child: Text(label, style: (forte ? t.titleSmall : t.bodyMedium)?.copyWith(color: cor))),
              Text(valor, style: (forte ? t.titleSmall : t.bodyMedium)?.copyWith(fontWeight: forte ? FontWeight.w800 : FontWeight.w600, color: cor)),
            ],
          ),
        );

    // Valor em destaque: faixa colorida, texto branco e fonte maior.
    Widget faixa(String label, num valor, {required Color fundo, required Color borda}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm + 2),
          decoration: BoxDecoration(
            color: fundo,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: borda, width: AppStatusColors.totalCalculadoBorderWidth),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: AppStatusColors.onCalculatedValue),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                formatPtBrCurrency(valor),
                style: t.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: AppStatusColors.onCalculatedValue),
              ),
            ],
          ),
        );

    return _card(
      context,
      icon: Icons.calculate_rounded,
      titulo: 'Total',
      children: [
        linha('Kits', formatPtBrCurrency(_totalKits)),
        if (!_isDelivery && PedidoCodigos.usaEndereco(_formaEntrega)) linha('Frete', formatPtBrCurrency(_valorFrete)),
        if (_freteDetalhe != null) Text(_freteDetalhe!, style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        const SizedBox(height: AppSpacing.sm),
        // Total do pedido em destaque: faixa colorida e fonte maior.
        faixa('Total do pedido', _total, fundo: AppStatusColors.calculatedValueBackground, borda: AppStatusColors.totalCalculadoBorder),
        if (descontos.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          for (final d in descontos) linha(d.rotulo, '- ${formatPtBrCurrency(d.valor)}', cor: cs.error),
          Divider(height: AppSpacing.sm, thickness: 0.5, color: cs.error.withValues(alpha: 0.35)),
          linha('Total de taxas e imposto', '- ${formatPtBrCurrency(totalDescontos)}', forte: true, cor: cs.error),
          const SizedBox(height: AppSpacing.xs),
          faixa(
            'Valor líquido para preço praticado no catálogo',
            _total - totalDescontos,
            fundo: AppStatusColors.valorLiquidoBackground,
            borda: AppStatusColors.valorLiquidoBorder,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Estimativa com os percentuais do cadastro da empresa, os mesmos usados na tabela de preços dos kits. O imposto incide sobre kits + frete.',
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
        if (_itens.any((i) => i.kitId != null)) ...[
          const SizedBox(height: AppSpacing.sm),
          linha(
            'Valor total dos kits',
            _valorTotalKits != null
                ? formatPtBrCurrency(_valorTotalKits!)
                : (_valorKitCarregando.isNotEmpty ? 'calculando…' : '—'),
          ),
          Text(
            'Soma de quantidade × "Valor total do kit" (produtos + embalagens com taxa adm), o mesmo do PDF "Preços dos kits".',
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _observacao,
          maxLength: 500,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(labelText: 'Observação', hintText: 'Ex.: recado no cartão, instruções de entrega'),
        ),
      ],
    );
  }

  /// Card pequeno do rodapé (texto branco sobre [fundo]); [borda] destaca totais.
  Widget _cardResumo(
    BuildContext context, {
    required IconData icon,
    required String rotulo,
    required String valor,
    required Color fundo,
    Color? borda,
    bool encolhe = true,
  }) {
    final t = Theme.of(context).textTheme;
    const texto = AppStatusColors.onCalculatedValue;
    final textos = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(rotulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelSmall?.copyWith(color: texto.withValues(alpha: 0.85))),
        Text(
          valor,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: texto),
        ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fundo,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: borda == null ? null : Border.all(color: borda, width: AppStatusColors.totalCalculadoBorderWidth),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: texto, size: 22),
            const SizedBox(width: AppSpacing.sm),
            // Sem Flexible quando o card não encolhe (largura livre na linha).
            encolhe ? Flexible(child: textos) : textos,
          ],
        ),
      ),
    );
  }

  Widget _avisoSomenteLeitura(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.secondary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.secondary.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: AppSpacing.paddingMd,
        child: Row(
          children: [
            Icon(Icons.lock_outline_rounded, color: cs.secondary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                _statusSalvo == PedidoCodigos.statusCancelado
                    ? [
                        'Pedido cancelado${_dataCancelamento == null ? '' : ' em ${formatarDataHoraBr(_dataCancelamento)}'}: somente visualização.',
                        if (_statusCancelamento != null) 'Estava em: ${PedidoCodigos.statusLabel(_statusCancelamento)}',
                        if (_motivoCancelamento.isNotEmpty) 'Motivo: $_motivoCancelamento',
                        if (PedidoCodigos.reembolsoPendente(_statusSalvo, _statusCancelamento, _valorReembolso,
                            tipo: _tipoSalvo, naoRecebido: _pagarDepois && _dataRecebimento == null))
                          'Reembolso pendente: registre pelo ícone na lista de pedidos.',
                        if (_valorReembolso != null)
                          'Reembolso: ${formatPtBrCurrency(_valorReembolso!)}${_dataReembolso == null ? '' : ' em ${formatarDataBr(_dataReembolso!)}'}',
                      ].join('\n')
                    : _edicaoParcial
                        ? '${_aReceber ? 'Pedido a receber' : 'Pagamento confirmado'} (${PedidoCodigos.statusLabel(_statusSalvo)}): até o despacho, dá para mudar só '
                            'a data/hora prevista, o endereço, o nº da entrega e a observação. '
                            'Tipo, pagamento, cliente, kits e valores ficam travados.'
                        : 'Pedido ${PedidoCodigos.statusLabel(_statusSalvo).toLowerCase()}: somente visualização. '
                            'O status muda pelos ícones da lista de pedidos.',
                style: t.bodyMedium?.copyWith(color: cs.onSurface),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _barraSalvar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final podeSalvar = !_salvando && (_isNovo || _alterado);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_erro != null) ...[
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
          const SizedBox(height: AppSpacing.sm),
        ],
        LayoutBuilder(builder: (context, c) {
          final largo = c.maxWidth >= 760;
          final semPagamento = _formaPagamento == null;
          // Informações do pedido (azul-ardósia): tipo, pagamento e quantidade de kits.
          final infos = <Widget>[
            _cardResumo(
              context,
              icon: _isDelivery ? Icons.delivery_dining_rounded : Icons.chat_rounded,
              rotulo: 'Tipo',
              valor: _isDelivery ? 'Delivery' : (largo ? 'Balcão/WhatsApp' : 'Balcão'),
              fundo: _kCorInfo,
              encolhe: false,
            ),
            _cardResumo(
              context,
              icon: PedidoCodigos.pagamentoIcon(_formaPagamento),
              rotulo: 'Pagamento',
              valor: semPagamento ? '—' : PedidoCodigos.pagamentoLabel(_formaPagamento),
              fundo: _kCorInfo,
              encolhe: false,
            ),
            _cardResumo(
              context,
              icon: Icons.card_giftcard_rounded,
              rotulo: 'Kits',
              valor: '${_qtdKits.toInt()}',
              fundo: _kCorInfo,
              encolhe: false,
            ),
          ];
          // Total calculado (kits + frete): ameixa com borda dourada.
          final total = _cardResumo(
            context,
            icon: Icons.calculate_rounded,
            rotulo: 'Total calculado',
            valor: formatPtBrCurrency(_total),
            fundo: AppStatusColors.calculatedValueBackground,
            borda: AppStatusColors.totalCalculadoBorder,
            encolhe: false,
          );
          // Só visualização: no lugar de Salvar, botão para voltar à lista.
          final Widget salvar = _somenteLeitura
              ? OutlinedButton.icon(
                  onPressed: _voltar,
                  icon: const Icon(Icons.arrow_back_rounded),
                  label: const Text('Voltar'),
                )
              : FilledButton.icon(
                  onPressed: podeSalvar ? _salvar : null,
                  icon: _salvando
                      ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                      : const Icon(Icons.save_rounded),
                  label: Text(_salvando ? 'Salvando…' : (_isNovo ? 'Salvar pedido' : 'Salvar')),
                );

          if (largo) {
            return Row(
              children: [
                for (final w in infos) ...[w, const SizedBox(width: AppSpacing.sm)],
                total,
                const Spacer(),
                const SizedBox(width: AppSpacing.sm),
                salvar,
              ],
            );
          }
          // Tela estreita: informações em cima; total e Salvar embaixo.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, children: infos),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  total,
                  const Spacer(),
                  const SizedBox(width: AppSpacing.sm),
                  salvar,
                ],
              ),
            ],
          );
        }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // Celular: título curto, para caber ao lado dos ícones.
    final estreito = MediaQuery.sizeOf(context).width < 600;
    final titulo = _isNovo ? 'Novo pedido' : (estreito ? 'Nº $_pedidoId' : 'Pedido nº $_pedidoId');

    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(onPressed: _voltar, icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface), tooltip: 'Voltar'),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      titulo,
                      maxLines: 1,
                      style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.titleLarge)?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
                // Comanda de embalagem: só do pedido salvo e sem alterações pendentes.
                if (!_isNovo && !_loading && _loadError == null && _status != PedidoCodigos.statusCancelado)
                  AppActionIconButton.comanda(
                    tooltip: _alterado ? 'Salve o pedido para emitir a comanda' : 'Comanda de embalagem',
                    onPressed: _alterado || _salvando ? null : () => abrirComandaPedido(context, _pedidoId!),
                  ),
                // PDF do pedido (valores e fórmulas): só do pedido salvo.
                if (!_isNovo && !_loading && _loadError == null)
                  AppActionIconButton.pdf(
                    tooltip: _alterado ? 'Salve o pedido para gerar o PDF' : 'PDF do pedido',
                    onPressed: _alterado || _salvando ? null : _abrirPdf,
                  ),
                // Cupom fiscal (NFC-e): pedido embalado, com a emissão ligada.
                if (!_isNovo && !_loading && _loadError == null && _nfceAtivo && pedidoPodeTerCupom(_status))
                  AppActionIconButton.cupomFiscal(
                    tooltip: _alterado ? 'Salve o pedido para emitir o cupom fiscal' : 'Cupom fiscal',
                    onPressed: _alterado || _salvando ? null : () => abrirCupomFiscalPedido(context, _pedidoId!),
                  ),
                const AjudaBotao('pedido_tela'),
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
                          // Só visualização: os campos não respondem a toques,
                          // mas a tela continua rolando.
                          child: IgnorePointer(
                            ignoring: _somenteLeitura,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_somenteLeitura || _edicaoParcial) ...[
                                  _avisoSomenteLeitura(context),
                                  const SizedBox(height: AppSpacing.md),
                                ],
                                _cardPedido(context),
                                const SizedBox(height: AppSpacing.md),
                                _cardCliente(context),
                                const SizedBox(height: AppSpacing.md),
                                _cardEntrega(context),
                                const SizedBox(height: AppSpacing.md),
                                _travado(_cardKits(context), 'Os kits não podem ser alterados'),
                                const SizedBox(height: AppSpacing.md),
                                _cardTotais(context),
                                const SizedBox(height: AppSpacing.md),
                              ],
                            ),
                          ),
                        ),
            ),
            if (!_loading && _loadError == null) ...[
              const SizedBox(height: AppSpacing.sm),
              _barraSalvar(context),
            ],
          ],
        ),
      ),
    );
  }
}

/// Opções cotadas no app de entrega (moto, carro...); toque em "Usar no frete".
class _CotacaoEntregaSheet extends StatelessWidget {
  const _CotacaoEntregaSheet({required this.app, required this.futuro});

  final AppEntrega app;
  final Future<ResultadoCotacaoEntrega> futuro;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    // Moldura padrão dos formulários do app: cartão com borda, afastado das bordas da tela.
    return Padding(
      padding: EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.md, top: AppSpacing.md, bottom: AppSpacing.md + MediaQuery.paddingOf(context).bottom),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: cs.outline.withValues(alpha: 0.16)),
        ),
        child: Padding(
          padding: AppSpacing.paddingLg,
          child: FutureBuilder<ResultadoCotacaoEntrega>(
            future: futuro,
            builder: (context, snap) {
              final Widget corpo;
              if (snap.connectionState != ConnectionState.done) {
                corpo = const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
                  child: Center(child: CircularProgressIndicator()),
                );
              } else if (snap.hasError) {
                corpo = Text(snap.error.toString(), style: t.bodyMedium?.copyWith(color: cs.error));
              } else {
                final r = snap.data!;
                corpo = Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      [
                        r.agendado ? 'Cotação para a data/hora da entrega.' : 'Cotação para entrega imediata.',
                        'É uma estimativa: ao chamar o entregador o valor é cotado de novo.',
                        if (r.sandbox) 'Ambiente de TESTE (sandbox): valores fictícios.',
                      ].join(' '),
                      style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    for (final c in r.cotacoes)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                            border: Border.all(color: cs.outline.withValues(alpha: 0.3)),
                          ),
                          child: Padding(
                            padding: AppSpacing.paddingMd,
                            child: Row(
                              children: [
                                Icon(
                                  AppEntrega.servicoIcon(c.servico),
                                  color: cs.primary,
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(c.servicoLabel, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                                      Text(
                                        c.erro ??
                                            [
                                              formatPtBrCurrency(c.total ?? 0),
                                              if ((c.distanciaMetros ?? 0) > 0) '${formatPtBrMoney(c.distanciaMetros! / 1000, decimalDigits: 1)} km',
                                              if (!r.agendado && (c.duracaoMinutos ?? 0) > 0) '~${c.duracaoMinutos!.round()} min',
                                            ].join(' • '),
                                        style: t.bodyMedium?.copyWith(color: c.erro == null ? cs.onSurface : cs.error),
                                      ),
                                    ],
                                  ),
                                ),
                                if (c.erro == null && c.total != null)
                                  FilledButton(onPressed: () => Navigator.of(context).pop(c), child: const Text('Usar no frete')),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.request_quote_rounded, color: cs.primary),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(child: Text('Cotação ${app.nome}', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
                      IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close_rounded), tooltip: 'Fechar'),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  corpo,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Janela do botão "Adicionar" do card Kits: escolhe a classificação (filtro),
/// o kit e a quantidade. Devolve `(classificacao:, kitId:, quantidade:)` ou
/// null se cancelar.
class _AdicionarKitDialog extends StatefulWidget {
  const _AdicionarKitDialog({
    required this.classificacoes,
    required this.classificacaoInicial,
    required this.kitsDaClassificacao,
  });

  final List<SearchableOption<int>> classificacoes;
  final int classificacaoInicial;
  final List<SearchableOption<int>> Function(int classificacao) kitsDaClassificacao;

  @override
  State<_AdicionarKitDialog> createState() => _AdicionarKitDialogState();
}

class _AdicionarKitDialogState extends State<_AdicionarKitDialog> {
  late int _classificacao = widget.classificacoes.any((o) => o.value == widget.classificacaoInicial)
      ? widget.classificacaoInicial
      : widget.classificacoes.first.value;
  int? _kitId;
  final _quantidade = TextEditingController(text: '1');

  int get _qtd => int.tryParse(_quantidade.text) ?? 0;

  @override
  void dispose() {
    _quantidade.dispose();
    super.dispose();
  }

  void _mudarQtd(int delta) {
    final nova = (_qtd + delta).clamp(1, 9999);
    setState(() => _quantidade.value = TextEditingValue(
          text: '$nova',
          selection: TextSelection.collapsed(offset: '$nova'.length),
        ));
  }

  void _confirmar() {
    final kit = _kitId;
    if (kit == null || _qtd < 1) return;
    Navigator.of(context).pop((classificacao: _classificacao, kitId: kit, quantidade: _qtd));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final kits = widget.kitsDaClassificacao(_classificacao);
    return AlertDialog(
      title: const Text('Adicionar kit'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.classificacoes.length > 1) ...[
                SearchableSelectField<int>(
                  options: widget.classificacoes,
                  value: _classificacao,
                  onChanged: (v) => setState(() {
                    _classificacao = v;
                    // O kit escolhido pode não ser da nova classificação.
                    if (_kitId != null && !widget.kitsDaClassificacao(v).any((o) => o.value == _kitId)) _kitId = null;
                  }),
                  decoration: const InputDecoration(
                    labelText: 'Classificação',
                    prefixIcon: Icon(Icons.filter_list_rounded),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              SearchableSelectField<int>(
                options: kits,
                value: _kitId,
                onChanged: (v) => setState(() => _kitId = v),
                decoration: const InputDecoration(
                  labelText: 'Kit *',
                  prefixIcon: Icon(Icons.card_giftcard_rounded),
                ),
                hint: 'Selecione o kit',
                emptyText: 'Nenhum kit nesta classificação',
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '${kits.length} ${kits.length == 1 ? 'kit' : 'kits'} para escolher.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: 'Diminuir',
                    onPressed: _qtd > 1 ? () => _mudarQtd(-1) : null,
                    icon: const Icon(Icons.remove_rounded),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: _quantidade,
                      textAlign: TextAlign.center,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
                      decoration: InputDecoration(
                        labelText: 'Quantidade *',
                        errorText: _qtd < 1 ? 'Mínimo 1' : null,
                      ),
                      onTap: () => _quantidade.selection = TextSelection(baseOffset: 0, extentOffset: _quantidade.text.length),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _confirmar(),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  IconButton.filledTonal(
                    tooltip: 'Aumentar',
                    onPressed: _qtd < 9999 ? () => _mudarQtd(1) : null,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        FilledButton.icon(
          onPressed: _kitId == null || _qtd < 1 ? null : _confirmar,
          icon: const Icon(Icons.add_rounded),
          label: const Text('Adicionar'),
        ),
      ],
    );
  }
}
