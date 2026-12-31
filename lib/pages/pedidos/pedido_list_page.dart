import 'dart:async';

import 'package:bakepro/components/ajuda_botao.dart';
import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/components/count_badge.dart';
import 'package:bakepro/components/searchable_select_field.dart';
import 'package:bakepro/components/registro_destaque.dart';
import 'package:bakepro/components/stacked_list_actions.dart';
import 'package:bakepro/pages/estoque/estoque_pedido.dart';
import 'package:bakepro/pages/pedidos/autorizacao_admin.dart';
import 'package:bakepro/pages/pedidos/pedido_cancelar_dialog.dart';
import 'package:bakepro/pages/pedidos/pedido_comanda.dart';
import 'package:bakepro/pages/pedidos/pedido_comprovantes.dart';
import 'package:bakepro/pages/pedidos/pedido_cupom_fiscal.dart';
import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/nfce_service.dart';
import 'package:bakepro/services/entrega_app_service.dart';
import 'package:bakepro/services/estoque_pedido_service.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_comprovante_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/theme.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// Lista de pedidos da empresa, mais recentes primeiro, com filtro por status.
class PedidoListPage extends StatefulWidget {
  const PedidoListPage({super.key});

  @override
  State<PedidoListPage> createState() => _PedidoListPageState();
}

class _PedidoListPageState extends State<PedidoListPage> with RegistroDestaqueMixin {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = const [];

  /// null = em andamento (tudo menos Cancelado e Despachado; o despachado
  /// ainda a receber continua aqui até registrar o pagamento).
  String? _filtroStatus;
  static const _todos = '*';

  /// Filtro "A receber": pedidos Pagar depois ainda não pagos (qualquer status).
  static const _filtroAReceber = '\$';

  /// Busca pelo nome do cliente (sem diferenciar acentos e maiúsculas).
  final _buscaCtrl = TextEditingController();
  String _busca = '';

  /// Ordem pela data prevista de entrega: true = mais recente primeiro.
  /// Pedidos sem data ficam no fim; empate pelo número do pedido (maior primeiro).
  bool _entregaRecentePrimeiro = true;

  /// Comprovantes de pagamento carregados, por pedido (só os que têm algum).
  Map<int, int> _comprovantes = const {};

  /// Cupom fiscal ligado nas Configurações da empresa (mostra o botão).
  bool _nfceAtivo = false;

  /// Prazo (Configurações) para o pedido despachado e não pago contar como atrasado.
  int _atrasoDias = ConfiguracaoService.receberAtrasoDiasPadrao;

  /// Confirmados a que falta algum estoque com controle.
  Map<int, List<FaltaPedido>> _faltas = const {};

  /// Último cupom fiscal de cada pedido (selo de cupom no card).
  Map<int, NotaFiscal> _notas = const {};

  /// Confere de tempos em tempos se o aviso da empresa de entrega (webhook)
  /// mudou algum pedido com entrega em andamento.
  Timer? _timerEntregas;
  bool _conferindoEntregas = false;

  @override
  void initState() {
    super.initState();
    _load();
    _timerEntregas = Timer.periodic(const Duration(seconds: 20), (_) => _conferirEntregas());
    pedidosAlterados.addListener(_onPedidosAlterados);
  }

  @override
  void dispose() {
    _timerEntregas?.cancel();
    pedidosAlterados.removeListener(_onPedidosAlterados);
    _buscaCtrl.dispose();
    super.dispose();
  }

  void _onPedidosAlterados() {
    if (mounted) _load(silent: true);
  }

