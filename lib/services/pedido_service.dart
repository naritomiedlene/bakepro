import 'package:bakepro/utils/text_normalization.dart';
import 'package:flutter/material.dart';

/// Nome do cliente genérico usado nos pedidos de aplicativo (Delivery).
/// Criado sozinho ao escolher Delivery no pedido; não pode ser excluído.
const String kNomeClienteAplicativo = 'Cliente de aplicativo';

/// O cliente [nome] é o cliente genérico dos pedidos de aplicativo.
bool ehClienteAplicativo(Object? nome) => semAcentoMinusculo(nome?.toString().trim() ?? '') == semAcentoMinusculo(kNomeClienteAplicativo);

/// Nome do cliente para exibir no pedido: o nome no app (`nomeclienteapp`),
/// se houver; senão o nome do cadastro (`cliente:clienteid(nome)` embutido).
String nomeClienteDoPedido(Map<String, dynamic> pedido) {
  final app = pedido['nomeclienteapp']?.toString().trim() ?? '';
  if (app.isNotEmpty) return app;
  return ((pedido['cliente'] as Map?)?['nome'] ?? '').toString().trim();
}

/// Códigos e rótulos do Pedido (colunas char(1) da tabela `pedido`).
///
/// Tipos (`tipopedido`): B = Balcão via WhatsApp, D = Delivery (aplicativo).
/// E = Encomenda: tem tela e lista próprias (ver `encomenda_service.dart`).
/// Tipo D sempre tem forma de entrega D (entregador do aplicativo).
class PedidoCodigos {
  PedidoCodigos._();

  static const tipoBalcao = 'B';
  static const tipoDelivery = 'D';
  static const tipoEncomenda = 'E';

  static const entregaRetirada = 'R';
  static const entregaPropria = 'P';

  /// Pedido do balcão entregue por entregador de aplicativo (ex.: entrega
  /// avulsa do iFood). Usa o endereço do cliente e o aplicativo escolhido.
  static const entregaApp = 'A';
  static const entregaDelivery = 'D';

  static const pagamentoPix = 'P';
  static const pagamentoCartao = 'C';

  /// Dinheiro: usa o preço praticado de PIX e não tem taxa de pagamento.
  static const pagamentoDinheiro = 'D';

  /// Delivery: o cliente paga na plataforma do app (iFood, Keeta, 99).
  static const pagamentoApp = 'A';

  /// Só na encomenda (tipo E): ainda não aceita pelo cliente.
  static const statusOrcamento = 'O';
  static const statusAguardandoPagamento = 'A';
  static const statusAguardandoEmbalar = 'E';
  static const statusAguardandoDespachar = 'D';
  static const statusDespachado = 'X';
  static const statusCancelado = 'C';

  /// Status na ordem do fluxo (do registro ao despacho) + Cancelado.
  static const List<String> statusFluxo = [
    statusAguardandoPagamento,
    statusAguardandoEmbalar,
    statusAguardandoDespachar,
    statusDespachado,
    statusCancelado,
  ];

  /// Próximo status do fluxo pelo botão da lista (null = não avança):
  /// Aguardando pagamento → embalar → despachar → Despachado.
  static String? proximoStatus(String? c) => switch (c) {
        statusAguardandoPagamento => statusAguardandoEmbalar,
        statusAguardandoEmbalar => statusAguardandoDespachar,
        statusAguardandoDespachar => statusDespachado,
        _ => null,
      };

  /// Dica (hover) do ícone que avança o pedido a partir do status [c].
  static String? acaoAvancarLabel(String? c) => switch (c) {
        statusAguardandoPagamento => 'Sinalizar como pagamento confirmado',
        statusAguardandoEmbalar => 'Sinalizar como embalado',
        statusAguardandoDespachar => 'Sinalizar como despachado',
        _ => null,
      };

  static IconData acaoAvancarIcon(String? c) => switch (c) {
        statusAguardandoPagamento => Icons.price_check_rounded,
        statusAguardandoEmbalar => Icons.inventory_2_rounded,
        _ => Icons.local_shipping_rounded,
      };

  /// Status com que o pedido nasce: Delivery (pago no app) já entra em
  /// Aguardando embalar; os demais, em Aguardando pagamento.
  static String statusInicial(String? tipo) => tipo == tipoDelivery ? statusAguardandoEmbalar : statusAguardandoPagamento;

