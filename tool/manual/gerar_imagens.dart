// Tira as imagens das telas usadas no manual, com dados fictícios.
//
//   flutter build web -t tool/manual/app_exemplo.dart -o build/manual_app --no-web-resources-cdn
//   dart run tool/manual/gerar_imagens.dart            (todas)
//   dart run tool/manual/gerar_imagens.dart kit item   (só estas)
//
// Usa o Microsoft Edge sem janela. O endereço do banco de verdade fica bloqueado.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'dados_exemplo.dart';
import 'servidor_exemplo.dart';

const _site = 'build/manual_app';
const _pasta = 'docs/manual/imagens';
const _edge = r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe';
const _largura = 900;

/// Uma imagem: rota, altura e o que fazer na tela antes da foto.
class _Tela {
  const _Tela(this.nome, this.rota, {this.altura = 560, this.largura = _largura, this.topo = 125, this.base = 0, this.passos = const []});

  final String nome;
  final String rota;
  final int altura;
  final int largura;

  /// Pontos cortados do alto: o cabeçalho com o logo é igual em todas.
  final int topo;

  /// Pontos vazios cortados embaixo.
  final int base;
  final List<_Passo> passos;
}

/// Clique em (x, y) ou, com [rolar], giro da roda do mouse ali.
class _Passo {
  const _Passo(this.x, this.y, {this.rolar});

  final double x, y;
  final double? rolar;
}

const _telas = <_Tela>[
  _Tela('entrar', '?login', topo: 0),
  _Tela('menu', '/cadastros', topo: 0, altura: 600, passos: [_Passo(28, 57)]),
  _Tela('celular', '/pedidos', topo: 0, largura: 375, altura: 720),
  _Tela('ajuda', '/cadastros-operacional/kit', topo: 0, altura: 640, passos: [_Passo(855, 159)]),
  _Tela('central', '/ajuda', altura: 620),
  _Tela('cadastros', '/cadastros', altura: 660),
  _Tela('empresa', '/cadastros/empresa', altura: 420),
  _Tela('empresataxas', '/cadastros/empresataxas', altura: 440),
  _Tela('fornecedor', '/cadastros/fornecedor', altura: 620),
  _Tela('cartaopagamento', '/cadastros/cartaopagamento', altura: 500),
  _Tela('unidade', '/cadastros/unidade', altura: 640),
  _Tela('rateiodespesa', '/cadastros/rateiodespesa', altura: 690),
  _Tela('despesavariavel', '/cadastros/despesavariavel', altura: 530),
  _Tela('categoria', '/cadastros/categoria', altura: 620),
  _Tela('item', '/cadastros-operacional/item', altura: 730),
  _Tela('embalagemcompra', '/listas/itens/1', altura: 760, passos: [_Passo(450, 400, rolar: 2000)]),
  _Tela('lista_itens', '/listas/itens', altura: 680),
  _Tela('receita', '/cadastros-operacional/receita', altura: 715),
  _Tela('ingrediente', '/cadastros/receita/2/ingredientes', altura: 700),
  _Tela('material', '/cadastros/receita/2/materiais', altura: 510),
  _Tela('produto', '/cadastros/produto/3', altura: 680),
  _Tela('kit', '/cadastros-operacional/kit', altura: 760),
  _Tela('kit_tela', '/cadastros/kit/2', altura: 800),
  _Tela('precificacao_produtos', '/listas/precificacao-produtos', altura: 640),
  _Tela('preco_venda', '/listas/precificacao-produtos', altura: 640, base: 125, passos: [_Passo(765, 400)]),
  _Tela('cliente', '/cadastros-operacional/cliente', altura: 620),
  _Tela('clienteendereco', '/cadastros/cliente/1', altura: 720),
  _Tela('empresadelivery', '/cadastros-operacional/empresadelivery', altura: 560),
  _Tela('entregarapida', '/cadastros-operacional/entregarapida', altura: 490),
  _Tela('pedido', '/pedidos', altura: 740),
  _Tela('pedido_tela', '/pedidos/21', altura: 780),
  _Tela('tipoencomenda', '/cadastros-operacional/tipoencomenda', altura: 620),
  _Tela('encomenda', '/encomendas', altura: 740),
  _Tela('encomenda_tela', '/encomendas/24', altura: 860),
  _Tela('compra', '/compras', altura: 670),
  _Tela('compraitem', '/compras/compra/4', altura: 800),
  _Tela('localestoque', '/cadastros-operacional/localestoque', altura: 560),
  _Tela('producao', '/producao', altura: 700),
  _Tela('estoque_producao', '/estoque-producao', altura: 760),
  _Tela('estoque_produtos', '/estoque-produtos', altura: 700),
  _Tela('relatorios', '/relatorios', altura: 640),
  _Tela('rel_composicao_kits', '/relatorios/composicao-kits', altura: 720, passos: [_Passo(368, 292)]),
  _Tela('rel_faturamento', '/relatorios/faturamento', altura: 760),
  _Tela('rel_faturamento_lucro', '/relatorios/faturamento-lucro', altura: 860),
  _Tela('rel_custo_preco_produtos', '/relatorios/custo-preco-produtos', largura: 1250, altura: 700),
  _Tela('rel_doces_vendidos', '/relatorios/doces-vendidos', altura: 720),
  _Tela('rel_variacao_frete', '/relatorios/variacao-frete', altura: 720),
  _Tela('rel_estoque_produtos', '/relatorios/estoque-produtos', altura: 760),
  _Tela('rel_estoque_producao', '/relatorios/estoque-producao', altura: 760),
  _Tela('perfil', '/cadastros/perfil', altura: 500),
  _Tela('perfilfuncao', '/cadastros/perfilfuncao/3', altura: 700, passos: [_Passo(450, 400, rolar: 2300)]),
  _Tela('usuario', '/cadastros/usuario', altura: 620),
  _Tela('configuracoes', '/cadastros-operacional/configuracoes', altura: 680),
];

