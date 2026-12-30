#!/usr/bin/env bash
#
# preparar-fedora.sh
#
# Script interactivo para Fedora (KDE) que:
#   1. Actualiza el sistema.
#   2. Elimina los juegos KMahjongg, KMines y KPatience.
#   3. Elimina las aplicaciones KDE/PIM indicadas en las capturas.
#   4. Elimina LibreOffice por completo y Okular.
#   5. Oculta KDebugSettings del menú de aplicaciones (sin desinstalarlo).
#   6. Activa RPM Fusion (free y nonfree) y vuelve a actualizar.
#   7. Pregunta si hay GPU NVIDIA y, si la hay, instala akmod-nvidia y CUDA.
#   8. Activa multimedia/códecs de RPM Fusion según la GPU (NVIDIA/Intel/AMD).
#   9. Activa el plugin Flatpak en Discover y añade el repositorio Flathub.
#  10. Configura todo en español (Nicaragua): instala langpacks-es, fija el
#      locale del sistema y de Plasma en es_NI.UTF-8, el idioma de la sesión
#      en español y el reloj digital de Plasma en formato de 12 horas con
#      AM/PM.
#  11. Pregunta por el navegador: Firefox (dejar) o Chrome (quitar Firefox),
#      lo deja como navegador predeterminado y lo fija en el Gestor de tareas
#      de KDE Plasma. preferred://browser se elimina siempre: se fija
#      directamente Firefox o Chrome. Si elige Chrome, también se quita el
#      acceso fijado de Firefox; los demás accesos se conservan.
#  12. Cambia la contraseña de KDE Wallet (kdewallet) a vacía para que la
#      cartera quede abierta sin pedir contraseña.
#  13. Pregunta si se desea reiniciar el equipo.
#
# Uso:
#   chmod +x preparar-fedora.sh
#   ./preparar-fedora.sh
#
# No ejecutar como root. El script pide sudo al comenzar.
#
set -Eeuo pipefail
shopt -s nocasematch

readonly CHROME_RPM_URL="https://dl.google.com/linux/direct/google-chrome-stable_current_x86_64.rpm"

CHROME_TMP_DIR=""
SUDO_KEEPALIVE_PID=""

info() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m%s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mAVISO: %s\033[0m\n' "$*" >&2; }
die()  { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

cleanup() {
  if [[ -n "$CHROME_TMP_DIR" && -d "$CHROME_TMP_DIR" ]]; then
    rm -rf "$CHROME_TMP_DIR"
  fi
  if [[ -n "$SUDO_KEEPALIVE_PID" ]]; then
    kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
  fi
}

on_error() {
  local rc=$?
  local line="${1:-?}"
  printf '\n\033[1;31mERROR: el script se detuvo en la línea %s (código %s).\033[0m\n' "$line" "$rc" >&2
  exit "$rc"
}

trap cleanup EXIT
trap 'on_error "$LINENO"' ERR

# ---------------------------------------------------------------------------
# Utilidades
# ---------------------------------------------------------------------------

check_requirements() {
  if [[ "${EUID}" -eq 0 ]]; then
    die "No ejecutes este script como root. Usa tu usuario normal; el script pedirá sudo cuando lo necesite."
  fi

  if [[ ! -r /etc/fedora-release ]]; then
    die "Este script está pensado para Fedora Linux."
  fi

  local cmd
  for cmd in dnf rpm curl awk sudo mktemp; do
    command -v "$cmd" >/dev/null 2>&1 || die "Falta el comando requerido: $cmd"
  done

  if ! { : < /dev/tty; } 2>/dev/null; then
    die "Este script es interactivo y necesita una terminal (TTY)."
  fi
}

start_sudo_keepalive() {
  printf 'Se pedirá la contraseña de sudo; se mantendrá activa durante todo el script.\n'
  sudo -v || die "No se pudo autenticar con sudo."

  # Refresca el timestamp de sudo cada 50 s mientras el script siga vivo.
  (
    while true; do
      sudo -n true
      sleep 50
      kill -0 "$$" 2>/dev/null || exit 0
    done
  ) &
  SUDO_KEEPALIVE_PID=$!
}

# ask_yes_no "Pregunta" [s|n]  -> devuelve 0 para sí y 1 para no.
ask_yes_no() {
  local prompt="$1"
  local default="${2:-n}"
  local hint answer

  if [[ "$default" == "s" ]]; then
    hint="[S/n]"
  else
    hint="[s/N]"
  fi

  while true; do
    printf '%s %s: ' "$prompt" "$hint" > /dev/tty
    if ! IFS= read -r answer < /dev/tty; then
      printf '\n' >&2
      die "No se pudo leer la respuesta desde la terminal."
    fi
    answer="${answer:-$default}"

    case "$answer" in
      s|si|sí|y|yes) return 0 ;;
      n|no)          return 1 ;;
      *)             printf 'Responde "s" o "n".\n' > /dev/tty ;;
    esac
  done
}

choose_browser() {
  local choice

  while true; do
    {
      printf '\n¿Qué navegador desea?\n'
      printf '  1) Firefox (dejarlo como está) [1]\n'
      printf '  2) Google Chrome (desinstalar Firefox e instalar Chrome)\n'
      printf 'Elige 1 o 2 [1]: '
    } > /dev/tty

    if ! IFS= read -r choice < /dev/tty; then
      printf '\n' >&2
      die "No se pudo leer la respuesta desde la terminal."
    fi
    choice="${choice:-1}"

    case "$choice" in
      1) printf 'firefox\n'; return 0 ;;
      2) printf 'chrome\n';  return 0 ;;
      *) printf 'Opción inválida.\n' > /dev/tty ;;
    esac
  done
}

