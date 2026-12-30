import 'package:bakepro/pages/cadastros/item/item_custo_escolha_sheet.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// Status da compra (coluna compra.status, sql/compras_11_status.sql):
/// - E = Em elaboração (compra nova): itens podem ser lançados e alterados;
/// - P = Processado ("Concluir compra"): só consulta, até "Reabrir";
/// - X = Excluído (lixeira): continua gravada, mas os itens não entram no
///   último/médio dos itens; "Reativar" volta para Em elaboração.
class CompraStatus {
  const CompraStatus._();

  static const elaboracao = 'E';
  static const processado = 'P';
  static const excluido = 'X';

  static const todos = [elaboracao, processado, excluido];

  /// Sem status (banco antes do SQL): trata como Em elaboração.
  static String de(Map<String, dynamic>? compra) {
    final s = compra?['status']?.toString().trim() ?? '';
    return todos.contains(s) ? s : elaboracao;
  }

  static String label(String s) => switch (s) {
        processado => 'Processado',
        excluido => 'Excluído',
        _ => 'Em elaboração',
      };

  static IconData icon(String s) => switch (s) {
        processado => Icons.task_alt_rounded,
        excluido => Icons.delete_outline_rounded,
        _ => Icons.edit_note_rounded,
      };

  /// Âmbar (em elaboração), verde (processado), vermelho (excluído); tons
  /// claros no tema escuro.
  static Color color(BuildContext context, String s) {
    final escuro = Theme.of(context).brightness == Brightness.dark;
    return switch (s) {
      processado => escuro ? const Color(0xFF66BB6A) : const Color(0xFF2E7D32),
      excluido => escuro ? const Color(0xFFEF5350) : const Color(0xFFC62828),
      _ => escuro ? const Color(0xFFFFB74D) : const Color(0xFFB26A00),
    };
  }

  /// Só Em elaboração deixa mexer nos dados e nos itens.
  static bool editavel(String s) => s == elaboracao;

  /// Grava o novo status. Excluir/reativar muda o último/médio dos itens (o
  /// banco recalcula): se algum ficou "a revisar", pergunta o custo.
  /// Devolve false se não conseguiu gravar (já avisa na tela).
  static Future<bool> mudar(BuildContext context, int compraId, String novo) async {
    try {
      await SupabaseConfig.client.from('compra').update({'status': novo}).eq('compraid', compraId);
    } catch (e) {
      debugPrint('Mudar status da compra $compraId falhou: $e');
      if (context.mounted) {
        // BK001: mensagem do banco em português (ex.: parte da compra já saiu do estoque).
        final motivo = e is PostgrestException && e.code == 'BK001' ? e.message : 'Não foi possível mudar o status da compra.';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(motivo)));
      }
      return false;
    }
    if (!context.mounted) return true;
    try {
      final rows = await SupabaseConfig.client.from('compraitem').select('itemid').eq('compraid', compraId);
      final ids = {
        for (final r in List<Map<String, dynamic>>.from(rows))
          if ((r['itemid'] as num?)?.toInt() case final id?) id,
      };
      if (ids.isNotEmpty && context.mounted) await ItemCustoEscolhaSheet.abrirSeHouverRevisao(context, ids);
    } catch (e) {
      debugPrint('Revisar custos depois do status da compra $compraId falhou: $e');
    }
    return true;
  }
}

/// Selo do status: ícone e texto na cor do status, fundo translúcido.
class CompraStatusSelo extends StatelessWidget {
  const CompraStatusSelo({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final cor = CompraStatus.color(context, status);
    final t = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: cor.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: cor.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(CompraStatus.icon(status), size: 14, color: cor),
          const SizedBox(width: 4),
          Text(CompraStatus.label(status), style: t.labelSmall?.copyWith(color: cor, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}
