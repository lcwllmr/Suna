#!/bin/sh
set -eu

REPO="lcwllmr/Suna"
BIN_NAME="suna"

REQUESTED_VERSION="${SUNA_VERSION:-}"
INSTALL_DIR="${SUNA_INSTALL_DIR:-}"
DOWNLOAD_BASE_URL="${SUNA_DOWNLOAD_BASE_URL:-https://github.com/${REPO}/releases}"
DOWNLOAD_BASE_URL="${DOWNLOAD_BASE_URL%/}"

TMP_DIR=""
TMP_INSTALL_PATH=""

usage() {
    cat <<EOF
Usage: install.sh [OPTIONS]

Install the ${BIN_NAME} CLI binary from GitHub Releases (${REPO}).

Options:
  -v, --version <ver>       Install a specific release version (e.g. v0.1.0 or 0.1.0)
  -d, --install-dir <dir>   Installation directory (default: \$HOME/.local/bin)
  -h, --help                Show this help message

Environment variables:
  SUNA_VERSION              Same as --version
  SUNA_INSTALL_DIR          Same as --install-dir
  SUNA_SKIP_CHECKSUM=1      Skip SHA-256 verification if no checksum tool is installed
EOF
}

say() {
    printf '%s\n' "$*"
}

warn() {
    printf 'Warning: %s\n' "$*" >&2
}

err() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

cleanup() {
    if [ -n "${TMP_INSTALL_PATH:-}" ] && [ -e "$TMP_INSTALL_PATH" ]; then
        rm -f "$TMP_INSTALL_PATH"
    fi
    if [ -n "${TMP_DIR:-}" ] && [ -d "$TMP_DIR" ]; then
        rm -rf "$TMP_DIR"
    fi
}

trap cleanup EXIT INT TERM HUP

while [ "$#" -gt 0 ]; do
    case "$1" in
        -v|--version)
            [ "$#" -ge 2 ] || err "Option $1 requires an argument."
            REQUESTED_VERSION="$2"
            shift 2
            ;;
        --version=*)
            REQUESTED_VERSION="${1#--version=}"
            shift
            ;;
        -d|--install-dir)
            [ "$#" -ge 2 ] || err "Option $1 requires an argument."
            INSTALL_DIR="$2"
            shift 2
            ;;
        --install-dir=*)
            INSTALL_DIR="${1#--install-dir=}"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            err "Unknown option: $1 (use --help for usage)"
            ;;
    esac
done

if [ -z "$INSTALL_DIR" ]; then
    [ -n "${HOME:-}" ] || err "HOME is not set; specify an install directory with --install-dir or SUNA_INSTALL_DIR."
    INSTALL_DIR="${HOME%/}/.local/bin"
fi

detect_os() {
    raw_os="$(uname -s)"
    case "$raw_os" in
        Linux)
            if command -v ldd >/dev/null 2>&1; then
                if ldd --version 2>&1 | grep -qi musl; then
                    warn "Detected musl libc; prebuilt Linux binaries target glibc (unknown-linux-gnu) and may not run."
                fi
            fi
            OS="linux"
            ;;
        Darwin)
            OS="darwin"
            ;;
        MINGW*|MSYS*|CYGWIN*)
            OS="windows"
            ;;
        *)
            err "Unsupported operating system: ${raw_os}. Supported: Linux, macOS (Darwin), Windows (MINGW/MSYS/CYGWIN)."
            ;;
    esac
}

detect_arch() {
    raw_arch="$(uname -m)"
    case "$raw_arch" in
        x86_64|amd64|x64)
            ARCH="x86_64"
            ;;
        aarch64|arm64)
            ARCH="aarch64"
            ;;
        *)
            err "Unsupported CPU architecture: ${raw_arch}. Supported: x86_64, aarch64/arm64."
            ;;
    esac

    if [ "$OS" = "darwin" ] && [ "$ARCH" = "x86_64" ]; then
        if command -v sysctl >/dev/null 2>&1; then
            if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || printf '0')" = "1" ]; then
                ARCH="aarch64"
            fi
        fi
    fi

    if [ "$OS" = "windows" ]; then
        case "$raw_os" in
            *-ARM64*|*-arm64*)
                ARCH="aarch64"
                ;;
        esac
        case "${PROCESSOR_ARCHITEW6432:-${PROCESSOR_ARCHITECTURE:-}}" in
            ARM64|arm64)
                ARCH="aarch64"
                ;;
        esac
        if [ "$ARCH" = "x86_64" ] && command -v reg.exe >/dev/null 2>&1; then
            if MSYS_NO_PATHCONV=1 reg.exe query 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Environment' /v PROCESSOR_ARCHITECTURE 2>/dev/null | grep -qi 'ARM64'; then
                ARCH="aarch64"
            fi
        fi
    fi
}

