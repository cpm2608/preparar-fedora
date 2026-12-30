# preparar-fedora

Script interactivo en Bash para dejar listo **Fedora Linux (KDE Plasma)**.

## Qué hace

1. Actualiza el sistema (`dnf upgrade`).
2. Elimina los juegos KMahjongg, KMines y KPatience.
3. Elimina aplicaciones KDE/PIM (Akregator, KMail, Kontact, KOrganizer, KAddressBook, KDE Connect, KRDC, Krfb, KTnef, NeoChat, entre otras).
4. Elimina LibreOffice por completo y Okular.
5. Oculta KDebugSettings del menú de aplicaciones (sin desinstalarlo).
6. Activa RPM Fusion (`free` y `nonfree`) y vuelve a actualizar el sistema.
7. Pregunta si hay GPU NVIDIA y, si la hay, instala `akmod-nvidia` y CUDA.
8. Activa multimedia y códecs de RPM Fusion según la GPU (NVIDIA, Intel o AMD).
9. Activa el plugin Flatpak en Discover y añade el repositorio Flathub.
10. Configura el idioma en **español (Nicaragua)** (`es_NI.UTF-8`), el idioma de Plasma y el reloj digital en formato de 12 horas (AM/PM).
11. Permite elegir entre **Firefox** (conservar) o **Google Chrome** (instalar y quitar Firefox), lo establece como navegador predeterminado y lo fija en el Gestor de tareas de KDE Plasma.
12. Cambia la contraseña de KDE Wallet (`kdewallet`) a vacía para que quede abierta sin pedir contraseña.
13. Pregunta si deseas reiniciar el equipo al finalizar.

## Uso

No lo ejecutes como `root`. Usa tu usuario normal; el script pedirá `sudo` al comenzar.

### Ejecución directa (sin clonar ni descargar)

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/cpm2608/preparar-fedora/main/preparar-fedora.sh)
```

### Ejecución manual

```bash
chmod +x preparar-fedora.sh
./preparar-fedora.sh
```
