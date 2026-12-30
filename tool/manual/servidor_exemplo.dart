// Servidor local que se passa pelo Supabase, com os dados de dados_exemplo.dart.
// Entende só as consultas de leitura que o app faz; nada é gravado e nenhum
// banco de verdade é acessado.
import 'dart:convert';
import 'dart:io';

import 'dados_exemplo.dart';

class ServidorExemplo {
  ServidorExemplo._(this._http, this._banco, this._site);

  final HttpServer _http;
  final Banco _banco;
  final String _site;

  /// Consultas em andamento e a hora da última: diz quando a tela carregou.
  int emAndamento = 0;
  DateTime ultima = DateTime.now();

  /// O que o servidor não soube responder.
  final problemas = <String>{};

  int get porta => _http.port;

  static Future<ServidorExemplo> iniciar(Banco banco, String site, {int porta = 0}) async {
    final s = ServidorExemplo._(await HttpServer.bind(InternetAddress.loopbackIPv4, porta), banco, site);
    // Foto dos custos dos pedidos pagos, no formato que o banco grava.
    banco['pedidofoto'] = [
      for (final p in banco['pedido']!)
        if (const ['E', 'D', 'X'].contains(p['status']))
          {'pedidoid': p['pedidoid'], 'empresaid': p['empresaid'], 'datafoto': p['datapedido'], 'dados': s._foto(p['pedidoid'] as int)},
    ];
    s._http.listen(s._atender);
    return s;
  }

  Future<void> parar() => _http.close(force: true);

  Linha _foto(int pedidoId) {
    List<Linha> buscar(String tabela, String select, bool Function(Linha) onde) =>
        [for (final l in _banco[tabela]!.where(onde)) _projetar(tabela, l, _partes(select))!];
    final kits = {for (final k in _banco['pedidokit']!.where((k) => k['pedidoid'] == pedidoId)) k['kitid']};
    // Encomenda: cada produto avulso é um "kit" negativo com 1 unidade dele.
    final avulsos = {for (final x in _banco['pedidoproduto']!.where((x) => x['pedidoid'] == pedidoId)) x['produtoid']};
    final kps = [
      ...buscar(
        'kitproduto',
        'kitid,produtoid,quantidade,produto:produtoid(nome,qtdproduzida,categoria:categoriaid(categoriaid,nome,percentualrateiodespesa,quantidadeproducaomes))',
        (l) => kits.contains(l['kitid'])),
      for (final p in buscar(
          'produto',
          'produtoid,nome,qtdproduzida,categoria:categoriaid(categoriaid,nome,percentualrateiodespesa,quantidadeproducaomes)',
          (l) => avulsos.contains(l['produtoid'])))
        {'kitid': -(p['produtoid'] as int), 'produtoid': p['produtoid'], 'quantidade': 1, 'produto': p},
    ];
    final produtos = {for (final kp in kps) kp['produtoid']};
    return {
      'kitproduto': kps,
      'kitembalagem': buscar('kitembalagem', 'kitid,itemid,quantidade,item:itemid(nome,custounitario)', (l) => kits.contains(l['kitid'])),
      'produtoreceita': [
        ...buscar('produtoreceita', 'produtoid,receitaid,quantidadereceita,receita:receitaid(nome,custoreceita,qtdreceita,unidade:unidadeid(unidade))',
            (l) => produtos.contains(l['produtoid'])),
        for (final p in buscar('produto', 'produtoid,item:itemid(itemid,nome,custounitario,unidade:unidadeid(unidade))',
            (l) => l['tipo'] == 'R' && produtos.contains(l['produtoid'])))
          {
            'produtoid': p['produtoid'],
            'receitaid': -(p['item']['itemid'] as int),
            'quantidadereceita': 1,
            'receita': {'nome': p['item']['nome'], 'custoreceita': p['item']['custounitario'], 'qtdreceita': 1, 'unidade': p['item']['unidade']},
          },
      ],
      'empresasetup': _banco['empresasetup']!.first,
      'despesafixa': buscar('despesafixa', 'despesafixaid,nome,valormensal', (_) => true),
      'despesavariavel': buscar('despesavariavel', 'despesavariavelid,valormensal,item:itemid(nome)', (_) => true),
    };
  }

  Future<void> _atender(HttpRequest r) async {
    final api = r.uri.path.startsWith('/rest/') || r.uri.path.startsWith('/auth/') || r.uri.path.startsWith('/storage/');
    if (api) emAndamento++;
    try {
      if (r.uri.path.startsWith('/rest/v1/')) {
        await _consulta(r);
      } else if (r.uri.path.startsWith('/auth/v1/')) {
        _json(r, r.uri.path.endsWith('/user') ? _usuario : _sessao);
      } else if (api || r.uri.path.startsWith('/functions/')) {
        _json(r, const []);
      } else if (r.uri.path.startsWith('/realtime/')) {
        r.response.statusCode = 404;
      } else {
        await _arquivo(r);
      }
    } catch (e) {
      problemas.add('${r.method} ${Uri.decodeFull('${r.uri}')}: $e');
      r.response.statusCode = 500;
    } finally {
      await r.response.close().catchError((_) => null);
      if (api) {
        emAndamento--;
        ultima = DateTime.now();
      }
    }
  }

