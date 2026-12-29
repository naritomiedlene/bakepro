import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';

/// Empresas de entrega rápida integradas por API (cadastro Entrega Rápida).
/// Cada uma tem uma função no Supabase com o mesmo contrato
/// (cotar/chamar/consultar/cancelar) e guarda as chaves fora do app.
enum AppEntrega {
  lalamove(nome: 'Lalamove', funcao: 'lalamove', servicos: ['LALAGO', 'CAR']),
  uberDirect(nome: 'Uber Direct', funcao: 'uber-direct', servicos: ['UBER']);

  const AppEntrega({required this.nome, required this.funcao, required this.servicos});

  final String nome;

  /// Nome da Edge Function no Supabase.
  final String funcao;

  /// Tipos de veículo que dá para escolher ao chamar (o 1º é o padrão).
  final List<String> servicos;

  /// Reconhece o app pelo nome da empresa cadastrada em Entrega Rápida.
  static AppEntrega? doNome(String? nomeEntregaRapida) {
    final n = (nomeEntregaRapida ?? '').toLowerCase();
    if (n.contains('lalamove')) return AppEntrega.lalamove;
    if (n.contains('uber')) return AppEntrega.uberDirect;
    return null;
  }

  /// Dá para escolher o veículo (moto/carro) ao chamar o entregador.
  bool get escolheVeiculo => servicos.length > 1;

  String servicoLabel(String? servico) => switch ((servico ?? '').toUpperCase()) {
        'LALAGO' || 'MOTORCYCLE' => 'Moto',
        'CAR' => 'Carro',
        'UV_FIORINO' || 'VAN' || 'MPV' => 'Utilitário',
        'TRUCK' || 'TRUCK175' || 'TRUCK330' => 'Caminhão',
        'UBER' => 'Entregador Uber',
        final s => s.isEmpty ? '—' : s,
      };

  /// Ícone do veículo (moto, carro, utilitário…); sem veículo gravado, moto.
  static IconData servicoIcon(String? servico) => switch ((servico ?? '').toUpperCase()) {
        'CAR' => Icons.directions_car_rounded,
        'UV_FIORINO' || 'VAN' || 'MPV' => Icons.airport_shuttle_rounded,
        'TRUCK' || 'TRUCK175' || 'TRUCK330' => Icons.local_shipping_rounded,
        'UBER' => Icons.delivery_dining_rounded,
        _ => Icons.two_wheeler_rounded,
      };

  /// Situação da entrega, em português.
  String statusLabel(String? status) => switch (this) {
        AppEntrega.lalamove => switch ((status ?? '').toUpperCase()) {
            'ASSIGNING_DRIVER' => 'Procurando entregador',
            'ON_GOING' => 'Entregador a caminho da coleta',
            'PICKED_UP' => 'Coletado, a caminho do cliente',
            'COMPLETED' => 'Entregue',
            'CANCELED' => 'Entrega cancelada',
            'REJECTED' => 'Entrega recusada',
            'EXPIRED' => 'Expirou sem entregador',
            final s => s.isEmpty ? '—' : s,
          },
        AppEntrega.uberDirect => switch ((status ?? '').toLowerCase()) {
            'pending' => 'Procurando entregador',
            'pickup' => 'Entregador a caminho da coleta',
            'pickup_complete' => 'Coletado, saindo para o cliente',
            'dropoff' => 'A caminho do cliente',
            'delivered' => 'Entregue',
            'canceled' => 'Entrega cancelada',
            'returned' => 'Devolvido à confeitaria',
            final s => s.isEmpty ? '—' : s,
          },
      };

  /// Entrega em andamento (não dá para chamar outra; cancelar o pedido cancela lá).
  bool ativa(String? status) => switch (this) {
        AppEntrega.lalamove => const ['ASSIGNING_DRIVER', 'ON_GOING', 'PICKED_UP'].contains((status ?? '').toUpperCase()),
        AppEntrega.uberDirect => const ['pending', 'pickup', 'pickup_complete', 'dropoff'].contains((status ?? '').toLowerCase()),
      };

  /// O entregador já coletou o pedido (a caminho do cliente ou entregue).
  bool coletado(String? status) => switch (this) {
        AppEntrega.lalamove => const ['PICKED_UP', 'COMPLETED'].contains((status ?? '').toUpperCase()),
        AppEntrega.uberDirect => const ['pickup_complete', 'dropoff', 'delivered'].contains((status ?? '').toLowerCase()),
      };

  /// Dá para cancelar só a entrega: chamada e ainda não coletada.
  bool podeCancelarEntrega(String? status) => ativa(status) && !coletado(status);

  /// Dá para chamar entregador: ainda não houve entrega, ou a anterior foi
  /// cancelada/recusada/expirou/devolvida (não depois de coletada ou entregue).
  bool podeChamar(String? status) => (status ?? '').trim().isEmpty || (!ativa(status) && !coletado(status));
}

