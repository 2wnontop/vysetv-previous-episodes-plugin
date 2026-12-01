#!/usr/bin/env bash
set -euo pipefail

PLUGIN_NAME="previous-episodes"
PLUGIN_TITLE="Previous Episodes"
PATCH_NAME="previous-episodes.patch"
ASSET_PREFIX="VyseTV-prev-episodes"

UPSTREAM_URL="${UPSTREAM_URL:-https://github.com/ayman700-UX/VyseTV.git}"
UPSTREAM_BRANCH="${UPSTREAM_BRANCH:-main}"
PATCH_REPO_RAW="${PATCH_REPO_RAW:-https://raw.githubusercontent.com/2wnontop/vysetv-previous-episodes-plugin/main}"
RELEASE_BASE="${RELEASE_BASE:-https://github.com/2wnontop/vysetv-previous-episodes-plugin/releases/latest/download}"
VYSE_DIR="${VYSE_DIR:-/tmp/VyseTV}"
PLUGINS_DIR="${VYSE_PLUGINS_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/vysetv-plugins}"
FLUTTER_VERSION="${FLUTTER_VERSION:-3.47.1}"
FLUTTER_DIR="${FLUTTER_DIR:-/tmp/flutter-${FLUTTER_VERSION}}"

SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi
PATCH_FILE="${PATCH_FILE:-${SCRIPT_DIR:+${SCRIPT_DIR}/${PATCH_NAME}}}"

BUILD_ONLY=0
NO_LAUNCH=0
RUN_TESTS=0
BUILD_IPA=0
ONLY_THIS=0
REMOVE_THIS=0
BUILD_FROM_SOURCE=0
IPA_OUT="${IPA_OUT:-}"
ORIG_DIR="$(pwd)"

usage() {
  cat <<EOF
Usage: $(basename "${BASH_SOURCE[0]:-install.sh}") [options]

Updates VyseTV with the ${PLUGIN_TITLE} plugin while keeping any other installed
VyseTV plugins intact. Your watch history, settings, and addons are not touched.

Options:
  --ipa                Build an unsigned iOS .ipa for sideloading (macOS only)
  --ipa-out <path>     Output path for the .ipa (default: ./${ASSET_PREFIX}-unsigned.ipa)
  --only               Install only this plugin (do not include other saved plugins)
  --remove             Remove this plugin and rebuild with any remaining plugins
  --build-from-source  Build locally from source on Linux (combines multiple plugins)
  --test               Run plugin tests before building
  --build-only         Build without replacing the installed app
  --no-launch          Install without launching VyseTV afterwards
  -h, --help           Show this help message
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --ipa) BUILD_IPA=1 ;;
    --ipa-out)
      shift
      [ $# -gt 0 ] || { echo "--ipa-out requires a path" >&2; exit 1; }
      IPA_OUT="$1"
      BUILD_IPA=1
      ;;
    --only) ONLY_THIS=1 ;;
    --remove) REMOVE_THIS=1 ;;
    --build-from-source) BUILD_FROM_SOURCE=1 ;;
    --test) RUN_TESTS=1 ;;
    --build-only) BUILD_ONLY=1 ;;
    --no-launch) NO_LAUNCH=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done

if [ "$ONLY_THIS" -eq 1 ] && [ "$REMOVE_THIS" -eq 1 ]; then
  echo "Cannot combine --only and --remove." >&2
  exit 1
fi

OS="$(uname -s)"
if [ "$OS" != "Darwin" ] && [ "$OS" != "Linux" ]; then
  echo "This script supports macOS and Linux. On Windows, run install.ps1 in PowerShell." >&2
  exit 1
fi

if [ "$OS" = "Linux" ] && [ "$BUILD_IPA" -eq 1 ]; then
  echo "Building an iOS .ipa requires macOS with Xcode." >&2
  exit 1
fi

TEMP_FILES=()
LOCK_DIR=""
BACKUP_APP=""
TARGET_APP=""
SUDO=""

cleanup() {
  if [ -n "$BACKUP_APP" ] && [ -d "$BACKUP_APP" ] && [ -n "$TARGET_APP" ] && [ ! -d "$TARGET_APP" ]; then
    $SUDO mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
    echo "Restored previous VyseTV install after error." >&2
  fi
  for f in ${TEMP_FILES[@]+"${TEMP_FILES[@]}"}; do
    [ -n "$f" ] && rm -rf "$f" 2>/dev/null || true
  done
  if [ -n "$LOCK_DIR" ] && [ -d "$LOCK_DIR" ]; then
    rm -rf "$LOCK_DIR" 2>/dev/null || true
  fi
}
trap cleanup EXIT

