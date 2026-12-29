import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/pedido_comprovante_service.dart';
import 'package:bakepro/services/encomenda_imagem_service.dart';
import 'package:bakepro/services/geocoding_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';

/// Arredonda em centavos.
num centavos(num v) => (v * 100).round() / 100;

/// "50%" ou "33,5%".
String formatarPercentual(num p) {
  final v = p.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
  return '${v.replaceAll('.', ',')}%';
}

/// Rótulos e regras de status da encomenda (pedido tipo E):
/// O → A → E → D → X, ou C. O significado de A e E muda em relação ao pedido.
class EncomendaCodigos {
  EncomendaCodigos._();

  static const orcamento = PedidoCodigos.statusOrcamento;
  static const aguardandoSinal = PedidoCodigos.statusAguardandoPagamento;
  static const confirmada = PedidoCodigos.statusAguardandoEmbalar;
  static const aguardandoDespachar = PedidoCodigos.statusAguardandoDespachar;
  static const despachada = PedidoCodigos.statusDespachado;
  static const cancelada = PedidoCodigos.statusCancelado;

  static const List<String> fluxo = [orcamento, aguardandoSinal, confirmada, aguardandoDespachar, despachada, cancelada];

  static const pagSinal = 'S';
  static const pagParcela = 'P';
  static const pagQuitacao = 'Q';

  static String statusLabel(String? c) => switch (c) {
        orcamento => 'Orçamento',
        aguardandoSinal => 'Aguardando sinal',
        confirmada => 'Confirmada',
        aguardandoDespachar => 'Aguardando despachar',
        despachada => 'Despachada',
        cancelada => 'Cancelada',
        _ => c ?? '',
      };

  static IconData statusIcon(String? c) => switch (c) {
        orcamento => Icons.request_quote_rounded,
        confirmada => Icons.event_available_rounded,
        _ => PedidoCodigos.statusIcon(c),
      };

  static Color statusColor(BuildContext context, String? c) {
    if (c != orcamento) return PedidoCodigos.statusColor(context, c);
    return Theme.of(context).brightness == Brightness.dark ? const Color(0xFFCE93D8) : const Color(0xFF7B1FA2);
  }

  static String pagamentoTipoLabel(String? c) => switch (c) {
        pagSinal => 'Sinal',
        pagParcela => 'Parcela',
        pagQuitacao => 'Saldo',
        _ => c ?? '',
      };

  /// Itens, valores e pagamentos mudam até a encomenda ser embalada.
  static bool podeEditar(String? status) => status == null || status == orcamento || status == aguardandoSinal || status == confirmada;

  static bool podeCancelar(String? s) => s == orcamento || PedidoCodigos.podeCancelar(s);

  /// Já aceita pelo cliente e não cancelada: ocupa vaga na agenda.
  static bool ocupaAgenda(String? s) => s != null && s != orcamento && s != cancelada;
}

/// Tipo de encomenda com as regras do cadastro (tabela `tipoencomenda`).
class TipoEncomenda {
  TipoEncomenda.deRow(Map<String, dynamic> r)
      : id = (r['tipoencomendaid'] as num).toInt(),
        nome = (r['nome'] ?? '').toString(),
        ativo = r['status']?.toString().trim() != 'I',
        sinalMinimo = parsePtBrNumber(r['percentualsinalminimo']) ?? 0,
        sinalSugerido = parsePtBrNumber(r['percentualsinalsugerido']) ?? 0,
        antecedencia = _int(r['antecedenciaminimadias']),
        validadeOrcamento = _int(r['validadeorcamentodias']),
        diasQuitacao = _int(r['diasquitacaosaldo']),
        diasCancelamento = _int(r['diascancelamento']),
        retencao = parsePtBrNumber(r['percentualretencao']) ?? 0;

