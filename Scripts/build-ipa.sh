#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=build-common.sh
source "$SCRIPT_DIR/build-common.sh"

usage() {
  cat <<'EOF'
用法: bash Scripts/build-ipa.sh [all|internal|release|appstore|verify] [选项]
  all             默认；依次打包 internal + release，不包含 App Store
  internal        内部测试配置，Development 导出 IPA
  release         Release 配置，Development 导出 IPA
  appstore        Release 配置，App Store Connect Distribution 导出 IPA（不上载）
  verify          只读检查现有 Archive / IPA
选项:
  --archive-only  只创建 Archive 并校验，不导出 IPA
  --export-only   仅从 --archive 指定的既有 Archive 导出（不重新编译）
  --archive PATH  指定既有 .xcarchive（verify/export-only 使用）
  --ipa PATH      指定现有 .ipa（verify 使用）
  --expect-appstore  verify IPA 时追加 Distribution 签名/描述文件校验
  --output-dir PATH 独立运行输出目录（必须尚不存在）
  --dry-run       只检查配置并打印计划；不调用 Xcode、不创建产物
  -h, --help      显示帮助
配置文件默认：Scripts/build-config.local.env；可通过 IOS_CONFIG_FILE 指定。
EOF
}

MODE="${1:-all}"
if [ "$#" -gt 0 ]; then shift; fi
case "$MODE" in -h|--help) usage; exit 0 ;; all|internal|release|appstore|verify) ;; *) usage >&2; exit 2 ;; esac

ARCHIVE_ONLY=no
EXPORT_ONLY=no
ARCHIVE_INPUT=''
IPA_INPUT=''
OUTPUT_OVERRIDE=''
DRY_RUN=no
EXPECT_APPSTORE=no
while [ "$#" -gt 0 ]; do
  case "$1" in
    --archive-only) ARCHIVE_ONLY=yes; shift ;;
    --export-only) EXPORT_ONLY=yes; shift ;;
    --archive|--ipa|--output-dir)
      [ "$#" -ge 2 ] || { ios_error "选项缺少参数: $1"; exit 2; }
      case "$1" in --archive) ARCHIVE_INPUT="$2" ;; --ipa) IPA_INPUT="$2" ;; --output-dir) OUTPUT_OVERRIDE="$2" ;; esac
      shift 2 ;;
    --dry-run) DRY_RUN=yes; shift ;;
    --expect-appstore) EXPECT_APPSTORE=yes; shift ;;
    -h|--help) usage; exit 0 ;;
    *) ios_error "未知参数: $1"; exit 2 ;;
  esac
done
if [ "$ARCHIVE_ONLY" = yes ] && [ "$EXPORT_ONLY" = yes ]; then ios_error '不能同时使用 --archive-only 与 --export-only'; exit 2; fi
if [ "$MODE" = verify ]; then
  [ -n "$ARCHIVE_INPUT" ] || [ -n "$IPA_INPUT" ] || { ios_error 'verify 需要 --archive 或 --ipa'; exit 2; }
  [ "$ARCHIVE_ONLY" = no ] && [ "$EXPORT_ONLY" = no ] || { ios_error 'verify 不支持构建/导出选项'; exit 2; }
else
  [ -z "$IPA_INPUT" ] || { ios_error '--ipa 仅供 verify 使用'; exit 2; }
  [ "$EXPECT_APPSTORE" = no ] || { ios_error '--expect-appstore 仅供 verify 使用'; exit 2; }
  if [ "$EXPORT_ONLY" = yes ]; then
    [ -n "$ARCHIVE_INPUT" ] || { ios_error '--export-only 必须指定 --archive'; exit 2; }
  elif [ -n "$ARCHIVE_INPUT" ]; then
    ios_error '普通构建不能传 --archive；要复用既有归档请加 --export-only'; exit 2
  fi
