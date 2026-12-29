import 'package:bakepro/services/produto_revenda_service.dart';
import 'package:bakepro/supabase/supabase_config.dart';
import 'package:bakepro/utils/number_parsing.dart';
import 'package:flutter/foundation.dart';

class NfceException implements Exception {
  const NfceException(this.mensagem);
  final String mensagem;
  @override
  String toString() => mensagem;
}

/// Configuração do cupom fiscal da empresa (tabela `empresafiscal`, sem os
/// tokens: o app grava, mas não lê).
class NfceConfig {
  const NfceConfig({
    required this.ativo,
    required this.ambiente,
    required this.cfop,
    required this.csosn,
    this.temTokenHomologacao = false,
    this.temTokenProducao = false,
  });

  final bool ativo;

  /// 'H' homologação (testes) ou 'P' produção.
  final String ambiente;
  final String cfop;
  final String csosn;
  final bool temTokenHomologacao;
  final bool temTokenProducao;

  bool get producao => ambiente == 'P';

  static const padrao = NfceConfig(ativo: false, ambiente: 'H', cfop: '5102', csosn: '102');
}

/// Cupom fiscal (NFC-e) gravado em `notafiscal` pela função `nfce`.
class NotaFiscal {
  NotaFiscal(this.row);
  final Map<String, dynamic> row;

  String get status => (row['status'] ?? '').toString();
  bool get autorizada => status == 'autorizado';
  bool get cancelada => status == 'cancelado';
  bool get processando => status == 'processando_autorizacao';
  bool get comErro => !autorizada && !cancelada && !processando;
  bool get homologacao => (row['ambiente'] ?? '').toString() == 'H';

  /// Vale (ou pode passar a valer) na SEFAZ: trava as mudanças no pedido. O
  /// cupom de teste (homologação) não trava.
  bool get travaPedido => !homologacao && (autorizada || processando);
  String? get numero => row['numero']?.toString();
  String? get serie => row['serie']?.toString();
  String? get chave => row['chave']?.toString();
  String? get mensagem => row['mensagem']?.toString();
  String? get danfe => row['caminhodanfe']?.toString();
  String? get xml => row['caminhoxml']?.toString();
  DateTime? get dataEmissao => DateTime.tryParse(row['dataemissao']?.toString() ?? '');

  /// Prazo da SEFAZ para cancelar a NFC-e: 30 minutos após a emissão.
  bool get podeCancelar {
    if (!autorizada) return false;
    final d = dataEmissao;
    if (d == null) return true;
    // dataemissao é gravada em UTC (now() do banco, sem fuso).
    final emitida = DateTime.utc(d.year, d.month, d.day, d.hour, d.minute, d.second);
    return DateTime.now().toUtc().difference(emitida).inMinutes < 30;
  }

  String get statusLabel => switch (status) {
        'autorizado' => 'Autorizado',
        'cancelado' => 'Cancelado',
        'processando_autorizacao' => 'Processando',
        'denegado' => 'Denegado',
        _ => 'Com erro',
      };
}

/// Cupom fiscal (NFC-e) pela Focus NFe, via função `nfce` do Supabase.
class NfceService {
  NfceService._();

  /// Configuração da empresa; null se a tabela ainda não existe (SQL não rodado).
  static Future<NfceConfig?> carregarConfig(int? empresaId, {bool comTokens = false}) async {
    if (empresaId == null) return null;
    try {
      final row = await SupabaseConfig.client
          .from('empresafiscal')
          .select('empresaid,ativo,ambiente,cfop,csosn')
          .eq('empresaid', empresaId)
          .maybeSingle();
      var temH = false, temP = false;
      if (comTokens && row != null) {
        final t = await SupabaseConfig.client.rpc('app_empresafiscal_tokens', params: {'p_empresaid': empresaId});
        final lista = t is List ? t : const [];
        if (lista.isNotEmpty && lista.first is Map) {
          temH = lista.first['temhomologacao'] == true;
          temP = lista.first['temproducao'] == true;
        }
      }
      if (row == null) return NfceConfig.padrao;
      return NfceConfig(
        ativo: row['ativo'] == true,
        ambiente: (row['ambiente'] ?? 'H').toString().trim().toUpperCase() == 'P' ? 'P' : 'H',
        cfop: (row['cfop'] ?? '5102').toString().trim(),
        csosn: (row['csosn'] ?? '102').toString().trim(),
        temTokenHomologacao: temH,
        temTokenProducao: temP,
      );
    } catch (e) {
      debugPrint('NfceService: falha ao ler empresafiscal: $e');
      return null;
    }
  }