  final int id;
  final String nome;
  final bool ativo;
  final num sinalMinimo;
  final num sinalSugerido;
  final int antecedencia;
  final int validadeOrcamento;
  final int diasQuitacao;
  final int diasCancelamento;
  final num retencao;

  static int _int(Object? v) => (parsePtBrNumber(v) ?? 0).toInt();
}

/// Um pagamento previsto (ainda sem id) do plano da encomenda.
typedef PagamentoPrevisto = ({String tipo, num valor, DateTime vencimento});

/// Contas da encomenda. Total, recebido e saldo são calculados, não gravados.
class EncomendaContas {
  EncomendaContas._();

  /// Quanto é o sinal de [percentual]% sobre [total].
  static num sinal(num total, num percentual) => centavos(total * percentual / 100);

  /// O que falta receber, dividido em sinal e saldo, descontado o que já foi
  /// recebido ([sinalRecebido] e [recebido], este com o sinal dentro).
  static List<PagamentoPrevisto> plano({
    required num total,
    required num percentualSinal,
    required num sinalRecebido,
    required num recebido,
    required DateTime vencimentoSinal,
    required DateTime vencimentoSaldo,
  }) {
    var falta = centavos(total - recebido);
    if (falta <= 0) return const [];
    var faltaSinal = centavos(sinal(total, percentualSinal) - sinalRecebido);
    if (faltaSinal > falta) faltaSinal = falta;
    if (faltaSinal < 0) faltaSinal = 0;
    falta = centavos(falta - faltaSinal);
    return [
      if (faltaSinal > 0) (tipo: EncomendaCodigos.pagSinal, valor: faltaSinal, vencimento: vencimentoSinal),
      if (falta > 0) (tipo: EncomendaCodigos.pagQuitacao, valor: falta, vencimento: vencimentoSaldo),
    ];
  }

  /// Cancelando em [hoje], ainda está no prazo combinado? Sem data de entrega
  /// não há como estar fora do prazo.
  static bool dentroDoPrazo(DateTime? entrega, int diasCancelamento, DateTime hoje) {
    if (entrega == null) return true;
    return diasAte(entrega, hoje) >= diasCancelamento;
  }

  /// Dias de calendário de [hoje] até [data].
  static int diasAte(DateTime data, DateTime hoje) =>
      DateTime.utc(data.year, data.month, data.day).difference(DateTime.utc(hoje.year, hoje.month, hoje.day)).inDays;

  /// Devolução pela regra combinada: no prazo, tudo; fora dele, o recebido
  /// menos a retenção (% do sinal recebido).
  static num devolucao({required num recebido, required num sinalRecebido, required bool noPrazo, required num percentualRetencao}) {
    if (noPrazo) return centavos(recebido);
    final fica = centavos(sinalRecebido * percentualRetencao / 100);
    return centavos(recebido - fica).clamp(0, double.infinity);
  }
}

/// Endereço do local do evento, com o ponto do mapa (colunas de `encomenda`).
class LocalEvento {
  const LocalEvento({
    this.cep = '',
    this.logradouro = '',
    this.numero = '',
    this.complemento = '',
    this.bairro = '',
    this.cidade = '',
    this.ufId,
    this.uf = '',
    this.observacao = '',
    this.latitude,
    this.longitude,
    this.precisao,
  });

  factory LocalEvento.deRow(Map<String, dynamic> d) {
    String t(String c) => (d[c] ?? '').toString().trim();
    final lat = t('latitude'), lon = t('longitude');
    final ponto = lat.isNotEmpty && lon.isNotEmpty;
    return LocalEvento(
      cep: t('cep'),
      logradouro: t('logradouro'),
      numero: t('numero'),
      complemento: t('complemento'),
      bairro: t('bairro'),
      cidade: t('cidade'),
      ufId: (d['ufid'] as num?)?.toInt(),
      uf: ((d['uf'] as Map?)?['sigla'] ?? '').toString().trim(),
      observacao: t('observacaolocal'),
      latitude: ponto ? lat : null,
      longitude: ponto ? lon : null,
      precisao: _precisoes.entries.where((e) => e.value == t('precisaolocalizacao')).firstOrNull?.key,
    );
  }

