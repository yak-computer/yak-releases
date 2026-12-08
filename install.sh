#!/bin/sh
set -eu

DEFAULT_BASE_URL='https://github.com/yak-computer/yak-releases/releases/download'
BASE_URL=${YAK_RELEASE_BASE_URL:-$DEFAULT_BASE_URL}
INSTALL_DIR=${YAK_INSTALL_DIR:-$HOME/.local/bin}
VERSION=""
UNINSTALL=0
usage() { cat <<'EOF'
Usage: install.sh [--version vX.Y.Z] [--install-dir DIR] [--base-url URL]
       install.sh --uninstall [--install-dir DIR]
EOF
}
fail() { echo "yak installer: $*" >&2; exit 1; }
while [ "$#" -gt 0 ]; do
    case "$1" in
        --version) [ "$#" -ge 2 ] || fail "--version requires vX.Y.Z"; VERSION=$2; shift 2 ;;
        --install-dir) [ "$#" -ge 2 ] || fail "--install-dir requires a path"; INSTALL_DIR=$2; shift 2 ;;
        --base-url) [ "$#" -ge 2 ] || fail "--base-url requires a URL"; BASE_URL=$2; shift 2 ;;
        --uninstall) UNINSTALL=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) fail "unknown argument: $1" ;;
    esac
done
if [ "$UNINSTALL" -eq 1 ]; then
    if [ -e "$INSTALL_DIR/yak" ]; then rm -f "$INSTALL_DIR/yak"; echo "Removed $INSTALL_DIR/yak";
    else echo "yak is not installed at $INSTALL_DIR/yak"; fi
    if [ -f "$INSTALL_DIR/.yak-standalone" ] && [ ! -L "$INSTALL_DIR/.yak-standalone" ]; then
        rm -f "$INSTALL_DIR/.yak-standalone"
    fi
    exit 0
fi
command -v curl >/dev/null 2>&1 || fail "curl is required"
[ -n "${HOME:-}" ] || fail "HOME must be set"
os=$(uname -s); arch=$(uname -m)
case "$os:$arch" in
    Darwin:arm64) platform=darwin; artifact_arch=arm64 ;;
    Linux:x86_64|Linux:amd64) platform=linux; artifact_arch=x86_64 ;;
    *) fail "unsupported platform $os/$arch; releases support macOS arm64 and Linux x86_64" ;;
esac
mkdir -p "$INSTALL_DIR"
work_dir=$(mktemp -d "$INSTALL_DIR/.yak-install.XXXXXX") || fail "cannot create staging directory"
trap 'rm -rf "$work_dir"' EXIT HUP INT TERM
if [ -z "$VERSION" ]; then
    STABLE_URL="$BASE_URL/stable.txt"
    case "$BASE_URL" in https://github.com/*/releases/download) STABLE_URL="https://raw.githubusercontent.com/yak-computer/yak-releases/cli-stable/stable.txt" ;; esac
    curl --fail --silent --show-error --location --retry 3 "$STABLE_URL" --output "$work_dir/stable.txt" || fail "could not resolve stable release"
    VERSION=$(tr -d '\r\n' < "$work_dir/stable.txt")
fi
case "$VERSION" in v[0-9]*.[0-9]*.[0-9]*) ;; *) fail "release version must be vX.Y.Z" ;; esac
version_number=${VERSION#v}
artifact="$BASE_URL/cli-$VERSION/yak-$version_number-$platform-$artifact_arch"
download="$work_dir/yak"; checksum="$work_dir/yak.sha256"
curl --fail --silent --show-error --location --retry 3 "$artifact" --output "$download" || fail "could not download $artifact"
curl --fail --silent --show-error --location --retry 3 "$artifact.sha256" --output "$checksum" || fail "could not download checksum"
expected=$(awk 'NF { print $1; exit }' "$checksum")
case "$expected" in ""|*[!0-9a-fA-F]*) fail "invalid SHA-256 sidecar" ;; esac
[ "$(printf '%s' "$expected" | wc -c | tr -d ' ')" -eq 64 ] || fail "invalid SHA-256 sidecar"
if command -v shasum >/dev/null 2>&1; then actual=$(shasum -a 256 "$download" | awk '{ print $1 }')
elif command -v sha256sum >/dev/null 2>&1; then actual=$(sha256sum "$download" | awk '{ print $1 }')
else fail "shasum or sha256sum is required"; fi
[ "$actual" = "$expected" ] || fail "checksum mismatch for $artifact"
chmod 755 "$download"; mv "$download" "$INSTALL_DIR/yak"
# A receipt distinguishes installer-owned paths from package manager installs.
# Keep historical install behavior when a pathname collision prevents enrollment.
receipt="$INSTALL_DIR/.yak-standalone"
if [ ! -L "$receipt" ] && { [ ! -e "$receipt" ] || [ -f "$receipt" ]; }; then
    if (umask 022; printf 'yak-standalone-v1 %s\n' "$expected" > "$work_dir/receipt"); then
        mv -f "$work_dir/receipt" "$receipt" 2>/dev/null || :
    fi
fi
echo "Installed yak $version_number at $INSTALL_DIR/yak"
case ":${PATH:-}:" in *":$INSTALL_DIR:"*) ;; *) echo "Add $INSTALL_DIR to PATH" >&2 ;; esac
