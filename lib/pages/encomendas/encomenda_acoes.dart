import 'package:bakepro/components/action_icon_button.dart';
import 'package:bakepro/components/confirm_delete_sheet.dart';
import 'package:bakepro/pages/encomendas/encomenda_cancelar_dialog.dart';
import 'package:bakepro/pages/encomendas/encomenda_receber_dialog.dart';
import 'package:bakepro/pages/encomendas/encomenda_widgets.dart';
import 'package:bakepro/pages/estoque/estoque_pedido.dart';
import 'package:bakepro/services/encomenda_service.dart';
import 'package:bakepro/services/estoque_pedido_service.dart';
import 'package:bakepro/services/pedido_service.dart';
import 'package:bakepro/services/state/app_session_controller.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Ação sobre uma encomenda gravada. Devolve o aviso para a tela, ou null se
/// nada mudou.
typedef AcaoEncomenda = Future<String?> Function(BuildContext context, Encomenda e);

/// Ações da encomenda, iguais na lista e na tela dela.
class EncomendaAcoes {
  EncomendaAcoes._();

  /// Ícones das etapas, no padrão e na ordem dos pedidos: voltar, avançar,
  /// receber, devolver, reativar e cancelar. [agir] null = desligados.
  static List<Widget> fluxo(Encomenda e, void Function(AcaoEncomenda acao)? agir) {
    VoidCallback? faz(AcaoEncomenda acao) => agir == null ? null : () => agir(acao);
    final status = e.status;
    final anterior = _anterior(e);
    final antes = e.row['statuscancelamento']?.toString();
    final pendente = _aReceber(e);
    return [
      if (anterior != null)
        AppActionIconButton.voltarEtapa(
          tooltip: 'Voltar para "${EncomendaCodigos.statusLabel(anterior)}" (desfazer)',
          onPressed: faz(_voltar),
        ),
      if (status == EncomendaCodigos.orcamento)
        AppActionIconButton.avancarStatus(icon: Icons.thumb_up_rounded, tooltip: 'Cliente aceitou o orçamento', onPressed: faz(_aceitar)),
      if (status == EncomendaCodigos.aguardandoSinal && pendente != null)
        AppActionIconButton.avancarStatus(
            icon: PedidoCodigos.acaoAvancarIcon(status), tooltip: 'Receber o sinal', onPressed: faz(_receberProximo)),
      if (status == EncomendaCodigos.confirmada)
        AppActionIconButton.avancarStatus(
            icon: PedidoCodigos.acaoAvancarIcon(status), tooltip: 'Sinalizar como embalada', onPressed: faz(_embalar)),
      if (status == EncomendaCodigos.aguardandoDespachar)
        AppActionIconButton.avancarStatus(
            icon: PedidoCodigos.acaoAvancarIcon(status), tooltip: 'Sinalizar como despachada', onPressed: faz(_despachar)),
      if (status != EncomendaCodigos.aguardandoSinal && pendente != null)
        AppActionIconButton.registrarRecebimento(onPressed: faz(_receberProximo)),
      if (e.devolucaoPendente) AppActionIconButton.reembolso(tooltip: 'Registrar devolução', onPressed: faz(_devolver)),
      if (e.cancelada && e.valorReembolso == null && antes != null)
        AppActionIconButton.reativar(
          tooltip: 'Reativar encomenda (volta para "${EncomendaCodigos.statusLabel(antes)}")',
          onPressed: faz(_reativar),
        ),
      if (EncomendaCodigos.podeCancelar(status)) AppActionIconButton.cancelar(tooltip: 'Cancelar encomenda', onPressed: faz(_cancelar)),
    ];
  }

  /// Só o orçamento sem nada recebido; depois, cancelar mantém o histórico.
  static bool podeExcluir(Encomenda e) => e.status == EncomendaCodigos.orcamento && e.recebido == 0;

  /// Etapa anterior, para desfazer um avanço (null = não volta). Confirmada
  /// volta a aguardar o sinal desfazendo o recebimento dele.
  static String? _anterior(Encomenda e) => switch (e.status) {
        EncomendaCodigos.aguardandoSinal when e.recebido == 0 => EncomendaCodigos.orcamento,
        EncomendaCodigos.aguardandoDespachar => EncomendaCodigos.confirmada,
        EncomendaCodigos.despachada => EncomendaCodigos.aguardandoDespachar,
        _ => null,
      };