  /// Só dígitos.
  final String cep;
  final String logradouro;
  final String numero;
  final String complemento;
  final String bairro;
  final String cidade;
  final int? ufId;
  final String uf;

  /// Ponto de referência, portão, horário de montagem...
  final String observacao;
  final String? latitude;
  final String? longitude;
  final GeoPrecisao? precisao;

  static const _precisoes = {GeoPrecisao.endereco: 'E', GeoPrecisao.rua: 'R', GeoPrecisao.cep: 'C', GeoPrecisao.cidade: 'M'};

  bool get semEndereco => [cep, logradouro, numero, complemento, bairro, cidade].every((s) => s.isEmpty);
  bool get vazio => semEndereco && observacao.isEmpty;
  bool get temPonto => latitude != null && longitude != null;

  /// O que define o ponto no mapa: mudou, tem de localizar de novo.
  String get assinaturaMapa => [cep, logradouro, numero, bairro, cidade, uf].join('|').toLowerCase();

  String get assinatura => [assinaturaMapa, complemento, observacao, ufId, latitude, longitude].join('|');

  LocalEvento comPonto(String? latitude, String? longitude, GeoPrecisao? precisao) => LocalEvento(
        cep: cep,
        logradouro: logradouro,
        numero: numero,
        complemento: complemento,
        bairro: bairro,
        cidade: cidade,
        ufId: ufId,
        uf: uf,
        observacao: observacao,
        latitude: latitude,
        longitude: longitude,
        precisao: precisao,
      );

  /// "Rua das Flores, 10 - Sala 2 • Centro • Itu/SP".
  String get resumo => [
        [
          [logradouro, numero].where((s) => s.isNotEmpty).join(', '),
          complemento,
        ].where((s) => s.isNotEmpty).join(' - '),
        bairro,
        [cidade, uf].where((s) => s.isNotEmpty).join('/'),
      ].where((s) => s.isNotEmpty).join(' • ');

  /// Colunas de `encomenda`; o vazio grava null.
  Map<String, dynamic> get colunas {
    String? n(String s) => s.isEmpty ? null : s;
    return {
      'cep': n(cep),
      'logradouro': n(logradouro),
      'numero': n(numero),
      'complemento': n(complemento),
      'bairro': n(bairro),
      'cidade': n(cidade),
      'ufid': semEndereco ? null : ufId,
      'observacaolocal': n(observacao),
      'latitude': latitude,
      'longitude': longitude,
      'precisaolocalizacao': temPonto ? _precisoes[precisao] : null,
    };
  }
}

/// Encomenda lida do banco, com os totais calculados.
class Encomenda {
  Encomenda.deRow(this.row) : dados = _um(row['encomenda']) ?? const {};

  /// Linha de `pedido`, com as ligações de [EncomendaService.select].
  final Map<String, dynamic> row;

  /// Linha de `encomenda`.
  final Map<String, dynamic> dados;

  int get id => (row['pedidoid'] as num).toInt();
  int get empresaId => (row['empresaid'] as num).toInt();
  String? get status => row['status']?.toString();
  String get cliente => nomeClienteDoPedido(row);
  DateTime? get entrega => lerDataHora(row['dataentrega']);
  String get evento => (dados['nomeevento'] ?? '').toString().trim();
  LocalEvento get localEvento => LocalEvento.deRow(dados);

  /// Entrega própria sem endereço do cliente = entrega no local do evento.
  bool get entregaNoEvento => row['formaentrega'] == PedidoCodigos.entregaPropria && row['clienteenderecoid'] == null;
  int? get tipoId => (dados['tipoencomendaid'] as num?)?.toInt();
  String get tipoNome => ((dados['tipoencomenda'] as Map?)?['nome'] ?? '').toString();
  int get diasCancelamento => (parsePtBrNumber(dados['diascancelamento']) ?? 0).toInt();
  num get retencao => parsePtBrNumber(dados['percentualretencao']) ?? 0;

