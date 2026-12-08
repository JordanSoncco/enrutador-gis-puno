/// Normaliza texto a minúsculas sin tildes ni signos diacríticos para búsquedas rápidas.
String normalizarTexto(String input) {
  final lower = input.trim().toLowerCase();
  if (lower.isEmpty) return '';
  final sb = StringBuffer();
  for (int i = 0; i < lower.length; i++) {
    final ch = lower[i];
    switch (ch) {
      case 'á':
      case 'à':
      case 'ä':
      case 'â':
        sb.write('a');
        break;
      case 'é':
      case 'è':
      case 'ë':
      case 'ê':
        sb.write('e');
        break;
      case 'í':
      case 'ì':
      case 'ï':
      case 'î':
        sb.write('i');
        break;
      case 'ó':
      case 'ò':
      case 'ö':
      case 'ô':
        sb.write('o');
        break;
      case 'ú':
      case 'ù':
      case 'ü':
      case 'û':
        sb.write('u');
        break;
      case 'ñ':
        sb.write('n');
        break;
      default:
        sb.write(ch);
    }
  }
  return sb.toString();
}
