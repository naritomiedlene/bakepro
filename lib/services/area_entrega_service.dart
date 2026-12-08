import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/geocoding_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/foundation.dart';
import 'package:bakepro/utils/text_normalization.dart';

/// Uma cidade atendida para entrega (ex.: São Paulo/SP).
class CidadeAtendida {
  const CidadeAtendida({required this.cidade, required this.uf});

  final String cidade;
  final String uf;

  String get rotulo => '$cidade/$uf';

  /// Comparação sem acento, maiúsculas ou espaços extras.
  String get chave => '${semAcentoMinusculo(normalizeCollapsedSpaces(cidade))}|${uf.trim().toUpperCase()}';

  Map<String, String> toJson() => {'cidade': cidade, 'uf': uf};

  static CidadeAtendida? fromJson(Object? json) {
    if (json is! Map) return null;
    final cidade = normalizeCollapsedSpaces(json['cidade']?.toString() ?? '');
    final uf = (json['uf']?.toString() ?? '').trim().toUpperCase();
    if (cidade.isEmpty || uf.isEmpty) return null;
    return CidadeAtendida(cidade: cidade, uf: uf);
  }
}

/// Situação de um endereço em relação à área de entrega.
enum SituacaoEntrega {
  /// Dentro da área (ou a empresa não definiu restrição).
  atendido,

  /// Cidade fora da lista de cidades atendidas.
  foraDaCidade,

  /// Cidade atendida, mas além do raio de entrega da confeitaria.
  foraDoRaio,

  /// Há raio configurado, mas o endereço ainda não tem latitude/longitude.
  distanciaNaoVerificada,
}

/// Área de entrega da empresa (Configurações), gravada na tabela `configuracao`:
/// - `entrega.cidades_atendidas`: JSON com as cidades atendidas;
/// - `entrega.raio_km`: raio máximo, em km, a partir da confeitaria;
/// - `entrega.origem_lat` / `entrega.origem_lon`: local da confeitaria.
///
/// As duas regras valem juntas: a cidade precisa estar na lista **e** o
/// endereço dentro do raio. Lista vazia = qualquer cidade; sem raio (ou sem o
/// local da confeitaria) = sem limite de distância.
///
/// A situação **não é gravada** no endereço: é calculada na hora contra a
/// configuração atual, então mudar cidades ou raio corrige as marcas dos
/// endereços automaticamente.
class AreaEntrega {
  const AreaEntrega(this.cidades, {this.raioKm, this.origemLat, this.origemLon});

  static const chaveConfiguracao = 'entrega.cidades_atendidas';
  static const chaveRaioKm = 'entrega.raio_km';
  static const chaveOrigemLat = 'entrega.origem_lat';
  static const chaveOrigemLon = 'entrega.origem_lon';

  final List<CidadeAtendida> cidades;
  final double? raioKm;
  final double? origemLat;
  final double? origemLon;

  bool get restrita => cidades.isNotEmpty;

  /// Raio só vale com o local da confeitaria definido.
  bool get temRaio => raioKm != null && raioKm! > 0 && origemLat != null && origemLon != null;

  String get descricao => cidades.map((c) => c.rotulo).join(', ');

  /// Se a área atende a cidade/UF (sempre true quando não há restrição).
  bool atende(String? cidade, String? uf) {
    if (!restrita) return true;
    final chave = CidadeAtendida(cidade: cidade ?? '', uf: uf ?? '').chave;
    return cidades.any((c) => c.chave == chave);
  }

  /// Distância em linha reta (km) da confeitaria até o ponto; null sem origem.
  double? distanciaKm(double? lat, double? lon) {
    if (origemLat == null || origemLon == null || lat == null || lon == null) return null;
    return distanciaEntre(origemLat!, origemLon!, lat, lon);
  }

  SituacaoEntrega situacao({String? cidade, String? uf, double? lat, double? lon}) {
    if (!atende(cidade, uf)) return SituacaoEntrega.foraDaCidade;
    if (!temRaio) return SituacaoEntrega.atendido;
    final d = distanciaKm(lat, lon);
    if (d == null) return SituacaoEntrega.distanciaNaoVerificada;
    return d > raioKm! ? SituacaoEntrega.foraDoRaio : SituacaoEntrega.atendido;
  }

  /// Mensagem para endereço com cidade fora da área.
  String mensagemFora(String cidade, String uf) =>
      'Fora da área de entrega: $cidade/$uf. Atendemos: $descricao.';

  String mensagemForaDoRaio(double distancia) =>
      'Fora do raio de entrega: ${formatarKm(distancia)} da confeitaria (limite: ${formatarKm(raioKm!)}).';

  static String formatarKm(double km) {
    final casas = km < 10 ? 1 : 0;
    var texto = km.toStringAsFixed(casas);
    if (texto.endsWith('.0')) texto = texto.substring(0, texto.length - 2); // 8,0 -> 8
    return '${texto.replaceAll('.', ',')} km';
  }