  /// Próximo pagamento a receber: o sinal enquanto se espera por ele; depois,
  /// o que vence primeiro. Orçamento e cancelada não recebem.
  static Map<String, dynamic>? _aReceber(Encomenda e) {
    if (!EncomendaCodigos.ocupaAgenda(e.status)) return null;
    return e.pagamentos
        .where((p) => p['datapagamento'] == null && (e.status != EncomendaCodigos.aguardandoSinal || p['tipo'] == EncomendaCodigos.pagSinal))
        .firstOrNull;
  }

  static Future<String?> _aceitar(BuildContext context, Encomenda e) async {
    final avisos = [
      if (e.orcamentoVencido(DateTime.now())) 'A validade do orçamento já passou.',
      ...await _avisosDaEntrega(e),
    ];
    if (!context.mounted) return null;
    final temSinal = e.pagamentos.any((p) => p['tipo'] == EncomendaCodigos.pagSinal && p['datapagamento'] == null);
    final ok = await confirmarEncomenda(
      context,
      titulo: 'O cliente aceitou?',
      texto: [
        ...avisos,
        temSinal ? 'A encomenda nº ${e.id} passa a aguardar o sinal e ocupa uma vaga na agenda.' : 'Sem sinal a receber: a encomenda nº ${e.id} já fica confirmada.',
      ].join('\n\n'),
      confirmar: 'Cliente aceitou',
    );
    if (!ok) return null;
    return _aviso(e, await EncomendaService.aceitar(e));
  }

  /// Antecedência e vaga do dia. Se a consulta falhar, não impede o aceite.
  static Future<List<String>> _avisosDaEntrega(Encomenda e) async {
    final entrega = e.entrega;
    if (entrega == null) return const [];
    try {
      final (tipos, dia) = await (EncomendaService.tipos(e.empresaId), EncomendaService.situacaoDoDia(e.empresaId, entrega, exceto: e.id)).wait;
      return EncomendaService.avisosDaEntrega(entrega, status: e.status, tipo: tipos.where((t) => t.id == e.tipoId).firstOrNull, situacao: dia);
    } catch (err) {
      debugPrint('Encomenda: avisos da entrega falharam: $err');
      return const [];
    }
  }

  static Future<String?> _receberProximo(BuildContext context, Encomenda e) async {
    final p = _aReceber(e);
    return p == null ? null : mostrarReceberPagamento(context, e, p);
  }

  /// A própria janela muda o status e baixa o estoque.
  static Future<String?> _embalar(BuildContext context, Encomenda e) async {
    const novo = EncomendaCodigos.aguardandoDespachar;
    final ok = await mostrarEmbalar(
      context,
      pedidoId: e.id,
      empresaId: e.empresaId,
      entrega: e.entrega,
      titulo: 'Encomenda embalada?',
      texto: 'Depois disso, itens e valores não mudam mais.\n\nA encomenda nº ${e.id} passa para "${EncomendaCodigos.statusLabel(novo)}".',
    );
    if (!ok) return null;
    pedidosAlterados.value++;
    return _aviso(e, novo);
  }

  static Future<String?> _despachar(BuildContext context, Encomenda e) => _mudarEtapa(context, e, EncomendaCodigos.despachada,
      titulo: e.saldo > 0 ? 'Despachar com saldo em aberto?' : 'Encomenda despachada?',
      texto: e.saldo > 0 ? 'O cliente ainda deve ${formatPtBrCurrency(e.saldo)}.' : null);

  static Future<String?> _voltar(BuildContext context, Encomenda e) async {
    final anterior = _anterior(e);
    if (anterior == null) return null;
    final aviso = await _mudarEtapa(context, e, anterior,
        titulo: 'Voltar etapa?',
        texto: switch (e.status) {
          EncomendaCodigos.despachada => 'A data de envio registrada será apagada.',
          EncomendaCodigos.aguardandoDespachar => 'O que tiver saído do estoque ao embalar volta aos mesmos lotes.',
          _ => null,
        });
    if (aviso != null && anterior == EncomendaCodigos.orcamento) {
      await SupabaseService.update('encomenda', {'dataaceite': null}, filters: {'pedidoid': e.id});
    }
    return aviso;
  }