resolve_target() {
    case "${OS}:${ARCH}" in
        linux:x86_64)
            TARGET="x86_64-unknown-linux-gnu"
            EXT=""
            ;;
        linux:aarch64)
            TARGET="aarch64-unknown-linux-gnu"
            EXT=""
            ;;
        darwin:x86_64)
            TARGET="x86_64-apple-darwin"
            EXT=""
            ;;
        darwin:aarch64)
            TARGET="aarch64-apple-darwin"
            EXT=""
            ;;
        windows:x86_64)
            TARGET="x86_64-pc-windows-msvc"
            EXT=".exe"
            ;;
        windows:aarch64)
            TARGET="aarch64-pc-windows-msvc"
            EXT=".exe"
            ;;
        *)
            err "Unsupported platform combination: ${OS} (${ARCH})."
            ;;
    esac
}

download_file() {
    dl_url="$1"
    dl_dest="$2"

    if command -v curl >/dev/null 2>&1; then
        case "$dl_url" in
            https://*)
                curl --proto '=https' --tlsv1.2 -fsSL -o "$dl_dest" "$dl_url" || return 1
                ;;
            *)
                curl -fsSL -o "$dl_dest" "$dl_url" || return 1
                ;;
        esac
    elif command -v wget >/dev/null 2>&1; then
        wget -qO "$dl_dest" "$dl_url" || return 1
    else
        err "Neither 'curl' nor 'wget' was found. Install one of them and re-run."
    fi
}

compute_sha256() {
    file_path="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$file_path" | awk '{print tolower($1)}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$file_path" | awk '{print tolower($1)}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$file_path" | awk '{print $NF}' | tr 'A-F' 'a-f'
    else
        return 1
    fi
}

path_contains() {
    target_dir="${1%/}"
    [ -n "$target_dir" ] || target_dir="/"
    old_ifs="$IFS"
    IFS=":"
    found=1
    for entry in ${PATH:-}; do
        norm_entry="${entry%/}"
        [ -n "$norm_entry" ] || norm_entry="/"
        if [ "$norm_entry" = "$target_dir" ]; then
            found=0
            break
        fi
    done
    IFS="$old_ifs"
    return "$found"
}

print_path_instructions() {
    dest_bin="$1"
    if path_contains "$INSTALL_DIR"; then
        say "Installed ${BIN_NAME} (${TAG}) to ${dest_bin}"
        say "${INSTALL_DIR} is already in your PATH. Run '${BIN_NAME} --help' to get started."
        return 0
    fi

    default_dir=""
    if [ -n "${HOME:-}" ]; then
        default_dir="${HOME%/}/.local/bin"
    fi

    if [ -n "$default_dir" ] && [ "${INSTALL_DIR%/}" = "$default_dir" ]; then
        path_expr='$HOME/.local/bin'
    else
        path_expr="$INSTALL_DIR"
    fi

    shell_name="$(basename "${SHELL:-sh}")"

    say "Installed ${BIN_NAME} (${TAG}) to ${dest_bin}"
    say ""
    say "Your PATH does not currently include ${INSTALL_DIR}."
    say "Run the following command to add it permanently and reload your shell:"
    say ""
    case "$shell_name" in
        zsh)
            say "  echo 'export PATH=\"${path_expr}:\$PATH\"' >> ~/.zshrc && source ~/.zshrc"
            say ""
            say "Or for the current session only:"
            say "  export PATH=\"${path_expr}:\$PATH\""
            ;;
        bash)
            if [ "$OS" = "darwin" ]; then
                rc_file="~/.bash_profile"
            else
                rc_file="~/.bashrc"
            fi
            say "  echo 'export PATH=\"${path_expr}:\$PATH\"' >> ${rc_file} && source ${rc_file}"
            say ""
            say "Or for the current session only:"
            say "  export PATH=\"${path_expr}:\$PATH\""
            ;;
        fish)
            say "  fish_add_path \"${path_expr}\""
            say ""
            say "Or for the current session only:"
            say "  set -gx PATH \"${path_expr}\" \$PATH"
            ;;
        *)
            say "  echo 'export PATH=\"${path_expr}:\$PATH\"' >> ~/.profile && . ~/.profile"
            say ""
            say "Or for the current session only:"
            say "  export PATH=\"${path_expr}:\$PATH\""
            ;;
    esac
}