choose_non_nvidia_gpu() {
  local choice

  while true; do
    {
      printf '\n¿Qué GPU tiene para los códecs acelerados por hardware?\n'
      printf '  1) Intel (drivers iHD reciente + i965 antiguo)\n'
      printf '  2) AMD (Mesa freeworld)\n'
      printf '  3) Ninguna / no lo sé (solo códecs generales) [3]\n'
      printf 'Elige 1, 2 o 3 [3]: '
    } > /dev/tty

    if ! IFS= read -r choice < /dev/tty; then
      printf '\n' >&2
      die "No se pudo leer la respuesta desde la terminal."
    fi
    choice="${choice:-3}"

    case "$choice" in
      1) printf 'intel\n'; return 0 ;;
      2) printf 'amd\n';   return 0 ;;
      3) printf 'none\n';  return 0 ;;
      *) printf 'Opción inválida.\n' > /dev/tty ;;
    esac
  done
}

# Elimina solo los paquetes indicados que estén realmente instalados.
remove_installed_packages() {
  local -a installed=()
  local pkg

  for pkg in "$@"; do
    if rpm -q "$pkg" >/dev/null 2>&1; then
      installed+=("$pkg")
    fi
  done

  if ((${#installed[@]} == 0)); then
    printf '  (ninguno de estos paquetes está instalado: %s)\n' "$*"
    return 0
  fi

  printf '  Eliminando: %s\n' "${installed[*]}"
  sudo dnf remove -y "${installed[@]}"
}

# ---------------------------------------------------------------------------
# Pasos del script
# ---------------------------------------------------------------------------

remove_libreoffice() {
  local -a pkgs=()
  mapfile -t pkgs < <(rpm -qa --qf '%{NAME}\n' 'libreoffice*' | sort -u)

  if ((${#pkgs[@]} > 0)); then
    printf '  Eliminando %d paquetes de LibreOffice...\n' "${#pkgs[@]}"
    sudo dnf remove -y "${pkgs[@]}"
  else
    printf '  LibreOffice no está instalado como paquete RPM.\n'
  fi

  # Restos de configuración/caché del usuario.
  rm -rf "$HOME/.config/libreoffice" \
         "$HOME/.cache/libreoffice" \
         "$HOME/.local/share/libreoffice"
}

hide_kdebugsettings() {
  local src="" dst_dir="$HOME/.local/share/applications"
  local dst="$dst_dir/org.kde.kdebugsettings.desktop"
  local candidate

  for candidate in \
    /usr/share/applications/org.kde.kdebugsettings.desktop \
    /usr/share/applications/kdebugsettings.desktop; do
    if [[ -f "$candidate" ]]; then
      src="$candidate"
      break
    fi
  done

  if [[ -z "$src" ]]; then
    warn "No se encontró el archivo .desktop de KDebugSettings; puede que no esté instalado."
    return 0
  fi

  mkdir -p "$dst_dir"

  # Copia el .desktop original al directorio del usuario y le añade
  # NoDisplay=true dentro de [Desktop Entry]. No se usa Hidden=true porque
  # en KDE 6 hace que KService vuelva a mostrar la entrada del sistema.
  awk '
    /^\[Desktop Entry\]$/ && !done {
      print
      print "NoDisplay=true"
      done = 1
      next
    }
    /^(NoDisplay|Hidden)=/ { next }
    { print }
  ' "$src" > "$dst"

  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$dst_dir" >/dev/null 2>&1 || true
  fi
  if command -v kbuildsycoca6 >/dev/null 2>&1; then
    kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
  elif command -v kbuildsycoca5 >/dev/null 2>&1; then
    kbuildsycoca5 --noincremental >/dev/null 2>&1 || true
  fi

  ok "KDebugSettings ocultado del menú de aplicaciones (sin desinstalar el paquete)."
}

enable_rpmfusion() {
  local fedora_ver
  fedora_ver="$(rpm -E %fedora)"

  sudo dnf install -y \
    "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fedora_ver}.noarch.rpm" \
    "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${fedora_ver}.noarch.rpm"
}

install_nvidia_drivers() {
  info "Instalando driver NVIDIA propietario..."
  sudo dnf install -y akmod-nvidia
  sudo dnf install -y xorg-x11-drv-nvidia-cuda

  if command -v mokutil >/dev/null 2>&1 && mokutil --sb-state 2>/dev/null | grep -qi 'SecureBoot enabled'; then
    warn "Secure Boot está activado. Tras el reinicio tendrás que inscribir la clave MOK de akmods para que el módulo NVIDIA cargue."
    warn "Para preparar la inscripción: sudo mokutil --import /etc/pki/akmods/certs/public_key.der"
    warn "Después reinicia y sigue el menú azul de MOK (Enroll MOK)."
  fi

  info "Esperando a que akmods compile el módulo nvidia para el kernel $(uname -r)..."
  local i
  for i in $(seq 1 60); do
    if modinfo -k "$(uname -r)" nvidia >/dev/null 2>&1; then
      ok "Módulo nvidia listo para el kernel $(uname -r)."
      return 0
    fi
    sleep 5
  done

  warn "El módulo nvidia aún no aparece para $(uname -r). akmods debería compilarlo al reiniciar; si no, revisa: journalctl -u akmods"
}

configure_multimedia() {
  local gpu="$1"

  info "Activando multimedia y códecs (RPM Fusion)..."

  # FFmpeg completo en lugar de ffmpeg-free.
  if rpm -q ffmpeg-free >/dev/null 2>&1; then
    printf '  Cambiando ffmpeg-free por ffmpeg completo...\n'
    sudo dnf -y swap ffmpeg-free ffmpeg --allowerasing
  elif ! rpm -q ffmpeg >/dev/null 2>&1; then
    printf '  Instalando ffmpeg completo...\n'
    sudo dnf install -y ffmpeg
  else
    printf '  ffmpeg completo ya está instalado.\n'
  fi

  # Grupo multimedia de RPM Fusion.
  printf '  Instalando grupo @multimedia...\n'
  sudo dnf install -y \
    --setopt=install_weak_deps=False \
    --exclude=PackageKit-gstreamer-plugin \
    @multimedia

  # Aceleración por hardware según la GPU.
  case "$gpu" in
    nvidia)
      printf '  Instalando puente VA-API para NVIDIA (libva-nvidia-driver)...\n'
      sudo dnf install -y libva-nvidia-driver
      ;;
    intel)
      printf '  Instalando drivers VA-API de Intel (iHD reciente + i965 antiguo)...\n'
      if ! rpm -q intel-media-driver >/dev/null 2>&1; then
        if rpm -q libva-intel-media-driver >/dev/null 2>&1; then
          sudo dnf -y swap libva-intel-media-driver intel-media-driver --allowerasing
        else
          sudo dnf install -y intel-media-driver
        fi
      fi
      sudo dnf install -y libva-intel-driver
      ;;
    amd)
      printf '  Instalando drivers VA-API y Vulkan freeworld de AMD...\n'
      sudo dnf install -y mesa-va-drivers-freeworld

      if rpm -q mesa-vulkan-drivers-freeworld >/dev/null 2>&1; then
        :
      elif rpm -q mesa-vulkan-drivers >/dev/null 2>&1; then
        sudo dnf -y swap mesa-vulkan-drivers mesa-vulkan-drivers-freeworld
      else
        sudo dnf install -y mesa-vulkan-drivers-freeworld
      fi
      ;;
    none)
      printf '  Sin GPU Intel/AMD/NVIDIA: solo se instalan los códecs generales.\n'
      ;;
    *)
      die "Tipo de GPU desconocido: $gpu"
      ;;
  esac

  ok "Multimedia y códecs configurados."
}

configure_flatpak_discover() {
  info "Activando Flatpak en Discover y añadiendo Flathub..."
  local flatpak_plugin="" candidate
  local -a pkgs=(flatpak)

  # Fedora 45 lo empaqueta como plasma-discover-flatpak; versiones
  # anteriores como plasma-discover-backend-flatpak.
  for candidate in plasma-discover-flatpak plasma-discover-backend-flatpak; do
    if rpm -q "$candidate" >/dev/null 2>&1 || dnf -q info "$candidate" >/dev/null 2>&1; then
      flatpak_plugin="$candidate"
      break
    fi
  done

  if [[ -n "$flatpak_plugin" ]]; then
    pkgs+=("$flatpak_plugin")
  else
    warn "No se encontró el paquete del plugin Flatpak para Discover."
  fi

  printf '  Instalando: %s\n' "${pkgs[*]}"
  sudo dnf install -y "${pkgs[@]}"

  sudo flatpak remote-add --if-not-exists --system flathub \
    https://dl.flathub.org/repo/flathub.flatpakrepo
  sudo flatpak remote-modify --system --enable flathub

  if flatpak remotes --system --columns=name 2>/dev/null | awk '{print $1}' | grep -qx 'flathub'; then
    ok "Flatpak activado en Discover y Flathub añadido."
  else
    warn "Flathub no aparece en los repositorios Flatpak del sistema; revisa: flatpak remotes --system"
  fi
}

# Fuerza el reloj digital de Plasma a formato de 12 horas (con AM/PM).
# Primero lo hace en caliente mediante scripting de Plasma; si no hay sesión
# Plasma disponible, escribe la configuración para el próximo inicio.
set_digital_clock_12h() {
  local config="$HOME/.config/plasma-org.kde.plasma.desktop-appletsrc"
  local kwriteconfig="" candidate group found=0
  local js out
  local -a groups

  js=$(cat <<'EOF'
var changed = 0;
function applyClock(w) {
  if (!w || w.type !== "org.kde.plasma.digitalclock") {
    return;
  }
  w.currentConfigGroup = ["Appearance"];
  w.writeConfig("use24hFormat", 0);
  w.reloadConfig();
  changed++;
}
function scanWidgets(list) {
  if (!list) {
    return;
  }
  for (var i = 0; i < list.length; i++) {
    var w = list[i];
    applyClock(w);
    if (typeof w.widgets === "function") {
      scanWidgets(w.widgets());
    }
  }
}
if (typeof panels === "function") {
  var p = panels();
  for (var i = 0; i < p.length; i++) {
    scanWidgets(p[i].widgets());
  }
}
if (typeof desktops === "function") {
  var d = desktops();
  for (var i = 0; i < d.length; i++) {
    scanWidgets(d[i].widgets());
  }
}
print("digitalclock_changed=" + changed);
EOF
)

  if out="$(plasma_eval "$js" 2>&1)" && [[ "$out" == *"digitalclock_changed="* ]]; then
    if [[ "$out" == *"digitalclock_changed=0"* ]]; then
      warn "No se encontró el reloj digital de Plasma; si lo añades, actívalo en formato de 12 horas."
    else
      ok "Reloj digital de Plasma fijado en formato de 12 horas con AM/PM."
      printf '  Plasma: %s\n' "$out"
    fi
    return 0
  fi

  # Respaldo sin sesión Plasma: modificar plasma-org.kde.plasma.desktop-appletsrc.
  for candidate in kwriteconfig6 kwriteconfig5; do
    if command -v "$candidate" >/dev/null 2>&1; then
      kwriteconfig="$candidate"
      break
    fi
  done

  if [[ -z "$kwriteconfig" || ! -f "$config" ]]; then
    warn "No se pudo configurar el reloj digital de Plasma en formato de 12 horas."
    return 0
  fi

  while IFS=$'\t' read -r -a groups; do
    [[ ${#groups[@]} -gt 0 ]] || continue
    local -a cmd=("$kwriteconfig" --file "$config")
    for group in "${groups[@]}"; do
      cmd+=(--group "$group")
    done
    cmd+=(--group Configuration --group Appearance --key use24hFormat 0)
    "${cmd[@]}"
    found=$((found + 1))
  done < <(awk '
    function flush() {
      if (isclock && header != "") {
        line = header
        gsub(/^\[|\]$/, "", line)
        gsub(/\]\[/, "\t", line)
        print line
      }
    }
    /^\[/ {
      flush()
      header = $0
      isclock = 0
      next
    }
    /^plugin=org\.kde\.plasma\.digitalclock$/ { isclock = 1 }
    END { flush() }
  ' "$config")

  if [[ "$found" -gt 0 ]]; then
    ok "Reloj digital de Plasma configurado en 12 horas para el próximo inicio."
  else
    warn "No se encontró el reloj digital en la configuración de Plasma."
  fi
}

# Deja el sistema y la sesión KDE en español (Nicaragua), con formato regional
# es_NI.UTF-8 y el reloj en 12 horas.
configure_spanish_nicaragua() {
  info "Configurando idioma español (Nicaragua) y reloj de 12 horas..."
  local locale_name="es_NI.UTF-8"
  local localerc="$HOME/.config/plasma-localerc"
  local user_name="${USER:-$(id -un)}"
  local kwriteconfig="" candidate key account_path
  local -a locale_assignments=(
    "LANG=$locale_name"
    "LC_NUMERIC=$locale_name"
    "LC_TIME=$locale_name"
    "LC_MONETARY=$locale_name"
    "LC_MEASUREMENT=$locale_name"
    "LC_PAPER=$locale_name"
    "LC_ADDRESS=$locale_name"
    "LC_NAME=$locale_name"
    "LC_TELEPHONE=$locale_name"
    "LC_CTYPE=$locale_name"
    "LC_COLLATE=$locale_name"
    "LC_IDENTIFICATION=$locale_name"
    "LC_MESSAGES=$locale_name"
  )

  printf '  Instalando soporte de idioma español...\n'
  sudo dnf install -y langpacks-es

  if command -v localectl >/dev/null 2>&1; then
    if ! localectl list-locales --no-pager 2>/dev/null | grep -qx "$locale_name"; then
      printf '  Generando locale %s...\n' "$locale_name"
      sudo dnf install -y glibc-all-langpacks || true
    fi

    if localectl list-locales --no-pager 2>/dev/null | grep -qx "$locale_name"; then
      sudo localectl set-locale "${locale_assignments[@]}"
      ok "Locale del sistema fijado en español (Nicaragua): $locale_name"
    else
      warn "El locale $locale_name no está disponible; no se modificó el locale del sistema."
    fi
  else
    warn "No se encontró localectl; no se modificó el locale del sistema."
  fi

  # Idioma de la cuenta (SDDM y aplicaciones fuera de la sesión Plasma).
  if command -v busctl >/dev/null 2>&1; then
    account_path="$(busctl --system call org.freedesktop.Accounts /org/freedesktop/Accounts \
      org.freedesktop.Accounts FindUserByName s "$user_name" 2>/dev/null |
      awk '{print $2}' | tr -d '"' || true)"
    if [[ -n "$account_path" ]]; then
      if busctl --system call org.freedesktop.Accounts "$account_path" \
        org.freedesktop.Accounts.User SetLanguages as 2 "$locale_name" "es_ES.UTF-8" \
        >/dev/null 2>&1; then
        busctl --system call org.freedesktop.Accounts "$account_path" \
          org.freedesktop.Accounts.User SetLanguage s "$locale_name" >/dev/null 2>&1 || true
        ok "Idioma de la cuenta fijado en español (Nicaragua)."
      else
        warn "No se pudo fijar el idioma de la cuenta mediante AccountsService."
      fi
    fi
  fi

  # Formatos e idioma de la sesión KDE Plasma (se aplican al reiniciar sesión).
  for candidate in kwriteconfig6 kwriteconfig5; do
    if command -v "$candidate" >/dev/null 2>&1; then
      kwriteconfig="$candidate"
      break
    fi
  done

  if [[ -n "$kwriteconfig" ]]; then
    "$kwriteconfig" --file "$localerc" --group Formats --key LANG "$locale_name"
    for key in LC_NUMERIC LC_TIME LC_MONETARY LC_MEASUREMENT LC_PAPER \
               LC_ADDRESS LC_NAME LC_TELEPHONE LC_CTYPE LC_COLLATE \
               LC_IDENTIFICATION LC_MESSAGES; do
      "$kwriteconfig" --file "$localerc" --group Formats --key "$key" "$locale_name"
    done
    "$kwriteconfig" --file "$localerc" --group Formats --key LC_ALL --delete || true
    "$kwriteconfig" --file "$localerc" --group Translations --key LANGUAGE es
    ok "Plasma configurado en español (Nicaragua): formatos $locale_name, idioma español."
  else
    warn "No se encontró kwriteconfig6; no se configuró el idioma de Plasma."
  fi

  set_digital_clock_12h
}

# Devuelve el primer .desktop existente de la lista; si ninguno existe, falla.
find_desktop_id() {
  local id
  for id in "$@"; do
    if [[ -f "/usr/share/applications/$id" ||
          -f "$HOME/.local/share/applications/$id" ||
          -f "/var/lib/flatpak/exports/share/applications/$id" ]]; then
      printf '%s\n' "$id"
      return 0
    fi
  done
  return 1
}

find_firefox_desktop_id() {
  find_desktop_id org.mozilla.firefox.desktop firefox.desktop || printf 'org.mozilla.firefox.desktop\n'
}

find_chrome_desktop_id() {
  find_desktop_id google-chrome.desktop google-chrome-stable.desktop || printf 'google-chrome.desktop\n'
}

set_default_browser() {
  local desktop_id="$1"

  if command -v xdg-settings >/dev/null 2>&1 &&
     xdg-settings set default-web-browser "$desktop_id" >/dev/null 2>&1; then
    ok "Navegador predeterminado fijado: $desktop_id"
  else
    warn "No se pudo fijar $desktop_id como navegador predeterminado."
  fi
}

# Llama a la API de scripting de Plasma (evaluateScript) usando el primer
# cliente D-Bus disponible.
plasma_eval() {
  local js="$1"

  if command -v qdbus-qt6 >/dev/null 2>&1; then
    qdbus-qt6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$js"
  elif command -v qdbus >/dev/null 2>&1; then
    qdbus org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$js"
  elif command -v gdbus >/dev/null 2>&1; then
    gdbus call --session \
      --dest org.kde.plasmashell \
      --object-path /PlasmaShell \
      --method org.kde.PlasmaShell.evaluateScript "$js"
  elif command -v busctl >/dev/null 2>&1; then
    busctl --user call org.kde.plasmashell /PlasmaShell \
      org.kde.PlasmaShell.evaluateScript s "$js"
  else
    return 1
  fi
}

# Fija (pin) el navegador elegido en todos los widgets Gestor de tareas /
# Gestor de tareas de solo iconos de Plasma.
#   - preferred://browser se elimina SIEMPRE; si estaba fijado, se sustituye
#     directamente por Firefox o Chrome según la elección.
#   - Si remove_firefox es "s" (se eligió Chrome), también se quitan los accesos
#     fijados de Firefox.
#   - El resto de accesos fijados se conserva.
pin_browser_in_task_manager() {
  local desktop_id="$1"
  local remove_firefox="${2:-n}"
  local target="applications:${desktop_id}"
  local remove_firefox_js="false"
  local js out

  if [[ "$remove_firefox" == "s" ]]; then
    remove_firefox_js="true"
  fi

  js=$(cat <<EOF
var target = "${target}";
var removeFirefox = ${remove_firefox_js};
var firefoxEntries = [
  "applications:org.mozilla.firefox.desktop",
  "applications:firefox.desktop"
];
var panelsList = panels();
var changed = 0;
for (var i = 0; i < panelsList.length; i++) {
  var widgetsList = panelsList[i].widgets();
  for (var j = 0; j < widgetsList.length; j++) {
    var w = widgetsList[j];
    if (w.type !== "org.kde.plasma.icontasks" && w.type !== "org.kde.plasma.taskmanager") {
      continue;
    }
    w.currentConfigGroup = ["General"];
    var raw = w.readConfig("launchers", "");
    var current = [];
    if (Array.isArray(raw)) {
      current = raw.slice();
    } else if (typeof raw === "string" && raw.length > 0) {
      current = raw.split(",");
    }
    var next = [];
    var hasTarget = false;
    for (var k = 0; k < current.length; k++) {
      var entry = String(current[k]).trim();
      if (!entry) {
        continue;
      }
      if (entry === "preferred://browser") {
        if (!hasTarget) {
          next.push(target);
          hasTarget = true;
        }
        continue;
      }
      if (removeFirefox && firefoxEntries.indexOf(entry) !== -1) {
        continue;
      }
      if (next.indexOf(entry) === -1) {
        next.push(entry);
        if (entry === target) {
          hasTarget = true;
        }
      }
    }
    if (!hasTarget) {
      next.push(target);
    }
    w.writeConfig("launchers", next.join(","));
    w.reloadConfig();
    changed++;
  }
}
print("taskmanager_changed=" + changed);
EOF
)

  if ! out="$(plasma_eval "$js" 2>&1)"; then
    warn "No se pudo contactar con Plasma para fijar el navegador en el Gestor de tareas."
    return 0
  fi

  if [[ -z "$out" || "$out" == *"taskmanager_changed=0"* ]]; then
    warn "No se encontró el widget Gestor de tareas de Plasma; fija $desktop_id manualmente si lo necesitas."
    return 0
  fi

  ok "Navegador fijado en el Gestor de tareas: $desktop_id"
  printf '  Plasma: %s\n' "$out"
}

configure_selected_browser() {
  local desktop_id="$1"
  local remove_firefox="${2:-n}"
  set_default_browser "$desktop_id"
  pin_browser_in_task_manager "$desktop_id" "$remove_firefox"
}

# Cambia la contraseña de KDE Wallet a vacía usando el diálogo del Servicio de
# cartera de KDE (KSecretD), automatizado con AT-SPI (pyatspi). La cartera debe
# estar ya abierta; no se pide ni se introduce la contraseña antigua.
set_kwallet_empty_password() {
  local wallet="kdewallet"
  local w python_out

  if command -v qdbus-qt6 >/dev/null 2>&1; then
    w="$(qdbus-qt6 org.kde.kwalletd6 /modules/kwalletd6 org.kde.KWallet.localWallet 2>/dev/null || true)"
    if [[ -n "$w" ]]; then
      wallet="$w"
    fi
  fi

  if [[ ! -f "$HOME/.local/share/kwalletd/${wallet}.kwl" ]]; then
    warn "No se encontró la cartera KDE Wallet (${wallet}.kwl); no se cambió su contraseña."
    return 0
  fi

  if ! command -v python3 >/dev/null 2>&1; then
    warn "No se pudo cambiar la contraseña de KDE Wallet a vacía: falta python3."
    return 0
  fi

  if ! python_out="$(python3 - "$wallet" 2>&1 <<'PY'
import os
import subprocess
import sys
import time

try:
    import dbus
    import pyatspi
except Exception as exc:
    print(f"python_deps_missing={exc}")
    sys.exit(1)

WALLET = sys.argv[1] if len(sys.argv) > 1 else "kdewallet"


def norm(name):
    return (name or "").strip().replace("&", "").replace("_", "").lower()


ACCEPT_LABELS = {"aceptar", "ok", "okay"}
CANCEL_LABELS = {"cancelar", "cancel"}
YES_LABELS = {"si", "sí", "yes", "si,", "sí,"}
NO_LABELS = {"no"}


def which(cmd):
    for d in os.environ.get("PATH", "").split(os.pathsep):
        p = os.path.join(d, cmd)
        if os.path.isfile(p) and os.access(p, os.X_OK):
            return p
    return None


def walk(node):
    yield node
    try:
        n = node.childCount
    except Exception:
        return
    for i in range(n):
        try:
            child = node.getChildAtIndex(i)
        except Exception:
            child = None
        if child is not None:
            yield from walk(child)


def node_label(node):
    try:
        return norm(node.name)
    except Exception:
        return ""


def press_button(button):
    action = button.queryAction()
    names = [action.getName(i) for i in range(action.nActions)]
    idx = 0
    for wanted in ("Press", "press", "Click", "click"):
        if wanted in names:
            idx = names.index(wanted)
            break
    return action.doAction(idx)


def buttons_in(root):
    out = []
    for node in walk(root):
        try:
            if node.getRoleName() == "button":
                out.append(node)
        except Exception:
            pass
    return out


def password_fields_in(root):
    out = []
    for node in walk(root):
        try:
            if node.getRoleName() == "password text" and "EditableText" in node.get_interfaces():
                out.append(node)
        except Exception:
            pass
    return out


def get_apps():
    desktop = pyatspi.Registry.getDesktop(0)
    apps = []
    for i in range(desktop.childCount):
        try:
            app = desktop.getChildAtIndex(i)
        except Exception:
            app = None
        if app is not None:
            apps.append(app)
    return apps


def find_change_dialog(apps):
    for app in apps:
        try:
            tops = [app.getChildAtIndex(i) for i in range(app.childCount)]
        except Exception:
            continue
        for top in tops:
            if top is None:
                continue
            try:
                if top.getRoleName() != "dialog":
                    continue
            except Exception:
                continue
            fields = password_fields_in(top)
            buttons = buttons_in(top)
            labels = [node_label(b) for b in buttons]
            has_accept = any(lbl in ACCEPT_LABELS for lbl in labels)
            has_cancel = any(lbl in CANCEL_LABELS for lbl in labels)
            if len(fields) >= 2 and has_accept and has_cancel:
                return top, fields, buttons
    return None, [], []


def find_alert(apps):
    for app in apps:
        try:
            tops = [app.getChildAtIndex(i) for i in range(app.childCount)]
        except Exception:
            continue
        for top in tops:
            if top is None:
                continue
            try:
                if top.getRoleName() != "alert":
                    continue
            except Exception:
                continue
            yes = None
            no = None
            for b in buttons_in(top):
                lbl = node_label(b)
                if lbl in YES_LABELS and yes is None:
                    yes = b
                elif lbl in NO_LABELS and no is None:
                    no = b
            if yes is not None or no is not None:
                return yes, no
    return None, None


def trigger_commands(wallet):
    cmds = []
    qdbus = which("qdbus-qt6") or which("qdbus")
    if qdbus:
        cmds.append([qdbus, "org.kde.ksecretd", "/ksecretd", "org.kde.kwalletcompat.changePassword", wallet, "0", "preparar-fedora"])
        cmds.append([qdbus, "org.kde.kwalletd6", "/modules/kwalletd6", "org.kde.KWallet.changePassword", wallet, "0", "preparar-fedora"])
    gdbus = which("gdbus")
    if gdbus:
        cmds.append([gdbus, "call", "--session", "--dest", "org.kde.ksecretd", "--object-path", "/ksecretd", "--method", "org.kde.kwalletcompat.changePassword", wallet, "0", "preparar-fedora"])
        cmds.append([gdbus, "call", "--session", "--dest", "org.kde.kwalletd6", "--object-path", "/modules/kwalletd6", "--method", "org.kde.KWallet.changePassword", wallet, "0", "preparar-fedora"])
    return cmds


def set_a11y(props, value):
    try:
        props.Set("org.a11y.Status", "IsEnabled", dbus.Boolean(bool(value)))
    except Exception:
        pass


def cleanup_dialog():
    for _ in range(3):
        apps = get_apps()
        yes, no = find_alert(apps)
        if no is not None:
            try:
                press_button(no)
            except Exception:
                pass
            time.sleep(0.25)
            continue
        dialog, _, _ = find_change_dialog(apps)
        if dialog is None:
            break
        cancel = None
        for b in buttons_in(dialog):
            if node_label(b) in CANCEL_LABELS:
                cancel = b
                break
        if cancel is None:
            break
        try:
            press_button(cancel)
        except Exception:
            pass
        time.sleep(0.3)


def main():
    wallet_file = os.path.expanduser(f"~/.local/share/kwalletd/{WALLET}.kwl")
    if not os.path.exists(wallet_file):
        print("wallet_file_missing=1")
        return 2

    bus = dbus.SessionBus()
    try:
        collection = bus.get_object("org.kde.ksecretd", f"/org/freedesktop/secrets/collection/{WALLET}")
        locked = bool(collection.Get(
            "org.freedesktop.Secret.Collection", "Locked",
            dbus_interface="org.freedesktop.DBus.Properties",
        ))
    except Exception:
        locked = False
    if locked:
        print("wallet_locked=1")
        return 2

    props = dbus.Interface(
        bus.get_object("org.a11y.Bus", "/org/a11y/bus"),
        "org.freedesktop.DBus.Properties",
    )
    prev_enabled = False
    try:
        prev_enabled = bool(props.Get("org.a11y.Status", "IsEnabled"))
    except Exception:
        pass

    trigger = None
    ok = False
    try:
        if not prev_enabled:
            set_a11y(props, True)
            time.sleep(0.8)

        apps = get_apps()
        dialog, fields, buttons = find_change_dialog(apps)
        if dialog is None:
            for cmd in trigger_commands(WALLET):
                trigger = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                deadline = time.time() + 5.0
                while time.time() < deadline:
                    time.sleep(0.25)
                    apps = get_apps()
                    dialog, fields, buttons = find_change_dialog(apps)
                    if dialog is not None:
                        break
                if dialog is not None:
                    break
                if trigger.poll() is None:
                    trigger.terminate()
                    try:
                        trigger.wait(timeout=2)
                    except Exception:
                        trigger.kill()
                trigger = None
                time.sleep(0.3)
            if dialog is None:
                print("change_dialog_not_found=1")
                return 4

        # Si ya había una alerta de contraseña débil abierta, descartarla.
        for _ in range(3):
            yes, no = find_alert(apps)
            if no is None:
                break
            press_button(no)
            time.sleep(0.3)
            apps = get_apps()

        fields = password_fields_in(dialog)
        if len(fields) < 2:
            print(f"password_fields_insufficient={len(fields)}")
            return 5
        for f in fields:
            try:
                f.queryEditableText().setTextContents("")
            except Exception as exc:
                print(f"clear_field_failed={exc}")
                return 6
        time.sleep(0.4)

        buttons = buttons_in(dialog)
        accept_btn = None
        for b in buttons:
            if node_label(b) in ACCEPT_LABELS:
                accept_btn = b
                break
        if accept_btn is None:
            print("accept_button_not_found=1")
            return 7
        try:
            enabled = accept_btn.getState().contains(pyatspi.STATE_ENABLED)
        except Exception:
            enabled = True
        if not enabled:
            print("accept_button_disabled=1")
            return 8

        # Pulsar Aceptar en otro proceso: el aviso modal de contraseña débil
        # bloquea la llamada D-Bus de la acción hasta responder Sí.
        presser = subprocess.Popen(
            [
                sys.executable,
                "-c",
                "import pyatspi,sys,time\n"
                "def walk(x):\n"
                " yield x\n"
                " for i in range(x.childCount):\n"
                "  c=x.getChildAtIndex(i)\n"
                "  if c: yield from walk(c)\n"
                "for _ in range(60):\n"
                " d=pyatspi.Registry.getDesktop(0)\n"
                " for ai in range(d.childCount):\n"
                "  a=d.getChildAtIndex(ai)\n"
                "  if not a: continue\n"
                "  for ti in range(a.childCount):\n"
                "   t=a.getChildAtIndex(ti)\n"
                "   if not t or t.getRoleName()!='dialog': continue\n"
                "   for n in walk(t):\n"
                "    if n.getRoleName()=='button' and n.name.strip().replace('&','').lower() in ('aceptar','ok','okay'):\n"
                "     act=n.queryAction()\n"
                "     for k in range(act.nActions):\n"
                "      if act.getName(k) in ('Press','press','Click','click'):\n"
                "       act.doAction(k); sys.exit(0)\n"
                "     act.doAction(0); sys.exit(0)\n"
                " time.sleep(0.25)\n"
                "sys.exit(1)\n",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        end = time.time() + 10.0
        confirmed = 0
        while time.time() < end:
            apps = get_apps()
            yes, no = find_alert(apps)
            if yes is not None:
                press_button(yes)
                confirmed += 1
                time.sleep(0.4)
                continue
            dialog_now, _, _ = find_change_dialog(apps)
            if dialog_now is None:
                break
            time.sleep(0.2)

        try:
            presser.wait(timeout=5)
        except Exception:
            presser.kill()

        gone = False
        end = time.time() + 5.0
        while time.time() < end:
            apps = get_apps()
            dialog_now, _, _ = find_change_dialog(apps)
            if dialog_now is None and find_alert(apps)[0] is None:
                gone = True
                break
            yes, _ = find_alert(apps)
            if yes is not None:
                press_button(yes)
                confirmed += 1
                time.sleep(0.3)
                continue
            time.sleep(0.2)

        open_ok = False
        try:
            collection = bus.get_object("org.kde.ksecretd", f"/org/freedesktop/secrets/collection/{WALLET}")
            locked = bool(collection.Get(
                "org.freedesktop.Secret.Collection", "Locked",
                dbus_interface="org.freedesktop.DBus.Properties",
            ))
            open_ok = not locked
        except Exception:
            pass

        ok = gone and open_ok
        if ok:
            print("kwallet_password_empty=1")
            return 0
        print(f"change_not_confirmed=1 dialog_gone={int(gone)} wallet_open={int(open_ok)} confirmed={confirmed}")
        return 9
    finally:
        if not ok:
            cleanup_dialog()
        if trigger is not None and trigger.poll() is None:
            trigger.terminate()
            try:
                trigger.wait(timeout=2)
            except Exception:
                trigger.kill()
        if not prev_enabled:
            set_a11y(props, False)


sys.exit(main())
PY
)"; then
    warn "No se pudo cambiar automáticamente la contraseña de KDE Wallet a vacía: ${python_out:-error desconocido}"
    return 0
  fi

  if [[ "$python_out" == *"kwallet_password_empty=1"* ]]; then
    ok "Contraseña de KDE Wallet (${wallet}) cambiada a vacía; la cartera queda abierta sin pedir contraseña."
  else
    warn "No se pudo confirmar el cambio de contraseña de KDE Wallet: ${python_out:-sin salida}"
  fi
}

# Descarga e instala Chrome. Devuelve 0 solo si la instalación tuvo éxito.
install_chrome() {
  if [[ "$(uname -m)" != "x86_64" ]]; then
    warn "Google Chrome solo publica RPM para x86_64; en $(uname -m) no se instalará."
    return 1
  fi

  CHROME_TMP_DIR="$(mktemp -d)"
  local rpm_file="${CHROME_TMP_DIR}/google-chrome-stable_current_x86_64.rpm"

  info "Descargando la versión actual de Google Chrome..."
  if ! curl -fL --retry 3 --retry-delay 2 --connect-timeout 20 -o "$rpm_file" "$CHROME_RPM_URL"; then
    warn "No se pudo descargar Google Chrome."
    return 1
  fi

  if [[ ! -s "$rpm_file" ]]; then
    warn "El archivo descargado de Chrome está vacío."
    return 1
  fi

  info "Instalando Google Chrome..."
  if ! sudo dnf install -y "$rpm_file"; then
    warn "Falló la instalación de Chrome."
    return 1
  fi

  ok "Google Chrome instalado."
  return 0
}

remove_firefox() {
  info "Desinstalando Firefox..."
  local -a firefox_pkgs=()
  local pkg

  for pkg in firefox firefox-langpacks firefox-wayland; do
    if rpm -q "$pkg" >/dev/null 2>&1; then
      firefox_pkgs+=("$pkg")
    fi
  done

  if ((${#firefox_pkgs[@]} == 0)); then
    printf '  Firefox no estaba instalado como paquete RPM.\n'
    return 0
  fi

  if ! sudo dnf remove -y "${firefox_pkgs[@]}"; then
    warn "No se pudo desinstalar Firefox por completo."
    return 1
  fi

  ok "Firefox desinstalado."
}

main() {
  check_requirements
  start_sudo_keepalive

  info "Paso 1/13: Actualizando el sistema..."
  sudo dnf upgrade -y

  info "Paso 2/13: Eliminando juegos (KMahjongg, KMines, KPatience)..."
  remove_installed_packages kmahjongg kmines kpat

  # Mapeo de las capturas a paquetes de Fedora:
  #   Akregator                        -> akregator
  #   Editor de Sieve                  -> pim-sieve-editor
  #   Editores de temas (3)            -> grantlee-editor
  #   Exportador de preferencias de PIM-> pim-data-exporter
  #   KDE Connect + SMS de KDE Connect -> kde-connect
  #   KMail                            -> kmail
  #   KRDC                             -> krdc
  #   Krfb                             -> krfb
  #   KTnef                            -> ktnef
  #   NeoChat                          -> neochat
  #   KAddressBook                     -> kaddressbook
  #   Kontact                          -> kontact
  #   KOrganizer                       -> korganizer
  info "Paso 3/13: Eliminando aplicaciones indicadas en las capturas..."
  remove_installed_packages \
    akregator \
    pim-sieve-editor \
    grantlee-editor \
    pim-data-exporter \
    kde-connect \
    kmail \
    krdc \
    krfb \
    ktnef \
    neochat \
    kaddressbook \
    kontact \
    korganizer

  info "Paso 4/13: Eliminando LibreOffice por completo y Okular..."
  remove_libreoffice
  remove_installed_packages okular

  info "Paso 5/13: Ocultando KDebugSettings del menú de aplicaciones..."
  hide_kdebugsettings

  info "Paso 6/13: Activando RPM Fusion (free y nonfree) y actualizando de nuevo..."
  enable_rpmfusion
  sudo dnf upgrade -y

  info "Paso 7/13: Detectando GPU NVIDIA..."
  local gpu
  if ask_yes_no "¿Tiene una GPU NVIDIA?" n; then
    gpu="nvidia"
    install_nvidia_drivers
  else
    gpu="$(choose_non_nvidia_gpu)"
  fi

  info "Paso 8/13: Activando multimedia y códecs..."
  configure_multimedia "$gpu"

  info "Paso 9/13: Activando Flatpak en Discover y Flathub..."
  configure_flatpak_discover

  info "Paso 10/13: Configurando idioma español (Nicaragua) y reloj de 12 horas..."
  configure_spanish_nicaragua

  info "Paso 11/13: Seleccionando navegador, navegador predeterminado y fijándolo en el Gestor de tareas..."
  local browser chosen_desktop_id remove_firefox_pin="n"
  browser="$(choose_browser)"
  if [[ "$browser" == "chrome" ]]; then
    if install_chrome; then
      remove_firefox || warn "Firefox no se desinstaló por completo; Chrome queda como navegador seleccionado."
      chosen_desktop_id="$(find_chrome_desktop_id)"
      remove_firefox_pin="s"
    else
      warn "No se pudo instalar Google Chrome; se mantiene Firefox como navegador seleccionado."
      chosen_desktop_id="$(find_firefox_desktop_id)"
    fi
  else
    printf '  Firefox se deja como está.\n'
    chosen_desktop_id="$(find_firefox_desktop_id)"
  fi

  configure_selected_browser "$chosen_desktop_id" "$remove_firefox_pin"

  info "Paso 12/13: Configurando KDE Wallet con contraseña vacía..."
  set_kwallet_empty_password

  info "Paso 13/13: Finalización"
  ok "Todas las tareas solicitadas han terminado."

  if ask_yes_no "¿Desea reiniciar el equipo ahora?" s; then
    info "Reiniciando el equipo..."
    sudo systemctl reboot
  else
    printf 'No se reinició. Cuando quieras, ejecuta: sudo systemctl reboot\n'
  fi
}

main "$@"