  /// Consulta leve no banco (não na empresa de entrega): só os pedidos com
  /// entrega em andamento. Recarrega a lista se algum mudou.
  Future<void> _conferirEntregas() async {
    if (_conferindoEntregas || _loading || !mounted) return;
    // Com diálogo ou outra tela por cima, espera a próxima vez.
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final ativos = <int, Map<String, dynamic>>{
      for (final r in _rows)
        if (r['pedidoid'] is num &&
            r['status']?.toString() != PedidoCodigos.statusCancelado &&
            (_appEntrega(r)?.ativa(r['entregastatus']?.toString()) ?? false))
          (r['pedidoid'] as num).toInt(): r,
    };
    if (ativos.isEmpty) return;
    _conferindoEntregas = true;
    try {
      final novos = await SupabaseConfig.client
          .from('pedido')
          .select('pedidoid,status,entregastatus,codigoexterno')
          .inFilter('pedidoid', ativos.keys.toList());
      if (!mounted) return;
      final avisos = <String>[];
      for (final n in novos) {
        final id = (n['pedidoid'] as num).toInt();
        // Linha atual da tela: pode ter sido recarregada durante a consulta.
        final atual = _rows.where((x) => x['pedidoid'] == id).firstOrNull;
        if (atual == null) continue;
        final mudou = ['status', 'entregastatus', 'codigoexterno'].any((c) => '${n[c] ?? ''}' != '${atual[c] ?? ''}');
        if (!mudou) continue;
        final despachou = n['status'] != atual['status'] && n['status'] == PedidoCodigos.statusDespachado;
        avisos.add('Pedido nº $id: ${_appEntrega(atual)?.statusLabel(n['entregastatus']?.toString()) ?? 'atualizado'}'
            '${despachou ? ' (${PedidoCodigos.statusLabel(PedidoCodigos.statusDespachado)})' : ''}.');
      }
      if (avisos.isEmpty) return;
      await _load(silent: true);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(avisos.join('\n')), duration: const Duration(seconds: 10)));
    } catch (e) {
      // Sem rede, por exemplo: tenta de novo na próxima vez, sem incomodar.
      debugPrint('Pedidos: conferir entregas falhou: $e');
    } finally {
      _conferindoEntregas = false;
    }
  }

  Future<void> _load({bool silent = false}) async {
    final showSpinner = !silent || _rows.isEmpty || _error != null;
    setState(() {
      if (showSpinner) _loading = true;
      _error = null;
    });
    try {
      final session = context.read<AppSessionController>();
      final empresaId = session.empresaId;
      var q = SupabaseConfig.client.from('pedido').select(
            '*, cliente:clienteid(nome,dddcel,cel), pedidokit(quantidade,precounitario), '
            'empresadelivery:empresadeliveryid(delivery:deliveryid(nome)), entregarapida:entregarapidaid(nome)',
          );
      // Encomendas têm lista própria.
      q = q.neq('tipopedido', PedidoCodigos.tipoEncomenda);
      if (empresaId != null && !session.todasEmpresas) q = q.eq('empresaid', empresaId);
      final rows = await q.order('pedidoid', ascending: false).limit(300);
      final nfce = await NfceService.carregarConfig(empresaId);
      final atrasoDias = await ConfiguracaoService.lerReceberAtrasoDias(empresaId, forcar: true);
      final ids = [
        for (final r in rows)
          if (r['pedidoid'] is num) (r['pedidoid'] as num).toInt(),
      ];
      final comprovantes = await PedidoComprovanteService.contarPorPedido(ids);
      final notas = (nfce?.ativo ?? false) ? await NfceService.ultimaNotaPorPedido(ids) : const <int, NotaFiscal>{};
      if (!mounted) return;
      setState(() {
        _rows = List<Map<String, dynamic>>.from(rows);
        _comprovantes = comprovantes;
        _notas = notas;
        _nfceAtivo = nfce?.ativo ?? false;
        _atrasoDias = atrasoDias;
      });
      _conferirEstoque(empresaId);
    } catch (e) {
      debugPrint('Pedidos: falha ao carregar: $e');
      if (!mounted) return;
      setState(() => _error = 'Não foi possível carregar os pedidos.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// O que falta no estoque para cada pedido confirmado, depois de a lista aparecer.
  Future<void> _conferirEstoque(int? empresaId) async {
    try {
      final faltas = await EstoquePedidoService.faltas(empresaId);
      if (mounted) setState(() => _faltas = faltas);
    } catch (e) {
      debugPrint('Pedidos: conferir estoque falhou: $e');
    }
  }

  List<Map<String, dynamic>> get _filtrados {
    final f = _filtroStatus;
    final busca = semAcentoMinusculo(_busca.trim());
    bool statusOk(Map<String, dynamic> r) {
      final s = r['status']?.toString();
      if (f == _todos) return true;
      if (f == _filtroAReceber) return _aReceber(r);
      if (f == null) return s != PedidoCodigos.statusCancelado && (s != PedidoCodigos.statusDespachado || _aReceber(r));
      return s == f;
    }

    bool clienteOk(Map<String, dynamic> r) =>
        busca.isEmpty ||
        semAcentoMinusculo(nomeClienteDoPedido(r)).contains(busca) ||
        semAcentoMinusculo(((r['cliente'] as Map?)?['nome'] ?? '').toString()).contains(busca);
    final lista = _rows.where((r) => statusOk(r) && clienteOk(r)).toList();
    final ids = <Map<String, dynamic>, num>{for (final r in lista) r: (r['pedidoid'] as num?) ?? 0};
    final datas = <Map<String, dynamic>, DateTime?>{for (final r in lista) r: lerDataHora(r['dataentrega'])};
    final atrasos = <Map<String, dynamic>, int?>{for (final r in lista) r: _diasAtraso(r)};
    lista.sort((a, b) {
      // A receber atrasados primeiro (o mais atrasado no topo).
      final xa = atrasos[a], xb = atrasos[b];
      if (xa != null || xb != null) {
        if (xa == null) return 1;
        if (xb == null) return -1;
        if (xa != xb) return xb.compareTo(xa);
      }
      final da = datas[a], db = datas[b];
      if (da != null && db != null && da != db) {
        return _entregaRecentePrimeiro ? db.compareTo(da) : da.compareTo(db);
      }
      if (da == null && db != null) return 1;
      if (da != null && db == null) return -1;
      return ids[b]!.compareTo(ids[a]!);
    });
    return lista;
  }

  int _contar(String? f) {
    final antes = _filtroStatus;
    _filtroStatus = f;
    final n = _filtrados.length;
    _filtroStatus = antes;
    return n;
  }

  Future<void> _novo() async {
    await context.push('/pedidos/novo');
    if (mounted) await _load(silent: true);
  }

  Future<void> _abrir(int id) async {
    marcarRegistroEditado(id);
    await context.push('/pedidos/$id');
    if (!mounted) return;
    await _load(silent: true);
    mostrarRegistroEditado();
  }

  /// Botão do card: passa o pedido para o próximo status do fluxo.
  Future<void> _avancar(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final atual = row['status']?.toString();
    final proximo = PedidoCodigos.proximoStatus(atual);
    if (id is! num || proximo == null) return;
    final acao = PedidoCodigos.acaoAvancarLabel(atual)!;
    // Deixa de ser editável ao avançar (pago no balcão; embalado no Delivery
    // e no Pagar depois).
    final tipo = row['tipopedido']?.toString();
    // Pagar depois já recebido trava como um pedido pago.
    final pagarDepois = row['pagardepois'] == true && row['datarecebimento'] == null;
    final travaEdicao = PedidoCodigos.podeEditar(atual, tipo: tipo, pagarDepois: pagarDepois) &&
        !PedidoCodigos.podeEditar(proximo, tipo: tipo, pagarDepois: pagarDepois);
    const travaTexto = 'tipo, pagamento, cliente, kits e valores não poderão mais ser alterados. '
        'Até o despacho, ainda dá para mudar a data/hora prevista, o endereço e a observação.';
    final texto = 'O pedido nº ${id.toInt()} passa para "${PedidoCodigos.statusLabel(proximo)}".'
        '${travaEdicao ? '\n\nDepois disso, $travaTexto' : ''}';
    if (proximo == PedidoCodigos.statusAguardandoDespachar) return _embalar(row, titulo: '$acao?', texto: texto);
    final bool? ok;
    var escolheuPagarDepois = false;
    if (atual == PedidoCodigos.statusAguardandoPagamento) {
      // Pagamento: dá para já carregar o comprovante. Balcão com Retirada ou
      // Entrega própria também pode seguir sem o pagamento ("Pagar depois").
      final permite = PedidoCodigos.podePagarDepois(tipo, row['formaentrega']?.toString());
      final resposta = await mostrarConfirmarPagamento(
        context,
        pedidoId: id.toInt(),
        empresaId: (row['empresaid'] as num?)?.toInt(),
        titulo: '$acao?',
        texto: permite
            ? '$texto\n\nSe o cliente vai pagar depois da entrega, use "Pagar depois": o pedido segue para '
                '"${PedidoCodigos.statusLabel(proximo)}", fica "A receber" e ainda pode ser editado até ser embalado.'
            : texto,
        jaCarregados: _comprovantes[id.toInt()] ?? 0,
        permitePagarDepois: permite,
      );
      ok = resposta != null;
      escolheuPagarDepois = resposta == RespostaPagamento.pagarDepois;
    } else {
      ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('$acao?'),
          content: Text(texto),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Voltar')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Confirmar')),
          ],
        ),
      );
    }
    if (ok != true || !mounted) return;
    final gravou = await _gravarStatus(
      id.toInt(),
      {
        'status': proximo,
        // Despachado: guarda a data/hora do envio (como na tela do pedido).
        if (proximo == PedidoCodigos.statusDespachado) 'dataenvio': gravarDataHora(DateTime.now()),
        // Pagamento confirmado agora ou "Pagar depois" (a receber).
        if (atual == PedidoCodigos.statusAguardandoPagamento) ...{'pagardepois': escolheuPagarDepois, 'datarecebimento': null},
      },
      'Pedido nº ${id.toInt()}: ${PedidoCodigos.statusLabel(proximo)}${escolheuPagarDepois ? ' (a receber)' : ''}.',
    );
    // Status não mudou, mas o comprovante pode já ter subido: mostra na lista.
    if (!gravou && mounted && atual == PedidoCodigos.statusAguardandoPagamento) await _load(silent: true);
  }

  /// Embalado: a própria janela muda o status e baixa o estoque.
  Future<void> _embalar(Map<String, dynamic> row, {required String titulo, required String texto}) async {
    final id = (row['pedidoid'] as num).toInt();
    final ok = await mostrarEmbalar(
      context,
      pedidoId: id,
      empresaId: (row['empresaid'] as num).toInt(),
      entrega: lerDataHora(row['dataentrega']),
      titulo: titulo,
      texto: texto,
    );
    if (!ok) {
      // Outra pessoa pode ter mudado o pedido, ou a contagem mudou o saldo.
      if (mounted) await _load(silent: true);
      return;
    }
    await _depoisDeGravar(id, 'Pedido nº $id: ${PedidoCodigos.statusLabel(PedidoCodigos.statusAguardandoDespachar)}.');
  }

  /// Comprovantes de pagamento do pedido: ver, carregar e excluir.
  Future<void> _abrirComprovantes(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final empresaId = row['empresaid'];
    if (id is! num || empresaId is! num) return;
    final mudou = await mostrarComprovantesPedido(context, pedidoId: id.toInt(), empresaId: empresaId.toInt());
    if (mudou && mounted) await _load(silent: true);
  }

  /// Grava a mudança de status (e campos extras) e recarrega a lista. [gravar]
  /// substitui a gravação comum.
  Future<bool> _gravarStatus(int id, Map<String, dynamic> dados, String mensagem, {Future<void> Function()? gravar}) async {
    try {
      await (gravar?.call() ?? SupabaseService.update('pedido', dados, filters: {'pedidoid': id}));
    } catch (e) {
      debugPrint('Pedidos: mudar status falhou: $e');
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(EstoqueService.mensagem(e, 'Não foi possível mudar o status do pedido.'))));
      }
      return false;
    }
    await _depoisDeGravar(id, mensagem);
    return true;
  }

  Future<void> _depoisDeGravar(int id, String mensagem) async {
    if (!mounted) return;
    marcarRegistroEditado(id);
    await _load(silent: true);
    mostrarRegistroEditado();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensagem)));
  }

  /// Desfaz um avanço feito por engano: volta para a etapa anterior.
  Future<void> _voltarEtapa(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final atual = row['status']?.toString();
    final tipo = row['tipopedido']?.toString();
    final anterior = PedidoCodigos.statusAnterior(atual, tipo: tipo);
    if (id is! num || anterior == null) return;
    // Entrega em andamento: o entregador continuaria vindo. Despachado por
    // engano antes da coleta ainda volta (é onde dá para cancelar a entrega).
    final appEntrega = _appEntrega(row);
    final entregaStatus = row['entregastatus']?.toString();
    if (appEntrega != null && appEntrega.ativa(entregaStatus)) {
      final coletado = appEntrega.coletado(entregaStatus);
      if (coletado || atual == PedidoCodigos.statusAguardandoDespachar) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              coletado
                  ? 'O entregador ${appEntrega.nome} já coletou o pedido nº ${id.toInt()}. Não dá para voltar a etapa.'
                  : 'O pedido nº ${id.toInt()} tem entrega em andamento no ${appEntrega.nome}. Cancele a entrega antes de voltar a etapa.',
            ),
            duration: const Duration(seconds: 6),
          ),
        );
        return;
      }
    }
    // Com cupom fiscal autorizado, não volta para antes de embalado.
    if (!pedidoPodeTerCupom(anterior)) {
      if (!await cupomPermiteVoltarPedido(context, id.toInt()) || !mounted) return;
    }
    final pagarDepois = row['pagardepois'] == true;
    final aindaAReceber = pagarDepois && row['datarecebimento'] == null;
    // Volta para Aguardando pagamento: desfaz o "Pagar depois" (e o recebimento).
    final desfazPagarDepois = pagarDepois && anterior == PedidoCodigos.statusAguardandoPagamento;
    final volta = PedidoCodigos.podeEditar(anterior, tipo: tipo, pagarDepois: aindaAReceber && !desfazPagarDepois) &&
        !PedidoCodigos.podeEditar(atual, tipo: tipo, pagarDepois: aindaAReceber);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Voltar etapa?'),
        content: Text(
          'O pedido nº ${id.toInt()} volta de "${PedidoCodigos.statusLabel(atual)}" para "${PedidoCodigos.statusLabel(anterior)}".'
          '${volta ? '\n\nO pedido volta a ser editável por inteiro.' : ''}'
          '${atual == PedidoCodigos.statusAguardandoDespachar ? '\n\nO que tiver saído do estoque ao embalar volta aos mesmos lotes.' : ''}'
          '${atual == PedidoCodigos.statusDespachado ? '\n\nA data de envio registrada será apagada.' : ''}'
          '${desfazPagarDepois ? '\n\nO "Pagar depois" é desfeito${row['datarecebimento'] != null ? ' (e o pagamento recebido registrado também)' : ''}.' : ''}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Não')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Voltar etapa')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _gravarStatus(
      id.toInt(),
      {
        'status': anterior,
        if (atual == PedidoCodigos.statusDespachado) 'dataenvio': null,
        if (desfazPagarDepois) ...{'pagardepois': false, 'datarecebimento': null},
      },
      'Pedido nº ${id.toInt()}: ${PedidoCodigos.statusLabel(anterior)}.',
    );
  }

  /// Pagar depois ainda não recebido (informação à parte do status).
  static bool _aReceber(Map<String, dynamic> r) =>
      PedidoCodigos.aReceber(r['pagardepois'], r['datarecebimento'], r['status']?.toString());

  /// Dias desde o despacho quando o pedido despachado e ainda não pago passou
  /// do prazo de atraso; null = não atrasado. Pedido antigo sem data de
  /// despacho usa a entrega prevista (ou a data do pedido).
  int? _diasAtraso(Map<String, dynamic> r) {
    if (r['status']?.toString() != PedidoCodigos.statusDespachado || !_aReceber(r)) return null;
    final ref = lerDataHora(r['dataenvio']) ?? lerDataHora(r['dataentrega']) ?? lerDataHora(r['datapedido']);
    if (ref == null) return null;
    final hoje = DateUtils.dateOnly(DateTime.now());
    final dias = hoje.difference(DateUtils.dateOnly(ref)).inDays;
    return dias > _atrasoDias ? dias : null;
  }

  /// Pagar depois: registra que o cliente pagou (com comprovante opcional).
  Future<void> _registrarRecebimento(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    if (id is! num || !_aReceber(row)) return;
    final forma = PedidoCodigos.pagamentoLabel(row['formapagamento']?.toString());
    final resposta = await mostrarConfirmarPagamento(
      context,
      pedidoId: id.toInt(),
      empresaId: (row['empresaid'] as num?)?.toInt(),
      titulo: 'Registrar pagamento recebido?',
      texto: 'O pedido nº ${id.toInt()} deixa de ficar "A receber" '
          '(${formatPtBrCurrency(_totalDoPedido(row))}${forma.isEmpty ? '' : ' em $forma'}).',
      jaCarregados: _comprovantes[id.toInt()] ?? 0,
    );
    if (resposta != RespostaPagamento.pago || !mounted) return;
    final gravou = await _gravarStatus(
      id.toInt(),
      {'datarecebimento': gravarDataHora(DateTime.now())},
      'Pedido nº ${id.toInt()}: pagamento recebido.',
    );
    // Não gravou, mas o comprovante pode já ter subido: mostra na lista.
    if (!gravou && mounted) await _load(silent: true);
  }

  /// Desfaz o recebimento registrado por engano: volta a ficar "A receber".
  Future<void> _desfazerRecebimento(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    if (id is! num || row['pagardepois'] != true || row['datarecebimento'] == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Desfazer pagamento recebido?'),
        content: Text('O pedido nº ${id.toInt()} volta a ficar "A receber". Os comprovantes carregados continuam no pedido.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Não')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Desfazer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _gravarStatus(id.toInt(), {'datarecebimento': null}, 'Pedido nº ${id.toInt()}: volta a ficar a receber.');
  }

  /// Cancela o pedido: motivo sempre; se já pago, valor e data do reembolso.
  Future<void> _cancelar(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final status = row['status']?.toString();
    if (id is! num || !PedidoCodigos.podeCancelar(status)) return;
    final tipo = row['tipopedido']?.toString();
    // Cupom fiscal autorizado: cancela o cupom antes do pedido.
    if (!await cupomPermiteCancelarPedido(context, id.toInt()) || !mounted) return;
    final r = await mostrarCancelarPedido(
      context,
      pedidoId: id.toInt(),
      status: status,
      tipo: tipo,
      empresaId: (row['empresaid'] as num?)?.toInt(),
      totalPedido: _totalDoPedido(row).toDouble(),
      aReceber: _aReceber(row),
    );
    if (r == null || !mounted) return;
    // Já baixou o estoque: o que volta e o que se perdeu.
    List<int>? perdas;
    if (status == PedidoCodigos.statusAguardandoDespachar) {
      final List<SaidaPedido> saidas;
      try {
        saidas = await EstoquePedidoService.saidas(id.toInt());
      } catch (e) {
        debugPrint('Pedidos: ler saídas do estoque falhou: $e');
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Pedido não cancelado: não foi possível ler o estoque. Tente de novo.')));
        }
        return;
      }
      if (!mounted) return;
      if (saidas.isNotEmpty) {
        perdas = await mostrarDevolucaoEstoque(context, saidas);
        if (perdas == null || !mounted) return;
      }
    }
    // Entrega em andamento no app (Lalamove, Uber Direct): cancela lá primeiro
    // (senão o entregador continuaria vindo).
    final appEntrega = _appEntrega(row);
    if (appEntrega != null && appEntrega.ativa(row['entregastatus']?.toString())) {
      try {
        await EntregaAppService.cancelar(appEntrega, id.toInt());
      } on EntregaAppException catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Pedido não cancelado: falhou cancelar a entrega no ${appEntrega.nome}. ${e.mensagem}')),
        );
        return;
      }
      if (!mounted) return;
    }
    final dados = {
      'status': PedidoCodigos.statusCancelado,
      // De onde veio: permite reativar e saber se há reembolso a fazer.
      'statuscancelamento': status,
      'datacancelamento': gravarDataHora(DateTime.now()),
      'motivocancelamento': r.motivo,
      'valorreembolso': r.valorReembolso,
      'datareembolso': r.dataReembolso == null ? null : gravarDataHora(r.dataReembolso!),
    };
    await _gravarStatus(
      id.toInt(),
      dados,
      r.valorReembolso == null && PedidoCodigos.cancelaComReembolso(status, tipo: tipo, aReceber: _aReceber(row))
          ? 'Pedido nº ${id.toInt()} cancelado. Reembolso pendente.'
          : 'Pedido nº ${id.toInt()} cancelado.',
      gravar: perdas == null ? null : () => EstoquePedidoService.cancelar(id.toInt(), dados, perdas!),
    );
  }

  /// Cancelado sem reembolso: volta a ser pedido ativo, no status de antes.
  Future<void> _reativar(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final antes = row['statuscancelamento']?.toString();
    if (id is! num ||
        !PedidoCodigos.podeReativar(row['status']?.toString(), antes, parsePtBrNumber(row['valorreembolso']))) {
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reativar pedido?'),
        content: Text(
          'O pedido nº ${id.toInt()} volta para "${PedidoCodigos.statusLabel(antes)}", como estava antes do cancelamento. '
          'O motivo do cancelamento será apagado.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Não')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Reativar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _gravarStatus(
      id.toInt(),
      {
        'status': antes,
        'statuscancelamento': null,
        'datacancelamento': null,
        'motivocancelamento': null,
        'valorreembolso': null,
        'datareembolso': null,
      },
      'Pedido nº ${id.toInt()} reativado: ${PedidoCodigos.statusLabel(antes)}.',
    );
  }

  /// Cancelado depois de pago: registra o reembolso feito ao cliente.
  Future<void> _registrarReembolso(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    if (id is! num) return;
    final r = await mostrarRegistrarReembolso(context, pedidoId: id.toInt(), totalPedido: _totalDoPedido(row).toDouble());
    if (r == null || r.valorReembolso == null || !mounted) return;
    await _gravarStatus(
      id.toInt(),
      {
        'valorreembolso': r.valorReembolso,
        'datareembolso': gravarDataHora(r.dataReembolso ?? DateTime.now()),
      },
      'Pedido nº ${id.toInt()}: reembolso de ${formatPtBrCurrency(r.valorReembolso!)} registrado.',
    );
  }

  /// Reembolso registrado por engano: volta a "reembolso pendente" (dá para
  /// reativar o pedido ou registrar de novo). Só o administrador desfaz; os
  /// demais usuários precisam da senha de um.
  Future<void> _desfazerReembolso(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final valor = parsePtBrNumber(row['valorreembolso']);
    if (id is! num || valor == null || row['status']?.toString() != PedidoCodigos.statusCancelado) return;
    final session = context.read<AppSessionController>();
    final texto = 'O reembolso de ${formatPtBrCurrency(valor)} do pedido nº ${id.toInt()} deixa de constar. '
        'O pedido continua cancelado, com reembolso pendente, e pode ser reativado.'
        '\n\nIsto muda só o registro no BakePro: se o dinheiro já foi devolvido ao cliente, acerte com ele.';
    final feito = 'Pedido nº ${id.toInt()}: reembolso desfeito. Reembolso pendente.';
    if (!session.isAdminEmpresa) {
      final empresaId = (row['empresaid'] as num?)?.toInt() ?? session.empresaId;
      final email = await emailDoUnicoAdministrador(empresaId);
      if (!mounted) return;
      // O banco confere a senha e já grava (o gatilho barra a gravação direta).
      final autor = await mostrarAutorizacaoAdmin(
        context,
        titulo: 'Desfazer reembolso?',
        texto: '$texto\n\nPrecisa da autorização de um administrador da empresa.',
        confirmar: 'Desfazer reembolso',
        emailSugerido: email,
        autorizar: (email, senha) => desfazerReembolsoComSenha(pedidoId: id.toInt(), email: email, senha: senha),
      );
      if (autor == null || !mounted) return;
      marcarRegistroEditado(id.toInt());
      await _load(silent: true);
      mostrarRegistroEditado();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(feito)));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Desfazer reembolso?'),
        content: Text(texto),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Desfazer reembolso')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final nome = session.profile?.fullName ?? '';
    final autor = nome.isEmpty ? (session.email ?? 'administrador') : nome;
    // Fica anotado junto do motivo (limite da coluna: 300).
    final nota = ' (reembolso de ${formatPtBrCurrency(valor)} desfeito em ${formatarDataBr(DateTime.now())} por $autor)';
    final motivo = row['motivocancelamento']?.toString().trim() ?? '';
    final espaco = 300 - nota.length;
    final novo = '${motivo.length > espaco ? motivo.substring(0, espaco < 0 ? 0 : espaco) : motivo}$nota'.trim();
    await _gravarStatus(
      id.toInt(),
      {
        'valorreembolso': null,
        'datareembolso': null,
        'motivocancelamento': novo.length > 300 ? novo.substring(0, 300) : novo,
      },
      feito,
    );
  }

  // ------------------------------------------------------------ Entrega por app

  /// App de entrega integrado do pedido (Lalamove, Uber Direct), pelo nome da
  /// empresa de Entrega Rápida.
  static AppEntrega? _appEntrega(Map<String, dynamic> row) =>
      row['formaentrega']?.toString() == PedidoCodigos.entregaApp ? AppEntrega.doNome((row['entregarapida'] as Map?)?['nome']?.toString()) : null;

  /// Chama o entregador do app (pedido em "Aguardando despachar").
  Future<void> _chamarEntregador(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final app = _appEntrega(row);
    if (id is! num || app == null) return;
    final gravado = (row['entregaservico']?.toString() ?? '').toUpperCase();
    var servico = app.servicos.contains(gravado) ? gravado : app.servicos.first;
    // A chamada é sempre para agora: avisa se a entrega prevista ainda está longe.
    final prevista = lerDataHora(row['dataentrega']);
    final longe = prevista != null && prevista.isAfter(DateTime.now().add(const Duration(hours: 2)));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          scrollable: true,
          title: Text('Chamar entregador ${app.nome}?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (longe) ...[
                _AvisoEntregaLonge(prevista: prevista),
                const SizedBox(height: AppSpacing.md),
              ],
              Text(
                switch (app) {
                  AppEntrega.lalamove => 'O Lalamove cota a entrega do pedido nº ${id.toInt()} agora e procura um entregador. '
                      'O valor é descontado do saldo da sua conta Lalamove.',
                  AppEntrega.uberDirect => 'A Uber Direct cota a entrega do pedido nº ${id.toInt()} agora e procura um entregador. '
                      'O valor é cobrado na forma de pagamento da sua conta Uber Direct.',
                },
              ),
              if (app.escolheVeiculo) ...[
                const SizedBox(height: AppSpacing.md),
                SegmentedButton<String>(
                  segments: [
                    for (final s in app.servicos)
                      ButtonSegment(
                        value: s,
                        icon: Icon(s == 'CAR' ? Icons.directions_car_rounded : Icons.two_wheeler_rounded),
                        label: Text(app.servicoLabel(s)),
                      ),
                  ],
                  selected: {servico},
                  onSelectionChanged: (v) => setD(() => servico = v.first),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Voltar')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(longe ? 'Chamar agora' : 'Chamar')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(SnackBar(content: Text('Chamando entregador no ${app.nome}…')));
    try {
      final r = await EntregaAppService.chamarEntregador(app, id.toInt(), servico: app.escolheVeiculo ? servico : null);
      if (!mounted) return;
      marcarRegistroEditado(id.toInt());
      await _load(silent: true);
      mostrarRegistroEditado();
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text('Entrega ${app.nome} nº ${r['codigoexterno']} criada (${formatPtBrCurrency(parsePtBrNumber(r['entregavalor']) ?? 0)}).'),
      ));
      final link = r['entregalink']?.toString() ?? '';
      if (link.isNotEmpty && mounted) {
        final atual = _rows.where((x) => x['pedidoid'] == id).firstOrNull ?? row;
        await _enviarLink({...atual, 'entregalink': link});
      }
    } on EntregaAppException catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text(e.mensagem), duration: const Duration(seconds: 8)));
    }
  }

  /// Cancela só a entrega no app: o pedido continua em "Aguardando despachar"
  /// e dá para chamar outro entregador.
  Future<void> _cancelarEntrega(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final app = _appEntrega(row);
    if (id is! num || app == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('Cancelar entrega ${app.nome}?'),
        content: Text(
          'A entrega do pedido nº ${id.toInt()} será cancelada. O pedido continua em '
          '"${PedidoCodigos.statusLabel(PedidoCodigos.statusAguardandoDespachar)}", e você pode chamar outro entregador.'
          '${switch (app) {
            AppEntrega.lalamove => '\n\nO Lalamove só aceita cancelar enquanto procura entregador ou até 5 minutos depois que ele aceita.',
            AppEntrega.uberDirect => '\n\nSe o entregador já aceitou, a Uber Direct pode cobrar taxa de cancelamento.',
          }}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Voltar')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Cancelar entrega')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    String mensagem;
    var duracao = const Duration(seconds: 4);
    try {
      await EntregaAppService.cancelar(app, id.toInt());
      mensagem = 'Pedido nº ${id.toInt()}: entrega cancelada. O pedido continua aguardando despachar.';
    } on EntregaAppException catch (e) {
      mensagem = 'Entrega não cancelada. ${e.mensagem}';
      duracao = const Duration(seconds: 8);
    }
    if (!mounted) return;
    marcarRegistroEditado(id.toInt());
    await _load(silent: true);
    mostrarRegistroEditado();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(mensagem), duration: duracao));
  }

  /// Atualiza status e link da entrega no app.
  Future<void> _atualizarEntrega(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final app = _appEntrega(row);
    if (id is! num || app == null) return;
    try {
      final r = await EntregaAppService.consultar(app, id.toInt());
      if (!mounted) return;
      final entregaStatus = r['entregastatus']?.toString();
      // Entregador já coletou: o pedido saiu da confeitaria → Despachado.
      if (app.coletado(entregaStatus) && row['status']?.toString() == PedidoCodigos.statusAguardandoDespachar) {
        await _gravarStatus(
          id.toInt(),
          {'status': PedidoCodigos.statusDespachado, 'dataenvio': gravarDataHora(DateTime.now())},
          'Entrega: ${app.statusLabel(entregaStatus)}. Pedido nº ${id.toInt()}: ${PedidoCodigos.statusLabel(PedidoCodigos.statusDespachado)}.',
        );
        return;
      }
      marcarRegistroEditado(id.toInt());
      await _load(silent: true);
      mostrarRegistroEditado();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Entrega: ${app.statusLabel(r['entregastatus']?.toString())}.')),
        );
      }
    } on EntregaAppException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.mensagem)));
    }
  }

  /// Abre o WhatsApp com a mensagem e o link de acompanhamento para o cliente.
  Future<void> _enviarLink(Map<String, dynamic> row) async {
    final id = row['pedidoid'];
    final link = row['entregalink']?.toString().trim() ?? '';
    final cli = row['cliente'] as Map?;
    final fone = '${cli?['dddcel'] ?? ''}${cli?['cel'] ?? ''}'.replaceAll(RegExp(r'\D'), '');
    if (id is! num || link.isEmpty) return;
    final nome = (cli?['nome'] ?? '').toString().trim().split(RegExp(r'\s+')).first;
    final texto = 'Olá${nome.isEmpty ? '' : ', $nome'}! Seu pedido nº ${id.toInt()} está a caminho. '
        'Acompanhe a entrega em tempo real: $link';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enviar link ao cliente'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(fone.isEmpty ? 'O cliente não tem celular cadastrado: o WhatsApp abre para você escolher o contato.' : 'Abre o WhatsApp com esta mensagem:'),
            const SizedBox(height: AppSpacing.sm),
            SelectableText(texto, style: Theme.of(ctx).textTheme.bodySmall),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: link));
              if (ctx.mounted) Navigator.of(ctx).pop(false);
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copiado.')));
            },
            child: const Text('Copiar link'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(true),
            icon: const Icon(Icons.send_rounded),
            label: const Text('Abrir WhatsApp'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final destino = fone.isEmpty ? '' : (fone.startsWith('55') && fone.length > 11 ? fone : '55$fone');
    final url = Uri.parse('https://wa.me/$destino?text=${Uri.encodeComponent(texto)}');
    if (!await launchUrl(url, mode: LaunchMode.externalApplication) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível abrir o WhatsApp.')));
    }
  }

  Future<void> _excluir(Map<String, dynamic> row) async {
    final cs = Theme.of(context).colorScheme;
    final id = row['pedidoid'];
    if (id is! num) return;
    // Entregador já chamado no app: excluir deixaria a corrida valendo (e
    // cobrada) sem registro. O cancelamento do pedido cancela a entrega junto.
    final appEntrega = _appEntrega(row);
    if (appEntrega != null && appEntrega.ativa(row['entregastatus']?.toString())) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('O pedido nº ${id.toInt()} tem entrega em andamento no ${appEntrega.nome}. Cancele o pedido em vez de excluir.')),
      );
      return;
    }
    // Já teve cupom fiscal: o banco recusa excluir o pedido, e os kits sairiam
    // antes da recusa. Confere antes de apagar qualquer coisa.
    if (!await cupomPermiteExcluirPedido(context, id.toInt()) || !mounted) return;
    final cliente = nomeClienteDoPedido(row);
    final tipo = row['tipopedido']?.toString();
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir pedido?',
        recordIdentifier: 'Pedido nº ${id.toInt()}${cliente.isEmpty ? '' : ' • $cliente'}',
        message: 'Os kits do pedido também serão excluídos. Para manter o histórico, prefira mudar o status para Cancelado.\n\nEsta ação não poderá ser desfeita.',
        confirmLabel: 'Excluir',
        confirmColor: cs.error,
      ),
    );
    if (ok != true || !mounted) return;
    // Pedido de app (Delivery): a exclusão precisa da senha de um administrador.
    if (tipo == PedidoCodigos.tipoDelivery) {
      final admin = await mostrarAutorizacaoAdmin(
        context,
        titulo: 'Autorizar exclusão',
        texto: 'Pedido de aplicativo: a exclusão do pedido nº ${id.toInt()} precisa ser autorizada por um administrador da empresa.',
        confirmar: 'Excluir',
        empresaId: (row['empresaid'] as num?)?.toInt(),
      );
      if (admin == null || !mounted) return;
    }
    try {
      // As linhas dos comprovantes somem com o pedido; os arquivos, não.
      final comprovantes = (_comprovantes[id.toInt()] ?? 0) == 0
          ? const <PedidoComprovante>[]
          : await PedidoComprovanteService.listar(id.toInt());
      await SupabaseService.delete('pedidokit', filters: {'pedidoid': id});
      await SupabaseService.delete('pedido', filters: {'pedidoid': id});
      await PedidoComprovanteService.removerArquivos([for (final c in comprovantes) c.caminho]);
      if (mounted) await _load(silent: true);
    } catch (e) {
      debugPrint('Pedidos: excluir falhou: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Não foi possível excluir o pedido.')));
    }
  }

  /// Filtro de status em combobox; cada opção mostra quantos pedidos tem, e
  /// ao lado fica a quantidade do filtro escolhido.
  static const _emAndamento = '';

  Widget _filtros(BuildContext context) {
    String rotulo(String label, String? valor) => '$label (${_contar(valor)})';
    final campo = SearchableSelectField<String>(
      options: [
        SearchableOption(value: _emAndamento, label: rotulo('Em andamento', null)),
        for (final st in PedidoCodigos.statusFluxo) SearchableOption(value: st, label: rotulo(PedidoCodigos.statusLabel(st), st)),
        SearchableOption(value: _filtroAReceber, label: rotulo('A receber', _filtroAReceber)),
        SearchableOption(value: _todos, label: rotulo('Todos', _todos)),
      ],
      value: _filtroStatus ?? _emAndamento,
      onChanged: (v) => setState(() => _filtroStatus = v == _emAndamento ? null : v),
      decoration: const InputDecoration(labelText: 'Status'),
    );
    final busca = TextField(
      controller: _buscaCtrl,
      onChanged: (v) => setState(() => _busca = v),
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        labelText: 'Cliente',
        hintText: 'Buscar pelo nome',
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _busca.isEmpty
            ? null
            : IconButton(
                tooltip: 'Limpar busca',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() {
                  _buscaCtrl.clear();
                  _busca = '';
                }),
              ),
      ),
    );
    final n = _filtrados.length;
    final contadorBadge = CountBadge(n == 1 ? '1 pedido' : '$n pedidos');
    final ordenar = IconButton(
      tooltip: _entregaRecentePrimeiro
          ? 'Entrega: mais recente primeiro (toque para inverter)'
          : 'Entrega: mais antiga primeiro (toque para inverter)',
      icon: Icon(_entregaRecentePrimeiro ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded),
      onPressed: () => setState(() => _entregaRecentePrimeiro = !_entregaRecentePrimeiro),
    );
    final contador = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.event_rounded, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ordenar,
        const SizedBox(width: AppSpacing.xs),
        contadorBadge,
      ],
    );
    // No celular (< 600px) a busca vai para a linha de baixo, em largura total.
    if (MediaQuery.sizeOf(context).width < 600) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [Expanded(child: campo), const SizedBox(width: AppSpacing.sm), contador]),
          const SizedBox(height: AppSpacing.sm),
          busca,
        ],
      );
    }
    return Row(
      children: [
        // Até 320px cada campo no computador.
        Flexible(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 320), child: campo)),
        const SizedBox(width: AppSpacing.md),
        Flexible(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 320), child: busca)),
        const SizedBox(width: AppSpacing.sm),
        contador,
      ],
    );
  }

  /// Faixa laranja com os pedidos a receber (Pagar depois ainda não pagos),
  /// em qualquer filtro; tocar nela mostra o filtro "A receber".
  Widget? _avisoAReceber(BuildContext context) {
    final pendentes = _rows.where(_aReceber).toList();
    if (pendentes.isEmpty) return null;
    final valor = pendentes.fold<num>(0, (s, r) => s + _totalDoPedido(r));
    final n = pendentes.length;
    final atrasados = pendentes.where((r) => _diasAtraso(r) != null).length;
    final noFiltro = _filtroStatus == _filtroAReceber;
    final escuro = Theme.of(context).brightness == Brightness.dark;
    final cor = escuro ? AppStatusColors.materiaisActionDark : AppStatusColors.materiaisActionLight;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: cor.withValues(alpha: escuro ? 0.14 : 0.10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: BorderSide(color: cor, width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: noFiltro ? null : () => setState(() => _filtroStatus = _filtroAReceber),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
            child: Row(
              children: [
                Icon(Icons.schedule_rounded, color: cor, size: 20),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: n == 1 ? '1 pedido a receber' : '$n pedidos a receber',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        TextSpan(text: ' • ${formatPtBrCurrency(valor).replaceAll(' ', '\u00A0')}'),
                        if (atrasados > 0)
                          TextSpan(
                            text: ' • ${(atrasados == 1 ? '1 atrasado' : '$atrasados atrasados').replaceAll(' ', '\u00A0')}',
                            style: TextStyle(
                              color: escuro ? AppStatusColors.receberAtrasadoDark : AppStatusColors.receberAtrasadoLight,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                      ],
                    ),
                    style: t.bodyMedium?.copyWith(color: cor),
                  ),
                ),
                if (!noFiltro) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Text('Ver', style: t.labelLarge?.copyWith(color: cor, fontWeight: FontWeight.w700)),
                  Icon(Icons.chevron_right_rounded, color: cor, size: 20),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lista = _filtrados;
    return SafeArea(
      child: Padding(
        padding: AppSpacing.paddingLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(onPressed: () => context.canPop() ? context.pop() : context.go(context.read<AppSessionController>().rotaDoMenu('pedido')), icon: Icon(Icons.arrow_back_rounded, color: cs.onSurface), tooltip: 'Voltar para o menu'),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text('Pedidos', style: AppDestaque.tituloTela(context, Theme.of(context).textTheme.headlineSmall))),
                const AjudaBotao('pedido'),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                const Spacer(),
                StackedListActions(isLoading: _loading, onRefresh: _load, onCreate: _novo),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            if (!_loading && _error == null && _rows.isNotEmpty) ...[
              _filtros(context),
              const SizedBox(height: AppSpacing.sm),
              if (_avisoAReceber(context) case final aviso?) aviso,
            ],
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!),
                              const SizedBox(height: AppSpacing.sm),
                              OutlinedButton(onPressed: _load, child: const Text('Tentar novamente')),
                            ],
                          ),
                        )
                      : lista.isEmpty
                          ? Center(
                              child: Text(
                                _rows.isEmpty
                                    ? 'Nenhum pedido cadastrado. Use "Novo".'
                                    : _busca.trim().isNotEmpty
                                        ? 'Nenhum pedido deste cliente neste filtro.'
                                        : 'Nenhum pedido neste filtro.',
                                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
                              ),
                            )
                          : ListView.separated(
                              itemCount: lista.length,
                              separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.xs),
                              itemBuilder: (context, i) {
                                final row = lista[i];
                                // Todo botão do card marca o pedido: ele fica em
                                // destaque, mesmo se a janela for só fechada.
                                VoidCallback marcando(void Function() acao) => () {
                                      marcarRegistroEditado(row['pedidoid']);
                                      acao();
                                    };
                                return _PedidoCard(
                                  key: chaveDoRegistro(row['pedidoid']),
                                  row: row,
                                  posicao: i + 1,
                                  total: lista.length,
                                  destaque: registroEmDestaque(row['pedidoid']),
                                  onOpen: _abrir,
                                  onDelete: marcando(() => _excluir(row)),
                                  onAvancar: marcando(() => _avancar(row)),
                                  onVoltar: marcando(() => _voltarEtapa(row)),
                                  onCancelar: marcando(() => _cancelar(row)),
                                  onReativar: marcando(() => _reativar(row)),
                                  onReembolso: marcando(() => _registrarReembolso(row)),
                                  onDesfazerReembolso: marcando(() => _desfazerReembolso(row)),
                                  onRecebimento: marcando(() => _registrarRecebimento(row)),
                                  onDesfazerRecebimento: marcando(() => _desfazerRecebimento(row)),
                                  onChamarEntregador: marcando(() => _chamarEntregador(row)),
                                  onCancelarEntrega: marcando(() => _cancelarEntrega(row)),
                                  onAtualizarEntrega: marcando(() => _atualizarEntrega(row)),
                                  onEnviarLink: marcando(() => _enviarLink(row)),
                                  onComprovantes: marcando(() => _abrirComprovantes(row)),
                                  comprovantes: _comprovantes[row['pedidoid']] ?? 0,
                                  nfceAtivo: _nfceAtivo,
                                  nota: _notas[row['pedidoid']],
                                  diasAtraso: _diasAtraso(row),
                                  faltas: _faltas[row['pedidoid']] ?? const [],
                                  // Contexto da lista: marcar recria o card.
                                  onImprimir: marcando(() => abrirImpressaoPedido(this.context, (row['pedidoid'] as num).toInt())),
                                  onComanda: marcando(() => abrirComandaPedido(this.context, (row['pedidoid'] as num).toInt())),
                                  onCupom: marcando(() async {
                                    final id = row['pedidoid'];
                                    if (id is! num) return;
                                    await abrirCupomFiscalPedido(this.context, id.toInt());
                                    // Emitiu, cancelou ou atualizou: o selo do cupom acompanha.
                                    if (mounted) await _load(silent: true);
                                  }),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PedidoCard extends StatelessWidget {
  const _PedidoCard({
    super.key,
    required this.row,
    required this.posicao,
    required this.total,
    required this.destaque,
    required this.onOpen,
    required this.onDelete,
    required this.onAvancar,
    required this.onVoltar,
    required this.onCancelar,
    required this.onReativar,
    required this.onReembolso,
    required this.onDesfazerReembolso,
    required this.onRecebimento,
    required this.onDesfazerRecebimento,
    required this.onChamarEntregador,
    required this.onCancelarEntrega,
    required this.onAtualizarEntrega,
    required this.onEnviarLink,
    required this.onComprovantes,
    this.comprovantes = 0,
    this.nfceAtivo = false,
    this.nota,
    this.diasAtraso,
    this.faltas = const [],
    required this.onCupom,
    required this.onImprimir,
    required this.onComanda,
  });

  final Map<String, dynamic> row;
  final int posicao;
  final int total;
  final bool destaque;
  final void Function(int id) onOpen;
  final VoidCallback onDelete;
  final VoidCallback onAvancar;
  final VoidCallback onVoltar;
  final VoidCallback onCancelar;
  final VoidCallback onReativar;
  final VoidCallback onReembolso;
  final VoidCallback onDesfazerReembolso;
  final VoidCallback onRecebimento;
  final VoidCallback onDesfazerRecebimento;
  final VoidCallback onChamarEntregador;
  final VoidCallback onCancelarEntrega;
  final VoidCallback onAtualizarEntrega;
  final VoidCallback onEnviarLink;
  final VoidCallback onComprovantes;

  /// Quantos comprovantes de pagamento o pedido tem.
  final int comprovantes;
  final bool nfceAtivo;

  /// Último cupom fiscal do pedido (null: nenhum).
  final NotaFiscal? nota;

  /// A receber atrasado: dias desde o despacho (null = em dia).
  final int? diasAtraso;

  /// Confirmado: o que falta no estoque com controle.
  final List<FaltaPedido> faltas;
  final VoidCallback onCupom;
  final VoidCallback onImprimir;
  final VoidCallback onComanda;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final id = row['pedidoid'];
    final cliente = nomeClienteDoPedido(row);
    final status = row['status']?.toString();
    final forma = row['formaentrega']?.toString();
    // Delivery: aplicativo de venda; "Entregador de app": empresa de entrega rápida.
    final entregaRapida = row['entregarapida'] as Map?;
    final appDelivery = (row['empresadelivery'] as Map?)?['delivery'] as Map?;
    final app = ((forma == PedidoCodigos.entregaApp ? entregaRapida : appDelivery)?['nome'] ?? '').toString().trim();
    final codigo = row['codigoexterno']?.toString().trim() ?? '';
    // Entrega por app integrado (Lalamove, Uber Direct): chamar entregador, status e link.
    final appEntrega = forma == PedidoCodigos.entregaApp ? AppEntrega.doNome(app) : null;
    final entregaStatus = row['entregastatus']?.toString();
    final entregaLink = row['entregalink']?.toString().trim() ?? '';
    final entregaValor = parsePtBrNumber(row['entregavalor']);
    final entrega = lerDataHora(row['dataentrega']);
    final dataPedido = lerDataHora(row['datapedido']);
    // Data e hora do despacho (gravada ao sinalizar Despachado).
    final dataDespacho = status == PedidoCodigos.statusDespachado ? lerDataHora(row['dataenvio']) : null;
    final acao = PedidoCodigos.acaoAvancarLabel(status);
    final tipoPedido = row['tipopedido']?.toString();
    // Lápis também no pago e não despachado (edição parcial: data, endereço, observação).
    // Pagar depois: a receber até registrar o pagamento (à parte do status).
    final pagarDepois = row['pagardepois'] == true;
    final dataRecebimento = lerDataHora(row['datarecebimento']);
    final aReceber = PedidoCodigos.aReceber(pagarDepois, row['datarecebimento'], status);
    // Editável por inteiro até embalar só enquanto a receber (recebido = pago).
    final pagarDepoisAberto = pagarDepois && dataRecebimento == null;
    final editavel = PedidoCodigos.podeEditar(status, tipo: tipoPedido, pagarDepois: pagarDepoisAberto) ||
        PedidoCodigos.podeEditarParcial(status, tipo: tipoPedido, pagarDepois: pagarDepoisAberto);

    final totalKits = _totalKits(row);
    final frete = parsePtBrNumber(row['valorfrete']) ?? 0;
    final totalPedido = totalKits + frete;
    // Frete só existe na entrega própria e no entregador de app.
    final comFrete = PedidoCodigos.usaEndereco(forma);
    final anterior = PedidoCodigos.statusAnterior(status, tipo: tipoPedido);
    final cancelado = status == PedidoCodigos.statusCancelado;
    final dataCancelamento = lerDataHora(row['datacancelamento']);
    final motivo = row['motivocancelamento']?.toString().trim() ?? '';
    final reembolso = parsePtBrNumber(row['valorreembolso']);
    final dataReembolso = lerDataHora(row['datareembolso']);
    final statusAntes = row['statuscancelamento']?.toString();
    final podeReativar = PedidoCodigos.podeReativar(status, statusAntes, reembolso);
    final reembolsoPendente = PedidoCodigos.reembolsoPendente(
      status,
      statusAntes,
      reembolso,
      tipo: tipoPedido,
      naoRecebido: pagarDepois && dataRecebimento == null,
    );

    final corStatus = PedidoCodigos.statusColor(context, status);
    final formaTexto = switch (forma) {
      PedidoCodigos.entregaDelivery => [app.isEmpty ? 'Delivery' : app, if (codigo.isNotEmpty) 'nº $codigo'].join(' • '),
      PedidoCodigos.entregaApp => app.isEmpty ? 'Entregador de app' : 'Entregador $app',
      _ => PedidoCodigos.entregaLabel(forma),
    };

    final estreito = MediaQuery.sizeOf(context).width < 600;
    // Entrega por app integrado ainda sem entregador chamado (ou a chamada
    // foi cancelada/expirou): não dá para sinalizar como despachado.
    final aguardaEntregador =
        appEntrega != null && status == PedidoCodigos.statusAguardandoDespachar && appEntrega.podeChamar(entregaStatus);
    final fluxo = <Widget>[
      if (anterior != null)
        AppActionIconButton.voltarEtapa(
          tooltip: 'Voltar para "${PedidoCodigos.statusLabel(anterior)}" (desfazer)',
          onPressed: onVoltar,
        ),
      if (acao != null)
        // App integrado: só despacha depois de chamar o entregador (a coleta
        // costuma marcar Despachado sozinha; o manual é para atraso do app).
        aguardaEntregador
            ? AppActionIconButton.avancarStatus(
                icon: PedidoCodigos.acaoAvancarIcon(status),
                tooltip: 'Chame o entregador ${appEntrega.nome} antes de sinalizar como despachado',
                onPressed: null,
              )
            : AppActionIconButton.avancarStatus(icon: PedidoCodigos.acaoAvancarIcon(status), tooltip: acao, onPressed: onAvancar),
      if (appEntrega != null && status == PedidoCodigos.statusAguardandoDespachar && appEntrega.podeChamar(entregaStatus))
        AppActionIconButton.chamarEntregador(tooltip: 'Chamar entregador ${appEntrega.nome}', onPressed: onChamarEntregador),
      if (appEntrega != null && status == PedidoCodigos.statusAguardandoDespachar && appEntrega.podeCancelarEntrega(entregaStatus))
        AppActionIconButton.cancelarEntrega(
          tooltip: 'Cancelar só a entrega ${appEntrega.nome} (o pedido continua)',
          onPressed: onCancelarEntrega,
        ),
      // Entrega cancelada ou expirada: o link não serve mais.
      if (appEntrega != null && entregaLink.isNotEmpty && status != PedidoCodigos.statusCancelado && !appEntrega.podeChamar(entregaStatus))
        AppActionIconButton.enviarLink(tooltip: 'Enviar ao cliente o link de acompanhamento (WhatsApp)', onPressed: onEnviarLink),
      if (appEntrega != null && entregaStatus != null && codigo.isNotEmpty)
        AppActionIconButton.atualizar(tooltip: 'Atualizar situação da entrega ${appEntrega.nome}', onPressed: onAtualizarEntrega),
      if (aReceber) AppActionIconButton.registrarRecebimento(onPressed: onRecebimento),
      if (pagarDepois && dataRecebimento != null && !cancelado)
        AppActionIconButton.desfazerReembolso(tooltip: 'Desfazer pagamento recebido (volta a ficar a receber)', onPressed: onDesfazerRecebimento),
      if (reembolsoPendente) AppActionIconButton.reembolso(onPressed: onReembolso),
      if (cancelado && reembolso != null) AppActionIconButton.desfazerReembolso(onPressed: onDesfazerReembolso),
      if (podeReativar)
        AppActionIconButton.reativar(
          tooltip: 'Reativar pedido (volta para "${PedidoCodigos.statusLabel(statusAntes)}")',
          onPressed: onReativar,
        ),
      if (PedidoCodigos.podeCancelar(status))
        AppActionIconButton.cancelar(
          tooltip: PedidoCodigos.cancelaComReembolso(status, tipo: tipoPedido, aReceber: aReceber)
              ? 'Cancelar pedido com reembolso ao cliente'
              : 'Cancelar pedido',
          onPressed: onCancelar,
        ),
    ];
    final registro = <Widget>[
      // Comprovante: pedido pago (ou que já tem algum carregado).
      if (PedidoCodigos.foiPago(status, statusAntes) || comprovantes > 0)
        AppActionIconButton.comprovante(quantidade: comprovantes, onPressed: onComprovantes),
      // Pedido para o cliente (kits com preços, sem taxas).
      if (id is num) AppActionIconButton.imprimir(tooltip: 'Imprimir pedido', onPressed: onImprimir),
      // Comanda de embalagem (menos no cancelado).
      if (status != PedidoCodigos.statusCancelado && id is num)
        AppActionIconButton.comanda(onPressed: onComanda),
      // Cupom fiscal (NFC-e): depois de embalado.
      if (nfceAtivo && pedidoPodeTerCupom(status) && id is num)
        AppActionIconButton.cupomFiscal(onPressed: onCupom),
      // Lápis enquanto não pago; depois, olho (só visualização).
      editavel
          ? AppActionIconButton.edit(onPressed: id is num ? () => onOpen(id.toInt()) : null)
          : AppActionIconButton.visualizar(onPressed: id is num ? () => onOpen(id.toInt()) : null),
      // Lixeira só antes do pagamento; depois, cancelar mantém o histórico.
      if (PedidoCodigos.podeExcluir(status, tipo: tipoPedido, pagarDepois: pagarDepoisAberto)) AppActionIconButton.delete(onPressed: onDelete),
    ];

    // Etiquetas: entrega, data prevista, kits e frete; o Total fica à parte.
    final etiquetas = <Widget>[
      // Entregador de app integrado: ícone do veículo escolhido (moto, carro…).
      // Com entrega (própria ou app), o frete cobrado vai no mesmo selo.
      _Chip(
        icon: appEntrega != null ? AppEntrega.servicoIcon(row['entregaservico']?.toString()) : PedidoCodigos.entregaIcon(forma),
        // Espaços não separáveis: "Frete R$ 0,00" não se divide ao quebrar a linha.
        texto: comFrete ? '$formaTexto • ${'Frete ${formatPtBrCurrency(frete)}'.replaceAll(' ', '\u00A0')}' : formaTexto,
        // Celular: quebra em duas linhas em vez de cortar o valor do frete.
        maxLinhas: 2,
      ),
      // Data e hora previstas da entrega (ou da retirada).
      if (entrega != null)
        _Chip(
          icon: Icons.event_rounded,
          texto: '${forma == PedidoCodigos.entregaRetirada ? 'Retirada' : 'Entrega'} ${formatarDataHoraBr(entrega)}',
        ),
      // Valor dos kits (o frete fica no selo da entrega).
      _Chip(icon: Icons.card_giftcard_rounded, texto: 'Kits ${formatPtBrCurrency(totalKits)}'),
      // A situação da entrega fica num selo abaixo do status do pedido.
      if (appEntrega != null && entregaStatus != null && entregaValor != null && !appEntrega.podeChamar(entregaStatus))
        _Chip(icon: Icons.delivery_dining_rounded, texto: 'Custo ${appEntrega.nome} ${formatPtBrCurrency(entregaValor)}'),
      if (comprovantes > 0)
        _Chip(
          icon: Icons.task_rounded,
          texto: comprovantes == 1 ? 'Comprovante de pagamento carregado' : '$comprovantes comprovantes de pagamento carregados',
          maxLinhas: 2,
        ),
    ];
    final chipTotal = _Chip(icon: Icons.payments_rounded, texto: 'Total ${formatPtBrCurrency(totalPedido)}', forte: true, total: true);
    // Cancelado: data, reembolso e motivo.
    final Widget? cancelamento = cancelado && (dataCancelamento != null || motivo.isNotEmpty || reembolso != null)
        ? Text(
            [
              if (dataCancelamento != null) 'Cancelado em ${formatarDataHoraBr(dataCancelamento)}',
              if (reembolso != null)
                'Reembolso ${formatPtBrCurrency(reembolso)}${dataReembolso == null ? '' : ' em ${formatarDataBr(dataReembolso)}'}',
              if (motivo.isNotEmpty) 'Motivo: $motivo',
            ].join(' • '),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontStyle: FontStyle.italic),
          )
        : null;

    // Observação do pedido (recado no cartão, instruções de entrega), quando houver.
    final obs = row['observacao']?.toString().trim() ?? '';
    final corObs = Theme.of(context).brightness == Brightness.dark ? AppStatusColors.observacaoDark : AppStatusColors.observacaoLight;
    final Widget? observacao = obs.isEmpty
        ? null
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(Icons.notes_rounded, size: 16, color: corObs),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  'Observação: $obs',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodySmall?.copyWith(color: corObs, fontStyle: FontStyle.italic),
                ),
              ),
            ],
          );

    final nome = Text(
      'Nº ${id is num ? id.toInt() : ''}${cliente.isEmpty ? '' : ' • $cliente'}',
      style: AppDestaque.nomeRegistro(context, t.titleSmall, fontWeight: FontWeight.w700),
    );
    final seloStatus = _Selo(
      icon: PedidoCodigos.statusIcon(status),
      // Despachado: data e hora do despacho no próprio selo.
      texto: dataDespacho == null
          ? PedidoCodigos.statusLabel(status)
          : '${PedidoCodigos.statusLabel(status)} • ${formatarDataHoraBr(dataDespacho).replaceAll(' ', '\u00A0')}',
      cor: corStatus,
      preenchimento: PedidoCodigos.statusPreenchimento(status),
    );
    final escuro = Theme.of(context).brightness == Brightness.dark;
    final corAtraso = escuro ? AppStatusColors.receberAtrasadoDark : AppStatusColors.receberAtrasadoLight;
    // Situação da entrega no app integrado, logo abaixo do status do pedido:
    // azul em andamento, verde entregue, vermelho quando não deu certo.
    final Widget? seloEntrega = appEntrega != null && entregaStatus != null && entregaStatus.trim().isNotEmpty
        ? _Selo(
            icon: Icons.delivery_dining_rounded,
            texto: appEntrega.statusLabel(entregaStatus),
            cor: appEntrega.ativa(entregaStatus)
                ? (escuro ? const Color(0xFF64B5F6) : const Color(0xFF1565C0))
                : appEntrega.coletado(entregaStatus)
                    ? PedidoCodigos.statusColor(context, PedidoCodigos.statusDespachado)
                    : cs.error,
          )
        : null;
    // Cancelado: em que status estava.
    final Widget? seloAntes = cancelado && statusAntes != null
        ? _Selo(
            icon: PedidoCodigos.statusIcon(statusAntes),
            texto: 'Estava em: ${PedidoCodigos.statusLabel(statusAntes)}',
            cor: cs.onSurfaceVariant,
          )
        : null;
    // Logo abaixo do status: reembolso (feito ou pendente) e entrega.
    final selosAbaixo = <Widget>[
      if (status == PedidoCodigos.statusAguardandoEmbalar && faltas.isNotEmpty) SeloFaltaEstoque(faltas),
      if (cancelado && (reembolso ?? 0) > 0)
        _Selo(
          icon: Icons.currency_exchange_rounded,
          texto: 'Pedido reembolsado',
          cor: PedidoCodigos.statusColor(context, PedidoCodigos.statusDespachado),
        ),
      if (reembolsoPendente)
        _Selo(
          icon: Icons.currency_exchange_rounded,
          texto: 'Reembolso pendente',
          cor: escuro ? AppStatusColors.materiaisActionDark : AppStatusColors.materiaisActionLight,
        ),
      // Pagar depois: a receber (laranja) até registrar o pagamento; vermelho
      // quando passou do prazo de atraso das Configurações.
      if (aReceber)
        diasAtraso != null
            ? _Selo(
                icon: Icons.warning_amber_rounded,
                texto: 'A receber • atrasado há $diasAtraso ${diasAtraso == 1 ? 'dia' : 'dias'}',
                cor: corAtraso,
                preenchimento: 1,
              )
            : _Selo(
                icon: Icons.schedule_rounded,
                texto: 'A receber',
                cor: escuro ? AppStatusColors.materiaisActionDark : AppStatusColors.materiaisActionLight,
              ),
      if (pagarDepois && dataRecebimento != null && !cancelado)
        _Selo(
          icon: Icons.price_check_rounded,
          texto: 'Recebido em ${formatarDataBr(dataRecebimento)}',
          cor: PedidoCodigos.statusColor(context, PedidoCodigos.statusDespachado),
        ),
      if (seloEntrega != null) seloEntrega,
      // Cupom fiscal: aguardando a SEFAZ (azul) ou autorizado (verde).
      if (nfceAtivo && nota != null && nota!.processando && !cancelado)
        _Selo(
          icon: Icons.hourglass_top_rounded,
          texto: 'Cupom aguardando autorização',
          cor: escuro ? const Color(0xFF64B5F6) : const Color(0xFF1565C0),
        ),
      if (nfceAtivo && nota != null && nota!.autorizada)
        _Selo(
          icon: Icons.receipt_rounded,
          texto: 'Cupom autorizado${nota!.homologacao ? ' (homologação)' : ''}',
          cor: PedidoCodigos.statusColor(context, PedidoCodigos.statusDespachado),
        ),
    ];
    final qtdKits = _qtdKits(row);
    final qtdKitsTexto = formatPtBrMoney(qtdKits).replaceFirst(RegExp(r',0+$'), '');
    final dados = <Widget>[
      if (dataPedido != null) ...[
        const SizedBox(height: 2),
        Text(
          'Pedido em ${formatarDataHoraBr(dataPedido)}',
          style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
      const SizedBox(height: 2),
      Text(
        'Total de kits do pedido: ${qtdKits == 1 ? '1 kit' : '$qtdKitsTexto kits'}',
        style: t.bodySmall?.copyWith(color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
      ),
    ];

    return InkWell(
      onTap: id is num ? () => onOpen(id.toInt()) : null,
      borderRadius: BorderRadius.circular(AppRadius.xl),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 400),
        decoration: diasAtraso != null && !destaque
            ? registroCardDecoration(context).copyWith(border: Border.all(color: corAtraso, width: 2))
            : registroCardDecoration(context, destaque: destaque),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LayoutBuilder(
                          builder: (context, limites) {
                            // Com espaço, os selos ficam um embaixo do outro, ao lado
                            // do nome e das datas.
                            if (selosAbaixo.isNotEmpty && limites.maxWidth >= 420) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Flexible(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [nome, ...dados],
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Flexible(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          spacing: AppSpacing.sm,
                                          runSpacing: 4,
                                          children: [seloStatus, if (seloAntes != null) seloAntes],
                                        ),
                                        for (final selo in selosAbaixo) ...[const SizedBox(height: 4), selo],
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: AppSpacing.sm,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [nome, seloStatus, if (seloAntes != null && selosAbaixo.isEmpty) seloAntes],
                                ),
                                for (final selo in [...selosAbaixo, if (seloAntes != null && selosAbaixo.isNotEmpty) seloAntes]) ...[
                                  const SizedBox(height: 4),
                                  selo,
                                ],
                                ...dados,
                              ],
                            );
                          },
                        ),
                        // Celular: etiquetas aqui, ao lado dos ícones, uma embaixo da outra.
                        if (estreito) ...[
                          const SizedBox(height: AppSpacing.xs),
                          Wrap(
                            spacing: AppSpacing.xs,
                            runSpacing: AppSpacing.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [...etiquetas, chipTotal],
                          ),
                          if (cancelamento != null) ...[const SizedBox(height: AppSpacing.xs), cancelamento],
                          if (observacao != null) ...[const SizedBox(height: AppSpacing.xs), observacao],
                        ],
                      ],
                    ),
                  ),
                  AcoesComPosicao(
                    posicao: posicao,
                    total: total,
                    acoes: [
                      // No celular, os ícones vão em linhas de dois (fluxo primeiro)
                      // para não espremer o card.
                      if (estreito && fluxo.length + registro.length > 2)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final (i, linha) in _emLinhas([...fluxo, ...registro], 2).indexed) ...[
                              if (i > 0) const SizedBox(height: 4),
                              Row(mainAxisSize: MainAxisSize.min, children: _comEspaco(linha)),
                            ],
                          ],
                        )
                      else
                        ..._comEspaco([...fluxo, ...registro]),
                    ],
                  ),
                ],
              ),
              // Computador: etiquetas numa linha com a largura do card e o
              // Total à direita, embaixo dos ícones.
              if (!estreito) ...[
                const SizedBox(height: AppSpacing.xs),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: AppSpacing.xs,
                        runSpacing: AppSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: etiquetas,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    chipTotal,
                  ],
                ),
                if (cancelamento != null) ...[const SizedBox(height: AppSpacing.xs), cancelamento],
                if (observacao != null) ...[const SizedBox(height: AppSpacing.xs), observacao],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Etiqueta de uma linha do card do pedido (entrega, valor).
