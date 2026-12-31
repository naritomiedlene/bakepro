import 'dart:math' as math;

import 'package:bakepro/services/configuracao_service.dart';
import 'package:bakepro/services/estoque_service.dart';
import 'package:bakepro/services/pedido_service.dart' show lerDataHora;
import 'package:bakepro/services/producao_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart' show DateUtils;
import 'package:supabase_flutter/supabase_flutter.dart';

int _int(Object? v) => (v as num).toInt();
num _num(Object? v) => parsePtBrNumber(v) ?? 0;

/// Quais estoques estão COM CONTROLE em Configurações.
typedef ControleEstoque = ({bool itens, bool produtos});

/// O que falta de um produto ou item para um pedido confirmado.
class FaltaPedido {
  FaltaPedido(this.estoqueId, this.falta, this.venceAntes);

  final int estoqueId;
  final num falta;

  /// Parte da falta que existe no estoque, mas vence antes da entrega.
  final num venceAntes;
  late final EstoqueLinha linha;
}

/// Produto, embalagem ou item que o pedido embalado tirou do estoque.
class SaidaPedido {
  SaidaPedido(this.linha);

  final EstoqueLinha linha;
  num quantidade = 0;
}

/// Reserva, baixa e devolução do estoque pelos pedidos e encomendas
/// (sql/estoque_pedidos.sql).
class EstoquePedidoService {
  EstoquePedidoService._();

  static SupabaseClient get _db => SupabaseConfig.client;

  static Future<ControleEstoque> controle(int? empresaId) async => (
        itens: await ConfiguracaoService.lerBool(empresaId, ConfiguracaoService.estoqueItensControlado, forcar: true),
        produtos: await ConfiguracaoService.lerBool(empresaId, ConfiguracaoService.estoqueProdutosControlado),
      );

  static bool controlado(ControleEstoque c, EstoqueLinha l) => l.ehProduto ? c.produtos : c.itens;

  /// O que o pedido confirmado vai usar, em ordem de nome, e os lotes com saldo.
  static Future<(List<UsoProducao>, List<LoteEstoque>)> usos(int empresaId, int pedidoId) async {
    final (reservas, lotes) = await (
      _db.from('estoquereserva').select('estoqueid, quantidade').eq('pedidoid', pedidoId),
      EstoqueService.lotes(empresaId),
    ).wait;
    final linhas = await EstoqueService.porIds([for (final r in reservas) _int(r['estoqueid'])]);
    final usos = [
      for (final r in reservas)
        if (linhas[_int(r['estoqueid'])] case final l?) UsoProducao(l, _num(r['quantidade'])),
    ]..sort((a, b) => _ordem(a.linha, b.linha));
    return (usos, lotes);
  }

  /// Produtos antes, depois os itens; por nome.
  static int _ordem(EstoqueLinha a, EstoqueLinha b) =>
      a.ehProduto != b.ehProduto ? (a.ehProduto ? -1 : 1) : semAcentoMinusculo(a.nome).compareTo(semAcentoMinusculo(b.nome));

  /// Passa para "Aguardando despachar" e baixa os lotes. Ou grava tudo, ou nada. Com lote
  /// vencido, quem não é administrador precisa da [autorizacao] de um (o banco confere).
  /// O await fica aqui: a consulta do Supabase é refeita a cada vez que alguém a espera.
  static Future<void> embalar(int pedidoId, List<UsoProducao> usos, {({String email, String senha})? autorizacao}) async =>
      await _db.rpc('app_pedido_embalar', params: {
        'p_pedidoid': pedidoId,
        'p_lotes': [
          for (final u in usos)
            for (final p in u.partes) {'id': p.lote!.id, 'quantidade': p.quantidade},
        ],
        if (autorizacao != null) ...{'p_email': autorizacao.email.trim().toLowerCase(), 'p_senha': autorizacao.senha},
      });

