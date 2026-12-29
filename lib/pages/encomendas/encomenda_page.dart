import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/cotacao_entrega_sheet.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/pages/cadastros/cadastro_definitions.dart' show kitSomenteDelivery;
import 'package:bakepro/pages/cadastros/cliente/cliente_endereco_sheet.dart';
import 'package:bakepro/pages/cadastros/kit/kit_precos_praticados_sheet.dart';
import 'package:bakepro/pages/encomendas/encomenda_cancelar_dialog.dart';
import 'package:bakepro/pages/encomendas/encomenda_item_dialog.dart';
import 'package:bakepro/pages/encomendas/encomenda_local_dialog.dart';
import 'package:bakepro/pages/encomendas/encomenda_orcamento.dart';
import 'package:bakepro/pages/encomendas/encomenda_receber_dialog.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/pedidos/autorizacao_admin.dart';
import 'package:bakepro/pages/pedidos/pedido_comanda.dart';
import 'package:bakepro/pages/pedidos/pedido_comprovantes.dart';
import 'package:bakepro/services/area_entrega_service.dart';
import 'package:bakepro/services/encomenda_imagem_service.dart';
import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/entrega_app_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/relatorios/vendas_report.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

/// Pagamento ainda não recebido, na tela.
class _Pendente {
  _Pendente({this.id, required this.tipo, required num valor, required this.vencimento})
      : valor = TextEditingController(text: formatPtBrMoney(valor));

  int? id;
  final String tipo;
  final TextEditingController valor;
  DateTime vencimento;

  num get quanto => centavos(parsePtBrNumber(valor.text) ?? 0);
}

/// Foto de referência na tela: já gravada ([id]) ou só escolhida.
class _Foto {
  _Foto({this.id, this.caminho, this.bytes, this.nome = '', this.item});

  final int? id;
  final String? caminho;
  Uint8List? bytes;
  final String nome;

  /// Produto da foto (null = encomenda toda).
  final ItemEncomenda? item;
}

/// Encomenda: orçamento, itens, pagamentos e etapas. [pedidoId] null = nova.
class EncomendaPage extends StatefulWidget {
  const EncomendaPage({super.key, this.pedidoId, this.dataInicial});

  final int? pedidoId;

  /// Dia da entrega já escolhido na agenda.
  final DateTime? dataInicial;

  @override
  State<EncomendaPage> createState() => _EncomendaPageState();
}

class _EncomendaPageState extends State<EncomendaPage> {
  bool _loading = true;
  String? _loadError;
  String? _erro;
  bool _salvando = false;

  /// Uma mudança de etapa está sendo gravada.
  bool _agindo = false;

  int? _pedidoId;
  int? _empresaId;

  /// Como está no banco (null = ainda não gravada).
  Encomenda? _salva;
  String _instantaneo = '';

  // Opções
  List<Map<String, dynamic>> _clientes = const [];
  List<TipoEncomenda> _tipos = const [];
  List<OpcaoItem> _produtos = const [];
  List<OpcaoItem> _kits = const [];
  List<OpcaoItem> _itensEstoque = const [];
  List<Map<String, dynamic>> _enderecos = const [];
  AreaEntrega _area = const AreaEntrega([]);

  /// A empresa usa a Lalamove (cadastro Entrega Rápida).
  bool _temLalamove = false;
  List<Map<String, dynamic>> _historico = const [];

  // Cliente e evento
  int? _clienteId;
  int? _tipoId;
  final _evento = TextEditingController();
  final _local = TextEditingController();
  LocalEvento _enderecoEvento = const LocalEvento();
  final _convidados = TextEditingController();
  final _observacao = TextEditingController();
  DateTime? _dataEvento;
  DateTime? _entrega;
  DateTime? _validade;
  String _formaEntrega = PedidoCodigos.entregaRetirada;
  int? _enderecoId;

  /// Entrega no local do evento, e não em um endereço do cliente.
  bool _entregaNoEvento = false;
  ({int ocupadas, DiaAgenda dia})? _dia;

  // Itens
  final List<ItemEncomenda> _itens = [];
  final List<ItemEncomenda> _itensExcluidos = [];
  final List<_Foto> _fotos = [];
  final List<_Foto> _fotosExcluidas = [];

  // Valores e pagamentos
  final _frete = TextEditingController();
  final _desconto = TextEditingController();
  final _sinal = TextEditingController();
  List<_Pendente> _pendentes = [];
  final List<int> _pendentesExcluidos = [];

  /// O usuário mexeu nos pagamentos: não são mais refeitos sozinhos.
  bool _planoManual = false;
  int? _autorizacaoId;

  // Custos (só administradores)
  final Map<int, VendasCusto> _custos = {};
  num? _impostoPct;

  bool get _nova => _pedidoId == null;
  String? get _status => _salva?.status;
  bool get _editavel => EncomendaCodigos.podeEditar(_status);
  bool get _comEntrega => _formaEntrega == PedidoCodigos.entregaPropria;
  TipoEncomenda? get _tipo => _tipos.where((t) => t.id == _tipoId).firstOrNull;
  bool get _admin => context.read<AppSessionController>().isAdminEmpresa;

  // Contas ---------------------------------------------------------------------

  num get _subtotal => _itens.fold<num>(0, (s, i) => s + i.subtotal);
  num get _valorFrete => _comEntrega ? centavos(parsePtBrNumber(_frete.text) ?? 0) : 0;
  num get _valorDesconto => centavos(parsePtBrNumber(_desconto.text) ?? 0);
  num get _total => centavos(_subtotal + _valorFrete - _valorDesconto);
  num get _recebido => _salva?.recebido ?? 0;
  num get _sinalRecebido => _salva?.sinalRecebido ?? 0;
  num get _somaPendentes => centavos(_pendentes.fold<num>(0, (s, p) => s + p.quanto));

  /// Sinal combinado: o recebido mais o que falta receber dele.
  num get _somaSinal => centavos(
      _sinalRecebido + _pendentes.where((p) => p.tipo == EncomendaCodigos.pagSinal).fold<num>(0, (s, p) => s + p.quanto));

  @override
  void initState() {
    super.initState();
    _pedidoId = widget.pedidoId;
    _load();
  }

  @override
  void dispose() {
    for (final c in [_evento, _local, _convidados, _observacao, _frete, _desconto, _sinal]) {
      c.dispose();
    }
    for (final p in _pendentes) {
      p.valor.dispose();
    }
    super.dispose();
  }

  // Carregar -------------------------------------------------------------------

