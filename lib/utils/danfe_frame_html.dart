// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';

final _frames = <String, html.IFrameElement>{};

/// Mostra a página do cupom (HTML completo) num iframe dentro do app. Sem
/// abrir aba nova: o navegador não bloqueia e o painel do app também mostra.
Widget danfeFrame(String viewType, String conteudo) {
  if (!_frames.containsKey(viewType)) {
    final frame = html.IFrameElement()
      ..srcdoc = conteudo
      ..style.border = 'none'
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.backgroundColor = 'white';
    _frames[viewType] = frame;
    ui_web.platformViewRegistry.registerViewFactory(viewType, (int _) => _frames[viewType]!);
  }
  return HtmlElementView(viewType: viewType);
}

/// Abre a janela de impressão do navegador só com o cupom.
void imprimirDanfe(String viewType) {
  final frame = _frames[viewType];
  if (frame == null) return;
  final janela = (frame as JSObject).getProperty<JSObject?>('contentWindow'.toJS);
  janela?.callMethod<JSAny?>('print'.toJS);
}
