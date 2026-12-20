# MacProt Compatibility (Millennium)

Este plugin deja que Steam use sus vistas nativas. No crea controles propios:

- `millennium.toml` declara `requires_cpp = false` porque este plugin no carga
  código C++ propio. Los plugins que necesiten un módulo C++ nativo deben poner
  `requires_cpp = true` dentro de `[plugin]`; el gestor de Millennium muestra
  entonces una etiqueta morada **C++** al lado de la versión.

- La biblioteca muestra el botón nativo **Instalar** para títulos Windows mediante `steam_dev.cfg`; Steam presenta su propio diálogo de instalación.
- Propiedades muestra la página nativa **Compatibilidad** de Steam. Steam la oculta en macOS, así que MacProt aplica un cambio acotado y reversible a las dos comprobaciones de esa página en `steamui/sp.js`.
- Antes de modificar `sp.js` o `steam_dev.cfg`, MacProt guarda copia en `~/Library/Application Support/MacProt/Backups/Steam/`. Al retirar el plugin restaura solo la UI si sigue siendo la versión parcheada y elimina solo la opción que añadió.
- Si Steam actualiza `sp.js`, MacProt reconoce el archivo nuevo y vuelve a respaldarlo antes de aplicar el parche. Si cambia el código que se esperaba, falla sin modificarlo.

Reinicia Steam después de instalar o retirar el plugin para que la biblioteca y Propiedades carguen el cambio. Los juegos que tengan versiones Windows y Mac pueden elegir el depot Windows mientras la opción siga activa.

La referencia NotProton hace algo más profundo: inyecta una dylib en el proceso nativo Steam y engancha el gestor C++ de compatibilidad. Su dylib publicada deja x86_64 como stub; por tanto no habilita ese mecanismo en este Mac Intel. MacProt evita copiar ese código y usa el hook reversible de la interfaz nativa que trae Steam.