fi
if [ "$MODE" = all ]; then
  [ "$ARCHIVE_ONLY" = no ] && [ "$EXPORT_ONLY" = no ] && [ -z "$ARCHIVE_INPUT" ] && [ -z "$OUTPUT_OVERRIDE" ] || { ios_error 'all 不支持 archive/export/output 选项；请按模式分别运行'; exit 2; }
  ios_load_config
  ios_info '开始依次构建 internal + release（均为 Development IPA）'
  cmd=("$0" internal)
  [ "$DRY_RUN" = no ] || cmd+=(--dry-run)
  bash "${cmd[@]}"
  cmd=("$0" release)
  [ "$DRY_RUN" = no ] || cmd+=(--dry-run)
  bash "${cmd[@]}"
  ios_info '两个测试模式均已完成；App Store 模式不在 all 内'
  exit 0
fi

ios_load_config
ARCHIVE_SETTINGS=()
case "$MODE" in
  internal)
    [ -n "$IOS_INTERNAL_CONFIGURATION" ] || { ios_error '当前项目未配置 IOS_INTERNAL_CONFIGURATION'; exit 2; }
    ARCHIVE_SETTINGS+=('PW_INTERNAL_DEFINITIONS=PW_INTERNAL_DIAGNOSTICS=1')
    CONFIGURATION="$IOS_INTERNAL_CONFIGURATION"; EXPORT_KIND=development ;;
  release)
    CONFIGURATION="$IOS_RELEASE_CONFIGURATION"; EXPORT_KIND=development ;;
  appstore)
    CONFIGURATION="$IOS_APPSTORE_CONFIGURATION"; EXPORT_KIND=appstore ;;
  verify)
    CONFIGURATION=''; EXPORT_KIND=development ;;
esac

if [ "$DRY_RUN" = yes ]; then
  ios_info "计划: mode=$MODE scheme=$IOS_SCHEME configuration=$CONFIGURATION"
  if [ "$MODE" = internal ] && [ "$EXPORT_ONLY" = no ]; then ios_info 'Archive 编译开关: PW_INTERNAL_DIAGNOSTICS=1'; fi
  ios_info "工程: ${IOS_PROJECT_FILE}；工程生成: $IOS_GENERATE_PROJECT"
  ios_info "签名导出: $([ "$MODE" = appstore ] && printf '%s' "$IOS_APPSTORE_EXPORT_STYLE/$IOS_APPSTORE_METHOD" || printf '%s' "$IOS_DEV_EXPORT_STYLE/$IOS_DEV_METHOD")"
  ios_info "输出根目录: $IOS_OUTPUT_DIR/ipa"
  [ "$EXPORT_ONLY" = no ] || ios_info "复用归档: $ARCHIVE_INPUT"
  if [ "$MODE" = appstore ] && [ "$IOS_APPSTORE_EXPORT_STYLE" = manual ]; then
    [ -n "$IOS_TEAM_ID" ] && [ -n "$IOS_APPSTORE_PROFILES" ] || { ios_error 'App Store 手动签名需要 IOS_TEAM_ID 和 IOS_APPSTORE_PROFILES'; exit 2; }
  fi
  exit 0
fi

ios_preflight_xcode
if [ "$MODE" = verify ]; then
  if [ -n "$ARCHIVE_INPUT" ]; then
    [ -d "$ARCHIVE_INPUT" ] || { ios_error "归档不存在: $ARCHIVE_INPUT"; exit 1; }
    APP="$(ios_find_app_in_dir "$ARCHIVE_INPUT/Products/Applications")"
    ios_audit_app "$APP" no
    python3 "$SCRIPT_DIR/verify-pageswell-identity.py" "$APP" archive
  fi
  if [ -n "$IPA_INPUT" ]; then
    [ -f "$IPA_INPUT" ] || { ios_error "IPA 不存在: $IPA_INPUT"; exit 1; }
    VERIFY_TMP="$(mktemp -d "${TMPDIR:-/tmp}/ios-ipa-verify.XXXXXX")"
    trap 'rm -rf "$VERIFY_TMP"' EXIT
    /usr/bin/ditto -x -k "$IPA_INPUT" "$VERIFY_TMP"
    APP="$(ios_find_app_in_dir "$VERIFY_TMP/Payload")"
    ios_audit_app "$APP" "$EXPECT_APPSTORE"
    if [ "$EXPECT_APPSTORE" = yes ]; then
      python3 "$SCRIPT_DIR/verify-pageswell-identity.py" "$APP" appstore
    else
      python3 "$SCRIPT_DIR/verify-pageswell-identity.py" "$APP" development
    fi
  fi
  ios_info '只读验收通过'
  exit 0
