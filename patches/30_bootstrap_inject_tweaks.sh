#!/usr/bin/env bash
# fr33d0m — patches/30_bootstrap_inject_tweaks.sh
#
# Fase 4: inyectar tweaks custom (SISEOS, Fake Permission, OpenSSH) al
# bootstrap tarball de Dopamine ANTES de que el instalador lo empaquete en
# el .ipa final.
#
# Hallazgo técnico de esta fase: Dopamine NO verifica hash ni firma del
# bootstrap al extraerlo (ver upstream/Application/Dopamine/Jailbreak/
# DOBootstrapper.m:227-244). Sólo `decompressZstd` + `extractTar`. Entonces
# modificar el tarball es seguro siempre que mantengamos tar.zst válido.
#
# Este script es un step del workflow — se ejecuta DESPUÉS de
# `download_bootstraps.sh` (que baja los .tar.zst oficiales de
# apt.procurs.us) y ANTES del build principal.
#
# Está DESHABILITADO en Fase 1 (`if: false` en .github/workflows/build.yml).
# Para activarlo, cuando ya tengamos SISEOS.deb accesible, poner el step
# en `if: true`.

set -euo pipefail

# ────────────────────────────────────────────────────────────────────────────
# CONFIG — fuentes de los .deb a inyectar (Fase 4 MVP = SISEOS + OpenSSH).
# ────────────────────────────────────────────────────────────────────────────
# SISEOS: preferimos un .deb LOCAL producido por el step [C-pre] del propio
# workflow (clonó y compiló SISE-TWEAK inline). Si no existe el local, cae
# en el fallback de releases — que puede no existir si SISE-TWEAK CI no ha
# producido uno nunca. Preferir local hace fr33d0m autocontenido.
SISEOS_DEB_PATH="${SISEOS_DEB_PATH:-}"
SISEOS_DEB_URL="${SISEOS_DEB_URL:-https://github.com/rcolinzarate-cmd/SISE-TWEAK/releases/latest/download/com.rcoli.siseos_0.3.0_iphoneos-arm64.deb}"

# OpenSSH rootless de Procursus (pool iphoneos-arm64-rootless/2000/). Son 4
# .deb que se instalan juntos: meta + server + client + sftp-server. El
# bootstrap base ya trae openssl y utilities, así que estos 4 debieran bastar.
# sshd se inicia al jailbreak porque su LaunchDaemon plist queda en
# /var/jb/Library/LaunchDaemons/ y launchd lo carga al boot.
OPENSSH_META_URL="${OPENSSH_META_URL:-https://apt.procurs.us/pool/main/iphoneos-arm64-rootless/2000/openssh/openssh_9.7p1-1_iphoneos-arm64.deb}"
OPENSSH_SERVER_URL="${OPENSSH_SERVER_URL:-https://apt.procurs.us/pool/main/iphoneos-arm64-rootless/2000/openssh/openssh-server_9.7p1-1_iphoneos-arm64.deb}"
OPENSSH_CLIENT_URL="${OPENSSH_CLIENT_URL:-https://apt.procurs.us/pool/main/iphoneos-arm64-rootless/2000/openssh/openssh-client_9.7p1-1_iphoneos-arm64.deb}"
OPENSSH_SFTP_URL="${OPENSSH_SFTP_URL:-https://apt.procurs.us/pool/main/iphoneos-arm64-rootless/2000/openssh/openssh-sftp-server_9.7p1-1_iphoneos-arm64.deb}"

BOOTSTRAPS_DIR="$(cd "$(dirname "$0")/.." && pwd)/upstream/Application/Dopamine/Resources"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

echo "[fr33d0m-inject] Bootstraps dir: $BOOTSTRAPS_DIR"
echo "[fr33d0m-inject] Work dir: $WORK_DIR"

# ────────────────────────────────────────────────────────────────────────────
# Helper: extrae un .deb rootless y devuelve el path al rootfs extraído.
# Un .deb es un `ar` archive con control.tar.* y data.tar.*. El rootfs vive
# en data.tar.*, con estructura que empieza en `./var/jb/...` para rootless.
# ────────────────────────────────────────────────────────────────────────────
extract_deb_rootfs() {
    local deb="$1"
    local out_dir="$2"
    mkdir -p "$out_dir"
    (cd "$out_dir" && ar x "$deb")
    # El data.tar puede venir como .xz, .gz, .zst, .bz2 según packager
    local data_tar
    data_tar=$(ls "$out_dir"/data.tar.* 2>/dev/null | head -1)
    if [ -z "$data_tar" ]; then
        echo "[fr33d0m-inject] ERROR: no se halló data.tar.* en $deb" >&2
        return 1
    fi
    local extract_to="$out_dir/rootfs"
    mkdir -p "$extract_to"
    tar -xf "$data_tar" -C "$extract_to"
    echo "$extract_to"
}