  /// Etapa anterior, para desfazer um avanço por engano (null = não volta).
  /// Delivery não volta para Aguardando pagamento (foi pago no app).
  static String? statusAnterior(String? c, {String? tipo}) => switch (c) {
        statusAguardandoEmbalar when tipo == tipoDelivery => null,
        statusAguardandoEmbalar => statusAguardandoPagamento,
        statusAguardandoDespachar => statusAguardandoEmbalar,
        statusDespachado => statusAguardandoDespachar,
        _ => null,
      };

  /// O pagamento já foi confirmado (inclui o cancelado depois de pago).
  static bool foiPago(String? status, String? statusCancelamento) {
    final s = status == statusCancelado ? statusCancelamento : status;
    return s == statusAguardandoEmbalar || s == statusAguardandoDespachar || s == statusDespachado;
  }

  /// Cancela enquanto não despachou (depois do despacho, não cancela mais).
  static bool podeCancelar(String? c) =>
      c == statusAguardandoPagamento || c == statusAguardandoEmbalar || c == statusAguardandoDespachar;

  /// Pago e ainda não despachado: o cancelamento devolve o dinheiro ao cliente.
  /// Delivery não: quem devolve é o app (iFood etc.).
  /// [aReceber]: pagar depois ainda não recebido (não há o que devolver).
  static bool cancelaComReembolso(String? c, {String? tipo, bool aReceber = false}) =>
      !aReceber && tipo != tipoDelivery && (c == statusAguardandoEmbalar || c == statusAguardandoDespachar);

  /// Cancelado com o status de antes conhecido e sem reembolso feito: pode
  /// voltar a ser um pedido ativo, no status em que estava.
  static bool podeReativar(String? status, String? statusCancelamento, num? valorReembolso) =>
      status == statusCancelado &&
      podeCancelar(statusCancelamento) &&
      valorReembolso == null;

  /// Cancelado depois de pago e o reembolso ainda não foi registrado.
  /// [naoRecebido]: era pagar depois e o pagamento não tinha sido recebido.
  static bool reembolsoPendente(String? status, String? statusCancelamento, num? valorReembolso, {String? tipo, bool naoRecebido = false}) =>
      status == statusCancelado &&
      cancelaComReembolso(statusCancelamento, tipo: tipo, aReceber: naoRecebido) &&
      valorReembolso == null;

  /// Excluir só o pedido ainda não pago; depois, o histórico fica (cancelar).
  /// Delivery (pago no app): pode excluir até ser embalado.
  static bool podeExcluir(String? c, {String? tipo, bool pagarDepois = false}) => podeEditar(c, tipo: tipo, pagarDepois: pagarDepois);

  /// Só o pedido ainda não pago pode ser editado; depois, só visualização.
  /// Delivery (pago no app) e Pagar depois: pode editar até ser embalado.
  static bool podeEditar(String? status, {String? tipo, bool pagarDepois = false}) =>
      status == null ||
      status == statusAguardandoPagamento ||
      ((tipo == tipoDelivery || pagarDepois) && status == statusAguardandoEmbalar);

  /// Pago e ainda não despachado: edição parcial — só data/hora prevista,
  /// endereço, nº da entrega/pedido no app, nome no app e observação.
  /// Tipo, pagamento, cliente, kits e valores ficam travados.
  static bool podeEditarParcial(String? status, {String? tipo, bool pagarDepois = false}) =>
      !podeEditar(status, tipo: tipo, pagarDepois: pagarDepois) &&
      (status == statusAguardandoEmbalar || status == statusAguardandoDespachar);

  static String tipoLabel(String? c) => switch (c) {
        tipoBalcao => 'Balcão / WhatsApp',
        tipoDelivery => 'Delivery',
        tipoEncomenda => 'Encomenda',
        _ => c ?? '',
      };

  /// Formas que levam o pedido até o endereço do cliente.
  static bool usaEndereco(String? c) => c == entregaPropria || c == entregaApp;

  static String entregaLabel(String? c) => switch (c) {
        entregaRetirada => 'Retirada',
        entregaPropria => 'Entrega própria',
        entregaApp => 'Entregador de app',
        entregaDelivery => 'Delivery (app)',
        _ => c ?? '',
      };

  static IconData entregaIcon(String? c) => switch (c) {
        entregaRetirada => Icons.storefront_rounded,
        entregaPropria => Icons.local_shipping_rounded,
        entregaApp => Icons.two_wheeler_rounded,
        _ => Icons.delivery_dining_rounded,
      };