  void _json(HttpRequest r, Object? corpo, [int status = 200]) {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(corpo));
  }

  static const _usuario = {
    'id': '00000000-0000-4000-8000-000000000001',
    'aud': 'authenticated',
    'role': 'authenticated',
    'email': 'clara@exemplo.com',
    'app_metadata': <String, dynamic>{},
    'user_metadata': <String, dynamic>{},
    'created_at': '2026-01-01T00:00:00Z',
  };

  static Map<String, dynamic> get _sessao {
    String parte(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
    final vence = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 86400;
    return {
      'access_token': '${parte({'alg': 'HS256', 'typ': 'JWT'})}.${parte({'sub': _usuario['id'], 'role': 'authenticated', 'exp': vence})}.exemplo',
      'token_type': 'bearer',
      'expires_in': 86400,
      'expires_at': vence,
      'refresh_token': 'exemplo',
      'user': _usuario,
    };
  }

  Future<void> _arquivo(HttpRequest r) async {
    final nome = r.uri.path == '/' ? 'index.html' : Uri.decodeComponent(r.uri.path.substring(1));
    final f = File('$_site/$nome');
    if (nome.contains('..') || !f.existsSync()) {
      r.response.statusCode = 404;
      return;
    }
    const tipos = {'html': 'text/html', 'js': 'text/javascript', 'mjs': 'text/javascript', 'wasm': 'application/wasm', 'json': 'application/json', 'svg': 'image/svg+xml', 'png': 'image/png'};
    r.response.headers.set('content-type', tipos[nome.split('.').last] ?? 'application/octet-stream');
    await r.response.addStream(f.openRead());
  }

  // Consultas -------------------------------------------------------------------

  Future<void> _consulta(HttpRequest r) async {
    final tabela = r.uri.pathSegments[2];
    if (tabela == 'rpc' && r.uri.pathSegments.last == 'app_producao_receita') {
      final e = (jsonDecode(await utf8.decodeStream(r)) as Map)['p_estoqueid'] as int;
      return _json(r, [for (final u in receitaDeProducao(_banco, e).entries) {'estoqueid': u.key, 'quantidade': u.value}]);
    }
    if (r.method != 'GET' && r.method != 'HEAD') {
      // Gravações são aceitas e ignoradas.
      final corpo = await utf8.decodeStream(r);
      problemas.add('gravação ignorada: ${r.method} $tabela $corpo');
      _json(r, const [], r.method == 'POST' ? 201 : 200);
      return;
    }
    if (!_banco.containsKey(tabela)) problemas.add('tabela sem dados: $tabela');
    final q = r.uri.queryParametersAll;
    final partes = _partes(q['select']?.first ?? '*');
    var linhas = <Linha>[
      for (final l in _banco[tabela] ?? const <Linha>[])
        if (_passa(tabela, l, q))
          if (_projetar(tabela, l, partes) case final p?) {...l, '_saida': p},
    ];
    for (final o in (q['order']?.first ?? '').split(',').where((o) => o.isNotEmpty).toList().reversed) {
      final [coluna, ...resto] = o.split('.');
      final sinal = resto.contains('desc') ? -1 : 1;
      final indexadas = linhas.indexed.toList()
        ..sort((a, b) {
          final c = _comparar(a.$2[coluna], b.$2[coluna]) * sinal;
          return c != 0 ? c : a.$1.compareTo(b.$1);
        });
      linhas = [for (final (_, l) in indexadas) l];
    }
    final total = linhas.length;
    final pular = int.parse(q['offset']?.first ?? '0');
    final limite = int.parse(q['limit']?.first ?? '100000');
    final saida = [for (final l in linhas.skip(pular).take(limite)) l['_saida']];
    r.response.headers.set('content-range', '${saida.isEmpty ? '*' : '$pular-${pular + saida.length - 1}'}/$total');
    if ((r.headers.value('accept') ?? '').contains('vnd.pgrst.object')) {
      if (saida.length == 1) return _json(r, saida.single);
      return _json(r, {'code': 'PGRST116', 'message': 'linhas: ${saida.length}', 'details': 'Results contain ${saida.length} rows'}, 406);
    }
    _json(r, saida);
  }

  static int _comparar(Object? a, Object? b) {
    if (a == null || b == null) return a == b ? 0 : (a == null ? 1 : -1);
    if (a is num && b is num) return a.compareTo(b);
    return '$a'.toLowerCase().compareTo('$b'.toLowerCase());
  }

  /// Divide por vírgulas que não estão dentro de parênteses.
  static List<String> _partes(String s) {
    final r = <String>[];
    var nivel = 0, ini = 0;
    for (var i = 0; i < s.length; i++) {
      if (s[i] == '(') nivel++;
      if (s[i] == ')') nivel--;
      if (s[i] == ',' && nivel == 0) {
        r.add(s.substring(ini, i).trim());
        ini = i + 1;
      }
    }
    r.add(s.substring(ini).trim());
    return r.where((p) => p.isNotEmpty).toList();
  }

  static String _tabelaDaColuna(String c) => const ['conteudounidadeid', 'compraunidadeid'].contains(c) ? 'unidade' : c.substring(0, c.length - 2);

  /// Linhas ligadas a [linha] por [alvo] (coluna de ligação ou nome da tabela).
  (String, bool, List<Linha>) _ligadas(String tabela, Linha linha, String alvo) {
    final coluna = _banco.containsKey(alvo) ? '${alvo}id' : alvo;
    // O item aponta para a receita que o produz; os outros, só pelo próprio id.
    if (linha.containsKey(coluna) && coluna != '${tabela}id') {
      final outra = _tabelaDaColuna(coluna);
      final id = linha[coluna];
      return (outra, true, [if (id != null) ...(_banco[outra] ?? const []).where((l) => l['${outra}id'] == id)]);
    }
    if (!_banco.containsKey(alvo)) return (alvo, true, const []);
    return (alvo, false, [..._banco[alvo]!.where((l) => l['${tabela}id'] == linha['${tabela}id'])]);
  }

  /// A linha só com o que o select pede; null se uma ligação `!inner` faltar.
  Linha? _projetar(String tabela, Linha linha, List<String> partes) {
    final r = <String, dynamic>{};
    for (final p in partes) {
      if (p == '*') {
        r.addAll(linha);
        continue;
      }
      final abre = p.indexOf('(');
      if (abre < 0) {
        final [nome, ...coluna] = p.split(':');
        r[nome] = linha[coluna.firstOrNull ?? nome];
        continue;
      }
      final [a, ...resto] = p.substring(0, abre).split(':');
      final [alvo, ...dicas] = (resto.firstOrNull ?? a).split('!');
      final (outra, um, achadas) = _ligadas(tabela, linha, alvo.trim());
      final dentro = _partes(p.substring(abre + 1, p.length - 1));
      final filhas = [for (final l in achadas) _projetar(outra, l, dentro)].nonNulls.toList();
      if (dicas.contains('inner') && filhas.isEmpty) return null;
      r[a.split('!').first] = um ? filhas.firstOrNull : filhas;
    }
    return r;
  }

  bool _passa(String tabela, Linha linha, Map<String, List<String>> q) {
    for (final MapEntry(key: campo, value: valores) in q.entries) {
      if (const ['select', 'order', 'limit', 'offset', 'on_conflict', 'columns'].contains(campo)) continue;
      for (final v in valores) {
        if (campo == 'or') {
          final opcoes = _partes(v.substring(1, v.length - 1));
          if (!opcoes.any((o) => _teste(linha[o.split('.').first], o.substring(o.indexOf('.') + 1)))) return false;
          continue;
        }
        final ponto = campo.indexOf('.');
        if (ponto > 0) {
          final (_, um, achadas) = _ligadas(tabela, linha, campo.substring(0, ponto));
          if (um && achadas.isNotEmpty && !_teste(achadas.first[campo.substring(ponto + 1)], v)) return false;
          continue;
        }
        if (!_teste(linha[campo], v)) return false;
      }
    }
    return true;
  }

  static bool _teste(Object? valor, String filtro) {
    final p = filtro.indexOf('.');
    final op = filtro.substring(0, p), alvo = filtro.substring(p + 1);
    if (op == 'not') return !_teste(valor, alvo);
    if (op == 'is') return alvo == 'null' ? valor == null : '$valor' == alvo;
    if (valor == null) return false;
    int comparar() => valor is num ? valor.compareTo(num.parse(alvo)) : '$valor'.compareTo(alvo);
    return switch (op) {
      'eq' => valor is num && num.tryParse(alvo) != null ? comparar() == 0 : '$valor' == alvo,
      'neq' => '$valor' != alvo,
      'in' => alvo.substring(1, alvo.length - 1).split(',').map((s) => s.replaceAll('"', '')).contains('$valor'),
      'gt' => comparar() > 0,
      'gte' => comparar() >= 0,
      'lt' => comparar() < 0,
      'lte' => comparar() <= 0,
      'ilike' => RegExp('^${RegExp.escape(alvo).replaceAll('%', '.*')}\$', caseSensitive: false).hasMatch('$valor'),
      _ => throw UnsupportedError('filtro $op'),
    };
  }
}
