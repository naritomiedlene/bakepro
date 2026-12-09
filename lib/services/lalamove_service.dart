import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';

/// Uma opção de entrega cotada no Lalamove (um tipo de veículo).
class CotacaoLalamove {
  const CotacaoLalamove({required this.servico, this.total, this.distanciaMetros, this.erro});

  final String servico;
  final double? total;
  final double? distanciaMetros;

  /// Mensagem quando este tipo de veículo não pôde ser cotado.
  final String? erro;

  String get servicoLabel => LalamoveService.servicoLabel(servico);
}

class ResultadoCotacaoLalamove {
  const ResultadoCotacaoLalamove({required this.cotacoes, required this.agendado, required this.sandbox});

  final List<CotacaoLalamove> cotacoes;

  /// Cotação para a data/hora da entrega (false = entrega imediata).
  final bool agendado;

  /// Ambiente de teste do Lalamove (preços de mentira).
  final bool sandbox;
}

class LalamoveException implements Exception {
  const LalamoveException(this.mensagem);
  final String mensagem;
  @override
  String toString() => mensagem;
}

/// Integração com o Lalamove pela função `lalamove` do Supabase (as chaves
/// ficam na função, nunca no app). O Lalamove é reconhecido pelo nome da
/// empresa cadastrada em Entrega Rápida ("Lalamove").
class LalamoveService {
  LalamoveService._();

  static bool ehLalamove(String? nomeApp) => (nomeApp ?? '').toLowerCase().contains('lalamove');

  static String servicoLabel(String? servico) => switch ((servico ?? '').toUpperCase()) {
        'LALAGO' || 'MOTORCYCLE' => 'Moto',
        'CAR' => 'Carro',
        'UV_FIORINO' || 'VAN' || 'MPV' => 'Utilitário',
        'TRUCK' || 'TRUCK175' || 'TRUCK330' => 'Caminhão',
        final s => s.isEmpty ? '—' : s,
      };

  /// Situação da entrega no Lalamove, em português.
  static String statusLabel(String? status) => switch ((status ?? '').toUpperCase()) {
        'ASSIGNING_DRIVER' => 'Procurando entregador',
        'ON_GOING' => 'Entregador a caminho da coleta',
        'PICKED_UP' => 'Coletado, a caminho do cliente',
        'COMPLETED' => 'Entregue',
        'CANCELED' => 'Entrega cancelada',
        'REJECTED' => 'Entrega recusada',
        'EXPIRED' => 'Expirou sem entregador',
        final s => s.isEmpty ? '—' : s,
      };

  /// Entrega em andamento no Lalamove (não dá para chamar outra).
  static bool ativa(String? status) => const ['ASSIGNING_DRIVER', 'ON_GOING', 'PICKED_UP'].contains((status ?? '').toUpperCase());

  static Future<Map<String, dynamic>> _chamar(Map<String, dynamic> corpo) async {
    try {
      final res = await SupabaseConfig.client.functions.invoke('lalamove', body: corpo);
      final data = res.data;
      if (data is! Map) throw const LalamoveException('Resposta inesperada da função lalamove.');
      final m = Map<String, dynamic>.from(data);
      if (m['ok'] != true) throw LalamoveException(m['erro']?.toString() ?? 'Falha no Lalamove.');
      return m;
    } on LalamoveException {
      rethrow;
    } catch (e) {
      debugPrint('Lalamove: falha ao chamar a função: $e');
      final msg = e.toString();
      if (msg.contains('404') || msg.contains('NOT_FOUND') || msg.contains('Failed to fetch')) {
        throw const LalamoveException('A função "lalamove" ainda não foi publicada no Supabase (ou não respondeu).');
      }
      throw const LalamoveException('Não foi possível falar com o Lalamove agora. Tente de novo.');
    }
  }

  /// Preço estimado da confeitaria até o endereço [clienteEnderecoId]. Com
  /// [entregaEm] no futuro, cota para esse horário.
  static Future<ResultadoCotacaoLalamove> cotar({
    required int empresaId,
    required int clienteEnderecoId,
    DateTime? entregaEm,
  }) async {
    final m = await _chamar({
      'acao': 'cotar',
      'empresaId': empresaId,
      'clienteEnderecoId': clienteEnderecoId,
      if (entregaEm != null) 'agendadoPara': entregaEm.toUtc().toIso8601String(),
    });
    final lista = [
      for (final c in (m['cotacoes'] as List? ?? const []))
        if (c is Map)
          CotacaoLalamove(
            servico: c['servico']?.toString() ?? '',
            total: parsePtBrNumber(c['total']),
            distanciaMetros: parsePtBrNumber(c['distanciaMetros']),
            erro: c['erro']?.toString(),
          ),
    ];
    return ResultadoCotacaoLalamove(cotacoes: lista, agendado: m['agendado'] != null, sandbox: m['ambiente'] != 'producao');
  }

  /// Chama o entregador do pedido (em "Aguardando despachar"). Devolve os dados
  /// gravados no pedido (codigoexterno, entregastatus, entregalink, entregavalor).
  static Future<Map<String, dynamic>> chamarEntregador(int pedidoId, {String? servico}) =>
      _chamar({'acao': 'chamar', 'pedidoId': pedidoId, if (servico != null) 'servico': servico});

  /// Atualiza status e link da entrega do pedido.
  static Future<Map<String, dynamic>> consultar(int pedidoId) => _chamar({'acao': 'consultar', 'pedidoId': pedidoId});

  /// Cancela a entrega do pedido no Lalamove.
  static Future<Map<String, dynamic>> cancelar(int pedidoId) => _chamar({'acao': 'cancelar', 'pedidoId': pedidoId});
}