  /// Grava a configuração. Tokens vazios/null mantêm os já cadastrados.
  static Future<void> salvarConfig(
    int empresaId, {
    required bool ativo,
    required String ambiente,
    required String cfop,
    required String csosn,
    String? tokenHomologacao,
    String? tokenProducao,
  }) async {
    final h = tokenHomologacao?.trim() ?? '';
    final p = tokenProducao?.trim() ?? '';
    final dados = {
      'ativo': ativo,
      'ambiente': ambiente,
      'cfop': cfop.trim(),
      'csosn': csosn.trim(),
      if (h.isNotEmpty) 'tokenhomologacao': h,
      if (p.isNotEmpty) 'tokenproducao': p,
    };
    // Sem upsert: o ON CONFLICT exigiria permissão de leitura nos tokens.
    final tabela = SupabaseConfig.client.from('empresafiscal');
    final existe = await tabela.select('empresaid').eq('empresaid', empresaId).maybeSingle();
    if (existe == null) {
      await SupabaseConfig.client.from('empresafiscal').insert({'empresaid': empresaId, ...dados});
    } else {
      await SupabaseConfig.client.from('empresafiscal').update(dados).eq('empresaid', empresaId);
    }
  }

  /// Última nota do pedido (null se nunca emitiu ou a tabela não existe).
  static Future<NotaFiscal?> ultimaNota(int pedidoId) async {
    try {
      final row = await SupabaseConfig.client
          .from('notafiscal')
          .select()
          .eq('pedidoid', pedidoId)
          .order('notafiscalid', ascending: false)
          .limit(1)
          .maybeSingle();
      return row == null ? null : NotaFiscal(Map<String, dynamic>.from(row));
    } catch (e) {
      debugPrint('NfceService: falha ao ler notafiscal: $e');
      return null;
    }
  }

  /// Todas as notas do pedido, da mais nova para a mais antiga. Diferente de
  /// [ultimaNota], deixa a falha subir: quem chama decide se apaga ou cancela
  /// o pedido e não pode confundir "não consegui ler" com "não tem cupom".
  static Future<List<NotaFiscal>> notasDoPedido(int pedidoId) async {
    final rows = await SupabaseConfig.client
        .from('notafiscal')
        .select()
        .eq('pedidoid', pedidoId)
        .order('notafiscalid', ascending: false);
    return [for (final r in rows) NotaFiscal(Map<String, dynamic>.from(r))];
  }

  /// Forma de entrega do pedido (R, P, A ou D); null se não deu para ler.
  static Future<String?> formaEntrega(int pedidoId) async {
    try {
      final row = await SupabaseConfig.client.from('pedido').select('formaentrega').eq('pedidoid', pedidoId).maybeSingle();
      return row?['formaentrega']?.toString().trim().toUpperCase();
    } catch (e) {
      debugPrint('NfceService: falha ao ler a forma de entrega: $e');
      return null;
    }
  }

  /// Último cupom de cada pedido (para o selo na lista). Vazio se falhar.
  static Future<Map<int, NotaFiscal>> ultimaNotaPorPedido(List<int> pedidoIds) async {
    if (pedidoIds.isEmpty) return const {};
    try {
      final rows = await SupabaseConfig.client
          .from('notafiscal')
          .select('notafiscalid,pedidoid,status,ambiente')
          .inFilter('pedidoid', pedidoIds)
          .order('notafiscalid', ascending: false);
      final m = <int, NotaFiscal>{};
      for (final r in rows) {
        final id = r['pedidoid'];
        if (id is num) m.putIfAbsent(id.toInt(), () => NotaFiscal(Map<String, dynamic>.from(r)));
      }
      return m;
    } catch (e) {
      debugPrint('NfceService: falha ao ler os cupons dos pedidos: $e');
      return const {};
    }
  }