fi

if [ "$EXPORT_ONLY" = no ]; then ios_prepare_project; fi
if [ "$MODE" = appstore ] && [ "$IOS_APPSTORE_EXPORT_STYLE" = manual ]; then
  [ -n "$IOS_TEAM_ID" ] && [ -n "$IOS_APPSTORE_PROFILES" ] || { ios_error 'App Store 手动签名需要 Team 和所有目标的 Distribution Profile'; exit 2; }
fi
if { [ "$MODE" = internal ] || [ "$MODE" = release ]; } && [ "$IOS_DEV_EXPORT_STYLE" = manual ]; then
  [ -n "$IOS_TEAM_ID" ] && [ -n "$IOS_DEV_PROFILES" ] || { ios_error 'Development 手动导出需要 Team 和所有目标的 Development Profile'; exit 2; }
fi

RUN_ID="$(date +%Y%m%d-%H%M%S)-$$"
RUN_DIR="${OUTPUT_OVERRIDE:-$IOS_OUTPUT_DIR/ipa/$MODE/$RUN_ID}"
case "$RUN_DIR" in /*) ;; *) RUN_DIR="$(ios_project_path "$RUN_DIR")" ;; esac
if [ -e "$RUN_DIR" ]; then ios_error "输出目录已经存在，拒绝覆盖: $RUN_DIR"; exit 2; fi
mkdir -p "$RUN_DIR"
ARCHIVE_PATH="$RUN_DIR/$IOS_APP_NAME.xcarchive"
if [ "$EXPORT_ONLY" = yes ]; then ARCHIVE_PATH="$ARCHIVE_INPUT"; fi
EXPORT_DIR="$RUN_DIR/export"
mkdir -p "$EXPORT_DIR"
DERIVED_DATA="$IOS_OUTPUT_DIR/DerivedData-ipa/$MODE"
SPM_DIR="$IOS_OUTPUT_DIR/SourcePackages"
EXPORT_OPTIONS="$RUN_DIR/ExportOptions.plist"
RESOLVE_LOG="$RUN_DIR/resolve-packages.log"
ARCHIVE_LOG="$RUN_DIR/archive.log"
EXPORT_LOG="$RUN_DIR/export.log"

if [ "$EXPORT_ONLY" = no ]; then
  ios_info "解析依赖：$IOS_SCHEME"
  if ! xcodebuild -resolvePackageDependencies "${IOS_XCODE_PROJECT_ARGS[@]}" -scheme "$IOS_SCHEME" \
       -clonedSourcePackagesDirPath "$SPM_DIR" -derivedDataPath "$DERIVED_DATA" > "$RESOLVE_LOG" 2>&1; then
    ios_print_failed_log "$RESOLVE_LOG"; exit 1
  fi
  if [ -n "$IOS_PRE_ARCHIVE_HOOK" ]; then
    hook="$(ios_project_path "$IOS_PRE_ARCHIVE_HOOK")"
    [ -f "$hook" ] || { ios_error "钩子不存在: $hook"; exit 1; }
    ios_info "执行项目专用归档前钩子: $hook"
    IOS_SOURCE_PACKAGES_DIR="$SPM_DIR" IOS_DERIVED_DATA_DIR="$DERIVED_DATA" bash "$hook"
  fi
  ios_info "开始 Archive: $CONFIGURATION"
  if ! xcodebuild archive "${IOS_XCODE_PROJECT_ARGS[@]}" -scheme "$IOS_SCHEME" \
       -configuration "$CONFIGURATION" -destination 'generic/platform=iOS' \
       -archivePath "$ARCHIVE_PATH" -clonedSourcePackagesDirPath "$SPM_DIR" \
       ${ARCHIVE_SETTINGS[@]+"${ARCHIVE_SETTINGS[@]}"} \
       -derivedDataPath "$DERIVED_DATA" ${IOS_XCODE_SIGNING_ARGS[@]+"${IOS_XCODE_SIGNING_ARGS[@]}"} > "$ARCHIVE_LOG" 2>&1; then
    ios_print_failed_log "$ARCHIVE_LOG"; exit 1
  fi
fi
[ -d "$ARCHIVE_PATH" ] || { ios_error "归档不存在: $ARCHIVE_PATH"; exit 1; }
APP="$(ios_find_app_in_dir "$ARCHIVE_PATH/Products/Applications")"
ios_info '校验 Archive 中所有 App / Extensions / Frameworks 独立签名'
ios_audit_app "$APP" no
python3 "$SCRIPT_DIR/verify-pageswell-identity.py" "$APP" archive
if [ "$ARCHIVE_ONLY" = yes ]; then
  ios_info "Archive 验证通过: $ARCHIVE_PATH"
  exit 0
fi

if [ "$EXPORT_KIND" = appstore ] && [ "$IOS_APPSTORE_EXPORT_STYLE" = manual ]; then
  ios_validate_profile_mapping "$APP" "$IOS_APPSTORE_PROFILES"
fi
if [ "$EXPORT_KIND" = development ] && [ "$IOS_DEV_EXPORT_STYLE" = manual ]; then
  ios_validate_profile_mapping "$APP" "$IOS_DEV_PROFILES"
fi
ios_generate_export_plist "$EXPORT_OPTIONS" "$EXPORT_KIND"
# ExportOptions contains non-secret profile names; never include certificate passwords.
ios_info "Export IPA: $EXPORT_KIND"
if ! xcodebuild -exportArchive -archivePath "$ARCHIVE_PATH" -exportPath "$EXPORT_DIR" \
      -exportOptionsPlist "$EXPORT_OPTIONS" ${IOS_XCODE_SIGNING_ARGS[@]+"${IOS_XCODE_SIGNING_ARGS[@]}"} > "$EXPORT_LOG" 2>&1; then
  ios_print_failed_log "$EXPORT_LOG"; exit 1
fi
IPA_PATH="$(find "$EXPORT_DIR" -maxdepth 1 -type f -name '*.ipa' -print -quit)"
[ -n "$IPA_PATH" ] || { ios_error "导出完成但未找到 IPA: $EXPORT_DIR"; exit 1; }
VERIFY_TMP="$(mktemp -d "${TMPDIR:-/tmp}/ios-ipa-verify.XXXXXX")"
trap 'rm -rf "$VERIFY_TMP"' EXIT
/usr/bin/ditto -x -k "$IPA_PATH" "$VERIFY_TMP"
APP="$(ios_find_app_in_dir "$VERIFY_TMP/Payload")"
if [ "$MODE" = appstore ]; then
  ios_audit_app "$APP" yes
  python3 "$SCRIPT_DIR/verify-pageswell-identity.py" "$APP" appstore
else
  ios_audit_app "$APP" no
  python3 "$SCRIPT_DIR/verify-pageswell-identity.py" "$APP" development
fi
IPA_FILENAME="$(ios_ipa_filename "$APP")"
FINAL_IPA="$RUN_DIR/$IPA_FILENAME"
cp "$IPA_PATH" "$FINAL_IPA"
shasum -a 256 "$FINAL_IPA" > "$FINAL_IPA.sha256"
ios_info "IPA 已验证: $FINAL_IPA"
ios_info "SHA-256: $FINAL_IPA.sha256"
if [ "$MODE" = appstore ]; then ios_info '仅导出 App Store 候选 IPA；未上传 App Store Connect'; fi