acquire_lock() {
  local lock="/tmp/vysetv-installer.lock"
  if mkdir "$lock" 2>/dev/null; then
    echo "$$" > "${lock}/pid"
    LOCK_DIR="$lock"
    return 0
  fi
  local old_pid=""
  [ -f "${lock}/pid" ] && old_pid="$(cat "${lock}/pid" 2>/dev/null || true)"
  if [ -n "$old_pid" ] && ! kill -0 "$old_pid" 2>/dev/null; then
    rm -rf "$lock"
    if mkdir "$lock" 2>/dev/null; then
      echo "$$" > "${lock}/pid"
      LOCK_DIR="$lock"
      return 0
    fi
  fi
  echo "Another VyseTV plugin installer is already running${old_pid:+ (PID $old_pid)}. Wait for it to finish and try again." >&2
  exit 1
}

download_file() {
  local url="$1"
  local dst="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$url" -o "$dst"
  elif command -v wget >/dev/null 2>&1; then
    wget -q -O "$dst" "$url"
  else
    echo "Neither curl nor wget is installed. Install curl and re-run." >&2
    exit 1
  fi
}

fetch_this_patch() {
  if [ -n "$PATCH_FILE" ] && [ -f "$PATCH_FILE" ]; then
    return 0
  fi
  local tmp
  tmp="$(mktemp "/tmp/vyse-${PLUGIN_NAME}.XXXXXX.patch")"
  TEMP_FILES+=("$tmp")
  echo "Downloading ${PATCH_NAME}..."
  download_file "${PATCH_REPO_RAW}/${PATCH_NAME}" "$tmp"
  PATCH_FILE="$tmp"
}

save_this_plugin() {
  mkdir -p "$PLUGINS_DIR"
  local tmp
  tmp="$(mktemp "${PLUGINS_DIR}/.${PLUGIN_NAME}.XXXXXX")"
  cp "$PATCH_FILE" "$tmp"
  mv -f "$tmp" "${PLUGINS_DIR}/${PLUGIN_NAME}.patch"
  printf '%s\n' "${PATCH_REPO_RAW}/${PATCH_NAME}" > "${PLUGINS_DIR}/${PLUGIN_NAME}.url"
}

