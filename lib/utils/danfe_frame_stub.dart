import 'package:flutter/widgets.dart';

/// Fora da web não há como mostrar a página do cupom.
Widget danfeFrame(String viewType, String html) => const SizedBox.shrink();

/// Fora da web não faz nada.
void imprimirDanfe(String viewType) {}
