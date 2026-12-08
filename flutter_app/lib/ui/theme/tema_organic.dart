import 'package:flutter/material.dart';

/// Controlador global de tema (Oscuro estilo Organic Maps por defecto, con cambio en vivo a Claro).
final ValueNotifier<ThemeMode> controladorTemaApp = ValueNotifier<ThemeMode>(ThemeMode.dark);

void alternarTemaApp() {
  controladorTemaApp.value =
      controladorTemaApp.value == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
}

/// Paleta semántica adaptable a Tema Oscuro (#1C2026 / #272C34) y Tema Claro (#FFFFFF / #F1F5F9).
class PaletaOrganic {
  final bool esOscuro;
  final Color fondoHoja;
  final Color superficie;
  final Color superficieElevada;
  final Color textoPrincipal;
  final Color textoSecundario;
  final Color divisor;
  final Color botonFlotante;
  final Color iconoFlotante;
  final Color acentoRuta;
  final Color acentoPrimario;
  final Color rojoBloqueo;
  final Color violetaCatastro;

  const PaletaOrganic({
    required this.esOscuro,
    required this.fondoHoja,
    required this.superficie,
    required this.superficieElevada,
    required this.textoPrincipal,
    required this.textoSecundario,
    required this.divisor,
    required this.botonFlotante,
    required this.iconoFlotante,
    required this.acentoRuta,
    required this.acentoPrimario,
    required this.rojoBloqueo,
    required this.violetaCatastro,
  });

  static const PaletaOrganic oscura = PaletaOrganic(
    esOscuro: true,
    fondoHoja: Color(0xFF1C2026),
    superficie: Color(0xFF272C34),
    superficieElevada: Color(0xFF323943),
    textoPrincipal: Color(0xFFE8EAED),
    textoSecundario: Color(0xFF9AA0A6),
    divisor: Color(0xFF363D47),
    botonFlotante: Color(0xFF22272E),
    iconoFlotante: Color(0xFFE8EAED),
    acentoRuta: Color(0xFF3BB273),
    acentoPrimario: Color(0xFF2E7DF6),
    rojoBloqueo: Color(0xFFFF1744),
    violetaCatastro: Color(0xFFA855F7),
  );

  static const PaletaOrganic clara = PaletaOrganic(
    esOscuro: false,
    fondoHoja: Color(0xFFFFFFFF),
    superficie: Color(0xFFF1F5F9),
    superficieElevada: Color(0xFFE2E8F0),
    textoPrincipal: Color(0xFF0F172A),
    textoSecundario: Color(0xFF475569),
    divisor: Color(0xFFCBD5E1),
    botonFlotante: Color(0xFFFFFFFF),
    iconoFlotante: Color(0xFF1E293B),
    acentoRuta: Color(0xFF059669),
    acentoPrimario: Color(0xFF1A73E8),
    rojoBloqueo: Color(0xFFDC2626),
    violetaCatastro: Color(0xFF7C3AED),
  );

  static PaletaOrganic of(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return brightness == Brightness.dark ? oscura : clara;
  }

  static ThemeData construirTemaOscuro() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xFF1C2026),
      colorScheme: const ColorScheme.dark(
        primary: Color(0xFF3BB273),
        secondary: Color(0xFF2E7DF6),
        surface: Color(0xFF1C2026),
        error: Color(0xFFFF1744),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: Color(0xFF272C34),
      ),
    );
  }

  static ThemeData construirTemaClaro() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: const Color(0xFFF8FAFC),
      colorScheme: const ColorScheme.light(
        primary: Color(0xFF059669),
        secondary: Color(0xFF1A73E8),
        surface: Color(0xFFFFFFFF),
        error: Color(0xFFDC2626),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: Color(0xFFFFFFFF),
      ),
    );
  }
}
