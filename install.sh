#!/usr/bin/env bash
set -euo pipefail

UPSTREAM_URL="${UPSTREAM_URL:-https://github.com/ayman700-UX/VyseTV.git}"
UPSTREAM_BRANCH="${UPSTREAM_BRANCH:-main}"
PATCH_REPO_RAW="${PATCH_REPO_RAW:-https://raw.githubusercontent.com/2wnontop/vysetv-previous-episodes-plugin/main}"
VYSE_DIR="${VYSE_DIR:-/tmp/VyseTV}"
FLUTTER_VERSION="${FLUTTER_VERSION:-3.47.1}"
FLUTTER_DIR="${FLUTTER_DIR:-/tmp/flutter-${FLUTTER_VERSION}}"

SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi
PATCH_FILE="${PATCH_FILE:-${SCRIPT_DIR:+${SCRIPT_DIR}/previous-episodes.patch}}"

BUILD_ONLY=0
NO_LAUNCH=0
RUN_TESTS=0
BUILD_IPA=0
IPA_OUT="${IPA_OUT:-}"
ORIG_DIR="$(pwd)"

usage() {
  cat <<EOF
Usage: $(basename "${BASH_SOURCE[0]:-install.sh}") [options]

Updates VyseTV on macOS with the Previous Episodes patch, or builds an unsigned iOS .ipa.
Your watch history, settings, addons, and account data are not touched.

Options:
  --ipa             Build an unsigned iOS .ipa for sideloading (AltStore, SideStore, etc.)
  --ipa-out <path>  Output path for the .ipa (default: ./VyseTV-prev-episodes-unsigned.ipa)
  --test            Run tests before building
  --build-only      Build without replacing the installed VyseTV.app (macOS only)
  --no-launch       Install without launching VyseTV afterwards (macOS only)
  -h, --help        Show this help message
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
    --test) RUN_TESTS=1 ;;
    --build-only) BUILD_ONLY=1 ;;
    --no-launch) NO_LAUNCH=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done

OS="$(uname -s)"

if [ "$OS" = "Linux" ]; then
  if [ "$BUILD_IPA" -eq 1 ]; then
    echo "Building an iOS .ipa requires macOS with Xcode." >&2
    exit 1
  fi

  case "$(uname -m)" in
    x86_64|amd64) LINUX_ARCH="x86_64" ;;
    aarch64|arm64) LINUX_ARCH="aarch64" ;;
    *) echo "Unsupported Linux architecture: $(uname -m)" >&2; exit 1 ;;
  esac

  ASSET_NAME="VyseTV-prev-episodes-linux-${LINUX_ARCH}.AppImage"
  ASSET_URL="https://github.com/2wnontop/vysetv-previous-episodes-plugin/releases/latest/download/${ASSET_NAME}"

  if [ -n "${APP_DEST:-}" ]; then
    TARGET_APPIMAGE="$APP_DEST"
  elif [ -f "${HOME}/Applications/VyseTV.AppImage" ]; then
    TARGET_APPIMAGE="${HOME}/Applications/VyseTV.AppImage"
  elif [ -f "${HOME}/.local/bin/VyseTV.AppImage" ]; then
    TARGET_APPIMAGE="${HOME}/.local/bin/VyseTV.AppImage"
  else
    TARGET_APPIMAGE="${HOME}/.local/bin/VyseTV.AppImage"
  fi

  echo "VyseTV Previous Episodes Installer (Linux ${LINUX_ARCH})"
  echo "  Target file: ${TARGET_APPIMAGE}"
  echo "  User data:   untouched"
  echo ""

  TMP_APPIMAGE="$(mktemp /tmp/vysetv-prev-episodes.XXXXXX.AppImage)"
  trap 'rm -f "$TMP_APPIMAGE"' EXIT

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
  trap - EXIT

  # Add or update desktop launcher entry
  DESKTOP_DIR="${HOME}/.local/share/applications"
  mkdir -p "$DESKTOP_DIR"
  cat > "${DESKTOP_DIR}/vysetv.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=VyseTV
Comment=VyseTV with Previous Episodes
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

if [ "$OS" != "Darwin" ]; then
  echo "This script supports macOS and Linux. On Windows, run install.ps1 in PowerShell." >&2
  exit 1
