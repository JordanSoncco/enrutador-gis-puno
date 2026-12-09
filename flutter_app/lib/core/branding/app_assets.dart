import 'package:flutter/material.dart';

/// Registro único centralizado de branding e íconos personalizados de PunoMaps.
/// Permite reemplazar el logo de la app y sus íconos desde `assets/branding/`
/// y `assets/icons/` sin refactorizar vistas.
class AppBranding {
  AppBranding._();

  static const String appName = 'PunoMaps';
  static const String tagline = 'Navegación offline en la Región Puno';
  static const String logoAsset = 'assets/branding/logo_punomaps.png';
  static const String iconsDir = 'assets/icons/';

  static const String peruMacroPmtilesAsset = 'assets/data/peru_macro.pmtiles';
  static const String peruDepartamentosAsset = 'assets/data/peru_departamentos.geojson';
  static const String punoPolygonAsset = 'assets/data/puno_region.geojson';
  static const String punoPoisDbAsset = 'assets/data/puno_pois.db';

  static Widget buildLogo({double size = 28, BorderRadius? borderRadius}) {
    return ClipRRect(
      borderRadius: borderRadius ?? BorderRadius.circular(size * 0.24),
      child: Image.asset(
        logoAsset,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => Container(
          width: size,
          height: size,
          color: const Color(0xFF0B4F3A),
          alignment: Alignment.center,
          child: Icon(Icons.navigation_rounded, size: size * 0.62, color: Colors.white),
        ),
      ),
    );
  }
}