detect_os
detect_arch
resolve_target

TMP_DIR="$(mktemp -d 2>/dev/null || mktemp -d -t suna-install)"
CHECKSUMS_FILE="${TMP_DIR}/SHA256SUMS.txt"

if [ -z "$REQUESTED_VERSION" ]; then
    CHECKSUMS_URL="${DOWNLOAD_BASE_URL}/latest/download/SHA256SUMS.txt"
    say "Fetching latest ${BIN_NAME} release metadata for ${TARGET}..."
    download_file "$CHECKSUMS_URL" "$CHECKSUMS_FILE" || err "Failed to download ${CHECKSUMS_URL}."

    match_line="$(awk -v prefix="${BIN_NAME}-" -v suffix="-${TARGET}${EXT}" '
        {
            sub(/\r$/, "")
            if (NF >= 2 && $1 ~ /^[0-9a-fA-F]{64}$/) {
                name = $2
                sub(/^\*/, "", name)
                if (length(name) > length(prefix) + length(suffix) &&
                    substr(name, 1, length(prefix)) == prefix &&
                    substr(name, length(name) - length(suffix) + 1) == suffix) {
                    print tolower($1) " " name
                    exit 0
                }
            }
        }
    ' "$CHECKSUMS_FILE")"

    [ -n "$match_line" ] || err "No release binary found for target '${TARGET}' in ${CHECKSUMS_URL}."

    EXPECTED_SHA="${match_line%% *}"
    ASSET_NAME="${match_line#* }"
    TAG="${ASSET_NAME#"${BIN_NAME}-"}"
    TAG="${TAG%"-${TARGET}${EXT}"}"
else
    TAG="v${REQUESTED_VERSION#v}"
    ASSET_NAME="${BIN_NAME}-${TAG}-${TARGET}${EXT}"
    CHECKSUMS_URL="${DOWNLOAD_BASE_URL}/download/${TAG}/SHA256SUMS.txt"
    say "Fetching ${BIN_NAME} ${TAG} metadata for ${TARGET}..."
    download_file "$CHECKSUMS_URL" "$CHECKSUMS_FILE" || err "Failed to download ${CHECKSUMS_URL}."

    EXPECTED_SHA="$(awk -v target_name="$ASSET_NAME" '
        {
            sub(/\r$/, "")
            if (NF >= 2 && $1 ~ /^[0-9a-fA-F]{64}$/) {
                name = $2
                sub(/^\*/, "", name)
                if (name == target_name) {
                    print tolower($1)
                    exit 0
                }
            }
        }
    ' "$CHECKSUMS_FILE")"

    [ -n "$EXPECTED_SHA" ] || err "Asset '${ASSET_NAME}' was not found in ${CHECKSUMS_URL}."
fi

BINARY_URL="${DOWNLOAD_BASE_URL}/download/${TAG}/${ASSET_NAME}"
DOWNLOADED_BIN="${TMP_DIR}/${ASSET_NAME}"

say "Downloading ${ASSET_NAME}..."
download_file "$BINARY_URL" "$DOWNLOADED_BIN" || err "Failed to download ${BINARY_URL}."

if ACTUAL_SHA="$(compute_sha256 "$DOWNLOADED_BIN")"; then
    if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
        err "SHA-256 checksum mismatch for ${ASSET_NAME}: expected ${EXPECTED_SHA}, got ${ACTUAL_SHA}."
    fi
    say "Verified SHA-256 checksum (${ACTUAL_SHA})."
elif [ "${SUNA_SKIP_CHECKSUM:-0}" = "1" ]; then
    warn "No SHA-256 tool found (sha256sum, shasum, openssl); skipping checksum verification because SUNA_SKIP_CHECKSUM=1."
else
    err "No SHA-256 tool found (tried sha256sum, shasum, openssl). Set SUNA_SKIP_CHECKSUM=1 to bypass."
fi

mkdir -p "$INSTALL_DIR"
DEST_PATH="${INSTALL_DIR%/}/${BIN_NAME}${EXT}"
TMP_INSTALL_PATH="${INSTALL_DIR%/}/.${BIN_NAME}${EXT}.tmp.$$"

cp "$DOWNLOADED_BIN" "$TMP_INSTALL_PATH"
chmod 755 "$TMP_INSTALL_PATH"
mv -f "$TMP_INSTALL_PATH" "$DEST_PATH"
TMP_INSTALL_PATH=""

print_path_instructions "$DEST_PATH"
