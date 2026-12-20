# Presentación Web Offline — PunoMaps

Presentación animada de **12 diapositivas** (GSAP + SVG + Canvas), **100 % offline**, diseñada para proyectarse en navegador a pantalla completa (`F11`) y exportarse limpiamente a PDF 16:9.

## Cómo abrir y presentar

1. Abre directamente `index.html` en Chrome, Edge o Brave (no requiere servidor ni internet).
2. Pulsa **`F11`** (o la tecla **`F`**) para presentar en pantalla completa.

### Controles de teclado
- **`→` / `Espacio` / `RePág`**: revela el paso interno (en las diapositivas 03, 06 y 08) o avanza a la siguiente diapositiva.
- **`←` / `AvPág`**: retrocede al paso o diapositiva anterior.
- **`Home` / `End`**: salta a la portada (`01`) o al cierre (`12`).
- **Esquina inferior derecha**: contador discreto (`01 / 12`), interruptor de **Modo Claro** (útil si el proyector tiene mucha luz) y botón de pantalla completa.

## Cómo agregar tus capturas reales del celular

Copia tus 4 capturas en `assets/screenshots/` con estos nombres exactos; la presentación las detectará y cargará automáticamente dentro de los marcos de celular (Diapositivas 01 y 10):

- `assets/screenshots/nav-giro-a-giro.png` — Navegación giro a giro offline
- `assets/screenshots/vista-satelite.png` — Vista satelital y relieve
- `assets/screenshots/modo-oscuro.png` — Interfaz en modo oscuro
- `assets/screenshots/ruta-puno-azangaro.png` — Ruta interprovincial Puno – Azángaro

## Cómo exportar a PDF limpio (16:9)

1. Presiona **`Ctrl + P`** en Chrome o Edge.
2. Configura:
   - **Destino:** Guardar como PDF
   - **Diseño:** Horizontal (Landscape)
   - **Márgenes:** Ninguno
   - **Gráficos en segundo plano:** Activado
3. Todas las diapositivas se exportarán en formato `16 × 9` con sus animaciones, barras, rutas SVG y cifras en estado final completo.