/// Uma opção de entrega cotada (um tipo de veículo).
class CotacaoEntrega {
  const CotacaoEntrega({required this.app, required this.servico, this.total, this.distanciaMetros, this.duracaoMinutos, this.erro});

  final AppEntrega app;
  final String servico;
  final double? total;
  final double? distanciaMetros;

  /// Tempo estimado da entrega (Uber Direct).
  final double? duracaoMinutos;

  /// Mensagem quando este tipo de veículo não pôde ser cotado.
  final String? erro;

  String get servicoLabel => app.servicoLabel(servico);
}

class ResultadoCotacaoEntrega {
  const ResultadoCotacaoEntrega({required this.app, required this.cotacoes, required this.agendado, required this.sandbox});

  final AppEntrega app;
  final List<CotacaoEntrega> cotacoes;

  /// Cotação para a data/hora da entrega (false = entrega imediata).
  final bool agendado;

  /// Ambiente de teste do app (preços de mentira).
  final bool sandbox;
}

class EntregaAppException implements Exception {
  const EntregaAppException(this.mensagem);
  final String mensagem;
  @override
  String toString() => mensagem;
}

/// Integração com os apps de entrega rápida pelas funções do Supabase
/// (`lalamove`, `uber-direct`).
class EntregaAppService {
  EntregaAppService._();

  static Future<Map<String, dynamic>> _chamar(AppEntrega app, Map<String, dynamic> corpo) async {
    try {
      final res = await SupabaseConfig.client.functions.invoke(app.funcao, body: corpo);
      final data = res.data;
      if (data is! Map) throw EntregaAppException('Resposta inesperada da função ${app.funcao}.');
      final m = Map<String, dynamic>.from(data);
      if (m['ok'] != true) throw EntregaAppException(m['erro']?.toString() ?? 'Falha no ${app.nome}.');
      return m;
    } on EntregaAppException {
      rethrow;
    } catch (e) {
      debugPrint('${app.nome}: falha ao chamar a função: $e');
      final msg = e.toString();
      if (msg.contains('404') || msg.contains('NOT_FOUND') || msg.contains('Failed to fetch')) {
        throw EntregaAppException('A função "${app.funcao}" ainda não foi publicada no Supabase (ou não respondeu).');
      }
      throw EntregaAppException('Não foi possível falar com o ${app.nome} agora. Tente de novo.');
    }
  }

  /// Preço estimado da confeitaria até o endereço [clienteEnderecoId] ou até um
  /// ponto do mapa ([ponto], só no Lalamove). Com [entregaEm] no futuro, cota
  /// para esse horário.
  static Future<ResultadoCotacaoEntrega> cotar(
    AppEntrega app, {
    required int empresaId,
    int? clienteEnderecoId,
    ({String latitude, String longitude, String endereco})? ponto,
    DateTime? entregaEm,
  }) async {
    final m = await _chamar(app, {
      'acao': 'cotar',
      'empresaId': empresaId,
      if (clienteEnderecoId != null) 'clienteEnderecoId': clienteEnderecoId,
      if (ponto != null) 'ponto': {'lat': ponto.latitude, 'lng': ponto.longitude, 'endereco': ponto.endereco},
      if (entregaEm != null) 'agendadoPara': entregaEm.toUtc().toIso8601String(),
    });
    final lista = [
      for (final c in (m['cotacoes'] as List? ?? const []))
        if (c is Map)
          CotacaoEntrega(
            app: app,
            servico: c['servico']?.toString() ?? '',
            total: parsePtBrNumber(c['total']),
            distanciaMetros: parsePtBrNumber(c['distanciaMetros']),
            duracaoMinutos: parsePtBrNumber(c['duracaoMinutos']),
            erro: c['erro']?.toString(),
          ),
    ];
    return ResultadoCotacaoEntrega(app: app, cotacoes: lista, agendado: m['agendado'] != null, sandbox: m['ambiente'] != 'producao');
  }

  /// Chama o entregador do pedido (em "Aguardando despachar"). Devolve os dados
  /// gravados no pedido (codigoexterno, entregastatus, entregalink, entregavalor).
  static Future<Map<String, dynamic>> chamarEntregador(AppEntrega app, int pedidoId, {String? servico}) =>
      _chamar(app, {'acao': 'chamar', 'pedidoId': pedidoId, if (servico != null) 'servico': servico});

  /// Atualiza status e link da entrega do pedido.
  static Future<Map<String, dynamic>> consultar(AppEntrega app, int pedidoId) => _chamar(app, {'acao': 'consultar', 'pedidoId': pedidoId});

  /// Cancela a entrega do pedido no app.
  static Future<Map<String, dynamic>> cancelar(AppEntrega app, int pedidoId) => _chamar(app, {'acao': 'cancelar', 'pedidoId': pedidoId});
}