  List<Map<String, dynamic>> get produtos => _lista('pedidoproduto');
  List<Map<String, dynamic>> get kits => _lista('pedidokit');
  List<Map<String, dynamic>> get adicionais => _lista('pedidoadicional');
  List<Map<String, dynamic>> get pagamentos => _lista('pedidopagamento')
    ..sort((a, b) {
      final c = '${a['datavencimento']}'.compareTo('${b['datavencimento']}');
      return c != 0 ? c : (a['pedidopagamentoid'] as num).compareTo(b['pedidopagamentoid'] as num);
    });

  num get frete => parsePtBrNumber(row['valorfrete']) ?? 0;
  num get desconto => parsePtBrNumber(dados['valordesconto']) ?? 0;
  num get subtotal => _soma(produtos) + _soma(kits) + _soma(adicionais);
  num get total => centavos(subtotal + frete - desconto);

  num get recebido => _pagos((_) => true);
  num get sinalRecebido => _pagos((p) => p['tipo'] == EncomendaCodigos.pagSinal);
  num get saldo => centavos(total - recebido);

  num? get valorReembolso => parsePtBrNumber(row['valorreembolso']);
  bool get cancelada => status == EncomendaCodigos.cancelada;

  /// Cancelada com dinheiro do cliente e sem a devolução registrada.
  bool get devolucaoPendente => cancelada && recebido > 0 && valorReembolso == null;

  /// Aceita, mas o sinal ainda não entrou todo.
  bool get sinalPendente => status == EncomendaCodigos.aguardandoSinal;

  /// Algum pagamento combinado passou da data (orçamento não conta).
  bool saldoVencido(DateTime hoje) {
    if (!EncomendaCodigos.ocupaAgenda(status) || saldo <= 0) return false;
    return pagamentos.any((p) {
      if (p['datapagamento'] != null || p['tipo'] == EncomendaCodigos.pagSinal) return false;
      final v = lerDataHora(p['datavencimento']);
      return v != null && EncomendaContas.diasAte(v, hoje) < 0;
    });
  }

  /// Orçamento com a validade vencida.
  bool orcamentoVencido(DateTime hoje) {
    final v = lerDataHora(dados['datavalidadeorcamento']);
    return status == EncomendaCodigos.orcamento && v != null && EncomendaContas.diasAte(v, hoje) < 0;
  }

  num _pagos(bool Function(Map<String, dynamic>) onde) => centavos(pagamentos
      .where((p) => p['datapagamento'] != null && onde(p))
      .fold<num>(0, (s, p) => s + (parsePtBrNumber(p['valor']) ?? 0)));

  static num _soma(List<Map<String, dynamic>> l) =>
      l.fold<num>(0, (s, r) => s + centavos((parsePtBrNumber(r['quantidade']) ?? 0) * (parsePtBrNumber(r['precounitario']) ?? 0)));

  List<Map<String, dynamic>> _lista(String tabela) => [
        for (final r in (row[tabela] as List? ?? const []))
          if (r is Map) Map<String, dynamic>.from(r),
      ];

  /// A ligação 1 para 1 pode vir como objeto ou como lista de um.
  static Map<String, dynamic>? _um(Object? v) {
    final m = v is List ? v.firstOrNull : v;
    return m is Map ? Map<String, dynamic>.from(m) : null;
  }
}

/// Dia da agenda: limite próprio (`agendaencomenda`) ou o das Configurações.
class DiaAgenda {
  const DiaAgenda({required this.limite, this.motivo, this.proprio = false});

  /// 0 = bloqueado.
  final int limite;
  final String? motivo;

  /// Tem linha em `agendaencomenda`.
  final bool proprio;

