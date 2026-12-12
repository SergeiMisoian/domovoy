# BB Island · архив

BB Island — самостоятельный сторонний плагин `island`. На 12 декабря 2026 года выключен. Для проекта Setup → Домовой используется `domovoy`. У каждого свой источник, данные и история.

- [Исследование устройства и поведения BB Island](research/island-study.md) с путями к исходникам, выводами и ограничениями.
- [Оригинал 0.1.0](https://github.com/nikushiks/bb-plugin-island/tree/07ebc7046b52d72a360659aa07378aa2f80bdf0c), идентификатор треда установки `thr_wpmt4f8n7p`.
- Локальная копия в `~/.bb/plugins/cache/git/github.com/nikushiks/bb-plugin-island/07ebc7046b52d72a360659aa07378aa2f80bdf0c`. Данные остаются в `~/.bb/plugins/island/`.

Если Сергей попросит вернуться к BB Island, сначала проверить источники и состояние обеих записей через `bb plugin list --json`. Если исходная установка сохранилась, выключить Домового командой `bb plugin disable domovoy`, дождаться остановки его окна, затем выполнить `bb plugin enable island` и проверить `bb island status --json`. Для возврата к Домовому выключить `island`, дождаться остановки и включить `domovoy`, проверить `bb domovoy status --json`. Одновременно запускать оба окна у камеры не нужно.
