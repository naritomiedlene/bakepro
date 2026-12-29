import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:http/http.dart' as http;

/// Quão exata é a coordenada encontrada.
enum GeoPrecisao {
  /// Rua e número.
  endereco,

  /// Só a rua (número não encontrado no mapa).
  rua,

  /// Centro aproximado do CEP.
  cep,

  /// Centro da cidade (só para quem aceita, como o local de evento).
  cidade;

  String get descricao => switch (this) {
        GeoPrecisao.endereco => 'Localização pelo endereço (rua e número).',
        GeoPrecisao.rua => 'Localização aproximada: número não encontrado no mapa, usada a rua.',
        GeoPrecisao.cep => 'Localização aproximada: usado o centro do CEP.',
        GeoPrecisao.cidade => 'Localização aproximada: rua não encontrada no mapa, usado o centro da cidade.',
      };
}

class GeoCoordenadas {
  const GeoCoordenadas({required this.latitude, required this.longitude, required this.precisao});

  final double latitude;
  final double longitude;
  final GeoPrecisao precisao;

  /// Texto gravado em `clienteendereco.latitude/longitude` (varchar).
  String get latitudeTexto => latitude.toStringAsFixed(7);
  String get longitudeTexto => longitude.toStringAsFixed(7);

  String get descricaoPrecisao => precisao.descricao;
}

/// Latitude/longitude de um endereço, sem chave nem custo:
/// 1) OpenStreetMap (Nominatim) com rua e número;
/// 2) Nominatim só com a rua;
/// 3) BrasilAPI (CEP v2), que às vezes traz as coordenadas do CEP;
/// 4) com `aceitarCidade`, o centro da cidade no Nominatim.
///
/// O Nominatim pede no máximo 1 consulta por segundo: as tentativas são
/// sequenciais com uma pausa entre elas, e só rodam quando o usuário salva ou
/// pede para localizar um endereço (uso de pessoa real).
class GeocodingService {
  GeocodingService._();

  static const Duration _timeout = Duration(seconds: 6);
  static const Duration _pausaNominatim = Duration(milliseconds: 1100);

  static Future<GeoCoordenadas?> buscar({
    required String logradouro,
    required String numero,
    required String bairro,
    required String cidade,
    required String uf,
    required String cep,
    bool aceitarCidade = false,
    http.Client? client,
  }) async {
    final c = client ?? http.Client();
    try {
      final rua = logradouro.trim();
      final num = numero.trim();
      final cidadeUf = cidade.trim();
      if (rua.isNotEmpty && cidadeUf.isNotEmpty) {
        // Número só conta se tiver dígitos (ex.: "s/n" não ajuda o mapa).
        if (RegExp(r'\d').hasMatch(num)) {
          final r = await _nominatim(c, street: '$num $rua', cidade: cidadeUf, uf: uf);
          if (r != null) return GeoCoordenadas(latitude: r.$1, longitude: r.$2, precisao: GeoPrecisao.endereco);
          await Future<void>.delayed(_pausaNominatim);
        }
        final r = await _nominatim(c, street: rua, cidade: cidadeUf, uf: uf);
        if (r != null) return GeoCoordenadas(latitude: r.$1, longitude: r.$2, precisao: GeoPrecisao.rua);
      }
      final r = await _brasilApiCep(c, cep);
      if (r != null) return GeoCoordenadas(latitude: r.$1, longitude: r.$2, precisao: GeoPrecisao.cep);
      if (aceitarCidade && cidadeUf.isNotEmpty) {
        await Future<void>.delayed(_pausaNominatim);
        final centro = await _nominatim(c, cidade: cidadeUf, uf: uf);
        if (centro != null) return GeoCoordenadas(latitude: centro.$1, longitude: centro.$2, precisao: GeoPrecisao.cidade);
      }
      return null;
    } finally {
      if (client == null) c.close();
    }
  }

  static Future<(double, double)?> _nominatim(
    http.Client c, {
    String? street,
    required String cidade,
    required String uf,
  }) async {
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        if (street != null) 'street': street,
        'city': cidade,
        if (uf.trim().isNotEmpty) 'state': uf.trim(),
        'country': 'Brasil',
        'countrycodes': 'br',
        'format': 'jsonv2',
        'addressdetails': '1',
        'limit': '5',
      });
      final resp = await c.get(uri, headers: const {'Accept-Language': 'pt-BR'}).timeout(_timeout);
      if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode}');
      final json = jsonDecode(utf8.decode(resp.bodyBytes));
      if (json is! List || json.isEmpty) return null;
      // O Nominatim às vezes ignora a cidade e devolve uma rua de mesmo nome em
      // outra cidade (ex.: "Avenida Morumbi" em São Carlos). Só aceita resultado
      // cuja cidade confere com a pedida.
      final cidadeAlvo = semAcentoMinusculo(cidade.trim());
      for (final item in json) {
        if (item is! Map) continue;
        final address = item['address'];
        if (address is! Map) continue;
        final cidadesDoResultado = [
          for (final k in const ['city', 'town', 'village', 'municipality'])
            if (address[k] != null) semAcentoMinusculo(address[k].toString().trim()),
        ];
        if (!cidadesDoResultado.contains(cidadeAlvo)) continue;
        final lat = double.tryParse(item['lat']?.toString() ?? '');
        final lon = double.tryParse(item['lon']?.toString() ?? '');
        if (lat == null || lon == null) continue;
        return (lat, lon);
      }
      return null;
    } catch (e) {
      debugPrint('GeocodingService: Nominatim falhou ($e)');
      return null;
    }
  }

  static Future<(double, double)?> _brasilApiCep(http.Client c, String cep) async {
    final digits = cep.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 8) return null;
    try {
      final resp = await c.get(Uri.parse('https://brasilapi.com.br/api/cep/v2/$digits')).timeout(_timeout);
      if (resp.statusCode != 200) return null;
      final json = jsonDecode(utf8.decode(resp.bodyBytes));
      if (json is! Map) return null;
      final location = json['location'];
      final coords = location is Map ? location['coordinates'] : null;
      if (coords is! Map) return null;
      final lat = double.tryParse(coords['latitude']?.toString() ?? '');
      final lon = double.tryParse(coords['longitude']?.toString() ?? '');
      if (lat == null || lon == null) return null;
      return (lat, lon);
    } catch (e) {
      debugPrint('GeocodingService: BrasilAPI CEP v2 falhou ($e)');
      return null;
    }
  }

  /// Link para conferir o ponto no OpenStreetMap.
  static Uri linkMapa(String latitude, String longitude) =>
      Uri.parse('https://www.openstreetmap.org/?mlat=$latitude&mlon=$longitude#map=18/$latitude/$longitude');
}
