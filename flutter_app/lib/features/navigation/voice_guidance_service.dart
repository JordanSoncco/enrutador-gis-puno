import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../models/modo_transporte.dart';
import '../../models/ruta_resultado.dart';

/// Servicio de guía por voz offline usando `flutter_tts` en español (`es-PE` / `es-ES`).
/// Permite silenciar, evita repetir la misma instrucción y acepta un `customSpeaker` en pruebas.
class VoiceGuidanceService {
  final Future<void> Function(String text)? _customSpeaker;
  FlutterTts? _tts;
  bool _inicializado = false;
  bool _silenciado = false;
  final Set<String> _anunciados = <String>{};

  VoiceGuidanceService({
    Future<void> Function(String text)? customSpeaker,
  }) : _customSpeaker = customSpeaker;

  bool get silenciado => _silenciado;
  bool get estaInicializado => _inicializado;

  void setSilenciado(bool value) {
    if (_silenciado == value) return;
    _silenciado = value;
    if (value) {
      unawaited(detener());
    }
  }

  bool toggleSilenciado() {
    setSilenciado(!_silenciado);
    return _silenciado;
  }

  void reiniciar() {
    _anunciados.clear();
  }

  Future<void> inicializar() async {
    if (_inicializado) return;
    if (_customSpeaker != null) {
      _inicializado = true;
      return;
    }
    try {
      final tts = FlutterTts();
      _tts = tts;
      for (final lang in const ['es-PE', 'es-419', 'es-ES']) {
        try {
          final ok = await tts.isLanguageAvailable(lang);
          if (ok == true) {
            await tts.setLanguage(lang);
            break;
          }
        } catch (_) {}
      }
      await tts.setSpeechRate(0.52);
      await tts.setVolume(1.0);
      await tts.setPitch(1.0);
      await tts.awaitSpeakCompletion(false);
      _inicializado = true;
    } catch (e) {
      debugPrint('VoiceGuidanceService: TTS no disponible en esta plataforma ($e)');
      _tts = null;
      _inicializado = false;
    }
  }

  Future<void> anunciarInicio(InstruccionVial primerPaso) async {
    final clave = 'start:${primerPaso.nombreJiron}';
    if (!_anunciados.add(clave)) return;
    final texto = 'Iniciando recorrido. ${primerPaso.tipo.textoAccion} ${primerPaso.nombreJiron}.';
    await _hablar(texto);
  }

  Future<void> evaluarYAnunciar({
    required int indicePaso,
    required InstruccionVial paso,
    required double distanciaMetros,
  }) async {
    if (distanciaMetros <= 30.0) {
      final key = '$indicePaso:30';
      if (_anunciados.add(key)) {
        final msg = paso.tipo == TipoManiobra.llegar
            ? 'Has llegado a tu destino en ${paso.nombreJiron}.'
            : '${paso.tipo.textoAccion} ${paso.nombreJiron}.';
        await _hablar(msg);
      }
      return;
    }

    if (distanciaMetros <= 120.0) {
      final key = '$indicePaso:120';
      if (_anunciados.add(key)) {
        final distTexto = ModoTransporte.formatearDistancia(distanciaMetros);
        final msg = paso.tipo == TipoManiobra.llegar
            ? 'En $distTexto llegarás a tu destino en ${paso.nombreJiron}.'
            : 'En $distTexto, ${paso.tipo.textoAccion.toLowerCase()} ${paso.nombreJiron}.';
        await _hablar(msg);
      }
    }
  }

  Future<void> anunciarRecalculo() async {
    await _hablar('Recalculando ruta.');
  }

  Future<void> anunciarLlegada() async {
    if (!_anunciados.add('arrived')) return;
    await _hablar('Has llegado a tu destino.');
  }

  static final List<(RegExp, String)> _reglasVoz = <(RegExp, String)>[
    (
      RegExp(r'(?<![\p{L}\p{N}])C\.\s*P\.?(?=$|[\s,;:\)\]])', caseSensitive: false, unicode: true),
      'Centro Poblado',
    ),
    (
      RegExp(r'(?<![\p{L}\p{N}])Jr\.?(?=$|[\s,;:\)\]])', caseSensitive: false, unicode: true),
      'Jirón',
    ),
    (
      RegExp(r'(?<![\p{L}\p{N}])Av\.?(?=$|[\s,;:\)\]])', caseSensitive: false, unicode: true),
      'Avenida',
    ),
    (
      RegExp(r'(?<![\p{L}\p{N}])(?:Psje|Pje|Psj)\.?(?=$|[\s,;:\)\]])', caseSensitive: false, unicode: true),
      'Pasaje',
    ),
    (
      RegExp(r'(?<![\p{L}\p{N}])Prol\.?(?=$|[\s,;:\)\]])', caseSensitive: false, unicode: true),
      'Prolongación',
    ),
    (
      RegExp(r'(?<![\p{L}\p{N}])Urb\.?(?=$|[\s,;:\)\]])', caseSensitive: false, unicode: true),
      'Urbanización',
    ),
    (
      RegExp(r'(?<![\p{L}\p{N}])Ca\.(?=$|[\s,;:\)\]])', caseSensitive: false, unicode: true),
      'Calle',
    ),
    (
      RegExp(r'(?<![\p{L}\p{N}])N[°º]\.?\s*(?=\d)', caseSensitive: false, unicode: true),
      'número ',
    ),
    (
      RegExp(r'(?<![\p{L}\p{N}])N[°º]\.?(?=$|[\s,;:\)\]])', caseSensitive: false, unicode: true),
      'número',
    ),
    (
      RegExp(r'(?<![\p{L}\p{N}])(?:No\.|Nro\.?)(?=$|[\s,;:\)\]])', caseSensitive: false, unicode: true),
      'número',
    ),
  ];

  /// Expande abreviaturas viales peruanas para que el motor TTS las pronuncie correctamente
  /// (por ejemplo, `"Jr. Vilcapaza"` → `"Jirón Vilcapaza"` en lugar de `"junior"`).
  static String normalizarTextoParaVoz(String texto) {
    var resultado = texto;
    for (final (patron, reemplazo) in _reglasVoz) {
      resultado = resultado.replaceAll(patron, reemplazo);
    }
    return resultado.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  Future<void> _hablar(String texto) async {
    final textoVoz = normalizarTextoParaVoz(texto);
    if (_silenciado || textoVoz.isEmpty) return;
    if (!_inicializado) {
      await inicializar();
    }
    if (_customSpeaker != null) {
      await _customSpeaker(textoVoz);
      return;
    }
    try {
      await _tts?.stop();
      await _tts?.speak(textoVoz);
    } catch (e) {
      debugPrint('VoiceGuidanceService: error al reproducir voz ($e)');
    }
  }

  Future<void> detener() async {
    try {
      await _tts?.stop();
    } catch (_) {}
  }
}
