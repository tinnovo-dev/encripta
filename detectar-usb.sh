#!/usr/bin/env bash
# detectar-usb.sh
# Detecta las memorias y discos USB conectados en Linux.
# Si al arrancar no hay ninguna, se queda esperando hasta que
# se conecte una.
#
# Al detectarla, PIDE PERMISO antes de formatear. Sin un "s"
# expreso no toca nada, y antes de borrar pide una segunda
# confirmación escribiendo el nombre del dispositivo (ej. sdb).
# La opción principal es ext4 cifrado con LUKS2, solo para Linux:
# al conectar la memoria, Linux pedirá la contraseña de cifrado.
#
# Uso:
#   ./detectar-usb.sh                  Espera si no hay ninguna USB.
#   ./detectar-usb.sh --una-vez        Solo comprueba una vez.
#   ./detectar-usb.sh --sin-formatear  Solo detecta, no ofrece formatear.
#
# Para salir mientras espera: Ctrl+C
#
# Doble clic: si se lanza sin terminal (por ejemplo, con doble clic
# desde el gestor de archivos), el propio script abre una terminal
# automáticamente y se ejecuta dentro de ella. También se incluye
# un lanzador detectar-usb.desktop para el Escritorio.

set -u

# --- Abrir terminal automáticamente si no la hay ---
if [[ -z "${DETECTAR_USB_EN_TERMINAL:-}" \
      && ! -t 0 && ! -t 1 \
      && -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
    export DETECTAR_USB_EN_TERMINAL=1
    export DETECTAR_USB_AUTO=1
    ruta_script="$(readlink -f "$0")"

    for terminal in x-terminal-emulator gnome-terminal konsole \
                    xfce4-terminal mate-terminal lxterminal \
                    kitty alacritty xterm; do
        if command -v "$terminal" >/dev/null 2>&1; then
            case "$terminal" in
                gnome-terminal)
                    exec gnome-terminal -- "$ruta_script" "$@" ;;
                kitty)
                    exec kitty "$ruta_script" "$@" ;;
                xfce4-terminal|mate-terminal)
                    exec "$terminal" -x "$ruta_script" "$@" ;;
                *)
                    exec "$terminal" -e "$ruta_script" "$@" ;;
            esac
        fi
    done

    echo "Error: no se encontró ninguna terminal para abrir." >&2
    exit 1
fi

# Si se abrió con doble clic, la terminal se queda abierta al
# terminar para que dé tiempo a leer el resultado.
if [[ -n "${DETECTAR_USB_AUTO:-}" && -t 0 ]]; then
    trap 'echo; read -r -p "Pulsa Enter para cerrar la terminal..." _ || true' EXIT
fi

esperar=1
ofrecer_formato=1

for arg in "$@"; do
    case "$arg" in
        --una-vez)        esperar=0 ;;
        --sin-formatear)  ofrecer_formato=0 ;;
        *)
            echo "Uso: $0 [--una-vez] [--sin-formatear]" >&2
            exit 2
            ;;
    esac
done

if ! command -v lsblk >/dev/null 2>&1; then
    echo "Error: no se encontró el comando lsblk." >&2
    echo "En Debian/Ubuntu suele venir en el paquete util-linux." >&2
    exit 1
fi

trap 'echo; echo "Espera cancelada."; exit 130' INT

# Rellena el array global discos_usb con los discos cuyo
# transporte es USB (por ejemplo: sdb, sdc).
buscar_usb() {
    mapfile -t discos_usb < <(lsblk -d -n -o NAME,TRAN | awk '$2 == "usb" {print $1}')
}

mostrar_usb() {
    echo "Memorias USB conectadas: ${#discos_usb[@]}"
    echo

    local disco
    for disco in "${discos_usb[@]}"; do
        echo "=== /dev/${disco} ==="

        # MOUNTPOINTS existe en versiones recientes de lsblk;
        # en versiones antiguas la columna se llama MOUNTPOINT.
        if ! lsblk "/dev/${disco}" -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS 2>/dev/null; then
            lsblk "/dev/${disco}" -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINT
        fi

        echo
    done
}