  /// Fórmula de Haversine (distância em linha reta sobre a Terra).
  static double distanciaEntre(double lat1, double lon1, double lat2, double lon2) {
    const raioTerraKm = 6371.0;
    double rad(double g) => g * math.pi / 180;
    final dLat = rad(lat2 - lat1);
    final dLon = rad(lon2 - lon1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.sin(dLon / 2) * math.sin(dLon / 2);
    return raioTerraKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  static Future<AreaEntrega> carregar(int? empresaId, {bool forcar = false}) async {
    final texto = await ConfiguracaoService.lerTexto(empresaId, chaveConfiguracao, forcar: forcar);
    // Mesma leitura em cache para as demais chaves.
    final raio = await ConfiguracaoService.lerTexto(empresaId, chaveRaioKm);
    final lat = await ConfiguracaoService.lerTexto(empresaId, chaveOrigemLat);
    final lon = await ConfiguracaoService.lerTexto(empresaId, chaveOrigemLon);
    return AreaEntrega(
      decodificar(texto),
      raioKm: double.tryParse(raio?.trim() ?? ''),
      origemLat: double.tryParse(lat?.trim() ?? ''),
      origemLon: double.tryParse(lon?.trim() ?? ''),
    );
  }

  static Future<void> gravar(int empresaId, List<CidadeAtendida> cidades) =>
      ConfiguracaoService.gravarTexto(empresaId, chaveConfiguracao, jsonEncode([for (final c in cidades) c.toJson()]));

  /// Grava o raio (km); null ou 0 = sem limite de distância.
  static Future<void> gravarRaio(int empresaId, double? km) =>
      ConfiguracaoService.gravarTexto(empresaId, chaveRaioKm, km == null || km <= 0 ? '' : km.toString());

  static Future<void> gravarOrigem(int empresaId, double lat, double lon) async {
    await ConfiguracaoService.gravarTexto(empresaId, chaveOrigemLat, lat.toStringAsFixed(7));
    await ConfiguracaoService.gravarTexto(empresaId, chaveOrigemLon, lon.toStringAsFixed(7));
  }

  /// Localiza no mapa o endereço cadastrado da empresa e grava como local da
  /// confeitaria. Devolve o resultado, ou lança [LocalizacaoConfeitariaException]
  /// com a mensagem para o usuário.
  static Future<GeoCoordenadas> localizarConfeitaria(int empresaId) async {
    final emp = await SupabaseConfig.client
        .from('empresa')
        .select('endereco,numero,bairro,cidade,cep,uf:ufid(sigla)')
        .eq('empresaid', empresaId)
        .maybeSingle();
    final rua = (emp?['endereco'] ?? '').toString().trim();
    final cidade = (emp?['cidade'] ?? '').toString().trim();
    if (emp == null || rua.isEmpty || cidade.isEmpty) {
      throw const LocalizacaoConfeitariaException('Complete o endereço da empresa (endereço e cidade) no cadastro de Empresa.');
    }
    final geo = await GeocodingService.buscar(
      logradouro: rua,
      numero: (emp['numero'] ?? '').toString(),
      bairro: (emp['bairro'] ?? '').toString(),
      cidade: cidade,
      uf: ((emp['uf'] as Map?)?['sigla'] ?? '').toString(),
      cep: (emp['cep'] ?? '').toString(),
    );
    if (geo == null) {
      throw const LocalizacaoConfeitariaException(
          'Endereço da empresa não encontrado no mapa. Confira rua, número e cidade no cadastro de Empresa.');
    }
    await gravarOrigem(empresaId, geo.latitude, geo.longitude);
    return geo;
  }

  /// Depois de salvar a empresa: atualiza o local da confeitaria em segundo
  /// plano (sem prender a tela). Falha só fica no log; dá para refazer em
  /// Configurações.
  static void atualizarConfeitariaEmSegundoPlano(int empresaId) {
    unawaited(localizarConfeitaria(empresaId).then((geo) {
      debugPrint('AreaEntrega: local da confeitaria (empresa $empresaId) atualizado: ${geo.latitudeTexto}, ${geo.longitudeTexto}');
    }).catchError((Object e) {
      debugPrint('AreaEntrega: não foi possível localizar a confeitaria (empresa $empresaId): $e');
    }));
  }

  static List<CidadeAtendida> decodificar(String? texto) {
    if (texto == null || texto.trim().isEmpty) return const [];
    try {
      final json = jsonDecode(texto);
      if (json is! List) return const [];
      return json.map(CidadeAtendida.fromJson).whereType<CidadeAtendida>().toList();
    } catch (_) {
      return const [];
    }
  }
}

class LocalizacaoConfeitariaException implements Exception {
  const LocalizacaoConfeitariaException(this.mensagem);

  final String mensagem;

  @override
  String toString() => mensagem;
}