  /// O que o pedido embalado tirou do estoque e ainda não foi devolvido.
  static Future<List<SaidaPedido>> saidas(int pedidoId) async {
    final rows = await _db
        .from('estoquemov')
        .select('estoquemovid, tipo, quantidade, estornodeid, lote:estoqueloteid(estoqueid)')
        .eq('pedidoid', pedidoId);
    final desfeitos = {for (final r in rows) r['estornodeid']};
    final somas = <int, num>{};
    for (final r in rows) {
      if (r['tipo'] != 'V' || desfeitos.contains(r['estoquemovid'])) continue;
      somas.update(_int((r['lote'] as Map)['estoqueid']), (v) => v - _num(r['quantidade']), ifAbsent: () => -_num(r['quantidade']));
    }
    final linhas = await EstoqueService.porIds(somas.keys.toList());
    return [
      for (final MapEntry(:key, :value) in somas.entries)
        if (linhas[key] case final l?) SaidaPedido(l)..quantidade = arredondarQuantidade(value),
    ]..sort((a, b) => _ordem(a.linha, b.linha));
  }

  /// Cancela um pedido que baixou estoque. [perdas]: os estoques que não voltam.
  static Future<void> cancelar(int pedidoId, Map<String, dynamic> dados, Iterable<int> perdas) async =>
      await _db.rpc('app_pedido_cancelar', params: {'p_pedidoid': pedidoId, 'p_dados': dados, 'p_perdas': perdas.toList()});

  /// O que falta para cada pedido confirmado, só do que está COM CONTROLE. O saldo atende
  /// primeiro quem entrega antes, sem os lotes que vencem antes da entrega. Falha não
  /// impede a lista de abrir.
  static Future<Map<int, List<FaltaPedido>>> faltas(int? empresaId) async {
    if (empresaId == null) return const {};
    final c = await controle(empresaId);
    if (!c.itens && !c.produtos) return const {};
    final (reservas, lotes) = await (
      _db.from('estoquereserva').select('estoqueid, pedidoid, dataentrega, quantidade').eq('empresaid', empresaId),
      EstoqueService.lotes(empresaId),
    ).wait;
    final r = distribuir(reservas, lotes);
    final linhas = await EstoqueService.porIds({for (final f in r.values.expand((x) => x)) f.estoqueId}.toList());
    final faltas = <int, List<FaltaPedido>>{};
    for (final MapEntry(key: pedido, value: lista) in r.entries) {
      for (final f in lista) {
        final l = linhas[f.estoqueId];
        if (l == null || !controlado(c, l)) continue;
        (faltas[pedido] ??= []).add(f..linha = l);
      }
      faltas[pedido]?.sort((a, b) => _ordem(a.linha, b.linha));
    }
    return faltas;
  }

  /// Reparte os lotes entre as reservas. Devolve só o que falta, por pedido.
  static Map<int, List<FaltaPedido>> distribuir(List<Map<String, dynamic>> reservas, List<LoteEstoque> lotes) {
    final saldos = {for (final l in lotes) l.id: l.saldo};
    final entregas = {for (final r in reservas) r: lerDataHora(r['dataentrega'])};
    final ordem = [...reservas]..sort((a, b) {
        final da = entregas[a], db = entregas[b];
        if (da != null && db != null && da != db) return da.compareTo(db);
        if ((da == null) != (db == null)) return da == null ? 1 : -1;
        return _int(a['pedidoid']).compareTo(_int(b['pedidoid']));
      });
    final faltas = <int, List<FaltaPedido>>{};
    for (final r in ordem) {
      final estoque = _int(r['estoqueid']);
      final entrega = entregas[r];
      var resta = _num(r['quantidade']);
      num venceAntes = 0;
      for (final l in lotes) {
        if (l.estoqueId != estoque || l.vencido) continue;
        if (venceAntesDaEntrega(l, entrega)) {
          venceAntes += saldos[l.id]!;
          continue;
        }
        final q = math.min(saldos[l.id]!, resta);
        saldos[l.id] = saldos[l.id]! - q;
        resta -= q;
      }
      resta = arredondarQuantidade(resta);
      if (resta > 0) {
        (faltas[_int(r['pedidoid'])] ??= []).add(FaltaPedido(estoque, resta, arredondarQuantidade(math.min(venceAntes, resta))));
      }
    }
    return faltas;
  }

  static bool venceAntesDaEntrega(LoteEstoque l, DateTime? entrega) =>
      l.validade != null && entrega != null && l.validade!.isBefore(DateUtils.dateOnly(entrega));
}
