#!/usr/bin/env bash
set -euo pipefail

# Packages a Flutter Linux release bundle into a self-contained portable tar.gz
# using sharun + lib4bin so it runs on older enterprise distros (e.g. ALT 8 SP /
# ALT 9 with glibc 2.27) without FUSE, root, or system package installation.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUNDLE_DIR="${1:-$ROOT_DIR/build/linux/x64/release/bundle}"
OUT_DIR="${2:-$ROOT_DIR/dist}"
ARCHIVE_NAME="${3:-LuckyInternet-linux-amd64-portable.tar.gz}"

if [ ! -x "$BUNDLE_DIR/LuckyInternet" ]; then
  echo "ERROR: Flutter bundle binary not found at $BUNDLE_DIR/LuckyInternet" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

STAGE="$WORK_DIR/LuckyInternet-portable"
RUNTIME="$STAGE/runtime"
mkdir -p "$RUNTIME" "$OUT_DIR"

echo "==> Fetching sharun-x86_64-aio..."
SHARUN_AIO="$WORK_DIR/sharun-aio"
curl -fsSL "https://github.com/VHSgunzo/sharun/releases/latest/download/sharun-x86_64-aio" -o "$SHARUN_AIO"
chmod +x "$SHARUN_AIO"

# Collect Flutter bundle libraries + runtime dlopen'd libraries (sqlite3, GL/EGL, appindicator, secret).
EXTRA_LIBS=()
for so in "$BUNDLE_DIR"/lib/*.so; do
  [ -f "$so" ] && EXTRA_LIBS+=("$so")
done

find_sys_lib() {
  local name="$1"
  local found
  found="$(ldconfig -p 2>/dev/null | awk -v n="$name" '$1 == n && /x86-64/ {print $NF; exit}')"
  if [ -n "$found" ] && [ -f "$found" ]; then
    echo "$found"
  fi
}

for libname in \
  libsqlite3.so.0 \
  libayatana-appindicator3.so.1 \
  libsecret-1.so.0 \
  libEGL.so.1 \
  libGL.so.1 \
  libGLX.so.0 \
  libGLESv2.so.2 \
  libGLX_mesa.so.0 \
  libEGL_mesa.so.0 \
  libepoxy.so.0 \
  libxkbcommon.so.0 \
  libgdk_pixbuf-2.0.so.0 \
  libgtk-3.so.0 \
  libgobject-2.0.so.0 \
  libgio-2.0.so.0
do
  p="$(find_sys_lib "$libname" || true)"
  if [ -n "$p" ]; then
    EXTRA_LIBS+=("$p")
  fi
done

echo "==> Bundling LuckyInternet + FlClashXHelperService + runtime libs via sharun lib4bin..."
# Note: intentionally omit -s (--strip) so Flutter AOT libapp.so symbols stay untouched.
export LD_LIBRARY_PATH="$BUNDLE_DIR/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
"$SHARUN_AIO" lib4bin -p -v -k -w --dst-dir "$RUNTIME" \
  "$BUNDLE_DIR/LuckyInternet" \
  "$BUNDLE_DIR/FlClashXHelperService" \
  "${EXTRA_LIBS[@]}"

echo "==> Copying Flutter data, static FlClashCore, and manifest..."
cp -a "$BUNDLE_DIR/data" "$RUNTIME/bin/data"
# Keep FlClashCore completely unmodified (CGO_ENABLED=0 static Go binary; Helper verifies its SHA256).
cp -a "$BUNDLE_DIR/FlClashCore" "$RUNTIME/bin/FlClashCore"
chmod 755 "$RUNTIME/bin/FlClashCore"
if [ -f "$BUNDLE_DIR/manifest.json" ]; then
  cp -a "$BUNDLE_DIR/manifest.json" "$RUNTIME/bin/manifest.json"
fi

# Ensure $ORIGIN/lib relative lookups from bin/ resolve to shared/lib as well.
ln -sfn ../shared/lib "$RUNTIME/bin/lib"

# Copy icon for convenience if user creates a desktop shortcut.
if [ -f "$ROOT_DIR/assets/images/icon.png" ]; then
  cp -a "$ROOT_DIR/assets/images/icon.png" "$STAGE/icon.png"
fi

cat > "$STAGE/lucky-internet" <<'EOF'
#!/bin/sh
set -e
DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

# True portable mode: store all profiles, login session, settings, and cache inside ./portable_data/
export XDG_DATA_HOME="$DIR/portable_data/share"
export XDG_CONFIG_HOME="$DIR/portable_data/config"
export XDG_CACHE_HOME="$DIR/portable_data/cache"
mkdir -p "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME"

# Optional software OpenGL fallback for older GPU drivers (e.g. ALT 8 SP / VMs):
# run `LUCKY_SW_GL=1 ./lucky-internet` or `./lucky-internet-swgl`
if [ "${LUCKY_SW_GL:-0}" = "1" ]; then
  export LIBGL_ALWAYS_SOFTWARE=1
  export GALLIUM_DRIVER="${GALLIUM_DRIVER:-llvmpipe}"
fi

exec "$DIR/runtime/bin/LuckyInternet" "$@"
EOF
chmod 755 "$STAGE/lucky-internet"

cat > "$STAGE/lucky-internet-swgl" <<'EOF'
#!/bin/sh
set -e
DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
LUCKY_SW_GL=1 exec "$DIR/lucky-internet" "$@"
EOF
chmod 755 "$STAGE/lucky-internet-swgl"

cat > "$STAGE/README.txt" <<'EOF'
Lucky Internet VPN — Linux Portable (x86_64)
=============================================
Self-contained portable bundle (includes glibc + GTK3 + tray + Mihomo core).
Works on ALT 8 SP / ALT 9 (glibc 2.27) and modern Linux without root or FUSE.

Quick start:
  ./lucky-internet

If the window appears blank/black on an older GPU or VM, run with software OpenGL:
  ./lucky-internet-swgl

Portable data:
  All profiles, settings, and login sessions are stored inside ./portable_data/
  next to the launcher. Deleting this folder removes all app data cleanly.
EOF

echo "==> Packing $OUT_DIR/$ARCHIVE_NAME ..."
tar -C "$WORK_DIR" -czf "$OUT_DIR/$ARCHIVE_NAME" "LuckyInternet-portable"
ls -lh "$OUT_DIR/$ARCHIVE_NAME"
