#!/bin/bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=build-common.sh
source "$SCRIPT_DIR/build-common.sh"

usage() {
  cat <<'EOF'
用法: bash Scripts/build-ios.sh [build|run|test] [--simulator UDID] [--dry-run]
  run（默认） 构建并安装到模拟器，启动 App
  build        只编译模拟器，不安装
  test         运行当前项目已有 XCTest（未配置 test action 将失败）
  --simulator  指定模拟器 UUID；也可通过 IOS_SIMULATOR_UDID 配置
  --dry-run    只校验配置及打印计划，不执行 Xcode
  -h,--help    显示帮助
EOF
}
MODE="${1:-run}"
if [ "$#" -gt 0 ]; then shift; fi
case "$MODE" in run|build|test) ;; -h|--help) usage; exit 0 ;; *) usage >&2; exit 2 ;; esac
SIMULATOR="${IOS_SIMULATOR_UDID:-}"
DRY_RUN=no
while [ "$#" -gt 0 ]; do
  case "$1" in
    --simulator) [ "$#" -ge 2 ] || { ios_error '--simulator 缺少 UUID'; exit 2; }; SIMULATOR="$2"; shift 2 ;;
    --dry-run) DRY_RUN=yes; shift ;;
    -h|--help) usage; exit 0 ;;
    *) ios_error "未知参数: $1"; exit 2 ;;
  esac
done

ios_load_config
if [ "$DRY_RUN" = yes ]; then
  ios_info "计划: ${MODE}，scheme=${IOS_SCHEME}，config=$IOS_DEBUG_CONFIGURATION"
  ios_info "工程: ${IOS_PROJECT_FILE}；模拟器: ${SIMULATOR:-自动选择}"
  exit 0
fi

ios_preflight_xcode
ios_prepare_project
ios_require_command xcrun

if [ -z "$SIMULATOR" ]; then
  SIMULATOR="$(xcrun simctl list devices available | grep -E 'iPhone|iPad' | \
    grep -oE '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}' | head -1)" || true
fi
[ -n "$SIMULATOR" ] || { ios_error '无可用模拟器，请安装或使用 --simulator UUID'; exit 1; }

BUILD_DIR="$IOS_OUTPUT_DIR/ios"
DERIVED="$IOS_OUTPUT_DIR/DerivedData-ios"
SPM_DIR="$IOS_OUTPUT_DIR/SourcePackages"
mkdir -p "$BUILD_DIR"
RESOLVE_LOG="$BUILD_DIR/resolve-packages.log"
BUILD_LOG="$BUILD_DIR/$MODE.log"
SCHEME="$IOS_SCHEME"
if [ "$MODE" = test ]; then SCHEME="$IOS_TEST_SCHEME"; fi

if ! xcodebuild -resolvePackageDependencies "${IOS_XCODE_PROJECT_ARGS[@]}" -scheme "$SCHEME" \
     -clonedSourcePackagesDirPath "$SPM_DIR" -derivedDataPath "$DERIVED" > "$RESOLVE_LOG" 2>&1; then
  ios_print_failed_log "$RESOLVE_LOG"; exit 1
fi

ios_info "开始 $MODE: $SCHEME ($SIMULATOR)"
XCODE_ACTION="$MODE"
if [ "$MODE" = run ]; then XCODE_ACTION=build; fi
if ! xcodebuild "${IOS_XCODE_PROJECT_ARGS[@]}" -scheme "$SCHEME" -configuration "$IOS_DEBUG_CONFIGURATION" \
     -destination "platform=iOS Simulator,id=$SIMULATOR" \
     -clonedSourcePackagesDirPath "$SPM_DIR" -derivedDataPath "$DERIVED" \
     CODE_SIGNING_ALLOWED=NO "$XCODE_ACTION" > "$BUILD_LOG" 2>&1; then
  ios_print_failed_log "$BUILD_LOG"; exit 1
fi
if [ "$MODE" != run ]; then
  ios_info "$MODE 成功: $BUILD_LOG"
  exit 0
fi

APP="$(ios_find_app_in_dir "$DERIVED/Build/Products/$IOS_DEBUG_CONFIGURATION-iphonesimulator")"
BUNDLE_ID="$(ios_plist_get "$APP/Info.plist" CFBundleIdentifier)" || { ios_error "无法读取 Bundle ID: $APP"; exit 1; }
if ! xcrun simctl bootstatus "$SIMULATOR" -b >/dev/null 2>&1; then
  xcrun simctl boot "$SIMULATOR" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$SIMULATOR" -b
fi
if [ "$IOS_OPEN_SIMULATOR" = yes ]; then open -a Simulator >/dev/null 2>&1 || true; fi
xcrun simctl install "$SIMULATOR" "$APP"
xcrun simctl launch "$SIMULATOR" "$BUNDLE_ID"
ios_info "模拟器 App 已启动: $BUNDLE_ID ($SIMULATOR)"
