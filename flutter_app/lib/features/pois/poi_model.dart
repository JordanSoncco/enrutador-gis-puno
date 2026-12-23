import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

enum PoiCategoria {
  plaza('plaza', 'Plaza', Icons.park_rounded, '#10B981', Color(0xFF10B981)),
  mercado('mercado', 'Mercado', Icons.storefront_rounded, '#F59E0B', Color(0xFFF59E0B)),
  hospital('hospital', 'Hospital', Icons.local_hospital_rounded, '#EF4444', Color(0xFFEF4444)),
  farmacia('farmacia', 'Farmacia', Icons.local_pharmacy_rounded, '#EC4899', Color(0xFFEC4899)),
  universidad('universidad', 'Universidad', Icons.school_rounded, '#6366F1', Color(0xFF6366F1)),
  colegio('colegio', 'Colegio', Icons.menu_book_rounded, '#3B82F6', Color(0xFF3B82F6)),
  restaurante('restaurante', 'Restaurante', Icons.restaurant_rounded, '#F97316', Color(0xFFF97316)),
  grifo('grifo', 'Grifo', Icons.local_gas_station_rounded, '#06B6D4', Color(0xFF06B6D4)),
  turismo('turismo', 'Turismo', Icons.photo_camera_rounded, '#8B5CF6', Color(0xFF8B5CF6)),
  transporte('transporte', 'Terminal', Icons.directions_bus_rounded, '#14B8A6', Color(0xFF14B8A6)),
  servicio('servicio', 'Servicio', Icons.account_balance_rounded, '#64748B', Color(0xFF64748B));

  final String slug;
  final String etiqueta;
  final IconData icono;
  final String colorHex;
  final Color color;

  const PoiCategoria(
    this.slug,
    this.etiqueta,
    this.icono,
    this.colorHex,
    this.color,
  );

  static PoiCategoria desdeSlug(String raw) {
    final norm = raw.trim().toLowerCase();
    for (final c in values) {
      if (c.slug == norm) return c;
    }
    return PoiCategoria.servicio;
  }
}

class PoiPlace {
  final int id;
  final String osmId;
  final String name;
  final PoiCategoria category;
  final String subcategory;
  final double lat;
  final double lon;
  final String address;
  final String phone;
  final String openingHours;
  final String wikidata;
  final String wikimediaCommons;
  final String wikipedia;
  final int importance;

  const PoiPlace({
    required this.id,
    required this.osmId,
    required this.name,
    required this.category,
    this.subcategory = '',
    required this.lat,
    required this.lon,
    this.address = '',
    this.phone = '',
    this.openingHours = '',
    this.wikidata = '',
    this.wikimediaCommons = '',
    this.wikipedia = '',
    this.importance = 1,
  });

  LatLng get punto => LatLng(lat, lon);

  bool get esInspeccionLibre => id < 0;

  bool get esAlojamiento {
    final sub = subcategory.trim().toLowerCase();
    return sub == 'hotel' ||
        sub == 'hostel' ||
        sub == 'guest_house' ||
        sub == 'motel' ||
        sub == 'apartment';
  }

  String get etiquetaVisible {
    final sub = subcategory.trim().toLowerCase();
    return switch (category) {
      PoiCategoria.turismo => switch (sub) {
          'hotel' => 'Hotel',
          'hostel' || 'guest_house' || 'motel' || 'apartment' => 'Hostal',
          'place_of_worship' => 'Iglesia',
          'viewpoint' => 'Mirador',
          'museum' => 'Museo',
          'archaeological_site' || 'ruins' => 'Sitio arqueológico',
          'monument' || 'memorial' => 'Monumento',
          _ => 'Turismo',
        },
      PoiCategoria.servicio => switch (sub) {
          'bank' || 'atm' => 'Banco',
          'police' => 'Comisaría',
          'townhall' => 'Municipalidad',
          'courthouse' => 'Poder Judicial',
          'post_office' => 'Correo',
          _ => 'Servicio',
        },
      PoiCategoria.restaurante => switch (sub) {
          'cafe' => 'Cafetería',
          'fast_food' => 'Comida rápida',
          _ => 'Restaurante',
        },
      PoiCategoria.colegio => sub == 'kindergarten' ? 'Inicial' : 'Colegio',
      PoiCategoria.universidad => sub == 'college' ? 'Instituto' : 'Universidad',
      PoiCategoria.mercado => switch (sub) {
          'supermarket' => 'Supermercado',
          'mall' || 'department_store' => 'Centro comercial',
          _ => 'Mercado',
        },
      PoiCategoria.hospital => sub == 'clinic' ? 'Clínica' : 'Hospital',
      PoiCategoria.transporte => switch (sub) {
          'aerodrome' => 'Aeropuerto',
          'ferry_terminal' => 'Puerto',
          _ => 'Terminal',
        },
      _ => category.etiqueta,
    };
  }

