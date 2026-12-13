import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/foundation.dart';

/// Unidade com grupo e fator em relação à unidade base do grupo
/// (sql/compras_8_unidade_grupo_fator.sql): M = massa (g), V = volume (ml),
/// C = comprimento (cm); sem grupo = contagem (unid, caixa...).
class UnidadeInfo {
  const UnidadeInfo({required this.id, required this.nome, this.grupo, this.fatorBase});

  final int id;
  final String nome;
  final String? grupo;
  final double? fatorBase;
}

class UnidadeConversaoService {
  const UnidadeConversaoService._();

  static Map<int, UnidadeInfo>? _cache;

  /// Unidades com grupo e fator (lista pequena; recarrega a cada formulário
  /// para refletir edições no cadastro de Unidade).
  static Future<Map<int, UnidadeInfo>> carregar({bool recarregar = true}) async {
    if (_cache != null && !recarregar) return _cache!;
    try {
      final rows = await SupabaseConfig.client.from('unidade').select('unidadeid, unidade, grupo, fatorbase');
      _cache = {
        for (final r in rows)
          if (r['unidadeid'] is num)
            (r['unidadeid'] as num).toInt(): UnidadeInfo(
              id: (r['unidadeid'] as num).toInt(),
              nome: (r['unidade'] ?? '').toString().trim(),
              grupo: (r['grupo'] as String?)?.trim().isEmpty == true ? null : (r['grupo'] as String?)?.trim(),
              fatorBase: (r['fatorbase'] as num?)?.toDouble(),
            ),
      };
    } catch (e) {
      debugPrint('Carregar unidades (grupo/fator) falhou: $e');
      _cache ??= const {};
    }
    return _cache!;
  }

  /// Limpa o cache (ex.: depois de editar o cadastro de Unidade).
  static void limparCache() => _cache = null;

  /// Fator padrão de [de] para [para]: 1 na mesma unidade; razão dos fatores
  /// no mesmo grupo (kg -> g = 1000); nulo quando não dá para calcular
  /// (grupos diferentes, como unid -> g, ou contagem diferente).
  static double? fatorPadrao(Map<int, UnidadeInfo> unidades, int? de, int? para) {
    if (de == null || para == null) return null;
    if (de == para) return 1;
    final d = unidades[de];
    final p = unidades[para];
    if (d == null || p == null || d.grupo == null || d.grupo != p.grupo) return null;
    final fd = d.fatorBase;
    final fp = p.fatorBase;
    if (fd == null || fp == null || fp == 0) return null;
    // Arredonda a 6 casas (igual a app_fator_unidades no banco).
    return double.parse((fd / fp).toStringAsFixed(6));
  }

  static const Map<String, String> grupoLabels = {'M': 'Massa', 'V': 'Volume', 'C': 'Comprimento'};
}