/// Menus e funções como estão no app. As telas da plataforma e as que ainda não
/// existem ficam fora do perfil de exemplo.
List<(String, String, List<(String, String, String?, bool)>)> _menusDoApp() {
  const fora = {'funcao', 'delivery', 'vendas', 'pcp'};
  const grupos = {'_grupoBasico': 'Cadastros básicos', '_grupoOperacional': 'Cadastros operacionais', "'Listas'": 'Listas'};
  final fonte = File('lib/services/acesso/funcoes_app.dart').readAsStringSync();
  return [
    for (final bloco in fonte.split("MenuApp('").skip(1))
      (
        bloco.substring(0, bloco.indexOf("'")),
        RegExp("^[^']*', '([^']*)'").firstMatch(bloco)!.group(1)!,
        [
          for (final f in bloco.split("FuncaoApp('").skip(1))
            (
              f.substring(0, f.indexOf("'")),
              RegExp("^[^']*', '([^']*)'").firstMatch(f)!.group(1)!,
              grupos[RegExp(r"grupo: ('Listas'|_\w+)").firstMatch(f)?.group(1)],
              !fora.contains(f.substring(0, f.indexOf("'"))),
            ),
        ],
      ),
  ];
}

/// Uma aba do Edge, controlada pelo protocolo de depuração.
class _Aba {
  _Aba(this._ws) {
    _ws.listen((m) {
      final r = jsonDecode(m as String) as Map<String, dynamic>;
      _esperando.remove(r['id'])?.complete(r);
    });
  }

  final WebSocket _ws;
  final _esperando = <int, Completer<Map<String, dynamic>>>{};
  int _id = 0;

  Future<Map<String, dynamic>> pedir(String metodo, [Map<String, Object?> dados = const {}]) async {
    final c = _esperando[++_id] = Completer();
    _ws.add(jsonEncode({'id': _id, 'method': metodo, 'params': dados}));
    final r = await c.future.timeout(const Duration(seconds: 12));
    if (r['error'] != null) throw StateError('$metodo: ${r['error']}');
    return (r['result'] as Map).cast();
  }

  Map<String, Object?>? corte;

  Future<Uint8List> foto() async => base64Decode((await pedir('Page.captureScreenshot', {'format': 'png', 'clip': corte}))['data'] as String);

  /// Espera as consultas acabarem e a imagem parar de mudar.
  Future<Uint8List> fotoParada(ServidorExemplo s) async {
    final limite = DateTime.now().add(const Duration(seconds: 15));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    var antes = await foto();
    while (DateTime.now().isBefore(limite)) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      final agora = await foto();
      final quieto = s.emAndamento == 0 && DateTime.now().difference(s.ultima).inMilliseconds > 400;
      if (quieto && base64Encode(agora) == base64Encode(antes)) return agora;
      antes = agora;
    }
    return antes;
  }

  Future<void> passo(_Passo p) async {
    Future<void> mouse(String tipo, [Map<String, Object?> extra = const {}]) => pedir('Input.dispatchMouseEvent', {'type': tipo, 'x': p.x, 'y': p.y, ...extra});
    await mouse('mouseMoved');
    if (p.rolar != null) {
      await mouse('mouseWheel', {'deltaX': 0, 'deltaY': p.rolar});
    } else {
      await mouse('mousePressed', {'button': 'left', 'clickCount': 1});
      await mouse('mouseReleased', {'button': 'left', 'clickCount': 1});
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
  }
}