  static Future<String?> _mudarEtapa(BuildContext context, Encomenda e, String novo, {required String titulo, String? texto}) async {
    final ok = await confirmarEncomenda(
      context,
      titulo: titulo,
      texto: [if (texto != null) texto, 'A encomenda nº ${e.id} passa para "${EncomendaCodigos.statusLabel(novo)}".'].join('\n\n'),
    );
    if (!ok) return null;
    await EncomendaService.mudarStatus(e.id, e.status!, {
      'status': novo,
      if (novo == EncomendaCodigos.despachada) 'dataenvio': gravarDataHora(DateTime.now()),
      if (e.status == EncomendaCodigos.despachada) 'dataenvio': null,
    });
    return _aviso(e, novo);
  }

  static Future<String?> _cancelar(BuildContext context, Encomenda e) async {
    final r = await mostrarCancelarEncomenda(context, e, podeAlterarValor: context.read<AppSessionController>().isAdminEmpresa);
    if (r == null) return null;
    final dados = {
      'status': EncomendaCodigos.cancelada,
      'statuscancelamento': e.status,
      'datacancelamento': gravarDataHora(DateTime.now()),
      'motivocancelamento': r.motivo,
      'valorreembolso': r.devolucao,
      'datareembolso': r.dataDevolucao == null ? null : gravarDataHora(r.dataDevolucao!),
    };
    // Já baixou o estoque: o que volta e o que se perdeu.
    final saidas = e.status == EncomendaCodigos.aguardandoDespachar ? await EstoquePedidoService.saidas(e.id) : const <SaidaPedido>[];
    if (saidas.isEmpty) {
      await EncomendaService.mudarStatus(e.id, e.status!, dados);
    } else {
      if (!context.mounted) return null;
      final perdas = await mostrarDevolucaoEstoque(context, saidas);
      if (perdas == null) return null;
      await EstoquePedidoService.cancelar(e.id, dados, perdas);
      pedidosAlterados.value++;
    }
    return 'Encomenda nº ${e.id} cancelada.${e.recebido > 0 && r.devolucao == null ? ' Devolução pendente.' : ''}';
  }

  static Future<String?> _devolver(BuildContext context, Encomenda e) async {
    final r = await mostrarCancelarEncomenda(context, e,
        podeAlterarValor: context.read<AppSessionController>().isAdminEmpresa, soDevolucao: true);
    if (r == null) return null;
    await EncomendaService.mudarStatus(e.id, EncomendaCodigos.cancelada, {
      'valorreembolso': r.devolucao,
      'datareembolso': gravarDataHora(r.dataDevolucao!),
    });
    return 'Devolução registrada.';
  }

  static Future<String?> _reativar(BuildContext context, Encomenda e) async {
    final antes = e.row['statuscancelamento']?.toString();
    if (antes == null) return null;
    final ok = await confirmarEncomenda(
      context,
      titulo: 'Reativar encomenda?',
      texto: 'A encomenda nº ${e.id} volta para "${EncomendaCodigos.statusLabel(antes)}".',
      confirmar: 'Reativar',
    );
    if (!ok) return null;
    await EncomendaService.mudarStatus(e.id, EncomendaCodigos.cancelada,
        {'status': antes, 'statuscancelamento': null, 'datacancelamento': null, 'motivocancelamento': null});
    return 'Encomenda nº ${e.id} reativada.';
  }

  static Future<String?> excluir(BuildContext context, Encomenda e) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ConfirmDeleteSheet(
        title: 'Excluir orçamento?',
        recordIdentifier: 'Encomenda nº ${e.id}${e.cliente.isEmpty ? '' : ' • ${e.cliente}'}',
        message: 'Os itens, os pagamentos previstos e as fotos também serão excluídos.\n\nEsta ação não poderá ser desfeita.',
        confirmColor: Theme.of(context).colorScheme.error,
      ),
    );
    if (ok != true) return null;
    await EncomendaService.excluir(e.id);
    return 'Encomenda nº ${e.id} excluída.';
  }

  static String _aviso(Encomenda e, String status) => 'Encomenda nº ${e.id}: ${EncomendaCodigos.statusLabel(status)}.';
}