  Future<void> _load({bool silencioso = false}) async {
    if (!silencioso) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final session = context.read<AppSessionController>();
      final id = _pedidoId;
      Encomenda? e;
      var fotos = const <EncomendaImagem>[];
      var historico = const <Map<String, dynamic>>[];
      if (id != null) {
        e = await EncomendaService.carregar(id);
        if (e == null || e.dados.isEmpty) throw Exception('Encomenda $id não encontrada');
        (fotos, historico) = await (
          EncomendaImagemService.listar(id),
          SupabaseConfig.client
              .from('statusencomenda')
              .select('datastatus,status,usuario:usuarioid(nome)')
              .eq('encomendaid', e.dados['encomendaid'] as Object)
              .order('statusencomendaid', ascending: true),
        ).wait;
      }
      final empresaId = e?.empresaId ?? session.empresaId;
      if (empresaId == null) throw Exception('Sem empresa');
      _empresaId = empresaId;
      if (!silencioso) await _carregarOpcoes(empresaId, session.isAdminEmpresa);
      if (!mounted) return;
      setState(() {
        _historico = historico;
        if (e != null) {
          _preencher(e, fotos);
        } else {
          _iniciarNova();
        }
        _loading = false;
        _erro = null;
      });
      if (_clienteId != null) await _carregarEnderecos();
      if (!mounted) return;
      _instantaneo = _fotografar();
      setState(() {});
      _conferirDia();
      _carregarCustos();
      _baixarFotos();
    } catch (err) {
      debugPrint('Encomenda: falha ao carregar: $err');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'Não foi possível carregar a encomenda.';
      });
    }
  }

  Future<void> _carregarOpcoes(int empresaId, bool admin) async {
    final (clientes, tipos, produtos, kits, itens, setup, precos, area, rapidas) = await (
      SupabaseService.select('cliente', select: 'clienteid,nome,dddcel,cel', filters: {'empresaid': empresaId}, orderBy: 'nome', limit: 5000),
      EncomendaService.tipos(empresaId),
      SupabaseService.select('produto', select: 'produtoid,nome,valorvenda,status', filters: {'empresaid': empresaId}, orderBy: 'nome', limit: 1000),
      SupabaseService.select('kit', select: 'kitid,nome,status,canalvenda', filters: {'empresaid': empresaId}, orderBy: 'nome', limit: 1000),
      SupabaseService.select('item', select: 'itemid,nome,custounitario', filters: {'empresaid': empresaId}, orderBy: 'nome', limit: 1000),
      admin
          ? SupabaseService.select('empresasetup', select: 'imposto', filters: {'empresaid': empresaId}, limit: 1)
          : Future.value(const <Map<String, dynamic>>[]),
      carregarPrecosPraticados(empresaId),
      AreaEntrega.carregar(empresaId),
      SupabaseService.select('entregarapida', select: 'nome,status', filters: {'empresaid': empresaId}),
    ).wait;
    _area = area;
    bool ativo(Map<String, dynamic> r) => r['status']?.toString().trim().toUpperCase() != 'I';
    _temLalamove = rapidas.any((r) => ativo(r) && AppEntrega.doNome('${r['nome'] ?? ''}') == AppEntrega.lalamove);
    _clientes = [
      for (final c in clientes)
        if (!ehClienteAplicativo(c['nome'])) c,
    ];
    _tipos = tipos;
    _produtos = [
      for (final p in produtos)
        if (ativo(p)) (id: (p['produtoid'] as num).toInt(), nome: '${p['nome'] ?? ''}'.trim(), valor: parsePtBrNumber(p['valorvenda'])),
    ];
    // Preço do kit: o praticado no site, no PIX.
    _kits = [
      for (final k in kits)
        if (ativo(k) && !kitSomenteDelivery(k))
          (
            id: (k['kitid'] as num).toInt(),
            nome: '${k['nome'] ?? ''}'.trim(),
            valor: precos[(k['kitid'] as num).toInt()]?[kitPrecoChave(null, KitFormaPagamento.pix)]?.valor,
          ),
    ];
    _itensEstoque = [
      for (final i in itens) (id: (i['itemid'] as num).toInt(), nome: '${i['nome'] ?? ''}'.trim(), valor: parsePtBrNumber(i['custounitario'])),
    ];
    _impostoPct = parsePtBrNumber(setup.firstOrNull?['imposto']);
  }

  void _iniciarNova() {
    final dia = widget.dataInicial;
    if (dia != null) _entrega = DateTime(dia.year, dia.month, dia.day, 14);
    final ativos = _tipos.where((t) => t.ativo).toList();
    if (ativos.length == 1) _trocarTipo(ativos.single.id);
  }

  void _preencher(Encomenda e, List<EncomendaImagem> fotos) {
    final d = e.dados;
    String texto(Object? v) => v?.toString().trim() ?? '';
    String dinheiro(num v) => v == 0 ? '' : formatPtBrMoney(v);
    _salva = e;
    _clienteId = (e.row['clienteid'] as num?)?.toInt();
    _tipoId = e.tipoId;
    _evento.text = e.evento;
    _local.text = texto(d['localevento']);
    _enderecoEvento = e.localEvento;
    _convidados.text = texto(d['qtdconvidados']);
    _observacao.text = texto(e.row['observacao']);
    _dataEvento = lerDataHora(d['dataevento']);
    _entrega = e.entrega;
    _validade = lerDataHora(d['datavalidadeorcamento']);
    _formaEntrega = e.row['formaentrega']?.toString() ?? PedidoCodigos.entregaRetirada;
    _enderecoId = (e.row['clienteenderecoid'] as num?)?.toInt();
    _entregaNoEvento = e.entregaNoEvento;
    _frete.text = dinheiro(e.frete);
    _desconto.text = dinheiro(e.desconto);
    _sinal.text = _percentual(parsePtBrNumber(d['percentualsinal']) ?? 0);
    _autorizacaoId = (d['usuarioautorizacaoid'] as num?)?.toInt();

    final produtos = <int, ItemEncomenda>{};
    _itens.clear();
    _itensExcluidos.clear();
    ItemEncomenda ler(ClasseItem classe, Map<String, dynamic> r, String id, String ref) => ItemEncomenda(classe, id: (r[id] as num).toInt())
      ..refId = (r[ref] as num?)?.toInt()
      ..quantidade = parsePtBrNumber(r['quantidade']) ?? 1
      ..preco = parsePtBrNumber(r['precounitario']) ?? 0;
    for (final r in e.produtos) {
      final i = ler(ClasseItem.produto, r, 'pedidoprodutoid', 'produtoid')
        ..nome = texto((r['produto'] as Map?)?['nome'])
        ..personalizacao = texto(r['personalizacao']);
      produtos[i.id!] = i;
      _itens.add(i);
    }
    for (final r in e.kits) {
      _itens.add(ler(ClasseItem.kit, r, 'pedidokitid', 'kitid')
        ..nome = texto((r['kit'] as Map?)?['nome'])
        ..personalizacao = texto(r['personalizacao']));
    }
    for (final r in e.adicionais) {
      _itens.add(ler(ClasseItem.adicional, r, 'pedidoadicionalid', 'itemid')
        ..nome = texto(r['descricao'])
        ..custo = parsePtBrNumber(r['custounitario']) ?? 0
        ..produto = produtos[(r['pedidoprodutoid'] as num?)?.toInt()]);
    }
    // Aproveita as fotos já baixadas.
    final baixadas = {for (final f in _fotos) if (f.caminho != null) f.caminho!: f.bytes};
    _fotosExcluidas.clear();
    _fotos
      ..clear()
      ..addAll([
        for (final f in fotos)
          _Foto(id: f.id, caminho: f.caminho, bytes: baixadas[f.caminho], item: f.produtoLinhaId == null ? null : produtos[f.produtoLinhaId]),
      ]);

    _pendentesExcluidos.clear();
    _trocarPendentes([
      for (final p in e.pagamentos)
        if (p['datapagamento'] == null)
          _Pendente(
            id: (p['pedidopagamentoid'] as num).toInt(),
            tipo: p['tipo'].toString(),
            valor: parsePtBrNumber(p['valor']) ?? 0,
            vencimento: lerDataHora(p['datavencimento']) ?? DateTime.now(),
          ),
    ]);
    // Continua automático se os pagamentos são os que a regra daria.
    String chave(String tipo, num valor, DateTime v) => '$tipo ${formatPtBrMoney(valor)} ${formatarDataBr(v)}';
    final sugeridos = [for (final p in _planoSugerido()) chave(p.tipo, p.valor, p.vencimento)];
    final gravados = [for (final p in _pendentes) chave(p.tipo, p.quanto, p.vencimento)];
    _planoManual = sugeridos.join('|') != gravados.join('|');
  }

  static String _percentual(num p) => formatarPercentual(p).replaceAll('%', '');

  Future<void> _carregarEnderecos() async {
    final id = _clienteId;
    if (id == null) return;
    try {
      final rows = await SupabaseConfig.client
          .from('clienteendereco')
          .select('*, tipoendereco:tipoenderecoid(nome), uf:ufid(sigla)')
          .eq('clienteid', id)
          .order('clienteenderecoid');
      if (mounted && id == _clienteId) setState(() => _enderecos = List<Map<String, dynamic>>.from(rows));
    } catch (e) {
      debugPrint('Encomenda: falha ao carregar endereços: $e');
    }
  }

  Future<void> _baixarFotos() async {
    await Future.wait([
      for (final f in [..._fotos])
        if (f.bytes == null && f.caminho != null)
          EncomendaImagemService.baixar(f.caminho!).then((b) {
            if (mounted) setState(() => f.bytes = b);
          }).catchError((Object e) {
            debugPrint('Encomenda: foto falhou: $e');
          }),
    ]);
  }

  Future<void> _conferirDia() async {
    final entrega = _entrega;
    final empresaId = _empresaId;
    if (entrega == null || empresaId == null || !_editavel) return;
    try {
      final s = await EncomendaService.situacaoDoDia(empresaId, entrega, exceto: _pedidoId);
      if (mounted && entrega == _entrega) setState(() => _dia = s);
    } catch (e) {
      debugPrint('Encomenda: agenda do dia falhou: $e');
    }
  }

  /// Custo de uma unidade dos produtos e kits, pelos cadastros de hoje. Produto
  /// avulso entra com o id negativo, como no Faturamento.
  Future<void> _carregarCustos() async {
    final empresaId = _empresaId;
    if (!mounted || !_admin || empresaId == null) return;
    final faltam = {
      for (final i in _itens)
        if (_chaveCusto(i) case final int c when !_custos.containsKey(c)) c: empresaId,
    };
    if (faltam.isEmpty) return;
    try {
      final lidos = await VendasReport.custoDosKits(faltam);
      if (mounted) setState(() => _custos.addAll({for (final c in faltam.keys) c: lidos[c] ?? VendasCusto()}));
    } catch (e) {
      debugPrint('Encomenda: custos falharam: $e');
    }
  }

  static int? _chaveCusto(ItemEncomenda i) => i.refId == null
      ? null
      : switch (i.classe) {
          ClasseItem.produto => VendasReport.kitDoProdutoAvulso(i.refId!),
          ClasseItem.kit => i.refId,
          ClasseItem.adicional => null,
        };

  String _fotografar() => [
        _clienteId, _tipoId, _evento.text, _local.text, _enderecoEvento.assinatura, _convidados.text, _observacao.text, _dataEvento, _entrega, _validade, //
        _formaEntrega, _entregaNoEvento, _enderecoId, _frete.text, _desconto.text, _sinal.text,
        for (final i in _itens) i.assinatura,
        for (final f in _fotos) f.caminho ?? 'nova ${identityHashCode(f)}',
        for (final p in _pendentes) '${p.id} ${p.tipo} ${p.valor.text} ${p.vencimento}',
      ].join('§');

  bool get _alterada => !_loading && _loadError == null && _editavel && _instantaneo != _fotografar();

  // Regras ---------------------------------------------------------------------

  void _mudou([VoidCallback? f]) => setState(() {
        f?.call();
        _erro = null;
        if (!_planoManual) _refazerPlano();
      });

  void _trocarTipo(int id) {
    _tipoId = id;
    final t = _tipo;
    if (t == null) return;
    _sinal.text = _percentual(t.sinalSugerido);
    final hoje = DateTime.now();
    _validade = DateTime(hoje.year, hoje.month, hoje.day + t.validadeOrcamento);
  }

  DateTime _limiteSaldo() {
    final feita = lerDataHora(_salva?.row['datapedido']) ?? DateTime.now();
    final entrega = _entrega ?? feita;
    final limite = DateTime(entrega.year, entrega.month, entrega.day - (_tipo?.diasQuitacao ?? 0));
    final minimo = DateTime(feita.year, feita.month, feita.day);
    return limite.isBefore(minimo) ? minimo : limite;
  }

  List<PagamentoPrevisto> _planoSugerido() {
    final hoje = DateTime.now();
    final saldo = _limiteSaldo();
    // O sinal nunca vence depois do saldo.
    final sinal = _validade ?? DateTime(hoje.year, hoje.month, hoje.day);
    return EncomendaContas.plano(
      total: _total,
      // Confirmada: o sinal já entrou, a diferença vai para o saldo.
      percentualSinal: _status == EncomendaCodigos.confirmada ? 0 : (parsePtBrNumber(_sinal.text) ?? 0).clamp(0, 100),
      sinalRecebido: _sinalRecebido,
      recebido: _recebido,
      vencimentoSinal: sinal.isAfter(saldo) ? saldo : sinal,
      vencimentoSaldo: saldo,
    );
  }

  void _trocarPendentes(List<_Pendente> novos) {
    final antigos = _pendentes.where((p) => !novos.contains(p)).toList();
    _pendentes = novos;
    // O campo ainda está na tela neste quadro.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final p in antigos) {
        p.valor.dispose();
      }
    });
  }

  /// Refaz os pagamentos a receber pela regra, aproveitando as linhas gravadas.
  void _refazerPlano() {
    final livres = [..._pendentes];
    final novos = <_Pendente>[];
    for (final s in _planoSugerido()) {
      final igual = livres.where((p) => p.tipo == s.tipo).firstOrNull;
      if (igual == null) {
        novos.add(_Pendente(tipo: s.tipo, valor: s.valor, vencimento: s.vencimento));
        continue;
      }
      livres.remove(igual);
      if (igual.quanto != s.valor) igual.valor.text = formatPtBrMoney(s.valor);
      igual.vencimento = s.vencimento;
      novos.add(igual);
    }
    _pendentesExcluidos.addAll([
      for (final p in livres)
        if (p.id != null) p.id!,
    ]);
    _trocarPendentes(novos);
  }

  /// O usuário mexeu num pagamento: o percentual do sinal passa a ser o que ele deu.
  void _planoMudou([VoidCallback? f]) => setState(() {
        f?.call();
        _erro = null;
        _planoManual = true;
        if (_total > 0 && _status != EncomendaCodigos.confirmada) _sinal.text = _percentual(_somaSinal / _total * 100);
      });

  /// Avisos que não impedem de salvar.
  List<String> get _avisos {
    final entrega = _entrega;
    if (entrega == null || !_editavel) return const [];
    final dias = EncomendaContas.diasAte(entrega, DateTime.now());
    final t = _tipo;
    final dia = _dia;
    return [
      if (dias < 0)
        'A data de entrega já passou.'
      else if (t != null && _status != EncomendaCodigos.confirmada && dias < t.antecedencia)
        '${dias == 0 ? 'Entrega hoje' : 'Entrega em $dias ${dias == 1 ? 'dia' : 'dias'}'}: a antecedência mínima de "${t.nome}" é de ${t.antecedencia} dias.',
      if (dia != null && dia.dia.bloqueado)
        'Dia bloqueado na agenda${(dia.dia.motivo ?? '').trim().isEmpty ? '' : ' (${dia.dia.motivo!.trim()})'}.'
      else if (dia != null && dia.ocupadas >= dia.dia.limite)
        'Dia cheio: já ${dia.ocupadas == 1 ? 'tem 1 encomenda' : 'tem ${dia.ocupadas} encomendas'} e o limite é ${dia.dia.limite}.',
    ];
  }

  // Ações do formulário --------------------------------------------------------

  void _setCliente(int? id) {
    if (id == _clienteId) return;
    setState(() {
      _clienteId = id;
      _enderecoId = null;
      _enderecos = const [];
      _erro = null;
    });
    _carregarEnderecos().then((_) {
      if (mounted && _comEntrega && !_entregaNoEvento) setState(_unicoEndereco);
    });
  }

  void _unicoEndereco() {
    final ativos = _enderecosAtivos;
    if (_enderecoId == null && ativos.length == 1) _enderecoId = (ativos.first['clienteenderecoid'] as num).toInt();
  }

  List<Map<String, dynamic>> get _enderecosAtivos =>
      _enderecos.where((e) => e['status']?.toString().toUpperCase() != 'I' || (e['clienteenderecoid'] as num?)?.toInt() == _enderecoId).toList();

  Future<int?> _novoCliente(String nome) async {
    final res = await context.push<Object?>('/cadastros/cliente/novo', extra: {'nome': nome});
    final empresaId = _empresaId;
    if (empresaId == null) return null;
    final rows = await SupabaseService.select('cliente',
        select: 'clienteid,nome,dddcel,cel', filters: {'empresaid': empresaId}, orderBy: 'nome', limit: 5000);
    if (!mounted) return null;
    setState(() => _clientes = [
          for (final c in rows)
            if (!ehClienteAplicativo(c['nome'])) c,
        ]);
    return res is int && _clientes.any((c) => (c['clienteid'] as num?)?.toInt() == res) ? res : null;
  }

  Future<int?> _novoEndereco() async {
    final clienteId = _clienteId;
    final empresaId = _empresaId;
    if (clienteId == null || empresaId == null) return null;
    final antes = {for (final e in _enderecos) (e['clienteenderecoid'] as num).toInt()};
    final nome = '${_clientes.where((c) => (c['clienteid'] as num?)?.toInt() == clienteId).firstOrNull?['nome'] ?? ''}';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ClienteEnderecoSheet(clienteId: clienteId, empresaId: empresaId, clienteNome: nome, sobreOutraTela: true),
    );
    if (ok != true || !mounted) return null;
    await _carregarEnderecos();
    final novo = [
      for (final e in _enderecos)
        if (!antes.contains((e['clienteenderecoid'] as num).toInt())) (e['clienteenderecoid'] as num).toInt(),
    ].lastOrNull;
    if (novo != null && mounted) setState(() => _enderecoId = novo);
    return novo;
  }

  Future<void> _escolherEntrega() async {
    final d = await escolherDataHora(context, inicial: _entrega, assunto: _comEntrega ? 'da entrega' : 'da retirada');
    if (d == null || !mounted) return;
    _mudou(() {
      _entrega = d;
      _dia = null;
    });
    _conferirDia();
  }

  Future<void> _escolherEvento() async {
    final d = await escolherDataHora(context, inicial: _dataEvento ?? _entrega, assunto: 'do evento');
    if (d != null && mounted) setState(() => _dataEvento = d);
  }

  Future<void> _editarEnderecoEvento() async {
    final l = await mostrarLocalEvento(context, local: _enderecoEvento, area: _area);
    if (l != null && mounted) setState(() => _enderecoEvento = l);
  }

  /// Estimativa da Lalamove até o evento ou até o endereço do cliente.
  Future<void> _cotarLalamove({required bool evento}) async {
    final empresaId = _empresaId;
    final enderecoId = _enderecoId;
    final local = _enderecoEvento;
    if (empresaId == null || (evento ? !local.temPonto : enderecoId == null)) return;
    // A Lalamove só agenda até 30 dias à frente; além disso, vale a estimativa para agora.
    final entrega = _entrega;
    final agendar = entrega != null && entrega.isBefore(DateTime.now().add(const Duration(days: 29)));
    final escolha = await showModalBottomSheet<CotacaoEntrega>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CotacaoEntregaSheet(
        app: AppEntrega.lalamove,
        destino: evento ? 'local do evento (${local.resumo})' : 'endereço do cliente',
        podeUsar: _comEntrega && _editavel,
        futuro: EntregaAppService.cotar(
          AppEntrega.lalamove,
          empresaId: empresaId,
          clienteEnderecoId: evento ? null : enderecoId,
          ponto: evento ? (latitude: local.latitude!, longitude: local.longitude!, endereco: local.resumo.replaceAll(' • ', ', ')) : null,
          entregaEm: agendar ? entrega : null,
        ),
      ),
    );
    final total = escolha?.total;
    if (total != null && mounted) _mudou(() => _frete.text = formatPtBrMoney(total));
  }

  Widget _botaoCotar({required bool evento}) => Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: () => _cotarLalamove(evento: evento),
          icon: const Icon(Icons.request_quote_rounded),
          label: Text(evento ? 'Cotar Lalamove até o evento' : 'Cotar Lalamove até o cliente'),
        ),
      );

  Future<DateTime?> _escolherDia(DateTime? inicial, String titulo) {
    final hoje = DateTime.now();
    return showDatePicker(
      context: context,
      initialDate: inicial ?? hoje,
      firstDate: DateTime(hoje.year - 1),
      lastDate: DateTime(hoje.year + 3, 12, 31),
      helpText: titulo,
    );
  }

  Future<void> _editarItem(ItemEncomenda item, {required bool novo}) async {
    final r = await mostrarItemEncomenda(
      context,
      item: item,
      novo: novo,
      opcoes: _opcoesDe(item),
      produtosDaEncomenda: [
        for (final i in _itens)
          if (i.classe == ClasseItem.produto) i,
      ],
      jaUsados: item.classe != ClasseItem.kit
          ? const {}
          : {
              for (final i in _itens)
                if (i.classe == ClasseItem.kit && i != item && i.refId != null) i.refId!,
            },
    );
    if (r == null || !mounted) return;
    _mudou(() {
      if (novo) _itens.add(r);
    });
    _carregarCustos();
  }

  /// As opções da classe do item; o já escolhido aparece mesmo se inativo hoje.
  List<OpcaoItem> _opcoesDe(ItemEncomenda item) {
    final lista = switch (item.classe) {
      ClasseItem.produto => _produtos,
      ClasseItem.kit => _kits,
      ClasseItem.adicional => _itensEstoque,
    };
    final id = item.refId;
    return id == null || lista.any((o) => o.id == id) ? lista : [(id: id, nome: item.nome, valor: item.preco), ...lista];
  }

  void _removerItem(ItemEncomenda item) => _mudou(() {
        _itens.remove(item);
        if (item.id != null) _itensExcluidos.add(item);
        for (final i in _itens) {
          if (i.produto == item) i.produto = null;
        }
        for (final f in _fotos.where((f) => f.item == item).toList()) {
          _tirarFoto(f);
        }
      });

  void _tirarFoto(_Foto f) {
    _fotos.remove(f);
    if (f.id != null) _fotosExcluidas.add(f);
  }

  Future<void> _adicionarFotos(ItemEncomenda? item) async {
    try {
      final arquivos = await EncomendaImagemService.escolher();
      if (!mounted || arquivos.isEmpty) return;
      setState(() => _fotos.addAll([for (final a in arquivos) _Foto(bytes: a.bytes, nome: a.name, item: item)]));
    } on FotoInvalida catch (e) {
      _avisar(e.mensagem);
    }
  }

  Future<void> _verFoto(_Foto f) async {
    final bytes = f.bytes;
    if (bytes == null) return;
    final tirar = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain))),
              Padding(
                padding: AppSpacing.paddingMd,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (_editavel) TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Tirar foto')),
                    const SizedBox(width: AppSpacing.sm),
                    FilledButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Fechar')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (tirar == true && mounted) setState(() => _tirarFoto(f));
  }

  // Salvar ---------------------------------------------------------------------

  void _falhar(String m) {
    if (mounted) setState(() => _erro = m);
  }

  void _avisar(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  String? _validar() {
    if (_clienteId == null) return 'Escolha o cliente.';
    if (_tipoId == null) return 'Escolha o tipo da encomenda.';
    if (_entrega == null) return 'Informe a data e a hora da ${_comEntrega ? 'entrega' : 'retirada'}.';
    if (_comEntrega && _entregaNoEvento && _enderecoEvento.semEndereco) return 'Preencha o endereço do evento ou entregue no endereço do cliente.';
    if (_comEntrega && !_entregaNoEvento && _enderecoId == null) return 'Escolha o endereço da entrega.';
    if (_convidados.text.trim().isNotEmpty && (int.tryParse(_convidados.text.trim()) ?? 0) <= 0) {
      return 'O número de convidados deve ser maior que zero.';
    }
    if (_itens.isEmpty) return 'Adicione pelo menos um item.';
    for (final (texto, nome) in [(_frete.text, 'Frete'), (_desconto.text, 'Desconto')]) {
      if (texto.trim().isNotEmpty && (parsePtBrNumber(texto) ?? -1) < 0) return '$nome inválido.';
    }
    if (_total <= 0) return 'O total da encomenda deve ser maior que zero.';
    final pct = _sinal.text.trim().isEmpty ? 0 : parsePtBrNumber(_sinal.text);
    if (pct == null || pct < 0 || pct > 100) return 'O sinal deve ficar entre 0 e 100%.';
    if (_pendentes.any((p) => p.quanto <= 0)) return 'Todo pagamento precisa de um valor maior que zero.';
    if (_recebido > _total) {
      return 'O cliente já pagou ${formatPtBrCurrency(_recebido)}, mais que o novo total (${formatPtBrCurrency(_total)}). Ajuste os itens ou o desconto.';
    }
    final soma = centavos(_recebido + _somaPendentes);
    if (soma != _total) {
      return 'Os pagamentos somam ${formatPtBrCurrency(soma)} e o total é ${formatPtBrCurrency(_total)}. Ajuste os valores ou use "Refazer".';
    }
    return null;
  }

  /// Sinal abaixo do mínimo do tipo só com um administrador. Falso = parar.
  Future<bool> _conferirSinal() async {
    final t = _tipo;
    if (t == null || _status == EncomendaCodigos.confirmada) return true;
    final minimo = EncomendaContas.sinal(_total, t.sinalMinimo);
    // Um centavo de folga: o percentual pode não dar valor exato.
    if (_somaSinal >= minimo - 0.01) {
      _autorizacaoId = null;
      return true;
    }
    final pct = _somaSinal / _total * 100;
    final antes = parsePtBrNumber(_salva?.dados['percentualsinal']);
    if (_autorizacaoId != null && _salva?.tipoId == t.id && antes != null && pct >= antes - 0.01) return true;

    final session = context.read<AppSessionController>();
    final texto = 'O sinal ficou em ${formatPtBrCurrency(_somaSinal)} (${formatarPercentual(pct)}) e o mínimo de "${t.nome}" é '
        '${formatarPercentual(t.sinalMinimo)} (${formatPtBrCurrency(minimo)}).';
    if (session.isAdminEmpresa) {
      if (!await confirmarEncomenda(context, titulo: 'Sinal abaixo do mínimo', texto: '$texto Fica registrado que você autorizou.', confirmar: 'Autorizar')) {
        return false;
      }
      _autorizacaoId = session.profile?.usuarioId;
      return true;
    }
    final sugerido = await emailDoUnicoAdministrador(_empresaId);
    if (!mounted) return false;
    int? autorizou;
    final nome = await mostrarAutorizacaoAdmin(
      context,
      titulo: 'Sinal abaixo do mínimo',
      texto: '$texto Um administrador da empresa precisa autorizar.',
      confirmar: 'Autorizar',
      empresaId: _empresaId,
      emailSugerido: sugerido,
      autorizar: (email, senha) async {
        final nome = await conferirAdministrador(email: email, senha: senha, empresaId: _empresaId);
        final rows = await SupabaseService.select('usuario', select: 'usuarioid,email', filters: {'empresaid': _empresaId});
        final procurado = email.trim().toLowerCase();
        autorizou = (rows.where((r) => '${r['email'] ?? ''}'.trim().toLowerCase() == procurado).firstOrNull?['usuarioid'] as num?)?.toInt();
        if (autorizou == null) throw const AutorizacaoAdminException('Use o e-mail de um administrador desta empresa.');
        return nome;
      },
    );
    if (nome == null || autorizou == null) return false;
    _autorizacaoId = autorizou;
    return true;
  }

  Future<void> _salvar() async {
    if (_salvando) return;
    FocusScope.of(context).unfocus();
    final problema = _validar();
    if (problema != null) return _falhar(problema);
    final empresaId = _empresaId;
    final usuarioId = context.read<AppSessionController>().profile?.usuarioId;
    if (empresaId == null || usuarioId == null) return _falhar('Não foi possível identificar a empresa ou o usuário logado.');
    if (!await _conferirSinal() || !mounted) return;
    setState(() {
      _salvando = true;
      _erro = null;
    });
    try {
      await _gravar(empresaId, usuarioId);
      pedidosAlterados.value++;
      if (!mounted) return;
      _avisar('Encomenda nº $_pedidoId salva.');
      await _load(silencioso: true);
    } on EncomendaMudou {
      _avisar(EncomendaMudou.mensagem);
      await _load(silencioso: true);
    } catch (e) {
      debugPrint('Encomenda: salvar falhou: $e');
      // O que já entrou ficou com id: repetir continua de onde parou.
      _falhar('Não foi possível salvar tudo. Confira a internet e toque em Salvar de novo.');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Future<void> _gravar(int empresaId, int usuarioId) async {
    String? texto(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final pedido = <String, dynamic>{
      'clienteid': _clienteId,
      'formaentrega': _formaEntrega,
      'clienteenderecoid': _comEntrega && !_entregaNoEvento ? _enderecoId : null, // vazio com entrega própria = local do evento
      'valorfrete': _comEntrega ? _valorFrete : null,
      'dataentrega': gravarDataHora(_entrega!),
      'observacao': texto(_observacao),
    };
    if (_pedidoId == null) {
      final r = await SupabaseService.insert('pedido', {
        ...pedido,
        'empresaid': empresaId,
        'tipopedido': PedidoCodigos.tipoEncomenda,
        'status': EncomendaCodigos.orcamento,
        'datapedido': gravarDataHora(DateTime.now()),
        'usuarioid': usuarioId,
      });
      _pedidoId = (r.first['pedidoid'] as num).toInt();
    } else {
      // Só se a etapa for a que está na tela.
      final r = await SupabaseConfig.client
          .from('pedido')
          .update(pedido)
          .eq('pedidoid', _pedidoId!)
          .eq('status', _status ?? EncomendaCodigos.orcamento)
          .select('pedidoid');
      if (r.isEmpty) throw const EncomendaMudou();
    }
    final id = _pedidoId!;

    final tipo = _tipo;
    // As regras do tipo são copiadas uma vez; trocou o tipo, copia de novo.
    final copiarRegras = _salva == null || _salva!.tipoId != _tipoId;
    await SupabaseConfig.client.from('encomenda').upsert({
      'empresaid': empresaId,
      'pedidoid': id,
      'tipoencomendaid': _tipoId,
      'nomeevento': texto(_evento),
      'dataevento': _dataEvento == null ? null : gravarDataHora(_dataEvento!),
      'localevento': texto(_local),
      ..._enderecoEvento.colunas,
      'qtdconvidados': int.tryParse(_convidados.text.trim()),
      'datavalidadeorcamento': _validade == null ? null : EncomendaService.chaveDia(_validade!),
      'valordesconto': _valorDesconto,
      'percentualsinal': centavos(parsePtBrNumber(_sinal.text) ?? 0),
      'usuarioautorizacaoid': _autorizacaoId,
      'datalimitesaldo': EncomendaService.chaveDia(_limiteSaldo()),
      'diascancelamento': copiarRegras ? tipo?.diasCancelamento ?? 0 : _salva!.diasCancelamento,
      'percentualretencao': copiarRegras ? tipo?.retencao ?? 0 : _salva!.retencao,
    }, onConflict: 'pedidoid');

    // Produtos antes: adicionais e fotos apontam para eles.
    final emOrdem = [..._itens]..sort((a, b) => a.classe.index.compareTo(b.classe.index));
    for (final i in emOrdem) {
      final (tabela, chave) = _tabelaDe(i.classe);
      final linha = <String, dynamic>{
        'empresaid': empresaId,
        'pedidoid': id,
        'quantidade': i.quantidade,
        'precounitario': i.preco,
        ...switch (i.classe) {
          ClasseItem.produto => {'produtoid': i.refId, 'personalizacao': i.personalizacao.isEmpty ? null : i.personalizacao},
          ClasseItem.kit => {'kitid': i.refId, 'personalizacao': i.personalizacao.isEmpty ? null : i.personalizacao},
          ClasseItem.adicional => {
              'itemid': i.refId,
              'descricao': i.nome,
              'custounitario': i.custo,
              'pedidoprodutoid': i.produto?.id,
            },
        },
      };
      if (i.id == null) {
        i.id = ((await SupabaseService.insert(tabela, linha)).first[chave] as num).toInt();
      } else {
        await SupabaseService.update(tabela, linha, filters: {chave: i.id});
      }
    }
    for (final f in [..._fotosExcluidas]) {
      await EncomendaImagemService.excluir(f.id!, f.caminho!);
      _fotosExcluidas.remove(f);
    }
    for (final i in [..._itensExcluidos]) {
      final (tabela, chave) = _tabelaDe(i.classe);
      await SupabaseService.delete(tabela, filters: {chave: i.id});
      _itensExcluidos.remove(i);
    }
    for (final f in _fotos.where((f) => f.id == null).toList()) {
      final nova = await EncomendaImagemService.enviar(
        pedidoId: id,
        empresaId: empresaId,
        bytes: f.bytes!,
        nome: f.nome,
        produtoLinhaId: f.item?.id,
      );
      _fotos[_fotos.indexOf(f)] = _Foto(id: nova.id, caminho: nova.caminho, bytes: f.bytes, nome: f.nome, item: f.item);
    }

    // Só mexe no que ainda não foi recebido (pode ter sido em outra tela).
    for (final pagamentoId in [..._pendentesExcluidos]) {
      await SupabaseConfig.client.from('pedidopagamento').delete().eq('pedidopagamentoid', pagamentoId).isFilter('datapagamento', null);
      _pendentesExcluidos.remove(pagamentoId);
    }
    for (final p in _pendentes) {
      final linha = {
        'empresaid': empresaId,
        'pedidoid': id,
        'tipo': p.tipo,
        'valor': p.quanto,
        'datavencimento': EncomendaService.chaveDia(p.vencimento),
      };
      if (p.id == null) {
        p.id = ((await SupabaseService.insert('pedidopagamento', linha)).first['pedidopagamentoid'] as num).toInt();
      } else {
        final r = await SupabaseConfig.client
            .from('pedidopagamento')
            .update(linha)
            .eq('pedidopagamentoid', p.id!)
            .isFilter('datapagamento', null)
            .select('pedidopagamentoid');
        if (r.isEmpty) throw const EncomendaMudou();
      }
    }
    // O sinal diminuiu e já está todo pago: confirma.
    if (_status == EncomendaCodigos.aguardandoSinal && !_pendentes.any((p) => p.tipo == EncomendaCodigos.pagSinal)) {
      await EncomendaService.mudarStatus(id, EncomendaCodigos.aguardandoSinal, {'status': EncomendaCodigos.confirmada});
    }
  }

  static (String, String) _tabelaDe(ClasseItem c) => switch (c) {
        ClasseItem.produto => ('pedidoproduto', 'pedidoprodutoid'),
        ClasseItem.kit => ('pedidokit', 'pedidokitid'),
        ClasseItem.adicional => ('pedidoadicional', 'pedidoadicionalid'),
      };

  // Etapas ---------------------------------------------------------------------

  Future<void> _agir(Future<String?> Function(Encomenda e) acao) async {
    final e = _salva;
    if (e == null || _agindo || _salvando) return;
    setState(() => _agindo = true);
    try {
      final aviso = await acao(e);
      if (aviso == null || !mounted) return;
      _avisar(aviso);
      await _load(silencioso: true);
    } on EncomendaMudou {
      _avisar(EncomendaMudou.mensagem);
      await _load(silencioso: true);
    } catch (err) {
      debugPrint('Encomenda: ação falhou: $err');
      _avisar('Não foi possível concluir. Confira a encomenda e tente de novo.');
      if (mounted) await _load(silencioso: true);
    } finally {
      if (mounted) setState(() => _agindo = false);
    }
  }

  Future<void> _aceitar() => _agir((e) async {
        await _conferirDia();
        if (!mounted) return null;
        final avisos = [if (e.orcamentoVencido(DateTime.now())) 'A validade do orçamento já passou.', ..._avisos];
        final sinal = e.pagamentos.where((p) => p['tipo'] == EncomendaCodigos.pagSinal && p['datapagamento'] == null);
        final ok = await confirmarEncomenda(
          context,
          titulo: 'O cliente aceitou?',
          texto: [
            ...avisos,
            sinal.isEmpty ? 'Sem sinal a receber: a encomenda já fica confirmada.' : 'A encomenda passa a aguardar o sinal e ocupa uma vaga na agenda.',
          ].join('\n\n'),
          confirmar: 'Cliente aceitou',
        );
        if (!ok) return null;
        final novo = await EncomendaService.aceitar(e);
        return 'Encomenda nº ${e.id}: ${EncomendaCodigos.statusLabel(novo)}.';
      });

  Future<void> _receber(Map<String, dynamic> pagamento) => _agir((e) => mostrarReceberPagamento(context, e, pagamento));

  Future<void> _desfazerRecebimento(Map<String, dynamic> pagamento) => _agir((e) async {
        final sinal = pagamento['tipo'] == EncomendaCodigos.pagSinal;
        final ok = await confirmarEncomenda(
          context,
          titulo: 'Desfazer recebimento?',
          texto: 'O pagamento de ${formatPtBrCurrency(parsePtBrNumber(pagamento['valor']) ?? 0)} volta a ficar a receber.'
              '${sinal && e.status == EncomendaCodigos.confirmada ? ' A encomenda volta a aguardar o sinal.' : ''}',
          confirmar: 'Desfazer',
        );
        if (!ok) return null;
        await EncomendaService.desfazerRecebimento(e, pagamento);
        return 'Recebimento desfeito.';
      });

  Future<void> _mudarEtapa(String novo, {required String titulo, String? texto, bool voltando = false}) => _agir((e) async {
        final ok = await confirmarEncomenda(
          context,
          titulo: titulo,
          texto: [if (texto != null) texto, 'A encomenda nº ${e.id} passa para "${EncomendaCodigos.statusLabel(novo)}".'].join('\n\n'),
        );
        if (!ok) return null;
        await EncomendaService.mudarStatus(e.id, e.status!, {
          'status': novo,
          if (novo == EncomendaCodigos.despachada) 'dataenvio': gravarDataHora(DateTime.now()),
          if (voltando && e.status == EncomendaCodigos.despachada) 'dataenvio': null,
        });
        if (voltando && novo == EncomendaCodigos.orcamento) {
          await SupabaseService.update('encomenda', {'dataaceite': null}, filters: {'pedidoid': e.id});
        }
        return 'Encomenda nº ${e.id}: ${EncomendaCodigos.statusLabel(novo)}.';
      });

  Future<void> _cancelar() => _agir((e) async {
        final r = await mostrarCancelarEncomenda(context, e, podeAlterarValor: _admin);
        if (r == null) return null;
        await EncomendaService.mudarStatus(e.id, e.status!, {
          'status': EncomendaCodigos.cancelada,
          'statuscancelamento': e.status,
          'datacancelamento': gravarDataHora(DateTime.now()),
          'motivocancelamento': r.motivo,
          'valorreembolso': r.devolucao,
          'datareembolso': r.dataDevolucao == null ? null : gravarDataHora(r.dataDevolucao!),
        });
        return 'Encomenda nº ${e.id} cancelada.${e.recebido > 0 && r.devolucao == null ? ' Devolução pendente.' : ''}';
      });

  Future<void> _registrarDevolucao() => _agir((e) async {
        final r = await mostrarCancelarEncomenda(context, e, podeAlterarValor: _admin, soDevolucao: true);
        if (r == null) return null;
        await EncomendaService.mudarStatus(e.id, EncomendaCodigos.cancelada, {
          'valorreembolso': r.devolucao,
          'datareembolso': gravarDataHora(r.dataDevolucao!),
        });
        return 'Devolução registrada.';
      });

  Future<void> _reativar() => _agir((e) async {
        final antes = e.row['statuscancelamento']?.toString();
        if (antes == null) return null;
        final ok = await confirmarEncomenda(
          context,
          titulo: 'Reativar encomenda?',
          texto: 'Ela volta para "${EncomendaCodigos.statusLabel(antes)}".',
          confirmar: 'Reativar',
        );
        if (!ok) return null;
        await EncomendaService.mudarStatus(e.id, EncomendaCodigos.cancelada,
            {'status': antes, 'statuscancelamento': null, 'datacancelamento': null, 'motivocancelamento': null});
        return 'Encomenda nº ${e.id} reativada.';
      });

  Future<void> _excluir() async {
    final e = _salva;
    if (e == null) return;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir orçamento?',
        recordIdentifier: 'Encomenda nº ${e.id}${e.cliente.isEmpty ? '' : ' • ${e.cliente}'}',
        message: 'Os itens, os pagamentos previstos e as fotos também serão excluídos.\n\nEsta ação não poderá ser desfeita.',
        confirmColor: Theme.of(context).colorScheme.error,
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _agindo = true);
    try {
      await EncomendaService.excluir(e.id);
      if (mounted) _fechar();
    } catch (err) {
      debugPrint('Encomenda: excluir falhou: $err');
      _avisar('Não foi possível excluir a encomenda.');
      if (mounted) setState(() => _agindo = false);
    }
  }

  void _fechar() => context.canPop() ? context.pop() : context.go('/encomendas');

  Future<void> _voltar() async {
    if (_alterada &&
        !await confirmarEncomenda(context,
            titulo: 'Descartar alterações?', texto: 'A encomenda foi alterada e ainda não foi salva.', confirmar: 'Descartar')) {
      return;
    }
    if (mounted) _fechar();
  }

  // Tela -----------------------------------------------------------------------

  Widget _linha(List<Widget> campos, {List<int>? flex}) {
    if (telaEstreita(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, c) in campos.indexed) ...[if (i > 0) const SizedBox(height: AppSpacing.md), c],
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, c) in campos.indexed) ...[
          if (i > 0) const SizedBox(width: AppSpacing.md),
          Expanded(flex: flex?[i] ?? 1, child: c),
        ],
      ],
    );
  }

  Widget _card({required IconData icon, required String titulo, Widget? acao, required List<Widget> children}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: AppSpacing.paddingMd,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.outline.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: cs.primary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: Text(titulo, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              if (acao != null) acao,
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          ...children,
        ],
      ),
    );
  }

  static final _soValores = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
  static const _espaco = SizedBox(height: AppSpacing.md);

  Widget _cardCliente() {
    String rotulo(Map<String, dynamic> c) {
      final cel = '${c['cel'] ?? ''}'.trim();
      return '${'${c['nome'] ?? ''}'.trim()}${cel.isEmpty ? '' : ' • (${c['dddcel'] ?? ''}) $cel'}';
    }

    String rotuloEndereco(Map<String, dynamic> e) => [
          (e['tipoendereco'] as Map?)?['nome'],
          [e['logradouro'], e['numero']].where((v) => '${v ?? ''}'.trim().isNotEmpty).join(', '),
          e['bairro'],
        ].map((v) => '${v ?? ''}'.trim()).where((s) => s.isNotEmpty).join(' • ');

    return _card(
      icon: Icons.celebration_rounded,
      titulo: 'Cliente e evento',
      children: [
        _linha([
          SearchableSelectField<int>(
            options: [for (final c in _clientes) SearchableOption(value: (c['clienteid'] as num).toInt(), label: rotulo(c))],
            value: _clienteId,
            onChanged: _setCliente,
            decoration: const InputDecoration(labelText: 'Cliente *'),
            createLabel: 'Cadastrar cliente',
            onCreate: _novoCliente,
          ),
          SearchableSelectField<int>(
            options: [
              for (final t in _tipos)
                if (t.ativo || t.id == _tipoId) SearchableOption(value: t.id, label: t.nome),
            ],
            value: _tipoId,
            onChanged: (v) => _mudou(() => _trocarTipo(v)),
            decoration: const InputDecoration(labelText: 'Tipo de encomenda *'),
            emptyText: 'Cadastre em Cadastros > Tipo de Encomenda',
          ),
        ], flex: const [3, 2]),
        _espaco,
        _linha([
          TextField(
            controller: _evento,
            maxLength: 60,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Identificação do Evento', hintText: 'Ex.: Casamento da Ana e do Pedro', counterText: ''),
          ),
          CampoDataEncomenda(
            rotulo: 'Data do evento',
            texto: _dataEvento == null ? '' : formatarDataHoraBr(_dataEvento),
            onTap: _escolherEvento,
            onLimpar: () => setState(() => _dataEvento = null),
          ),
        ], flex: const [3, 2]),
        _espaco,
        _linha([
          TextField(
            controller: _local,
            maxLength: 150,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Local do evento', counterText: ''),
          ),
          TextField(
            controller: _convidados,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Convidados'),
          ),
        ], flex: const [3, 2]),
        _espaco,
        InkWell(
          onTap: _editavel ? _editarEnderecoEvento : null,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: InputDecorator(
            isEmpty: _enderecoEvento.vazio,
            decoration: InputDecoration(
              labelText: 'Endereço do evento',
              helperText: _enderecoEvento.semEndereco
                  ? 'Busca pelo CEP e mostra a distância da confeitaria'
                  : !_enderecoEvento.temPonto
                      ? 'Sem localização no mapa: toque para tentar de novo'
                      : distanciaDoEvento(_enderecoEvento, _area) ?? 'Defina o local da confeitaria em Configurações para ver a distância',
              helperMaxLines: 2,
              suffixIcon: const Icon(Icons.edit_location_alt_rounded),
            ),
            child: _enderecoEvento.vazio
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!_enderecoEvento.semEndereco) Text(_enderecoEvento.resumo),
                      if (_enderecoEvento.observacao.isNotEmpty)
                        Text(_enderecoEvento.observacao, style: Theme.of(context).textTheme.bodySmall?.copyWith(fontStyle: FontStyle.italic)),
                    ],
                  ),
          ),
        ),
        if (_temLalamove && _editavel && _enderecoEvento.temPonto) ...[
          const SizedBox(height: AppSpacing.sm),
          _botaoCotar(evento: true),
        ],
        _espaco,
        _linha([
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              for (final f in const [PedidoCodigos.entregaRetirada, PedidoCodigos.entregaPropria])
                ButtonSegment(value: f, label: Text(PedidoCodigos.entregaLabel(f), maxLines: 1), icon: Icon(PedidoCodigos.entregaIcon(f))),
            ],
            selected: {_formaEntrega},
            onSelectionChanged: (s) => _mudou(() {
              _formaEntrega = s.first;
              if (!_comEntrega) return;
              // Já tem o endereço da festa e nenhum do cliente: sugere a festa.
              if (_enderecoId == null && !_enderecoEvento.semEndereco) _entregaNoEvento = true;
              if (!_entregaNoEvento) _unicoEndereco();
            }),
          ),
          CampoDataEncomenda(
            rotulo: _comEntrega ? 'Entrega *' : 'Retirada *',
            texto: _entrega == null ? '' : '${dataComSemana(_entrega!)} ${formatarDataHoraBr(_entrega).substring(11)}',
            onTap: _escolherEntrega,
          ),
        ]),
        if (_comEntrega) ...[
          _espaco,
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: true, label: Text('No evento', maxLines: 1), icon: Icon(Icons.celebration_rounded)),
              ButtonSegment(value: false, label: Text('No cliente', maxLines: 1), icon: Icon(Icons.home_rounded)),
            ],
            selected: {_entregaNoEvento},
            onSelectionChanged: (s) => _mudou(() {
              _entregaNoEvento = s.first;
              if (!_entregaNoEvento) _unicoEndereco();
            }),
          ),
          _espaco,
          _linha([
            if (_entregaNoEvento)
              InkWell(
                onTap: _editavel ? _editarEnderecoEvento : null,
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: InputDecorator(
                  isEmpty: _enderecoEvento.semEndereco,
                  decoration: const InputDecoration(
                    labelText: 'Endereço de entrega (do evento) *',
                    suffixIcon: Icon(Icons.edit_location_alt_rounded),
                  ),
                  child: _enderecoEvento.semEndereco
                      ? null
                      : Text([_local.text.trim(), _enderecoEvento.resumo].where((s) => s.isNotEmpty).join(' • ')),
                ),
              )
            else
              SearchableSelectField<int>(
              options: [
                for (final e in _enderecosAtivos) SearchableOption(value: (e['clienteenderecoid'] as num).toInt(), label: rotuloEndereco(e)),
              ],
              value: _enderecoId,
              onChanged: _clienteId == null ? null : (v) => setState(() => _enderecoId = v),
              hint: _clienteId == null ? 'Escolha o cliente primeiro' : 'Selecione...',
              decoration: const InputDecoration(labelText: 'Endereço de entrega (do cliente) *'),
              createLabel: 'Cadastrar endereço',
              onCreate: (_) => _novoEndereco(),
            ),
            TextField(
              controller: _frete,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _soValores,
              onChanged: (_) => _mudou(),
              decoration: const InputDecoration(labelText: 'Frete cobrado', prefixText: 'R\$ '),
            ),
          ], flex: const [3, 1]),
          if (_temLalamove && _editavel && !_entregaNoEvento && _enderecoId != null) ...[
            const SizedBox(height: AppSpacing.sm),
            _botaoCotar(evento: false),
          ],
          if (!_entregaNoEvento && _clienteId != null && _enderecosAtivos.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _novoEndereco,
                  icon: const Icon(Icons.add_location_alt_rounded),
                  label: const Text('Cadastrar endereço'),
                ),
              ),
            ),
        ],
        for (final a in _avisos) Padding(padding: const EdgeInsets.only(top: AppSpacing.sm), child: AvisoEncomenda(a)),
        _espaco,
        TextField(
          controller: _observacao,
          maxLength: 500,
          minLines: 2,
          maxLines: 4,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(labelText: 'Observação', hintText: 'Sai no orçamento e na comanda'),
        ),
      ],
    );
  }

  Widget _miniaturas(ItemEncomenda? item) {
    final cs = Theme.of(context).colorScheme;
    final fotos = _fotos.where((f) => f.item == item).toList();
    if (fotos.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          for (final f in fotos)
            Material(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AppRadius.md),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _verFoto(f),
                child: SizedBox(
                  width: 72,
                  height: 72,
                  child: f.bytes == null
                      ? Icon(Icons.image_rounded, color: cs.onSurfaceVariant)
                      : Image.memory(f.bytes!, fit: BoxFit.cover, gaplessPlayback: true, semanticLabel: 'Foto de referência'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _cardItens() {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return _card(
      icon: Icons.cake_rounded,
      titulo: 'Itens',
      children: [
        if (_itens.isEmpty)
          Text('Nenhum item ainda. Adicione produtos, kits ou adicionais (topo de bolo, flores…).',
              style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        for (final i in _itens)
          Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
            padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.sm, AppSpacing.xs, AppSpacing.sm),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: cs.outline.withValues(alpha: 0.2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(padding: const EdgeInsets.only(top: 2), child: Icon(i.classe.icon, size: 20, color: cs.primary)),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(i.nome, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                          Text(
                            '${i.classe.rotulo} • ${formatarQuantidade(i.quantidade)} × ${formatPtBrCurrency(i.preco)}'.replaceAll('R\$ ', 'R\$\u00A0'),
                            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                          ),
                          if (i.produto != null) Text('Para: ${i.produto!.nome}', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                          if (i.personalizacao.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(i.personalizacao, style: t.bodySmall?.copyWith(fontStyle: FontStyle.italic)),
                            ),
                          Text(formatPtBrCurrency(i.subtotal), style: t.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                    if (_editavel) ...[
                      if (i.classe == ClasseItem.produto)
                        IconButton(tooltip: 'Adicionar foto', icon: const Icon(Icons.add_a_photo_outlined), onPressed: () => _adicionarFotos(i)),
                      AppActionIconButton.edit(onPressed: () => _editarItem(i, novo: false)),
                      AppActionIconButton.delete(onPressed: () => _removerItem(i)),
                    ],
                  ],
                ),
                _miniaturas(i),
              ],
            ),
          ),
        if (_editavel) ...[
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final c in ClasseItem.values)
                OutlinedButton.icon(
                  onPressed: () => _editarItem(ItemEncomenda(c), novo: true),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(c.rotulo),
                ),
              OutlinedButton.icon(
                onPressed: () => _adicionarFotos(null),
                icon: const Icon(Icons.add_a_photo_outlined),
                label: const Text('Foto de referência'),
              ),
            ],
          ),
        ],
        _miniaturas(null),
      ],
    );
  }

  Widget _valor(String rotulo, num valor, {bool forte = false, Color? cor}) {
    final t = Theme.of(context).textTheme;
    final estilo = (forte ? t.titleMedium?.copyWith(fontWeight: FontWeight.w800) : t.bodyMedium)?.copyWith(color: cor);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [Expanded(child: Text(rotulo, style: estilo)), Text(valor < 0 ? '- ${formatPtBrCurrency(-valor)}' : formatPtBrCurrency(valor), style: estilo)]),
    );
  }

  Widget _cardValores(bool admin) {
    return _card(
      icon: Icons.calculate_rounded,
      titulo: 'Valores',
      children: [
        _linha([
          TextField(
            controller: _desconto,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: _soValores,
            onChanged: (_) => _mudou(),
            decoration: const InputDecoration(labelText: 'Desconto', prefixText: 'R\$ '),
          ),
          TextField(
            controller: _sinal,
            enabled: _status != EncomendaCodigos.confirmada,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: _soValores,
            onChanged: (_) => _mudou(() => _planoManual = false),
            decoration: InputDecoration(
              labelText: 'Sinal',
              suffixText: '%',
              helperText: _tipo == null || _status == EncomendaCodigos.confirmada ? null : 'Mínimo deste tipo: ${formatarPercentual(_tipo!.sinalMinimo)}',
            ),
          ),
          CampoDataEncomenda(
            rotulo: 'Orçamento vale até',
            texto: _validade == null ? '' : formatarDataBr(_validade!),
            onTap: () async {
              final d = await _escolherDia(_validade, 'Validade do orçamento');
              if (d != null && mounted) _mudou(() => _validade = d);
            },
          ),
        ]),
        _espaco,
        _valor('Itens', _subtotal),
        if (_comEntrega) _valor('Frete', _valorFrete),
        if (_valorDesconto > 0) _valor('Desconto', -_valorDesconto),
        _valor('Total', _total, forte: true),
        if (admin && _itens.isNotEmpty) ..._lucro(),
      ],
    );
  }

  /// Custos e lucro estimados, pelos cadastros de hoje (só administradores).
  List<Widget> _lucro() {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final soma = VendasCusto();
    num adicionais = 0;
    for (final i in _itens) {
      final chave = _chaveCusto(i);
      if (i.classe == ClasseItem.adicional) {
        adicionais += i.custo * i.quantidade;
        if (i.custo <= 0) soma.semCusto.add(i.nome);
      } else if (_custos[chave] case final c?) {
        if (c.producao + c.embalagens <= 0) soma.semCusto.add(i.nome);
        soma.somar(c, i.quantidade);
      } else {
        return [const Divider(), Text('Calculando custos…', style: t.bodySmall)];
      }
    }
    final venda = _subtotal - _valorDesconto;
    final imposto = centavos(venda * (_impostoPct ?? 0) / 100);
    final lucro = centavos(venda - imposto - soma.producao - soma.embalagens - adicionais - soma.despesas);
    return [
      const Divider(height: AppSpacing.lg),
      _valor('Custo de produção', -soma.producao),
      if (soma.embalagens > 0) _valor('Embalagens', -soma.embalagens),
      if (adicionais > 0) _valor('Custo dos adicionais', -adicionais),
      if (soma.despesas > 0) _valor('Rateio das despesas', -soma.despesas),
      if (_impostoPct != null) _valor('Imposto ${formatarPercentual(_impostoPct!)}', -imposto),
      _valor('Lucro estimado', lucro, forte: true, cor: lucro < 0 ? corAtraso(context) : null),
      Text(
        [
          'Só administradores veem. Pelos cadastros de hoje, sem o frete e sem as taxas de PIX e cartão.',
          if (soma.semCusto.isNotEmpty) 'Sem custo cadastrado: ${soma.semCusto.join(', ')}. O lucro real é menor.',
        ].join(' '),
        style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
      ),
    ];
  }

  Widget _cardPagamentos() {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final e = _salva;
    final hoje = DateTime.now();
    final recebeAgora = e != null && e.status != EncomendaCodigos.orcamento && !e.cancelada && !_alterada;
    final diferenca = centavos(_total - _recebido - _somaPendentes);
    Widget caixa(List<Widget> filhos) => Container(
          margin: const EdgeInsets.only(bottom: AppSpacing.sm),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.sm),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: cs.outline.withValues(alpha: 0.2)),
          ),
          child: Row(children: filhos),
        );
    final linhas = <Widget>[
      for (final p in e?.pagamentos ?? const <Map<String, dynamic>>[])
        if (p['datapagamento'] != null)
          caixa([
            Icon(Icons.check_circle_rounded, color: AppStatusColors.valorLiquidoBorder),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${EncomendaCodigos.pagamentoTipoLabel(p['tipo']?.toString())} • ${formatPtBrCurrency(parsePtBrNumber(p['valor']) ?? 0)}',
                    style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    [
                      'Recebido em ${formatarDataBr(lerDataHora(p['datapagamento'])!)}',
                      PedidoCodigos.pagamentoLabel(p['formapagamento']?.toString()),
                      if ('${p['observacao'] ?? ''}'.trim().isNotEmpty) '${p['observacao']}'.trim(),
                    ].join(' • '),
                    style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (recebeAgora)
              AppActionIconButton.voltarEtapa(tooltip: 'Desfazer recebimento', onPressed: _agindo ? null : () => _desfazerRecebimento(p)),
          ]),
    ];

    for (final p in _pendentes) {
      final vencido = e != null &&
          EncomendaCodigos.ocupaAgenda(e.status) &&
          EncomendaContas.diasAte(p.vencimento, hoje) < 0;
      final linhaSalva = e?.pagamentos.where((x) => x['pedidopagamentoid'] == p.id).firstOrNull;
      final rotulo = Text(EncomendaCodigos.pagamentoTipoLabel(p.tipo), style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700));
      final receber = recebeAgora && linhaSalva != null
          ? FilledButton.tonal(onPressed: _agindo ? null : () => _receber(linhaSalva), child: const Text('Receber'))
          : null;
      if (!_editavel) {
        linhas.add(caixa([
          Icon(Icons.schedule_rounded, color: vencido ? corAtraso(context) : cs.onSurfaceVariant),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${EncomendaCodigos.pagamentoTipoLabel(p.tipo)} • ${formatPtBrCurrency(p.quanto)}',
                    style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text('${vencido ? 'Venceu em' : 'Vence em'} ${formatarDataBr(p.vencimento)}',
                    style: t.bodySmall?.copyWith(color: vencido ? corAtraso(context) : cs.onSurfaceVariant)),
              ],
            ),
          ),
          if (receber != null) receber,
        ]));
        continue;
      }
      final valor = TextField(
        key: ObjectKey(p),
        controller: p.valor,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: _soValores,
        onChanged: (_) => _planoMudou(),
        decoration: const InputDecoration(labelText: 'Valor', prefixText: 'R\$ '),
      );
      final data = CampoDataEncomenda(
        rotulo: vencido ? 'Venceu em' : 'Vence em',
        texto: formatarDataBr(p.vencimento),
        onTap: () async {
          final d = await _escolherDia(p.vencimento, 'Vencimento');
          if (d != null && mounted) _planoMudou(() => p.vencimento = d);
        },
      );
      final tirar = AppActionIconButton.delete(
        tooltip: 'Tirar pagamento',
        onPressed: () => _planoMudou(() {
          if (p.id != null) _pendentesExcluidos.add(p.id!);
          _trocarPendentes([for (final x in _pendentes) if (x != p) x]);
        }),
      );
      linhas.add(caixa([
        Expanded(
          child: telaEstreita(context)
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [Expanded(child: rotulo), if (receber != null) receber, tirar]),
                    const SizedBox(height: AppSpacing.sm),
                    Row(children: [Expanded(child: valor), const SizedBox(width: AppSpacing.sm), Expanded(child: data)]),
                  ],
                )
              : Row(
                  children: [
                    SizedBox(width: 80, child: rotulo),
                    Expanded(child: valor),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(child: data),
                    const SizedBox(width: AppSpacing.sm),
                    if (receber != null) receber,
                    tirar,
                  ],
                ),
        ),
      ]));
    }

    return _card(
      icon: Icons.payments_rounded,
      titulo: 'Pagamentos',
      children: [
        if (linhas.isEmpty) Text('O sinal e o saldo aparecem aqui quando houver itens.', style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        ...linhas,
        if (_editavel && _total > 0) ...[
          if (diferenca != 0)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: AvisoEncomenda(
                diferenca > 0
                    ? 'Faltam ${formatPtBrCurrency(diferenca)} para os pagamentos fecharem com o total.'
                    : 'Os pagamentos passam ${formatPtBrCurrency(-diferenca)} do total.',
              ),
            ),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              OutlinedButton.icon(
                onPressed: () => _planoMudou(() => _pendentes = [
                      ..._pendentes,
                      _Pendente(tipo: EncomendaCodigos.pagParcela, valor: diferenca > 0 ? diferenca : 0, vencimento: _limiteSaldo()),
                    ]),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Parcela'),
              ),
              if (_planoManual)
                OutlinedButton.icon(
                  onPressed: () => setState(() {
                    _planoManual = false;
                    _erro = null;
                    if (_status != EncomendaCodigos.confirmada && _tipo != null) _sinal.text = _percentual(_tipo!.sinalSugerido);
                    _refazerPlano();
                  }),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Refazer pelo tipo'),
                ),
            ],
          ),
        ],
        if (e != null) ...[
          const Divider(height: AppSpacing.lg),
          _valor('Recebido', _recebido),
          _valor('Saldo a receber', centavos(_total - _recebido), forte: true),
          if (e.valorReembolso != null)
            _valor('Devolvido ao cliente', e.valorReembolso!),
        ],
      ],
    );
  }

  Widget _cardHistorico() {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return _card(
      icon: Icons.history_rounded,
      titulo: 'Histórico',
      children: [
        for (final h in _historico)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                Icon(EncomendaCodigos.statusIcon(h['status']?.toString()),
                    size: 18, color: EncomendaCodigos.statusColor(context, h['status']?.toString())),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: EncomendaCodigos.statusLabel(h['status']?.toString()), style: const TextStyle(fontWeight: FontWeight.w600)),
                    TextSpan(
                      text: ' • ${[
                        formatarDataHoraBr(lerDataHora(h['datastatus'])),
                        if (((h['usuario'] as Map?)?['nome'] ?? '') != '') '${(h['usuario'] as Map)['nome']}',
                      ].join(' • ')}',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ]), style: t.bodyMedium),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// Etapa atual e o que dá para fazer nela.
  Widget _cardEtapa(Encomenda e) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final livre = !_alterada && !_agindo && !_salvando;
    final status = e.status;
    final sinal = e.pagamentos.where((p) => p['tipo'] == EncomendaCodigos.pagSinal && p['datapagamento'] == null).firstOrNull;
    Widget principal(String rotulo, IconData icon, VoidCallback f) =>
        FilledButton.icon(onPressed: livre ? f : null, icon: Icon(icon), label: Text(rotulo));
    Widget outro(String rotulo, IconData icon, VoidCallback f, {Color? cor}) => OutlinedButton.icon(
          onPressed: livre ? f : null,
          style: cor == null ? null : OutlinedButton.styleFrom(foregroundColor: cor),
          icon: Icon(icon),
          label: Text(rotulo),
        );
    final antes = e.row['statuscancelamento']?.toString();
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: AppSpacing.paddingMd,
      decoration: BoxDecoration(
        color: EncomendaCodigos.statusColor(context, status).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: EncomendaCodigos.statusColor(context, status).withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SeloEncomenda.status(context, status),
              if (e.saldoVencido(DateTime.now())) SeloEncomenda(icon: Icons.warning_rounded, texto: 'Saldo vencido', cor: corAtraso(context)),
              if (e.devolucaoPendente) SeloEncomenda(icon: Icons.replay_rounded, texto: 'Devolução pendente', cor: corAtraso(context)),
              if (e.orcamentoVencido(DateTime.now())) SeloEncomenda(icon: Icons.timer_off_rounded, texto: 'Orçamento vencido', cor: corAviso(context)),
            ],
          ),
          if (e.cancelada)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text('Cancelada em ${formatarDataHoraBr(lerDataHora(e.row['datacancelamento']))}. Motivo: ${e.row['motivocancelamento'] ?? '—'}'),
            ),
          if (_alterada)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text('Salve as alterações para usar os botões.', style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              ...switch (status) {
                EncomendaCodigos.orcamento => [
                    principal('Cliente aceitou', Icons.thumb_up_rounded, _aceitar),
                    outro('Gerar orçamento', Icons.picture_as_pdf_rounded, () => abrirOrcamentoEncomenda(context, e)),
                  ],
                EncomendaCodigos.aguardandoSinal => [
                    if (sinal != null) principal('Receber sinal', Icons.payments_rounded, () => _receber(sinal)),
                    if (e.recebido == 0)
                      outro('Voltar para orçamento', Icons.undo_rounded,
                          () => _mudarEtapa(EncomendaCodigos.orcamento, titulo: 'Voltar para orçamento?', voltando: true)),
                  ],
                EncomendaCodigos.confirmada => [
                    principal('Embalada', Icons.inventory_2_rounded,
                        () => _mudarEtapa(EncomendaCodigos.aguardandoDespachar, titulo: 'Encomenda embalada?', texto: 'Depois disso, itens e valores não mudam mais.')),
                  ],
                EncomendaCodigos.aguardandoDespachar => [
                    principal(
                        'Despachada',
                        Icons.local_shipping_rounded,
                        () => _mudarEtapa(EncomendaCodigos.despachada,
                            titulo: e.saldo > 0 ? 'Despachar com saldo em aberto?' : 'Encomenda despachada?',
                            texto: e.saldo > 0 ? 'O cliente ainda deve ${formatPtBrCurrency(e.saldo)}.' : null)),
                    outro('Voltar etapa', Icons.undo_rounded,
                        () => _mudarEtapa(EncomendaCodigos.confirmada, titulo: 'Desfazer "Embalada"?', voltando: true)),
                  ],
                EncomendaCodigos.despachada => [
                    outro('Voltar etapa', Icons.undo_rounded,
                        () => _mudarEtapa(EncomendaCodigos.aguardandoDespachar, titulo: 'Desfazer "Despachada"?', voltando: true)),
                  ],
                EncomendaCodigos.cancelada => [
                    if (e.devolucaoPendente) principal('Registrar devolução', Icons.replay_rounded, _registrarDevolucao),
                    if (e.valorReembolso == null && antes != null) outro('Reativar', Icons.restart_alt_rounded, _reativar),
                  ],
                _ => const <Widget>[],
              },
              if (EncomendaCodigos.podeCancelar(status)) outro('Cancelar encomenda', Icons.block_rounded, _cancelar, cor: cs.error),
              if (status == EncomendaCodigos.orcamento && e.recebido == 0) outro('Excluir', Icons.delete_outline_rounded, _excluir, cor: cs.error),
            ],
          ),
        ],
      ),
    );
  }

  Widget _barra() {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final podeSalvar = _editavel && !_salvando && !_agindo && (_nova || _alterada);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_erro != null)
          Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm),
            padding: AppSpacing.paddingMd,
            decoration: BoxDecoration(color: cs.errorContainer.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(AppRadius.lg)),
            child: Row(
              children: [
                Icon(Icons.error_outline_rounded, color: cs.onErrorContainer),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(_erro!, style: t.bodyMedium?.copyWith(color: cs.onErrorContainer))),
              ],
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
                decoration: BoxDecoration(
                  color: AppStatusColors.calculatedValueBackground,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  border: Border.all(color: AppStatusColors.totalCalculadoBorder, width: AppStatusColors.totalCalculadoBorderWidth),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_nova ? 'Total' : 'Total • falta ${formatPtBrCurrency(centavos(_total - _recebido))}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.labelSmall?.copyWith(color: AppStatusColors.onCalculatedValue.withValues(alpha: 0.85))),
                    Text(formatPtBrCurrency(_total),
                        style: t.titleMedium?.copyWith(color: AppStatusColors.onCalculatedValue, fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
            ),
            ),
            const SizedBox(width: AppSpacing.sm),
            _editavel
                ? FilledButton.icon(
                    onPressed: podeSalvar ? _salvar : null,
                    icon: _salvando
                        ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                        : const Icon(Icons.save_rounded),
                    label: Text(_salvando ? 'Salvando…' : 'Salvar'),
                  )
                : OutlinedButton.icon(onPressed: _voltar, icon: const Icon(Icons.arrow_back_rounded), label: const Text('Voltar')),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final admin = context.watch<AppSessionController>().isAdminEmpresa;
    final e = _salva;
    final pronta = !_loading && _loadError == null;
    final titulo = _nova ? 'Nova encomenda' : (telaEstreita(context) ? 'Nº $_pedidoId' : 'Encomenda nº $_pedidoId');
    return PopScope(
      canPop: !_alterada,
      onPopInvokedWithResult: (saiu, _) {
        if (!saiu) _voltar();
      },
      child: SafeArea(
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
                      child: Text(titulo,
                          maxLines: 1,
                          style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.titleLarge)?.copyWith(fontWeight: FontWeight.w800)),
                    ),
                  ),
                  if (pronta && e != null) ...[
                    if (e.recebido > 0)
                      AppActionIconButton.comprovante(
                        quantidade: 0,
                        onPressed: () => mostrarComprovantesPedido(context, pedidoId: e.id, empresaId: e.empresaId),
                      ),
                    if (EncomendaCodigos.ocupaAgenda(e.status))
                      AppActionIconButton.comanda(
                        tooltip: _alterada ? 'Salve para emitir a comanda' : 'Comanda de embalagem',
                        onPressed: _alterada ? null : () => abrirComandaPedido(context, e.id),
                      ),
                    AppActionIconButton.pdf(
                      tooltip: _alterada ? 'Salve para gerar o orçamento' : 'PDF do orçamento',
                      onPressed: _alterada ? null : () => abrirOrcamentoEncomenda(context, e),
                    ),
                  ],
                  const AjudaBotao('encomenda_tela'),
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
                                if (e != null) _cardEtapa(e),
                                AbsorbPointer(absorbing: !_editavel || _salvando, child: _cardCliente()),
                                _cardItens(),
                                AbsorbPointer(absorbing: !_editavel || _salvando, child: _cardValores(admin)),
                                AbsorbPointer(absorbing: _salvando, child: _cardPagamentos()),
                                if (_historico.isNotEmpty) _cardHistorico(),
                              ],
                            ),
                          ),
              ),
              if (pronta) ...[const SizedBox(height: AppSpacing.sm), _barra()],
            ],
          ),
        ),
      ),
    );
  }
}