refresh_other_plugins() {
  [ -d "$PLUGINS_DIR" ] || return 0
  local url_file name url tmp
  for url_file in "${PLUGINS_DIR}"/*.url; do
    [ -f "$url_file" ] || continue
    name="$(basename "$url_file" .url)"
    [ "$name" = "$PLUGIN_NAME" ] && continue
    url="$(head -n 1 "$url_file" | tr -d '\r\n')"
    [ -n "$url" ] || continue
    tmp="$(mktemp "${PLUGINS_DIR}/.${name}.XXXXXX")"
    if download_file "$url" "$tmp" 2>/dev/null && [ -s "$tmp" ]; then
      mv -f "$tmp" "${PLUGINS_DIR}/${name}.patch"
    else
      rm -f "$tmp"
    fi
  done
}

collect_active_patches() {
  ACTIVE_PATCHES=()
  if [ "$ONLY_THIS" -eq 1 ]; then
    ACTIVE_PATCHES=("$PATCH_FILE")
    return 0
  fi
  [ -d "$PLUGINS_DIR" ] || return 0
  local p
  while IFS= read -r p; do
    [ -n "$p" ] && ACTIVE_PATCHES+=("$p")
  done < <(find "$PLUGINS_DIR" -maxdepth 1 -type f -name '*.patch' | LC_ALL=C sort)
}

prepare_source_and_apply_patches() {
  if [ -d "${VYSE_DIR}/.git" ]; then
    echo "Updating VyseTV source in ${VYSE_DIR}..."
    git -C "$VYSE_DIR" reset --hard HEAD >/dev/null
    git -C "$VYSE_DIR" clean -fd lib/ test/ >/dev/null
    git -C "$VYSE_DIR" fetch origin "$UPSTREAM_BRANCH"
    git -C "$VYSE_DIR" checkout "$UPSTREAM_BRANCH"
    git -C "$VYSE_DIR" reset --hard "origin/${UPSTREAM_BRANCH}"
  else
    echo "Cloning VyseTV source to ${VYSE_DIR}..."
    git clone --branch "$UPSTREAM_BRANCH" "$UPSTREAM_URL" "$VYSE_DIR"
  fi

  if [ ! -f "${VYSE_DIR}/lib/data/server_config.dart" ] && [ -f "${VYSE_DIR}/lib/data/server_config.example.dart" ]; then
    cp "${VYSE_DIR}/lib/data/server_config.example.dart" "${VYSE_DIR}/lib/data/server_config.dart"
  fi

  if [ "${#ACTIVE_PATCHES[@]}" -eq 0 ]; then
    echo "Building clean upstream VyseTV (no plugins active)..."
    return 0
  fi

  echo "Applying plugins (${#ACTIVE_PATCHES[@]}):"
  local p name
  for p in "${ACTIVE_PATCHES[@]}"; do
    name="$(basename "$p" .patch)"
    echo "  + ${name}"
    if git -C "$VYSE_DIR" apply --check --whitespace=nowarn "$p" 2>/dev/null; then
      git -C "$VYSE_DIR" apply --whitespace=nowarn "$p"
    elif git -C "$VYSE_DIR" apply --3way --whitespace=nowarn "$p" 2>/dev/null; then
      echo "    (merged with 3-way)"
    else
      echo "Plugin '${name}' could not apply cleanly against the current VyseTV source." >&2
      echo "Re-run with --only to build only ${PLUGIN_NAME}, or remove ${p} and retry." >&2
      exit 1
    fi
    git -C "$VYSE_DIR" add -A
  done
  git -C "$VYSE_DIR" reset -q
}

run_plugin_tests() {
  [ "$RUN_TESTS" -eq 1 ] || return 0
  local tests=()
  local t
  while IFS= read -r t; do
    [ -n "$t" ] && tests+=("$t")
  done < <(git -C "$VYSE_DIR" status --porcelain test/ | awk '{print $NF}' | grep '_test\.dart$' || true)
  if [ "${#tests[@]}" -gt 0 ]; then
    echo "Running plugin tests (${#tests[@]})..."
    "$FLUTTER" test "${tests[@]}"
  fi
}

# Handle plugin registration / removal before platform-specific build
if [ "$REMOVE_THIS" -eq 1 ]; then
  rm -f "${PLUGINS_DIR}/${PLUGIN_NAME}.patch" "${PLUGINS_DIR}/${PLUGIN_NAME}.url"
  refresh_other_plugins
  collect_active_patches
else
  fetch_this_patch
  if [ "$ONLY_THIS" -eq 0 ]; then
    save_this_plugin
    refresh_other_plugins
  fi
  collect_active_patches
fi

# ── Linux ────────────────────────────────────────────────────────────────────
if [ "$OS" = "Linux" ]; then
  case "$(uname -m)" in
    x86_64|amd64) LINUX_ARCH="x86_64"; FLUTTER_ARCH="x64"; LINUX_TRIPLET="x86_64-linux-gnu" ;;
    aarch64|arm64) LINUX_ARCH="aarch64"; FLUTTER_ARCH="arm64"; LINUX_TRIPLET="aarch64-linux-gnu" ;;
    *) echo "Unsupported Linux architecture: $(uname -m)" >&2; exit 1 ;;
  esac

  if [ -n "${APP_DEST:-}" ]; then
    TARGET_APPIMAGE="$APP_DEST"
  elif [ -f "${HOME}/Applications/VyseTV.AppImage" ]; then
    TARGET_APPIMAGE="${HOME}/Applications/VyseTV.AppImage"
  elif [ -f "${HOME}/.local/bin/VyseTV.AppImage" ]; then
    TARGET_APPIMAGE="${HOME}/.local/bin/VyseTV.AppImage"
  else
    TARGET_APPIMAGE="${HOME}/.local/bin/VyseTV.AppImage"
  fi

  # Fast path: single active plugin and not forced to build from source
  if [ "$REMOVE_THIS" -eq 0 ] && [ "$BUILD_FROM_SOURCE" -eq 0 ] && [ "${#ACTIVE_PATCHES[@]}" -le 1 ]; then
    ASSET_NAME="${ASSET_PREFIX}-linux-${LINUX_ARCH}.AppImage"
    ASSET_URL="${RELEASE_BASE}/${ASSET_NAME}"

    echo "VyseTV ${PLUGIN_TITLE} Installer (Linux ${LINUX_ARCH})"
    echo "  Target file: ${TARGET_APPIMAGE}"
    echo "  User data:   untouched"
    echo ""

    TMP_APPIMAGE="$(mktemp "/tmp/vysetv-${PLUGIN_NAME}.XXXXXX.AppImage")"
    TEMP_FILES+=("$TMP_APPIMAGE")

    echo "Downloading ${ASSET_NAME}..."
    if command -v curl >/dev/null 2>&1; then
      curl -fL --progress-bar "$ASSET_URL" -o "$TMP_APPIMAGE"
    elif command -v wget >/dev/null 2>&1; then
      wget -q --show-progress -O "$TMP_APPIMAGE" "$ASSET_URL"
    else
      echo "Neither curl nor wget is installed. Install curl and re-run." >&2
      exit 1
    fi

    chmod +x "$TMP_APPIMAGE"
    pkill -x vyse_tv 2>/dev/null || true
    sleep 1

    mkdir -p "$(dirname "$TARGET_APPIMAGE")"
    mv -f "$TMP_APPIMAGE" "$TARGET_APPIMAGE"

    DESKTOP_DIR="${HOME}/.local/share/applications"
    mkdir -p "$DESKTOP_DIR"
    cat > "${DESKTOP_DIR}/vysetv.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=VyseTV
Comment=VyseTV with ${PLUGIN_TITLE}
Exec="${TARGET_APPIMAGE}" %U
Terminal=false
Categories=AudioVideo;Video;Player;
EOF
    command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$DESKTOP_DIR" 2>/dev/null || true

    if [ "$NO_LAUNCH" -eq 0 ] && [ "$BUILD_ONLY" -eq 0 ]; then
      nohup "$TARGET_APPIMAGE" >/dev/null 2>&1 &
    fi

    echo "Done. VyseTV installed at ${TARGET_APPIMAGE}."
    exit 0
  fi

  # Multiple plugins active (or --remove / --build-from-source): combine locally instead of overwriting another plugin
  if [ "$REMOVE_THIS" -eq 1 ] && [ "${#ACTIVE_PATCHES[@]}" -eq 0 ]; then
    echo "Removed ${PLUGIN_NAME} from ${PLUGINS_DIR}. No plugins remain."
    echo "Install official VyseTV from https://github.com/ayman700-UX/VyseTV/releases/latest or re-run with --build-from-source."
    exit 0
  fi

  MISSING_TOOLS=()
  for tool in git clang cmake ninja pkg-config python3; do
    command -v "$tool" >/dev/null 2>&1 || MISSING_TOOLS+=("$tool")
  done
  if [ "${#MISSING_TOOLS[@]}" -gt 0 ]; then
    echo "Multiple VyseTV plugins are active in ${PLUGINS_DIR}:" >&2
    for p in "${ACTIVE_PATCHES[@]}"; do
      echo "  - $(basename "$p" .patch)" >&2
    done
    echo "" >&2
    echo "Prebuilt Linux AppImages only include one plugin, so this script will not overwrite your other plugin." >&2
    echo "To combine all active plugins on Linux, install missing build tools (${MISSING_TOOLS[*]}) and GTK/mpv dev libraries, then re-run." >&2
    echo "Or re-run with --only to install just ${PLUGIN_TITLE}'s prebuilt AppImage." >&2
    exit 1
  fi

  acquire_lock
  echo "VyseTV Plugin Builder (Linux ${LINUX_ARCH}, combining ${#ACTIVE_PATCHES[@]} plugins)"
  echo "  User data: untouched"
  echo ""

  if [ -n "${FLUTTER_BIN:-}" ]; then
    FLUTTER="$FLUTTER_BIN"
  else
    if [ ! -x "${FLUTTER_DIR}/bin/flutter" ]; then
      echo "Downloading Flutter ${FLUTTER_VERSION} to ${FLUTTER_DIR}..."
      git clone --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git "$FLUTTER_DIR"
    fi
    export PATH="${FLUTTER_DIR}/bin:${PATH}"
    FLUTTER="${FLUTTER_DIR}/bin/flutter"
  fi

  prepare_source_and_apply_patches
  cd "$VYSE_DIR"
  python3 scripts/fetch_linux_libmpv.py --dest libmpv-prefix
  "$FLUTTER" pub get
  run_plugin_tests

  PKG_CONFIG_PATH="$PWD/libmpv-prefix/lib/pkgconfig:$PWD/libmpv-prefix/lib/${LINUX_TRIPLET}/pkgconfig:${PKG_CONFIG_PATH:-}" \
    "$FLUTTER" build linux --release

  BUNDLE="build/linux/${FLUTTER_ARCH}/release/bundle"
  LIBMPV_DIR="$(dirname "$(find libmpv-prefix -name 'libmpv.so' | head -1)")"
  cp -a "$LIBMPV_DIR"/libmpv.so* "${BUNDLE}/lib/"
  cp -a libmpv-prefix/lib/libshaderc_shared.so* "${BUNDLE}/lib/" 2>/dev/null || true
  [ -f linux/packaging/bundle-libs.sh ] && bash linux/packaging/bundle-libs.sh "$BUNDLE"
  [ -f linux/packaging/vysetv.sh ] && cp linux/packaging/vysetv.sh "${BUNDLE}/vysetv.sh" && chmod +x "${BUNDLE}/vysetv.sh"
  [ -f "${BUNDLE}/lib/torrserver" ] && chmod 755 "${BUNDLE}/lib/torrserver"

  if [ "$BUILD_ONLY" -eq 1 ]; then
    echo "Built: ${VYSE_DIR}/${BUNDLE}"
    exit 0
  fi

  INSTALL_DIR="${HOME}/.local/share/vysetv"
  pkill -x vyse_tv 2>/dev/null || true
  sleep 1
  rm -rf "$INSTALL_DIR"
  mkdir -p "$INSTALL_DIR" "$(dirname "$TARGET_APPIMAGE")"
  cp -a "${BUNDLE}/." "$INSTALL_DIR/"
  cat > "$TARGET_APPIMAGE" <<EOF
#!/usr/bin/env bash
exec "${INSTALL_DIR}/vysetv.sh" "\$@"
EOF
  chmod +x "$TARGET_APPIMAGE"

  DESKTOP_DIR="${HOME}/.local/share/applications"
  mkdir -p "$DESKTOP_DIR"
  cat > "${DESKTOP_DIR}/vysetv.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=VyseTV
Comment=VyseTV (custom plugins)
Exec="${TARGET_APPIMAGE}" %U
Terminal=false
Categories=AudioVideo;Video;Player;
EOF
  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$DESKTOP_DIR" 2>/dev/null || true

  if [ "$NO_LAUNCH" -eq 0 ]; then
    nohup "$TARGET_APPIMAGE" >/dev/null 2>&1 &
  fi

  echo "Done. Combined VyseTV installed at ${TARGET_APPIMAGE}."
  exit 0
fi

# ── macOS & iOS (.ipa) ───────────────────────────────────────────────────────
acquire_lock

if [ "$BUILD_IPA" -eq 1 ]; then
  if [ -z "$IPA_OUT" ]; then
    if [ "${#ACTIVE_PATCHES[@]}" -gt 1 ]; then
      IPA_OUT="${ORIG_DIR}/VyseTV-plugins-unsigned.ipa"
    else
      IPA_OUT="${ORIG_DIR}/${ASSET_PREFIX}-unsigned.ipa"
    fi
  elif [[ "$IPA_OUT" != /* ]]; then
    IPA_OUT="${ORIG_DIR}/${IPA_OUT}"
  fi
  echo "VyseTV ${PLUGIN_TITLE} Builder (iOS unsigned .ipa)"
  echo "  Output IPA: ${IPA_OUT}"
  echo ""
else
  if [ -n "${APP_DEST:-}" ]; then
    TARGET_APP="$APP_DEST"
  elif [ -d "/Applications/VyseTV.app" ]; then
    TARGET_APP="/Applications/VyseTV.app"
  elif [ -d "${HOME}/Applications/VyseTV.app" ]; then
    TARGET_APP="${HOME}/Applications/VyseTV.app"
  else
    TARGET_APP="/Applications/VyseTV.app"
  fi

  echo "VyseTV ${PLUGIN_TITLE} Installer (macOS)"
  echo "  Target app: ${TARGET_APP}"
  echo "  User data:  untouched"
  echo ""
fi

# 1. Git
if ! command -v git >/dev/null 2>&1; then
  echo "Git is missing. Opening Apple Command Line Tools installer..."
  xcode-select --install 2>/dev/null || true
  echo "Finish the installer popup, then re-run this script." >&2
  exit 1
fi

# 2. Xcode
XCODE_PATH="$(xcode-select -p 2>/dev/null || true)"
if [ -z "$XCODE_PATH" ] || [[ "$XCODE_PATH" != *Xcode*.app* ]]; then
  if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    echo "Switching xcode-select to /Applications/Xcode.app/Contents/Developer (may ask for password)..."
    sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
    sudo xcodebuild -runFirstLaunch 2>/dev/null || true
  else
    echo "Full Xcode is required to build VyseTV on macOS." >&2
    echo "Install Xcode from the Mac App Store (https://apps.apple.com/app/xcode/id497799835), open it once, then re-run this script." >&2
    exit 1
  fi
fi

# 3. CocoaPods
if ! command -v pod >/dev/null 2>&1; then
  echo "CocoaPods not found, installing it now..."
  if command -v brew >/dev/null 2>&1; then
    brew install cocoapods
  elif [ -x "/opt/homebrew/bin/brew" ]; then
    export PATH="/opt/homebrew/bin:${PATH}"
    brew install cocoapods
  elif [ -x "/usr/local/bin/brew" ]; then
    export PATH="/usr/local/bin:${PATH}"
    brew install cocoapods
  else
    echo "Installing Homebrew so CocoaPods can be installed..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    [ -x "/opt/homebrew/bin/brew" ] && export PATH="/opt/homebrew/bin:${PATH}"
    [ -x "/usr/local/bin/brew" ] && export PATH="/usr/local/bin:${PATH}"
    brew install cocoapods
  fi
fi

# 4. Flutter 3.47.1 (VyseTV pins this version; stored in /tmp)
if [ -n "${FLUTTER_BIN:-}" ]; then
  FLUTTER="$FLUTTER_BIN"
else
  if [ ! -x "${FLUTTER_DIR}/bin/flutter" ]; then
    echo "Downloading Flutter ${FLUTTER_VERSION} to ${FLUTTER_DIR}..."
    git clone --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git "$FLUTTER_DIR"
  fi
  export PATH="${FLUTTER_DIR}/bin:${PATH}"
  FLUTTER="${FLUTTER_DIR}/bin/flutter"
fi

prepare_source_and_apply_patches

cd "$VYSE_DIR"

"$FLUTTER" config --enable-swift-package-manager >/dev/null

if [ "$BUILD_IPA" -eq 1 ]; then
  IOS_USENET_ZIP="packages/vyse_usenet/binaries/vyse-usenet-ios-arm64.xcframework.zip"
  IOS_USENET_DST="packages/vyse_usenet/ios/VyseUsenet-ios.xcframework"
  if [ -f "$IOS_USENET_ZIP" ]; then
    rm -rf "$IOS_USENET_DST"
    unzip -o -q "$IOS_USENET_ZIP" -d "packages/vyse_usenet/ios/"
  fi

  "$FLUTTER" pub get
  run_plugin_tests

  echo "Resolving iOS packages (MPVKit)..."
  "$FLUTTER" build ios --config-only --release --no-codesign
  xcodebuild -resolvePackageDependencies -workspace ios/Runner.xcworkspace -scheme Runner

  echo "Building VyseTV (iOS Release, unsigned)..."
  "$FLUTTER" build ios --release --no-codesign

  IOS_APP="${VYSE_DIR}/build/ios/iphoneos/Runner.app"
  if [ ! -d "$IOS_APP" ]; then
    echo "Build finished but ${IOS_APP} was not found." >&2
    exit 1
  fi

  if [ -f "packages/vyse_usenet/tool/one_go_runtime.sh" ]; then
    bash packages/vyse_usenet/tool/one_go_runtime.sh "$IOS_APP"
  fi

  echo "Packaging unsigned .ipa..."
  PAYLOAD_STAGE="$(mktemp -d /tmp/vyse-ipa.XXXXXX)"
  TEMP_FILES+=("$PAYLOAD_STAGE")
  mkdir -p "${PAYLOAD_STAGE}/Payload"
  cp -R "$IOS_APP" "${PAYLOAD_STAGE}/Payload/"
  mkdir -p "$(dirname "$IPA_OUT")"
  rm -f "$IPA_OUT"
  (cd "$PAYLOAD_STAGE" && zip -qry "$IPA_OUT" Payload)

  echo "Done. Built unsigned iOS IPA at ${IPA_OUT}"
  echo "Sideload it with AltStore, SideStore, Sideloadly, or TrollStore."
  exit 0
fi

# Unpack bundled torrent and Usenet binaries if present (matches upstream macOS CI)
TORR_BIN="packages/torrserver_flutter/binaries"
TORR_DST="packages/torrserver_flutter/macos/bin"
if [ ! -f "${TORR_DST}/torrserver" ] && [ -f "${TORR_BIN}/torrserver-darwin-arm64.tar.gz" ] && [ -f "${TORR_BIN}/torrserver-darwin-amd64.tar.gz" ]; then
  mkdir -p "${TORR_DST}/parts"
  tar -xzf "${TORR_BIN}/torrserver-darwin-arm64.tar.gz" -C "${TORR_DST}/parts"
  tar -xzf "${TORR_BIN}/torrserver-darwin-amd64.tar.gz" -C "${TORR_DST}/parts"
  lipo -create "${TORR_DST}/parts/torrserver-darwin-arm64" "${TORR_DST}/parts/torrserver-darwin-amd64" -output "${TORR_DST}/torrserver"
  rm -rf "${TORR_DST}/parts"
  chmod 755 "${TORR_DST}/torrserver"
  codesign --force --sign - "${TORR_DST}/torrserver"
fi

USENET_ZIP="packages/vyse_usenet/binaries/vyse-usenet-darwin-universal.zip"
USENET_DST="packages/vyse_usenet/macos/bin"
if [ ! -f "${USENET_DST}/vyse-usenet" ] && [ -f "$USENET_ZIP" ]; then
  mkdir -p "$USENET_DST"
  unzip -o -q "$USENET_ZIP" -d "$USENET_DST"
  chmod 755 "${USENET_DST}/vyse-usenet"
  codesign --force --sign - "${USENET_DST}/vyse-usenet"
fi

"$FLUTTER" pub get
run_plugin_tests

echo "Resolving macOS packages (MPVKit)..."
"$FLUTTER" build macos --config-only --release
xcodebuild -resolvePackageDependencies -workspace macos/Runner.xcworkspace -scheme Runner

echo "Building VyseTV (Release)..."
"$FLUTTER" build macos --release

BUILT_APP="${VYSE_DIR}/build/macos/Build/Products/Release/VyseTV.app"
if [ ! -d "$BUILT_APP" ]; then
  echo "Build finished but ${BUILT_APP} was not found." >&2
  exit 1
fi

if [ "$BUILD_ONLY" -eq 1 ]; then
  echo "Built: ${BUILT_APP}"
  exit 0
fi

TARGET_PARENT="$(dirname "$TARGET_APP")"
if [ -d "$TARGET_PARENT" ] && [ ! -w "$TARGET_PARENT" ]; then
  SUDO="sudo"
elif [ -d "$TARGET_APP" ] && [ ! -w "$TARGET_APP" ]; then
  SUDO="sudo"
fi

if [ -d "$TARGET_APP" ]; then
  BACKUP_APP="/tmp/VyseTV.app.backup.$$"
  echo "Closing VyseTV and backing up existing app..."
  pkill -x VyseTV 2>/dev/null || true
  sleep 1
  $SUDO mv "$TARGET_APP" "$BACKUP_APP"
fi

echo "Installing to ${TARGET_APP}..."
$SUDO mkdir -p "$TARGET_PARENT"
$SUDO cp -R "$BUILT_APP" "$TARGET_APP"

if [ -n "$BACKUP_APP" ] && [ -d "$BACKUP_APP" ]; then
  $SUDO rm -rf "$BACKUP_APP"
  BACKUP_APP=""
fi

if [ "$NO_LAUNCH" -eq 0 ]; then
  open "$TARGET_APP"
fi

echo "Done. VyseTV updated at ${TARGET_APP}."