# ────────────────────────────────────────────────────────────────────────────
# Helper: descomprime un bootstrap .tar.zst a un tar en $WORK_DIR y devuelve
# el path. El tar luego se puede extraer o appendear archivos.
# ────────────────────────────────────────────────────────────────────────────
decompress_bootstrap() {
    local zst="$1"
    local base
    base=$(basename "$zst" .tar.zst)
    local tar_out="$WORK_DIR/${base}.tar"
    zstd -d -f "$zst" -o "$tar_out" 2>&1 | tail -3
    echo "$tar_out"
}

# ────────────────────────────────────────────────────────────────────────────
# Helper: re-comprime un .tar a .tar.zst sobrescribiendo el original.
# Usa nivel 19 (Dopamine upstream usa alto para que el .ipa final sea más
# chico; nivel 19 se acerca a su configuración).
# ────────────────────────────────────────────────────────────────────────────
recompress_bootstrap() {
    local tar_in="$1"
    local zst_out="$2"
    zstd -19 -f -q "$tar_in" -o "$zst_out"
}

# ────────────────────────────────────────────────────────────────────────────
# Helper: toma un rootfs extraído de un .deb y hace APPEND al tar del
# bootstrap. El tar queda con los archivos del tweak agregados a su
# estructura (/var/jb/usr/lib/TweakInject/*.dylib, etc.).
# ────────────────────────────────────────────────────────────────────────────
append_rootfs_to_tar() {
    local rootfs_dir="$1"
    local tar_file="$2"
    # El rootfs del .deb tiene cosas como ./var/jb/... → el tar del bootstrap
    # ya tiene / como root y /var/jb como subdir. Hacemos tar -uf para append.
    (cd "$rootfs_dir" && tar -rf "$tar_file" .)
}

# ────────────────────────────────────────────────────────────────────────────
# Main
# ────────────────────────────────────────────────────────────────────────────

# Bajar los .deb — todos obligatorios en Fase 4 MVP (SISEOS + OpenSSH).
# set -e falla la build si alguno no se puede bajar, para no shippear un .ipa
# a medias que sorprenda al user en el iPad.
DEBS_DIR="$WORK_DIR/debs"
mkdir -p "$DEBS_DIR"

if [ -n "$SISEOS_DEB_PATH" ] && [ -f "$SISEOS_DEB_PATH" ]; then
    echo "[fr33d0m-inject] Usando SISEOS.deb LOCAL: $SISEOS_DEB_PATH"
    cp "$SISEOS_DEB_PATH" "$DEBS_DIR/siseos.deb"
else
    echo "[fr33d0m-inject] Descargando SISEOS.deb de: $SISEOS_DEB_URL"
    curl -fsSL "$SISEOS_DEB_URL" -o "$DEBS_DIR/siseos.deb"
fi

echo "[fr33d0m-inject] Descargando OpenSSH (meta + server + client + sftp-server)..."
curl -fsSL "$OPENSSH_META_URL"   -o "$DEBS_DIR/openssh.deb"
curl -fsSL "$OPENSSH_SERVER_URL" -o "$DEBS_DIR/openssh-server.deb"
curl -fsSL "$OPENSSH_CLIENT_URL" -o "$DEBS_DIR/openssh-client.deb"
curl -fsSL "$OPENSSH_SFTP_URL"   -o "$DEBS_DIR/openssh-sftp.deb"

# Extraer rootfs de cada .deb
ROOTFS_DIR="$WORK_DIR/combined_rootfs"
mkdir -p "$ROOTFS_DIR"
for deb in "$DEBS_DIR"/*.deb; do
    name=$(basename "$deb" .deb)
    echo "[fr33d0m-inject] Extrayendo $name..."
    deb_rootfs=$(extract_deb_rootfs "$deb" "$WORK_DIR/extract_$name")
    # Merge al rootfs combinado (preservar estructura ./var/jb/...)
    cp -r "$deb_rootfs"/. "$ROOTFS_DIR/"
done

# Inyectar en cada bootstrap_*.tar.zst del directorio de Resources
shopt -s nullglob
bootstraps=("$BOOTSTRAPS_DIR"/bootstrap_*.tar.zst)
if [ ${#bootstraps[@]} -eq 0 ]; then
    echo "[fr33d0m-inject] ERROR: no se hallaron bootstrap_*.tar.zst en $BOOTSTRAPS_DIR" >&2
    echo "[fr33d0m-inject] Asegúrate de correr download_bootstraps.sh antes." >&2
    exit 1
fi

for bootstrap_zst in "${bootstraps[@]}"; do
    name=$(basename "$bootstrap_zst")
    echo "[fr33d0m-inject] Procesando $name..."
    tar_path=$(decompress_bootstrap "$bootstrap_zst")
    append_rootfs_to_tar "$ROOTFS_DIR" "$tar_path"
    recompress_bootstrap "$tar_path" "$bootstrap_zst"
    echo "[fr33d0m-inject]   ✓ $name re-empaquetado con tweaks inyectados"
done

echo "[fr33d0m-inject] DONE. Tweaks inyectados en $(echo "${bootstraps[@]}" | wc -w) bootstrap(s)."