Future<void> main(List<String> nomes) async {
  if (!File('$_site/index.html').existsSync()) {
    stderr.writeln('Compile antes o app de exemplo (comando no alto deste arquivo).');
    exit(1);
  }
  final servidor = await ServidorExemplo.iniciar(criarBanco(DateTime.now(), _menusDoApp()), _site);
  final perfil = Directory.systemTemp.createTempSync('bakepro_manual');
  final edge = await Process.start(_edge, [
    '--headless=new', '--remote-debugging-port=0', '--user-data-dir=${perfil.path}', '--no-first-run', '--hide-scrollbars', '--lang=pt-BR', //
    '--host-resolver-rules=MAP *.supabase.co ~NOTFOUND', 'about:blank',
  ]);
  final falhas = <String>[];
  final repetidas = <String>{};
  try {
    final aviso = await edge.stderr.transform(utf8.decoder).transform(const LineSplitter()).firstWhere((l) => l.contains('DevTools listening')).timeout(const Duration(seconds: 20));
    final portaEdge = Uri.parse(aviso.substring(aviso.indexOf('ws://'))).port;
    final fila = [
      for (final t in _telas)
        if (nomes.isEmpty || nomes.contains(t.nome)) t,
    ];
    Directory(_pasta).createSync(recursive: true);

    Future<void> trabalhar() async {
      final http = HttpClient();
      final req = await http.openUrl('PUT', Uri.parse('http://127.0.0.1:$portaEdge/json/new?about:blank'));
      final alvo = jsonDecode(await utf8.decodeStream(await req.close())) as Map;
      http.close();
      final aba = _Aba(await WebSocket.connect(alvo['webSocketDebuggerUrl'] as String));
      // Sem isto, o Edge pausa a rolagem nas abas que não estão na frente.
      await aba.pedir('Emulation.setFocusEmulationEnabled', {'enabled': true});
      await aba.pedir('Emulation.setEmulatedMedia', {
        'features': [
          {'name': 'prefers-color-scheme', 'value': 'light'},
        ],
      });
      String? pagina;
      while (fila.isNotEmpty) {
        final t = fila.removeAt(0);
        try {
          await aba.pedir('Emulation.setDeviceMetricsOverride', {'width': t.largura, 'height': t.altura, 'deviceScaleFactor': 1.7, 'mobile': false});
          aba.corte = {'x': 0, 'y': t.topo, 'width': t.largura, 'height': t.altura - t.topo - t.base, 'scale': 1};
          final login = t.rota == '?login';
          // A primeira tela de cada aba (e a de login) carrega o app inteiro.
          final base = 'http://127.0.0.1:${servidor.porta}/${login ? '?login' : ''}';
          if (pagina != base) {
            await aba.pedir('Page.navigate', {'url': 'about:blank'});
            await aba.pedir('Page.navigate', {'url': base});
            pagina = base;
            final limite = DateTime.now().add(const Duration(seconds: 25));
            while (DateTime.now().isBefore(limite)) {
              await Future<void>.delayed(const Duration(milliseconds: 250));
              final r = await aba.pedir('Runtime.evaluate', {'expression': "!!document.querySelector('flutter-view, flt-glass-pane')"});
              if ((r['result'] as Map)['value'] == true) break;
            }
            await aba.fotoParada(servidor);
          }
          if (!login) await aba.pedir('Runtime.evaluate', {'expression': "location.hash = '${t.rota}'"});
          var png = await aba.fotoParada(servidor);
          // Sem sessão, o app desvia para o login: a foto sairia da tela errada.
          final onde = ((await aba.pedir('Runtime.evaluate', {'expression': 'location.hash'}))['result'] as Map)['value'];
          if (onde != (login ? '#/login' : '#${t.rota}')) throw StateError('abriu $onde');
          // Um menu ou painel aberto não pode sobrar para a próxima tela.
          if (t.passos.isNotEmpty) pagina = null;
          for (final p in t.passos) {
            final antes = base64Encode(png);
            await aba.passo(p);
            png = await aba.fotoParada(servidor);
            if (base64Encode(png) == antes) throw StateError('o clique não mudou a tela');
          }
          File('$_pasta/${t.nome}.png').writeAsBytesSync(png);
        } catch (e) {
          pagina = null;
          // O Edge às vezes não responde a um clique: tenta mais uma vez.
          if (repetidas.add(t.nome)) {
            fila.add(t);
          } else {
            falhas.add('${t.nome}: $e');
          }
        }
      }
    }

    await [trabalhar(), trabalhar(), trabalhar()].wait;
  } finally {
    edge.kill();
    await edge.exitCode;
    await servidor.parar();
    try {
      perfil.deleteSync(recursive: true);
    } catch (_) {
      // O Edge ainda segura algum arquivo; a pasta é temporária.
    }
  }
  for (final p in servidor.problemas) {
    stdout.writeln('aviso: $p');
  }
  for (final f in falhas) {
    stderr.writeln('falhou: $f');
  }
  stdout.writeln('Imagens em $_pasta');
  exit(falhas.isEmpty ? 0 : 1);
}