# Un ext4 recién creado pertenece a root. Esto lo deja a nombre
# del usuario que ejecuta el script, para poder copiar archivos
# sin sudo nada más conectar la memoria.
ajustar_propietario() {
    local dispositivo="$1" punto
    punto="$(mktemp -d)"
    if sudo mount "$dispositivo" "$punto"; then
        sudo chown "$(id -un):$(id -gn)" "$punto"
        sudo chmod 700 "$punto"
        sudo umount "$punto"
    else
        echo "Aviso: no se pudo montar para ajustar el propietario." >&2
    fi
    rmdir "$punto"
}

# Pide permiso y, solo si se concede dos veces, formatea.
pedir_permiso_y_formatear() {
    local respuesta disco eleccion formato confirmacion
    local modelo tamano serie montajes raiz disco_raiz
    local mkfs_cmd tipo_particion particion i
    local cifrar=0 nombre_mapper="usb-cifrada"

    echo "¿Quieres formatear una memoria USB?"
    echo "ATENCIÓN: formatear borra TODO su contenido."
    read -r -p "Escribe s para sí, cualquier otra cosa para no: " respuesta

    case "$respuesta" in
        s|S|si|sí|SI|SÍ) ;;
        *)
            echo "De acuerdo, no se formatea nada."
            return 0
            ;;
    esac

    # Elegir qué memoria, si hay varias.
    if [[ ${#discos_usb[@]} -eq 1 ]]; then
        disco="${discos_usb[0]}"
    else
        echo
        echo "Elige la memoria a formatear:"
        for i in "${!discos_usb[@]}"; do
            printf '  %d) /dev/%s  %s\n' "$((i + 1))" "${discos_usb[$i]}" \
                "$(lsblk -d -n -o SIZE,MODEL "/dev/${discos_usb[$i]}")"
        done
        echo "  0) Cancelar"
        read -r -p "Número: " eleccion

        if ! [[ "$eleccion" =~ ^[0-9]+$ ]] \
            || [[ "$eleccion" -lt 1 || "$eleccion" -gt ${#discos_usb[@]} ]]; then
            echo "Cancelado. No se ha tocado nada."
            return 0
        fi
        disco="${discos_usb[$((eleccion - 1))]}"
    fi

    # Seguridad: nunca el disco del sistema.
    raiz="$(findmnt -n -o SOURCE / 2>/dev/null || true)"
    disco_raiz=""
    if [[ "$raiz" == /dev/* ]]; then
        disco_raiz="$(lsblk -n -o PKNAME "$raiz" 2>/dev/null | head -n 1)"
        [[ -z "$disco_raiz" ]] && disco_raiz="$(basename "$raiz")"
    fi
    if [[ "$disco" == "$disco_raiz" ]]; then
        echo "Error: /dev/${disco} contiene el sistema en marcha. No se formatea." >&2
        return 1
    fi

    montajes="$(lsblk -n -o MOUNTPOINTS "/dev/${disco}" 2>/dev/null \
        || lsblk -n -o MOUNTPOINT "/dev/${disco}" 2>/dev/null || true)"
    if grep -Eq '(^|[[:space:]])(/|/boot|/boot/efi|/home)([[:space:]]|$)' <<<"$montajes"; then
        echo "Error: /dev/${disco} tiene montada una parte del sistema. No se formatea." >&2
        return 1
    fi

    # Elegir formato. La opción 1 cifra TODO el volumen con LUKS2:
    # cada archivo que se copie después queda cifrado automáticamente,
    # sin tener que cifrarlo uno a uno. Solo se puede abrir en Linux
    # escribiendo la contraseña de cifrado.
    echo
    echo "¿En qué formato la dejo?"
    echo "  1) ext4 CIFRADO con LUKS - solo para Linux (recomendado)"
    echo "     Todo lo que copies después se cifra automáticamente."
    echo "  2) ext4 sin cifrar       - solo para Linux"
    echo "  3) exFAT sin cifrar      - para Linux y Windows"
    echo "  0) Cancelar"
    read -r -p "Número: " formato

    case "$formato" in
        1)
            cifrar=1
            mkfs_cmd="mkfs.ext4"
            # Tipo GPT: Linux filesystem
            tipo_particion="0FC63DAF-8483-4772-8E79-3D69D8477DE4"
            ;;
        2)
            mkfs_cmd="mkfs.ext4"
            tipo_particion="0FC63DAF-8483-4772-8E79-3D69D8477DE4"
            ;;
        3)
            mkfs_cmd="mkfs.exfat"
            # Tipo GPT: Microsoft basic data
            tipo_particion="EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"
            ;;
        *)
            echo "Cancelado. No se ha tocado nada."
            return 0
            ;;
    esac

    # Comprobar herramientas ANTES de borrar nada.
    local falta=0 cmd
    local comandos=(sudo wipefs sfdisk "$mkfs_cmd")
    [[ "$cifrar" -eq 1 ]] && comandos+=(cryptsetup)
    for cmd in "${comandos[@]}"; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            echo "Falta el comando: $cmd" >&2
            falta=1
        fi
    done
    if [[ "$falta" -eq 1 ]]; then
        echo "En Debian/Ubuntu: sudo apt install util-linux fdisk exfatprogs e2fsprogs cryptsetup" >&2
        echo "No se ha tocado nada."
        return 1
    fi

    if [[ "$cifrar" -eq 1 && -e "/dev/mapper/${nombre_mapper}" ]]; then
        echo "Error: ya hay un volumen abierto como ${nombre_mapper}." >&2
        echo "Ciérralo antes de seguir. No se ha tocado nada."
        return 1
    fi

    modelo="$(lsblk -d -n -o MODEL "/dev/${disco}" | sed 's/ *$//')"
    tamano="$(lsblk -d -n -o SIZE "/dev/${disco}")"
    serie="$(lsblk -d -n -o SERIAL "/dev/${disco}")"

    echo
    echo "Vas a BORRAR por completo:"
    echo "  Dispositivo: /dev/${disco}"
    echo "  Modelo:      ${modelo:-desconocido}"
    echo "  Tamaño:      ${tamano}"
    echo "  Nº de serie: ${serie:-desconocido}"
    if [[ "$cifrar" -eq 1 ]]; then
        echo "  Formato:     ext4 cifrado con LUKS2, solo para Linux"
        echo
        echo "Después se te pedirá crear una contraseña de cifrado."
        echo "Guárdala bien: si la olvidas, los archivos NO se podrán recuperar."
    fi
    echo
    read -r -p "Para confirmar, escribe exactamente ${disco} : " confirmacion

    if [[ "$confirmacion" != "$disco" ]]; then
        echo "Confirmación no válida. Cancelado, no se ha tocado nada."
        return 0
    fi

    # A partir de aquí sí se borra. sudo pedirá tu contraseña.
    if ! sudo -v; then
        echo "Sin permisos de administrador no se puede formatear." >&2
        return 1
    fi

    # Desmontar sus particiones (y desactivar swap si la hubiera).
    # Si ya era un volumen LUKS abierto, también se cierra.
    local nombre tipo_disp tipo_fs ruta_disp
    while read -r nombre tipo_disp tipo_fs; do
        [[ -z "$nombre" || "$nombre" == "$disco" ]] && continue
        if [[ "$tipo_disp" == "crypt" ]]; then
            ruta_disp="/dev/mapper/${nombre}"
        else
            ruta_disp="/dev/${nombre}"
        fi
        if [[ "$tipo_fs" == "swap" ]]; then
            sudo swapoff "$ruta_disp" 2>/dev/null || true
        fi
        if findmnt -n "$ruta_disp" >/dev/null 2>&1; then
            echo "Desmontando ${ruta_disp}..."
            if ! sudo umount "$ruta_disp"; then
                echo "Error: no se pudo desmontar ${ruta_disp}. Se cancela." >&2
                return 1
            fi
        fi
        if [[ "$tipo_disp" == "crypt" ]]; then
            echo "Cerrando el volumen cifrado ${nombre}..."
            if ! sudo cryptsetup close "$nombre"; then
                echo "Error: no se pudo cerrar ${nombre}. Se cancela." >&2
                return 1
            fi
        fi
    done < <(lsblk -n -o NAME,TYPE,FSTYPE "/dev/${disco}" | awk '{print $1, $2, $3}')

    echo "Formateando /dev/${disco}..."

    if ! sudo wipefs -a "/dev/${disco}" >/dev/null; then
        echo "Error al limpiar /dev/${disco}." >&2
        return 1
    fi

    if ! printf 'label: gpt\nstart=2048, type=%s, name="USB"\n' "$tipo_particion" \
        | sudo sfdisk "/dev/${disco}" >/dev/null; then
        echo "Error al crear la partición en /dev/${disco}." >&2
        return 1
    fi

    sudo partprobe "/dev/${disco}" 2>/dev/null || true
    sudo udevadm settle 2>/dev/null || sleep 1

    # sdb -> sdb1 ; si el nombre acaba en dígito, se añade p1.
    if [[ "$disco" =~ [0-9]$ ]]; then
        particion="${disco}p1"
    else
        particion="${disco}1"
    fi

    for i in 1 2 3 4 5; do
        [[ -b "/dev/${particion}" ]] && break
        sleep 1
    done
    if [[ ! -b "/dev/${particion}" ]]; then
        echo "Error: no apareció la partición /dev/${particion}." >&2
        return 1
    fi

    if [[ "$cifrar" -eq 1 ]]; then
        # cryptsetup pide escribir YES y crear la contraseña de cifrado
        # (dos veces). Esa contraseña es la que pedirá Linux cada vez
        # que conectes la memoria. No es la contraseña de sudo.
        echo
        echo "Ahora crea la contraseña de cifrado de la memoria."
        echo "cryptsetup te pedirá escribir YES en mayúsculas y luego"
        echo "la contraseña dos veces. No se verá mientras escribes."
        echo
        if ! sudo cryptsetup luksFormat --type luks2 "/dev/${particion}"; then
            echo "Error al cifrar /dev/${particion}. No se ha creado el sistema de archivos." >&2
            return 1
        fi

        echo
        echo "Escribe otra vez la contraseña para abrirla y crear el ext4 dentro."
        if ! sudo cryptsetup open "/dev/${particion}" "$nombre_mapper"; then
            echo "Error al abrir el volumen cifrado." >&2
            return 1
        fi

        if ! sudo mkfs.ext4 -L USB "/dev/mapper/${nombre_mapper}"; then
            sudo cryptsetup close "$nombre_mapper" 2>/dev/null || true
            echo "Error al crear el ext4 dentro del volumen cifrado." >&2
            return 1
        fi

        ajustar_propietario "/dev/mapper/${nombre_mapper}"
        sync
        sudo cryptsetup close "$nombre_mapper"
    elif [[ "$mkfs_cmd" == "mkfs.exfat" ]]; then
        sudo "$mkfs_cmd" -n USB "/dev/${particion}" || return 1
    else
        sudo "$mkfs_cmd" -L USB "/dev/${particion}" || return 1
        ajustar_propietario "/dev/${particion}"
    fi

    sync
    echo
    if [[ "$cifrar" -eq 1 ]]; then
        echo "Listo. /dev/${disco} formateada en ext4 cifrado con LUKS2."
        echo "Todo archivo que copies en ella quedará cifrado automáticamente."
        echo "Al conectarla, Linux te pedirá la contraseña de cifrado."
    else
        echo "Listo. /dev/${disco} formateada y etiquetada como USB:"
    fi
    echo
    if ! lsblk "/dev/${disco}" -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS 2>/dev/null; then
        lsblk "/dev/${disco}" -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINT
    fi
}

buscar_usb

if [[ ${#discos_usb[@]} -eq 0 && ${esperar} -eq 1 ]]; then
    echo "No hay ninguna memoria USB conectada."
    echo "Esperando a que conectes una... (Ctrl+C para salir)"

    while [[ ${#discos_usb[@]} -eq 0 ]]; do
        sleep 2
        buscar_usb
    done

    echo
    echo "¡Memoria USB detectada!"
    echo
fi

if [[ ${#discos_usb[@]} -eq 0 ]]; then
    echo "No se ha detectado ninguna memoria USB conectada."
    exit 0
fi

mostrar_usb

if [[ ${ofrecer_formato} -eq 1 ]]; then
    pedir_permiso_y_formatear
fi