  /// O que falta no cadastro dos produtos do pedido para o cupom sair (a função
  /// nfce recusa a emissão nesse caso), como "Macaron (NCM)". Null se não deu
  /// para conferir.
  static Future<List<String>?> produtosIncompletos(int pedidoId) async {
    try {
      final kits = await SupabaseConfig.client.from('pedidokit').select('kitid').eq('pedidoid', pedidoId);
      final ids = {for (final k in kits) k['kitid']}.whereType<Object>().toList();
      if (ids.isEmpty) return const [];
      final rows = await SupabaseConfig.client
          .from('kitproduto')
          .select('produto:produtoid(nome,tipo,valorvenda,ncm,cfop,csosn)')
          .inFilter('kitid', ids);
      int digitos(Object? v) => (v ?? '').toString().replaceAll(RegExp(r'\D'), '').length;
      final faltas = <String>{};
      for (final r in rows) {
        final p = r['produto'] as Map?;
        if (p == null) continue;
        final revenda = p['tipo']?.toString() == ProdutoRevenda.revenda;
        final falta = [
          if (digitos(p['ncm']) != 8) 'NCM',
          if ((parsePtBrNumber(p['valorvenda']) ?? 0) <= 0) 'valor de venda',
          if (revenda && digitos(p['cfop']) != 4) 'CFOP',
          if (revenda && digitos(p['csosn']) != 3) 'CSOSN',
        ];
        if (falta.isNotEmpty) faltas.add('${p['nome']} (${falta.join(', ')})');
      }
      return faltas.toList()..sort();
    } catch (e) {
      debugPrint('NfceService: falha ao conferir os produtos do cupom: $e');
      return null;
    }
  }

  static Future<NotaFiscal?> _chamar(Map<String, dynamic> corpo) async {
    try {
      final res = await SupabaseConfig.client.functions.invoke('nfce', body: corpo);
      final data = res.data;
      if (data is! Map) throw const NfceException('Resposta inesperada da função nfce.');
      final m = Map<String, dynamic>.from(data);
      if (m['ok'] != true) throw NfceException(m['erro']?.toString() ?? 'Falha no cupom fiscal.');
      final nota = m['nota'];
      return nota is Map ? NotaFiscal(Map<String, dynamic>.from(nota)) : null;
    } on NfceException {
      rethrow;
    } catch (e) {
      debugPrint('nfce: falha ao chamar a função: $e');
      final msg = e.toString();
      if (msg.contains('404') || msg.contains('NOT_FOUND') || msg.contains('Failed to fetch')) {
        throw const NfceException('A função "nfce" ainda não foi publicada no Supabase (ou não respondeu).');
      }
      throw const NfceException('Não foi possível falar com o emissor do cupom agora. Tente de novo.');
    }
  }

  /// Emite o cupom do pedido; [documentoNaNota] põe o CPF/CNPJ do cliente
  /// (nos pedidos com entrega a função envia sempre, com o endereço).
  /// Página do cupom (DANFE) da última nota autorizada, buscada pela função
  /// (o navegador não deixa ler o site da Focus direto). Devolve o HTML e o
  /// endereço original (base para imagens e estilos).
  static Future<({String html, String url})> danfe(int pedidoId) async {
    try {
      final res = await SupabaseConfig.client.functions.invoke('nfce', body: {'acao': 'danfe', 'pedidoId': pedidoId});
      final data = res.data;
      if (data is! Map) throw const NfceException('Resposta inesperada da função nfce.');
      if (data['ok'] != true) throw NfceException(data['erro']?.toString() ?? 'Não foi possível abrir o cupom.');
      return (html: (data['html'] ?? '').toString(), url: (data['url'] ?? '').toString());
    } on NfceException {
      rethrow;
    } catch (e) {
      debugPrint('NfceService: falha ao buscar o DANFE: $e');
      throw const NfceException('Não foi possível abrir o cupom. Tente de novo.');
    }
  }

  /// Arquivo XML da última nota do pedido (autorizada ou cancelada).
  static Future<String> xml(int pedidoId) async {
    try {
      final res = await SupabaseConfig.client.functions.invoke('nfce', body: {'acao': 'xml', 'pedidoId': pedidoId});
      final data = res.data;
      if (data is! Map) throw const NfceException('Resposta inesperada da função nfce.');
      if (data['ok'] != true) {
        final erro = data['erro']?.toString() ?? 'Não foi possível baixar o XML.';
        throw NfceException(
          erro.startsWith('Ação desconhecida') ? 'Publique a versão nova da função "nfce" no Supabase para baixar o XML.' : erro,
        );
      }
      return (data['xml'] ?? '').toString();
    } on NfceException {
      rethrow;
    } catch (e) {
      debugPrint('NfceService: falha ao buscar o XML: $e');
      throw const NfceException('Não foi possível baixar o XML. Tente de novo.');
    }
  }

  static Future<NotaFiscal?> emitir(int pedidoId, {bool documentoNaNota = false}) =>
      _chamar({'acao': 'emitir', 'pedidoId': pedidoId, 'documentoNaNota': documentoNaNota});

  static Future<NotaFiscal?> consultar(int pedidoId) => _chamar({'acao': 'consultar', 'pedidoId': pedidoId});

  static Future<NotaFiscal?> cancelar(int pedidoId, String justificativa) =>
      _chamar({'acao': 'cancelar', 'pedidoId': pedidoId, 'justificativa': justificativa});
}
