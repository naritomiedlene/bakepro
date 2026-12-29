// O BakePro ligado ao banco de exemplo (servidor_exemplo.dart), só para tirar
// as imagens do manual. Não é usado na publicação do app.
import 'package:bakepro/main.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Mesmo endereço de onde a página veio: nunca o banco de verdade.
  await Supabase.initialize(url: Uri.base.origin, anonKey: 'exemplo', debug: false);
  if (!Uri.base.queryParameters.containsKey('login')) {
    await Supabase.instance.client.auth.signInWithPassword(email: 'exemplo@exemplo.com', password: 'exemplo');
  }
  runApp(const MyApp());
}