  bool get bloqueado => limite == 0;
}

/// Leituras e mudanças de status das encomendas.
class EncomendaService {
  EncomendaService._();

  /// O nome das ligações vai explícito: há mais de um caminho entre `pedido` e
  /// as filhas (o adicional também aponta para o produto, por exemplo).
  static const select = '*, cliente:clienteid(nome,dddcel,cel), '
      'entregarapida:entregarapidaid(nome), '
      'encomenda!fk_encomenda_pedido(*, tipoencomenda:tipoencomendaid(nome), uf:ufid(sigla)), '
      'pedidokit(pedidokitid,kitid,quantidade,precounitario,personalizacao,kit:kitid(nome)), '
      'pedidoproduto!fk_pedidoproduto_pedido(pedidoprodutoid,produtoid,quantidade,precounitario,personalizacao,produto:produtoid(nome)), '
      'pedidoadicional!fk_pedidoadicional_pedido(pedidoadicionalid,pedidoprodutoid,itemid,descricao,quantidade,custounitario,precounitario), '
      'pedidopagamento!fk_pedidopagamento_pedido(*)';

  /// Encomendas da empresa (null = todas), das mais novas para as mais antigas.
  /// Com [de] e [ate], só as entregas desses dias.
  static Future<List<Encomenda>> listar(int? empresaId, {DateTime? de, DateTime? ate}) async {
    var q = SupabaseConfig.client.from('pedido').select(select).eq('tipopedido', PedidoCodigos.tipoEncomenda);
    if (empresaId != null) q = q.eq('empresaid', empresaId);
    if (de != null) q = q.gte('dataentrega', gravarDataHora(DateTime(de.year, de.month, de.day)));
    if (ate != null) q = q.lt('dataentrega', gravarDataHora(DateTime(ate.year, ate.month, ate.day + 1)));
    final rows = await q.order('pedidoid', ascending: false).limit(500);
    return [for (final r in rows) Encomenda.deRow(r)];
  }

  static Future<Encomenda?> carregar(int pedidoId) async {
    final row = await SupabaseConfig.client.from('pedido').select(select).eq('pedidoid', pedidoId).maybeSingle();
    return row == null ? null : Encomenda.deRow(row);
  }

  static Future<List<TipoEncomenda>> tipos(int empresaId) async {
    final rows = await SupabaseService.select('tipoencomenda', filters: {'empresaid': empresaId}, orderBy: 'nome');
    return [for (final r in rows) TipoEncomenda.deRow(r)];
  }

  // Agenda ---------------------------------------------------------------------

