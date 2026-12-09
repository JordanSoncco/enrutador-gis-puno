import 'package:flutter/material.dart';
import 'core/branding/app_assets.dart';
import 'map/mapa_viewport_adapter.dart';
import 'ui/screens/mapa_puno_screen.dart';
import 'ui/theme/tema_organic.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const EnrutadorPunoApp());
}

class EnrutadorPunoApp extends StatelessWidget {
  final MapaViewportBuilder? viewportBuilder;

  const EnrutadorPunoApp({super.key, this.viewportBuilder});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: controladorTemaApp,
      builder: (context, mode, _) {
        return MaterialApp(
          title: AppBranding.appName,
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: PaletaOrganic.construirTemaClaro(),
          darkTheme: PaletaOrganic.construirTemaOscuro(),
          home: MapaPunoScreen(viewportBuilder: viewportBuilder),
        );
      },
    );
  }
}
