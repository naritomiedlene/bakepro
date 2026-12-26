import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/foundation.dart';

/// Apelidos dos itens (`itemapelido`) e descrições da nota aprendidas por
/// embalagem (`embalagemdescricao`), de sql/compras_7_apelidos.sql.
class ItemApelidoService {
  const ItemApelidoService._();

  /// Mesma regra de `app_texto_chave` no banco: sem acento, minúsculas,
  /// espaços simples, sem espaço nas pontas.
  static String chave(String texto) => semAcentoMinusculo(texto).replaceAll(RegExp(r'\s+'), ' ').trim();

  static Future<List<Map<String, dynamic>>> listar(int itemId) async {
    final rows = await SupabaseConfig.client
        .from('itemapelido')
        .select('itemapelidoid, apelido')
        .eq('itemid', itemId)
        .order('apelido');
    return List<Map<String, dynamic>>.from(rows);
  }

  static Future<void> adicionar(int itemId, String apelido) async {
    await SupabaseConfig.client.from('itemapelido').insert({'itemid': itemId, 'apelido': apelido.trim()});
  }

  static Future<void> remover(int itemApelidoId) async {
    await SupabaseConfig.client.from('itemapelido').delete().eq('itemapelidoid', itemApelidoId);
  }

  /// Itens da empresa parecidos com [nome] (pelo nome ou por um apelido),
  /// para avisar antes de cadastrar um item que talvez já exista.
  /// Parecido = mesma chave, ou uma chave contém a outra (com 4+ letras),
  /// ou todas as palavras (3+ letras) de uma aparecem na outra.
  static Future<List<({String nome, String? apelido})>> parecidos(AppSessionController session, String nome, {int? ignorarItemId}) async {
    final alvo = chave(nome);
    if (alvo.length < 3) return const [];
    try {
      var query = SupabaseConfig.client.from('item').select('itemid, nome, apelidos:itemapelido(apelido)');
      final empresaId = session.empresaId;
      if (empresaId != null && !session.todasEmpresas) query = query.eq('empresaid', empresaId);
      final rows = List<Map<String, dynamic>>.from(await query.limit(5000));
      final achados = <({String nome, String? apelido})>[];
      for (final r in rows) {
        final id = (r['itemid'] as num?)?.toInt();
        if (id != null && id == ignorarItemId) continue;
        final itemNome = (r['nome'] ?? '').toString().trim();
        if (_parecido(alvo, chave(itemNome))) {
          achados.add((nome: itemNome, apelido: null));
          continue;
        }
        final apelidos = r['apelidos'];
        if (apelidos is List) {
          for (final a in apelidos) {
            final txt = (a is Map ? a['apelido'] : null)?.toString().trim() ?? '';
            if (txt.isNotEmpty && _parecido(alvo, chave(txt))) {
              achados.add((nome: itemNome, apelido: txt));
              break;
            }
          }
        }
      }
      return achados.take(5).toList();
    } catch (e) {
      debugPrint('ItemApelidoService.parecidos falhou: $e');
      return const [];
    }
  }

  static bool _parecido(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    if (a == b) return true;
    if (a.length >= 4 && b.length >= 4 && (a.contains(b) || b.contains(a))) return true;
    Set<String> palavras(String s) => s.split(' ').where((w) => w.length >= 3).toSet();
    final pa = palavras(a);
    final pb = palavras(b);
    if (pa.isEmpty || pb.isEmpty) return false;
    return pa.every(pb.contains) || pb.every(pa.contains);
  }

  // ---- Descrições da nota aprendidas -------------------------------------------

  /// Para cada descrição da nota, a embalagem aprendida (preferindo a do
  /// [fornecedorId] da compra, depois a sem fornecedor, depois a mais usada).
  /// Chave do mapa: [chave] da descrição.
  static Future<Map<String, int>> reconhecer(Iterable<String> descricoes, {int? fornecedorId}) async {
    final chaves = descricoes.map(chave).where((c) => c.isNotEmpty).toSet().toList();
    if (chaves.isEmpty) return const {};
    final rows = List<Map<String, dynamic>>.from(await SupabaseConfig.client
        .from('embalagemdescricao')
        .select('chave, embalagemcompraid, fornecedorid, usos, embalagem:embalagemcompraid!inner(status)')
        .inFilter('chave', chaves));
    int peso(Map<String, dynamic> r) {
      final f = (r['fornecedorid'] as num?)?.toInt();
      final grupo = (fornecedorId != null && f == fornecedorId) ? 2 : (f == null ? 1 : 0);
      return grupo * 1000000 + ((r['usos'] as num?)?.toInt() ?? 0);
    }

    final melhor = <String, Map<String, dynamic>>{};
    for (final r in rows) {
      final emb = r['embalagem'];
      if (emb is Map && (emb['status'] ?? 'A').toString().trim().toUpperCase() == 'I') continue;
      final c = (r['chave'] ?? '').toString();
      final atual = melhor[c];
      if (atual == null || peso(r) > peso(atual)) melhor[c] = r;
    }
    return {
      for (final e in melhor.entries)
        if ((e.value['embalagemcompraid'] as num?)?.toInt() case final id?) e.key: id,
    };
  }

  /// Guarda (ou reforça) que a [descricao] da nota é a embalagem escolhida.
  static Future<void> aprender(int embalagemId, String descricao, {int? fornecedorId}) async {
    await SupabaseConfig.client.rpc('app_embalagem_aprender_descricao', params: {
      'p_embalagemcompraid': embalagemId,
      'p_fornecedorid': fornecedorId,
      'p_descricao': descricao,
    });
  }
}