fi

if [ "$BUILD_IPA" -eq 1 ]; then
  if [ -z "$IPA_OUT" ]; then
    IPA_OUT="${ORIG_DIR}/VyseTV-prev-episodes-unsigned.ipa"
  elif [[ "$IPA_OUT" != /* ]]; then
    IPA_OUT="${ORIG_DIR}/${IPA_OUT}"
  fi
  echo "VyseTV Previous Episodes Builder (iOS unsigned .ipa)"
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

  echo "VyseTV Previous Episodes Installer (macOS)"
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

# Fetch patch when running via curl | bash outside a local clone
TEMP_PATCH=""
if [ -z "$PATCH_FILE" ] || [ ! -f "$PATCH_FILE" ]; then
  TEMP_PATCH="$(mktemp /tmp/vyse-prev-episodes.XXXXXX.patch)"
  echo "Downloading previous-episodes.patch..."
  curl -fsSL "${PATCH_REPO_RAW}/previous-episodes.patch" -o "$TEMP_PATCH"
  PATCH_FILE="$TEMP_PATCH"
fi
trap '[ -n "$TEMP_PATCH" ] && rm -f "$TEMP_PATCH"' EXIT

# Clone or update upstream VyseTV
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

# VyseTV expects a local server_config.dart (gitignored upstream)
if [ ! -f "${VYSE_DIR}/lib/data/server_config.dart" ] && [ -f "${VYSE_DIR}/lib/data/server_config.example.dart" ]; then
  cp "${VYSE_DIR}/lib/data/server_config.example.dart" "${VYSE_DIR}/lib/data/server_config.dart"
fi

echo "Applying previous-episodes.patch..."
if git -C "$VYSE_DIR" apply --check --whitespace=nowarn "$PATCH_FILE" 2>/dev/null; then
  git -C "$VYSE_DIR" apply --whitespace=nowarn "$PATCH_FILE"
elif git -C "$VYSE_DIR" apply --3way --whitespace=nowarn "$PATCH_FILE"; then
  echo "Applied with 3-way merge."
else
  echo "Patch could not apply against the latest upstream VyseTV." >&2
  exit 1
fi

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

  if [ "$RUN_TESTS" -eq 1 ] && [ -f "${VYSE_DIR}/test/previous_episodes_test.dart" ]; then
    "$FLUTTER" test test/previous_episodes_test.dart
  fi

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
  mkdir -p "${PAYLOAD_STAGE}/Payload"
  cp -R "$IOS_APP" "${PAYLOAD_STAGE}/Payload/"
  mkdir -p "$(dirname "$IPA_OUT")"
  rm -f "$IPA_OUT"
  (cd "$PAYLOAD_STAGE" && zip -qry "$IPA_OUT" Payload)
  rm -rf "$PAYLOAD_STAGE"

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

if [ "$RUN_TESTS" -eq 1 ] && [ -f "${VYSE_DIR}/test/previous_episodes_test.dart" ]; then
  "$FLUTTER" test test/previous_episodes_test.dart
fi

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
SUDO=""
if [ -d "$TARGET_PARENT" ] && [ ! -w "$TARGET_PARENT" ]; then
  SUDO="sudo"
elif [ -d "$TARGET_APP" ] && [ ! -w "$TARGET_APP" ]; then
  SUDO="sudo"
fi

# Atomic in-place update with rollback on error
BACKUP_APP=""
if [ -d "$TARGET_APP" ]; then
  BACKUP_APP="/tmp/VyseTV.app.backup.$$"
  echo "Closing VyseTV and backing up existing app..."
  pkill -x VyseTV 2>/dev/null || true
  sleep 1
  $SUDO mv "$TARGET_APP" "$BACKUP_APP"
fi

restore_backup() {
  if [ -n "$BACKUP_APP" ] && [ -d "$BACKUP_APP" ] && [ ! -d "$TARGET_APP" ]; then
    $SUDO mv "$BACKUP_APP" "$TARGET_APP"
    echo "Restored previous VyseTV.app after install error." >&2
  fi
}
trap 'restore_backup; [ -n "$TEMP_PATCH" ] && rm -f "$TEMP_PATCH"' EXIT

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