  static String pagamentoLabel(String? c) => switch (c) {
        pagamentoPix => 'PIX',
        pagamentoCartao => 'Cartão de crédito',
        pagamentoDinheiro => 'Dinheiro',
        pagamentoApp => 'Pago no app',
        _ => '',
      };

  static IconData pagamentoIcon(String? c) => switch (c) {
        null => Icons.help_outline_rounded,
        pagamentoPix => Icons.pix_rounded,
        pagamentoDinheiro => Icons.payments_rounded,
        pagamentoApp => Icons.phone_iphone_rounded,
        _ => Icons.credit_card_rounded,
      };

  /// "Pagar depois" (pedidos de amigos): só Balcão com Retirada ou Entrega
  /// própria. O pedido segue para embalar/despachar antes do pagamento.
  static bool podePagarDepois(String? tipo, String? formaEntrega) =>
      tipo == tipoBalcao && (formaEntrega == entregaRetirada || formaEntrega == entregaPropria);

  /// Pagar depois e o pagamento ainda não foi recebido (informação à parte
  /// do status; cancelado não fica a receber).
  static bool aReceber(Object? pagarDepois, Object? dataRecebimento, String? status) =>
      pagarDepois == true && dataRecebimento == null && status != statusCancelado;

  static String statusLabel(String? c) => switch (c) {
        statusAguardandoPagamento => 'Aguardando pagamento',
        statusAguardandoEmbalar => 'Aguardando embalar',
        statusAguardandoDespachar => 'Aguardando despachar',
        statusDespachado => 'Despachado',
        statusCancelado => 'Cancelado',
        _ => c ?? '',
      };

  static IconData statusIcon(String? c) => switch (c) {
        statusAguardandoPagamento => Icons.payments_rounded,
        statusAguardandoEmbalar => Icons.inventory_2_rounded,
        statusAguardandoDespachar => Icons.outbox_rounded,
        statusDespachado => Icons.check_circle_rounded,
        statusCancelado => Icons.cancel_rounded,
        _ => Icons.help_outline_rounded,
      };

  /// Cor do status, do mais calmo ao mais urgente (o que exige ação da
  /// confeitaria chama mais atenção):
  ///   Cancelado (cinza) → Despachado (verde) → Aguardando pagamento (azul)
  ///   → Aguardando embalar (âmbar) → Aguardando despachar (vermelho).
  /// Tons mais claros no tema escuro, para manter o contraste.
  static Color statusColor(BuildContext context, String? c) {
    final escuro = Theme.of(context).brightness == Brightness.dark;
    return switch (c) {
      statusAguardandoPagamento => escuro ? const Color(0xFF64B5F6) : const Color(0xFF1565C0),
      statusAguardandoEmbalar => escuro ? const Color(0xFFFFB74D) : const Color(0xFFB26A00),
      statusAguardandoDespachar => escuro ? const Color(0xFFEF5350) : const Color(0xFFC62828),
      statusDespachado => escuro ? const Color(0xFF66BB6A) : const Color(0xFF2E7D32),
      _ => Theme.of(context).colorScheme.onSurfaceVariant,
    };
  }

  /// Intensidade do fundo do selo de status (0 = só contorno, 1 = sólido):
  /// quanto mais urgente, mais preenchido.
  static double statusPreenchimento(String? c) => switch (c) {
        statusAguardandoDespachar => 1,
        statusAguardandoEmbalar => 0.28,
        statusAguardandoPagamento => 0.14,
        _ => 0.08,
      };
}

/// Avisa as telas que algum pedido foi salvo/excluído (a lista recarrega
/// mesmo quando foi montada por baixo do pedido, sem `await context.push`).
final ValueNotifier<int> pedidosAlterados = ValueNotifier<int>(0);

/// Data/hora no formato dd/mm/aaaa hh:mm (vazio se nulo).
/// dd/mm/aaaa (sem hora).
String formatarDataBr(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

String formatarDataHoraBr(DateTime? d) {
  if (d == null) return '';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
}

/// Lê um timestamp do banco (sem fuso) como hora local.
DateTime? lerDataHora(Object? v) {
  final raw = v?.toString().trim() ?? '';
  if (raw.isEmpty) return null;
  return DateTime.tryParse(raw.replaceFirst(RegExp(r'(Z|[+-]\d{2}:?\d{2})$'), ''));
}

/// Timestamp para gravar (hora local, sem fuso; coluna `timestamp`).
String gravarDataHora(DateTime d) => DateTime(d.year, d.month, d.day, d.hour, d.minute).toIso8601String();