  IconData get iconoVisible {
    final sub = subcategory.trim().toLowerCase();
    return switch (category) {
      PoiCategoria.turismo => switch (sub) {
          'hotel' || 'hostel' || 'guest_house' || 'motel' || 'apartment' => Icons.hotel_rounded,
          'place_of_worship' => Icons.church_rounded,
          'viewpoint' => Icons.landscape_rounded,
          'museum' => Icons.museum_rounded,
          'archaeological_site' || 'ruins' || 'monument' || 'memorial' =>
            Icons.account_balance_rounded,
          _ => category.icono,
        },
      PoiCategoria.servicio => switch (sub) {
          'bank' || 'atm' => Icons.account_balance_rounded,
          'police' => Icons.local_police_rounded,
          'townhall' => Icons.location_city_rounded,
          _ => category.icono,
        },
      PoiCategoria.restaurante =>
        sub == 'cafe' ? Icons.local_cafe_rounded : category.icono,
      _ => category.icono,
    };
  }

  /// ID exacto del sprite HD registrado en MapLibre (`poi_<categoria>`).
  String get spriteIconId {
    final sub = subcategory.trim().toLowerCase();
    return switch (category) {
      PoiCategoria.hospital => 'poi_hospital',
      PoiCategoria.farmacia => 'poi_farmacia',
      PoiCategoria.restaurante => 'poi_restaurante',
      PoiCategoria.mercado => 'poi_mercado',
      PoiCategoria.universidad => 'poi_universidad',
      PoiCategoria.colegio => 'poi_colegio',
      PoiCategoria.grifo => 'poi_grifo',
      PoiCategoria.transporte => 'poi_transporte',
      PoiCategoria.plaza => 'poi_parque',
      PoiCategoria.turismo =>
        (sub == 'hotel' || sub == 'hostel' || sub == 'guest_house') ? 'poi_hotel' : 'poi_turismo',
      PoiCategoria.servicio => switch (sub) {
          'bank' || 'atm' => 'poi_banco',
          'police' => 'poi_policia',
          _ => 'poi_default',
        },
    };
  }

  factory PoiPlace.inspeccionCalle({
    required LatLng punto,
    required String nombre,
    String direccion = '',
  }) {
    return PoiPlace(
      id: -1,
      osmId: 'tap/${punto.latitude.toStringAsFixed(5)},${punto.longitude.toStringAsFixed(5)}',
      name: nombre,
      category: PoiCategoria.servicio,
      subcategory: 'street_tap',
      lat: punto.latitude,
      lon: punto.longitude,
      address: direccion,
      importance: 1,
    );
  }

  factory PoiPlace.jironResaltado({
    required LatLng punto,
    required String nombre,
    required String descripcion,
    bool bloqueado = false,
  }) {
    return PoiPlace(
      id: -2,
      osmId: 'jiron/${punto.latitude.toStringAsFixed(5)},${punto.longitude.toStringAsFixed(5)}',
      name: nombre,
      category: PoiCategoria.servicio,
      subcategory: bloqueado ? 'jiron_bloqueado' : 'jiron_resaltado',
      lat: punto.latitude,
      lon: punto.longitude,
      address: descripcion,
      importance: 1,
    );
  }

  factory PoiPlace.catastroResaltado({
    required LatLng punto,
    required String codigo,
    required String descripcion,
  }) {
    return PoiPlace(
      id: -3,
      osmId: 'catastro/$codigo',
      name: codigo,
      category: PoiCategoria.servicio,
      subcategory: 'cadastre_resaltado',
      lat: punto.latitude,
      lon: punto.longitude,
      address: descripcion,
      importance: 1,
    );
  }

  factory PoiPlace.ciudadResaltada({
    required LatLng punto,
    required String nombre,
    required String descripcion,
  }) {
    return PoiPlace(
      id: -4,
      osmId: 'ciudad/${punto.latitude.toStringAsFixed(5)},${punto.longitude.toStringAsFixed(5)}',
      name: nombre,
      category: PoiCategoria.servicio,
      subcategory: 'ciudad_resaltada',
      lat: punto.latitude,
      lon: punto.longitude,
      address: descripcion,
      importance: 1,
    );
  }

  bool get tieneReferenciaFoto =>
      wikimediaCommons.isNotEmpty ||
      wikipedia.isNotEmpty ||
      wikidata.isNotEmpty;

  factory PoiPlace.fromRow(Map<String, Object?> row) {
    return PoiPlace(
      id: (row['id'] as int?) ?? 0,
      osmId: (row['osm_id'] as String?) ?? '',
      name: (row['name'] as String?) ?? '',
      category: PoiCategoria.desdeSlug((row['category'] as String?) ?? ''),
      subcategory: (row['subcategory'] as String?) ?? '',
      lat: (row['lat'] as num).toDouble(),
      lon: (row['lon'] as num).toDouble(),
      address: (row['address'] as String?) ?? '',
      phone: (row['phone'] as String?) ?? '',
      openingHours: (row['opening_hours'] as String?) ?? '',
      wikidata: (row['wikidata'] as String?) ?? '',
      wikimediaCommons: (row['wikimedia_commons'] as String?) ?? '',
      wikipedia: (row['wikipedia'] as String?) ?? '',
      importance: (row['importance'] as int?) ?? 1,
    );
  }
}