  static String chaveDia(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Dias com limite próprio ou bloqueados entre [de] e [ate], por [chaveDia].
  static Future<Map<String, DiaAgenda>> diasProprios(int empresaId, DateTime de, DateTime ate) async {
    final rows = await SupabaseConfig.client
        .from('agendaencomenda')
        .select('data,limite,motivo')
        .eq('empresaid', empresaId)
        .gte('data', chaveDia(de))
        .lte('data', chaveDia(ate));
    return {
      for (final r in rows)
        r['data'].toString().substring(0, 10): DiaAgenda(
          limite: (r['limite'] as num?)?.toInt() ?? 0,
          motivo: r['motivo']?.toString(),
          proprio: true,
        ),
    };
  }

  static Future<void> gravarDia(int empresaId, DateTime dia, {required int limite, String? motivo}) =>
      SupabaseConfig.client.from('agendaencomenda').upsert(
        {'empresaid': empresaId, 'data': chaveDia(dia), 'limite': limite, 'motivo': motivo},
        onConflict: 'empresaid,data',
      );

  /// Volta o dia para o limite das Configurações.
  static Future<void> limparDia(int empresaId, DateTime dia) =>
      SupabaseService.delete('agendaencomenda', filters: {'empresaid': empresaId, 'data': chaveDia(dia)});

  /// Situação do dia [dia] para mais uma encomenda: quantas já estão aceitas
  /// (sem contar o pedido [exceto]) e o limite.
  static Future<({int ocupadas, DiaAgenda dia})> situacaoDoDia(int empresaId, DateTime dia, {int? exceto}) async {
    final proprios = await diasProprios(empresaId, dia, dia);
    final rows = await SupabaseConfig.client
        .from('pedido')
        .select('pedidoid,status')
        .eq('empresaid', empresaId)
        .eq('tipopedido', PedidoCodigos.tipoEncomenda)
        .gte('dataentrega', gravarDataHora(DateTime(dia.year, dia.month, dia.day)))
        .lt('dataentrega', gravarDataHora(DateTime(dia.year, dia.month, dia.day + 1)));
    return (
      ocupadas: rows.where((r) => r['pedidoid'] != exceto && EncomendaCodigos.ocupaAgenda(r['status']?.toString())).length,
      dia: proprios[chaveDia(dia)] ?? DiaAgenda(limite: await ConfiguracaoService.lerEncomendaLimiteDia(empresaId)),
    );
  }

  /// Avisos que não impedem a encomenda: prazo curto, dia bloqueado ou cheio.
  static List<String> avisosDaEntrega(DateTime entrega, {String? status, TipoEncomenda? tipo, ({int ocupadas, DiaAgenda dia})? situacao}) {
    final dias = EncomendaContas.diasAte(entrega, DateTime.now());
    return [
      if (dias < 0)
        'A data de entrega já passou.'
      else if (tipo != null && status != EncomendaCodigos.confirmada && dias < tipo.antecedencia)
        '${dias == 0 ? 'Entrega hoje' : 'Entrega em $dias ${dias == 1 ? 'dia' : 'dias'}'}: a antecedência mínima de "${tipo.nome}" é de ${tipo.antecedencia} dias.',
      if (situacao != null && situacao.dia.bloqueado)
        'Dia bloqueado na agenda${(situacao.dia.motivo ?? '').trim().isEmpty ? '' : ' (${situacao.dia.motivo!.trim()})'}.'
      else if (situacao != null && situacao.ocupadas >= situacao.dia.limite)
        'Dia cheio: já ${situacao.ocupadas == 1 ? 'tem 1 encomenda' : 'tem ${situacao.ocupadas} encomendas'} e o limite é ${situacao.dia.limite}.',
    ];
  }

  // Status ---------------------------------------------------------------------

  /// Muda o pedido, só se ele ainda estiver em [de]: outra pessoa pode ter
  /// mexido nele enquanto a tela estava aberta.
  static Future<void> mudarStatus(int pedidoId, String de, Map<String, dynamic> dados) async {
    final rows = await SupabaseConfig.client.from('pedido').update(dados).eq('pedidoid', pedidoId).eq('status', de).select('pedidoid');
    if (rows.isEmpty) throw const EncomendaMudou();
    pedidosAlterados.value++;
  }

  /// O cliente aceitou: aguarda o sinal ou, sem sinal, já confirma.
  static Future<String> aceitar(Encomenda e) async {
    final temSinal = e.pagamentos.any((p) => p['tipo'] == EncomendaCodigos.pagSinal && p['datapagamento'] == null);
    final novo = temSinal ? EncomendaCodigos.aguardandoSinal : EncomendaCodigos.confirmada;
    await mudarStatus(e.id, EncomendaCodigos.orcamento, {'status': novo});
    await SupabaseService.update('encomenda', {'dataaceite': gravarDataHora(DateTime.now())}, filters: {'pedidoid': e.id});
    return novo;
  }

  /// Registra o recebimento de [pagamento]. Pagando menos que o combinado, a
  /// diferença vira outro pagamento, do mesmo tipo e vencimento. Recebido todo
  /// o sinal, a encomenda é confirmada. Devolve true se ela foi confirmada.
  static Future<bool> receber(
    Encomenda e,
    Map<String, dynamic> pagamento, {
    required num valor,
    required String forma,
    required DateTime data,
    required int? usuarioId,
    String? observacao,
  }) async {
    final id = (pagamento['pedidopagamentoid'] as num).toInt();
    final combinado = parsePtBrNumber(pagamento['valor']) ?? 0;
    final falta = centavos(combinado - valor);
    int? restoId;
    if (falta > 0) {
      // O resto entra antes: se a segunda gravação falhar, ele é desfeito e o
      // plano continua fechando com o total.
      final r = await SupabaseService.insert('pedidopagamento', {
        'empresaid': e.empresaId,
        'pedidoid': e.id,
        'tipo': pagamento['tipo'],
        'valor': falta,
        'datavencimento': pagamento['datavencimento'],
      });
      restoId = (r.first['pedidopagamentoid'] as num).toInt();
    }
    try {
      final rows = await SupabaseConfig.client
          .from('pedidopagamento')
          .update({
            'valor': valor,
            'datapagamento': gravarDataHora(data),
            'formapagamento': forma,
            'usuarioid': usuarioId,
            'observacao': observacao,
          })
          .eq('pedidopagamentoid', id)
          .isFilter('datapagamento', null)
          .select('pedidopagamentoid');
      if (rows.isEmpty) throw const EncomendaMudou();
    } catch (_) {
      if (restoId != null) await SupabaseService.delete('pedidopagamento', filters: {'pedidopagamentoid': restoId});
      rethrow;
    }
    pedidosAlterados.value++;
    if (e.status != EncomendaCodigos.aguardandoSinal) return false;
    final atual = await carregar(e.id);
    final faltaSinal = atual == null || atual.pagamentos.any((p) => p['tipo'] == EncomendaCodigos.pagSinal && p['datapagamento'] == null);
    if (faltaSinal) return false;
    await mudarStatus(e.id, EncomendaCodigos.aguardandoSinal, {'status': EncomendaCodigos.confirmada});
    return true;
  }

  /// Desfaz um recebimento registrado por engano. Se era do sinal, a encomenda
  /// confirmada volta a aguardar o sinal.
  static Future<void> desfazerRecebimento(Encomenda e, Map<String, dynamic> pagamento) async {
    if (pagamento['tipo'] == EncomendaCodigos.pagSinal && e.status == EncomendaCodigos.confirmada) {
      await mudarStatus(e.id, EncomendaCodigos.confirmada, {'status': EncomendaCodigos.aguardandoSinal});
    }
    await SupabaseService.update(
      'pedidopagamento',
      {'datapagamento': null, 'formapagamento': null, 'usuarioid': null},
      filters: {'pedidopagamentoid': pagamento['pedidopagamentoid']},
    );
    pedidosAlterados.value++;
  }

  /// Exclui a encomenda e os arquivos dela. Pagamentos e kits não saem com a
  /// cascata do banco: vão antes.
  static Future<void> excluir(int pedidoId) async {
    final comprovantes = await PedidoComprovanteService.listar(pedidoId);
    final fotos = await EncomendaImagemService.listar(pedidoId);
    await SupabaseService.delete('pedidopagamento', filters: {'pedidoid': pedidoId});
    await SupabaseService.delete('pedidokit', filters: {'pedidoid': pedidoId});
    await SupabaseService.delete('pedido', filters: {'pedidoid': pedidoId});
    await PedidoComprovanteService.removerArquivos([for (final c in comprovantes) c.caminho]);
    await EncomendaImagemService.removerArquivos([for (final f in fotos) f.caminho]);
    pedidosAlterados.value++;
  }
}

/// A encomenda foi mudada por outra pessoa ou em outra aba.
class EncomendaMudou implements Exception {
  const EncomendaMudou();

  static const mensagem = 'Esta encomenda foi alterada em outro lugar. Ela foi carregada de novo: confira e repita.';
}
