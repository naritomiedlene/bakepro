import 'dart:async';

import 'package:bakepro/services/geocoding_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/foundation.dart';

/// Busca latitude/longitude de um `clienteendereco` **depois** de salvo, em
/// segundo plano, para o cadastro não ficar esperando o serviço de mapa
/// (importante no atendimento por telefone/WhatsApp).
///
/// - As buscas rodam uma de cada vez (o Nominatim aceita 1 consulta/segundo).
/// - Só grava as coordenadas se o endereço no banco ainda for o mesmo que foi
///   localizado (rua, número e CEP), para não gravar o ponto de um endereço
///   que foi alterado nesse meio-tempo.
/// - [pendentes] lista os endereços sendo localizados ("Localizando..." no
///   card) e [concluidos] avisa as telas para recarregar ao terminar.
class EnderecoLocalizacaoService {
  EnderecoLocalizacaoService._();

  static final ValueNotifier<Set<int>> pendentes = ValueNotifier<Set<int>>(<int>{});

  /// Incrementa a cada busca concluída (achando ou não).
  static final ValueNotifier<int> concluidos = ValueNotifier<int>(0);

  static Future<void> _fila = Future<void>.value();

  static void localizar({
    required int clienteEnderecoId,
    required String logradouro,
    required String numero,
    required String bairro,
    required String cidade,
    required String uf,
    required String cep,
  }) {
    pendentes.value = {...pendentes.value, clienteEnderecoId};
    _fila = _fila.then((_) async {
      try {
        final geo = await GeocodingService.buscar(
          logradouro: logradouro,
          numero: numero,
          bairro: bairro,
          cidade: cidade,
          uf: uf,
          cep: cep,
        );
        if (geo != null) {
          await SupabaseConfig.client
              .from('clienteendereco')
              .update({'latitude': geo.latitudeTexto, 'longitude': geo.longitudeTexto})
              .eq('clienteenderecoid', clienteEnderecoId)
              .eq('logradouro', logradouro)
              .eq('numero', numero)
              .eq('cep', cep);
        }
      } catch (e) {
        debugPrint('EnderecoLocalizacao: falha ao localizar endereço $clienteEnderecoId: $e');
      } finally {
        pendentes.value = {...pendentes.value}..remove(clienteEnderecoId);
        concluidos.value++;
      }
    });
  }
}