class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.texto, this.forte = false, this.total = false, this.maxLinhas = 1});

  final IconData icon;
  final String texto;
  final bool forte;

  /// Total do pedido: borda padrão dos totais calculados do app.
  final bool total;

  /// Textos longos quebram a linha no celular em vez de cortar.
  final int maxLinhas;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: total
            ? Border.all(color: AppStatusColors.totalCalculadoBorder, width: AppStatusColors.totalCalculadoBorderWidth)
            : Border.all(color: cs.outline.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: cs.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              texto,
              maxLines: maxLinhas,
              overflow: TextOverflow.ellipsis,
              style: t.bodySmall?.copyWith(
                color: forte ? cs.onSurface : cs.onSurfaceVariant,
                fontWeight: forte ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Valor dos kits do pedido: soma de quantidade × preço.
num _totalKits(Map<String, dynamic> row) {
  num total = 0;
  for (final k in (row['pedidokit'] as List? ?? const [])) {
    if (k is! Map) continue;
    total += (parsePtBrNumber(k['quantidade']) ?? 0) * (parsePtBrNumber(k['precounitario']) ?? 0);
  }
  return total;
}

/// Quantidade de kits do pedido: soma das quantidades.
num _qtdKits(Map<String, dynamic> row) {
  num total = 0;
  for (final k in (row['pedidokit'] as List? ?? const [])) {
    if (k is Map) total += parsePtBrNumber(k['quantidade']) ?? 0;
  }
  return total;
}

/// Total do pedido: kits + frete.
num _totalDoPedido(Map<String, dynamic> row) => _totalKits(row) + (parsePtBrNumber(row['valorfrete']) ?? 0);

/// Divide [itens] em linhas de no máximo [porLinha].
List<List<Widget>> _emLinhas(List<Widget> itens, int porLinha) => [
      for (var i = 0; i < itens.length; i += porLinha) itens.sublist(i, i + porLinha > itens.length ? itens.length : i + porLinha),
    ];

/// Botões lado a lado com 4px entre eles.
List<Widget> _comEspaco(List<Widget> botoes) => [
      for (var i = 0; i < botoes.length; i++) ...[
        if (i > 0) const SizedBox(width: 4),
        botoes[i],
      ],
    ];

/// Selo pequeno com ícone e texto (status do pedido e avisos).
class _Selo extends StatelessWidget {
  const _Selo({required this.icon, required this.texto, required this.cor, this.preenchimento = 0.12});

  final IconData icon;
  final String texto;
  final Color cor;

  /// Fundo: 0 = só contorno; 1 = sólido com texto branco (status mais urgente).
  final double preenchimento;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final solido = preenchimento >= 1;
    // Sólido: escurece um pouco no tema escuro para o texto branco ter contraste.
    final fundo = solido
        ? (Theme.of(context).brightness == Brightness.dark ? Color.lerp(cor, Colors.black, 0.25)! : cor)
        : cor.withValues(alpha: preenchimento);
    final corTexto = solido ? Colors.white : cor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: fundo,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: solido ? fundo : cor.withValues(alpha: 0.6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: corTexto),
          const SizedBox(width: 4),
          Flexible(child: Text(texto, style: t.labelSmall?.copyWith(color: corTexto, fontWeight: FontWeight.w700))),
        ],
      ),
    );
  }
}

/// Aviso ao chamar o entregador quando a entrega prevista ainda está longe.
class _AvisoEntregaLonge extends StatelessWidget {
  const _AvisoEntregaLonge({required this.prevista});
  final DateTime prevista;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Container(
      padding: AppSpacing.paddingMd,
      decoration: BoxDecoration(
        color: cs.errorContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: cs.error.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.event_busy_rounded, color: cs.onErrorContainer),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'A entrega está prevista para ${formatarDataHoraBr(prevista)}, mas o entregador será chamado para AGORA.',
              style: t.bodyMedium?.copyWith(color: cs.onErrorContainer, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
