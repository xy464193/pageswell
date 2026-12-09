#!/bin/bash
# Shared iOS build helpers. Compatible with the system Bash 3.2 on macOS.

ios_error() { printf 'ERROR: %s\n' "$*" >&2; return 1; }
ios_info() { printf '[ios-build] %s\n' "$*"; }

ios_require_command() {
  command -v "$1" >/dev/null 2>&1 || ios_error "缺少命令: $1"
}

ios_project_path() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *) printf '%s/%s\n' "$IOS_PROJECT_ROOT" "$1" ;;
  esac
}

ios_load_config() {
  IOS_PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)" || return 1
  local selected="${IOS_CONFIG_FILE:-$IOS_PROJECT_ROOT/Scripts/build-config.local.env}"
  selected="$(ios_project_path "$selected")"
  if [ ! -f "$selected" ]; then
    ios_error "未找到项目配置: $selected；请将 Scripts/build-config.example.env 复制为 Scripts/build-config.local.env 并填写。"
    return 1
  fi
  # This is a trusted shell config, not an untrusted .env parser. Never source downloaded configs.
  # shellcheck source=/dev/null
  source "$selected" || return 1
  : "${IOS_PROJECT_FILE:?必须设置 IOS_PROJECT_FILE}"
  : "${IOS_SCHEME:?必须设置 IOS_SCHEME}"
  : "${IOS_APP_NAME:?必须设置 IOS_APP_NAME}"
  IOS_PROJECT_FILE="$(ios_project_path "$IOS_PROJECT_FILE")"
  IOS_GENERATE_PROJECT="${IOS_GENERATE_PROJECT:-no}"
  IOS_OUTPUT_DIR="$(ios_project_path "${IOS_OUTPUT_DIR:-build}")"
  IOS_DEBUG_CONFIGURATION="${IOS_DEBUG_CONFIGURATION:-Debug}"
  IOS_INTERNAL_CONFIGURATION="${IOS_INTERNAL_CONFIGURATION:-}"
  IOS_RELEASE_CONFIGURATION="${IOS_RELEASE_CONFIGURATION:-Release}"
  IOS_APPSTORE_CONFIGURATION="${IOS_APPSTORE_CONFIGURATION:-$IOS_RELEASE_CONFIGURATION}"
  IOS_EXPECTED_BUILD="${IOS_EXPECTED_BUILD:-}"
  IOS_REQUIRE_EMBEDDED_VERSION_MATCH="${IOS_REQUIRE_EMBEDDED_VERSION_MATCH:-yes}"
  IOS_APPSTORE_EXPECT_CLOUDKIT_PRODUCTION="${IOS_APPSTORE_EXPECT_CLOUDKIT_PRODUCTION:-auto}"
  IOS_APPSTORE_METHOD="${IOS_APPSTORE_METHOD:-app-store-connect}"
  IOS_DEV_METHOD="${IOS_DEV_METHOD:-development}"
  IOS_DEV_SIGNING_CERTIFICATE="${IOS_DEV_SIGNING_CERTIFICATE:-}"
  IOS_APPSTORE_SIGNING_CERTIFICATE="${IOS_APPSTORE_SIGNING_CERTIFICATE:-}"
  IOS_DEV_EXPORT_STYLE="${IOS_DEV_EXPORT_STYLE:-manual}"
  IOS_APPSTORE_EXPORT_STYLE="${IOS_APPSTORE_EXPORT_STYLE:-manual}"
  IOS_TEAM_ID="${IOS_TEAM_ID:-}"
  IOS_DEV_PROFILES="${IOS_DEV_PROFILES:-}"
  IOS_APPSTORE_PROFILES="${IOS_APPSTORE_PROFILES:-}"
  IOS_SIGNING_KEYCHAIN="${IOS_SIGNING_KEYCHAIN:-}"
  IOS_PROJECT_SIGNING_KEYCHAIN_SETTING="${IOS_PROJECT_SIGNING_KEYCHAIN_SETTING:-}"
  IOS_PRE_ARCHIVE_HOOK="${IOS_PRE_ARCHIVE_HOOK:-}"
  IOS_OPEN_SIMULATOR="${IOS_OPEN_SIMULATOR:-yes}"
  IOS_TEST_SCHEME="${IOS_TEST_SCHEME:-$IOS_SCHEME}"
  if [ -n "$IOS_EXPECTED_BUILD" ] && ! [[ "$IOS_EXPECTED_BUILD" =~ ^[0-9]+$ ]]; then
    ios_error "IOS_EXPECTED_BUILD 必须为数字: $IOS_EXPECTED_BUILD"; return 1
  fi
  if [ -n "$IOS_PROJECT_SIGNING_KEYCHAIN_SETTING" ] && ! [[ "$IOS_PROJECT_SIGNING_KEYCHAIN_SETTING" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
    ios_error "IOS_PROJECT_SIGNING_KEYCHAIN_SETTING 格式无效"; return 1
  fi
  if [ -n "$IOS_SIGNING_KEYCHAIN" ] && [ ! -f "$IOS_SIGNING_KEYCHAIN" ]; then
    ios_error "指定的 Keychain 不存在: $IOS_SIGNING_KEYCHAIN"; return 1
  fi
  case "$IOS_PROJECT_FILE" in
    *.xcodeproj) IOS_XCODE_PROJECT_ARGS=(-project "$IOS_PROJECT_FILE") ;;
    *.xcworkspace) IOS_XCODE_PROJECT_ARGS=(-workspace "$IOS_PROJECT_FILE") ;;
    *) ios_error "IOS_PROJECT_FILE 必须指向 .xcodeproj 或 .xcworkspace"; return 1 ;;
  esac
  IOS_XCODE_SIGNING_ARGS=()
  if [ -n "$IOS_SIGNING_KEYCHAIN" ]; then
    IOS_XCODE_SIGNING_ARGS+=("OTHER_CODE_SIGN_FLAGS=--keychain $IOS_SIGNING_KEYCHAIN")
    if [ -n "$IOS_PROJECT_SIGNING_KEYCHAIN_SETTING" ]; then
      IOS_XCODE_SIGNING_ARGS+=("${IOS_PROJECT_SIGNING_KEYCHAIN_SETTING}=$IOS_SIGNING_KEYCHAIN")
    fi
  fi
}

ios_prepare_project() {
  case "$IOS_GENERATE_PROJECT" in
    yes|if-missing|no) ;;
    *) ios_error "IOS_GENERATE_PROJECT 应为 yes、no 或 if-missing"; return 1 ;;
  esac
  local generate=no
  if [ "$IOS_GENERATE_PROJECT" = yes ]; then generate=yes; fi
  if [ "$IOS_GENERATE_PROJECT" = if-missing ] && [ ! -d "$IOS_PROJECT_FILE" ]; then generate=yes; fi
  if [ "$generate" = yes ]; then
    ios_require_command xcodegen || return 1
    [ -f "$IOS_PROJECT_ROOT/project.yml" ] || { ios_error '启用了 XcodeGen，但找不到 project.yml'; return 1; }
    ios_info '通过 XcodeGen 生成工程（会更新生成的工程文件）'
    (cd "$IOS_PROJECT_ROOT" && xcodegen generate --spec project.yml) || return 1
  fi
  [ -d "$IOS_PROJECT_FILE" ] || ios_error "工程不存在: $IOS_PROJECT_FILE"
}

ios_preflight_xcode() {
  [ "$(uname -s)" = Darwin ] || { ios_error '真实构建必须在 macOS 上执行'; return 1; }
  ios_require_command xcodebuild || return 1
  ios_require_command xcrun || return 1
  ios_require_command /usr/libexec/PlistBuddy || return 1
  ios_require_command codesign || return 1
  xcode-select -p >/dev/null 2>&1 || ios_error '未找到 Xcode Command Line Tools'
}

ios_print_failed_log() {
  local logfile="$1"
  ios_error "命令失败，完整日志: $logfile" || true
  if [ -f "$logfile" ]; then
    grep -aE -B 2 -A 4 'error:|Error Domain|BUILD FAILED|ARCHIVE FAILED|EXPORT FAILED|provisioning profile|CodeSign|codesign|Signing' "$logfile" | tail -n 100 >&2 || true
    tail -n 30 "$logfile" >&2
  fi
}

ios_plist_get() {
  /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null
}

ios_ipa_filename() {
  local plist="$1/Info.plist" name version build stem
  name="$(ios_plist_get "$plist" CFBundleDisplayName || true)"
  version="$(ios_plist_get "$plist" CFBundleShortVersionString)" || { ios_error '无法读取 IPA 版本号'; return 1; }
  build="$(ios_plist_get "$plist" CFBundleVersion)" || { ios_error '无法读取 IPA 构建号'; return 1; }
  stem="${name:-$IOS_APP_NAME}-$version-$build"
  printf '%s.ipa\n' "${stem//[[:cntrl:]\/:]/-}"
}

ios_xml_escape() {
  # sed substitutions are ordered so newly inserted entities are not escaped again.
  printf '%s' "$1" | sed -e 's/\&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' -e "s/'/\&apos;/g"
}

ios_profiles_xml() {
  local spec="$1" line bundle profile previous count=0
  declare -a entries=()
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    case "$line" in *=*) ;; *) ios_error "Profile 映射应为 BundleID=Profile名称: $line"; return 1 ;; esac
    bundle="${line%%=*}"
    profile="${line#*=}"
    [ -n "$bundle" ] && [ -n "$profile" ] || { ios_error 'Profile 映射包含空字段'; return 1; }
    case "$bundle" in *' '*|*'|'*|*'<'*|*'>'*) ios_error "无效 Bundle ID: $bundle"; return 1 ;; esac
    for previous in ${entries[@]+"${entries[@]}"}; do
      [ "$bundle" != "$previous" ] || { ios_error "重复 Bundle ID: $bundle"; return 1; }
    done
    entries+=("$bundle")
    count=$((count+1))
    printf '      <key>%s</key>\n      <string>%s</string>\n' "$(ios_xml_escape "$bundle")" "$(ios_xml_escape "$profile")"
  done <<< "$spec"
  [ "$count" -gt 0 ] || { ios_error '手动签名需要提供 Profile 映射'; return 1; }
}


ios_validate_profile_mapping() {
  local app="$1" specs="$2" bundle id found line key
  while IFS= read -r bundle; do
    id="$(ios_plist_get "$bundle/Info.plist" CFBundleIdentifier)" || { ios_error "缺少 Bundle ID: $bundle"; return 1; }
    found=no
    while IFS= read -r line || [ -n "$line" ]; do
      key="${line%%=*}"
      if [ "$key" = "$id" ] && [ "$line" != "$key" ]; then found=yes; break; fi
    done <<< "$specs"
    [ "$found" = yes ] || { ios_error "Distribution Profile 映射未覆盖 $id"; return 1; }
  done < <(find "$app" -type d \( -name '*.app' -o -name '*.appex' \) -print)
}

ios_generate_export_plist() {
  local output="$1" kind="$2" style method profiles certificate
  if [ "$kind" = appstore ]; then
    style="$IOS_APPSTORE_EXPORT_STYLE"; method="$IOS_APPSTORE_METHOD"; profiles="$IOS_APPSTORE_PROFILES"; certificate="$IOS_APPSTORE_SIGNING_CERTIFICATE"
  else
    style="$IOS_DEV_EXPORT_STYLE"; method="$IOS_DEV_METHOD"; profiles="$IOS_DEV_PROFILES"; certificate="$IOS_DEV_SIGNING_CERTIFICATE"
  fi
  case "$style" in manual|automatic) ;; *) ios_error "无效签名风格: $style"; return 1 ;; esac
  [ -n "$method" ] || { ios_error '导出方法不能为空'; return 1; }
  if [ "$style" = manual ]; then
    [ -n "$IOS_TEAM_ID" ] || { ios_error '手动导出必须设置 IOS_TEAM_ID'; return 1; }
    [ -n "$profiles" ] || { ios_error "手动导出必须设置 ${kind} Profile 映射"; return 1; }
  fi
  {
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
      '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
      '<plist version="1.0"><dict>'
    printf '  <key>method</key><string>%s</string>\n' "$(ios_xml_escape "$method")"
    printf '  <key>destination</key><string>export</string>\n'
    printf '  <key>signingStyle</key><string>%s</string>\n' "$style"
    printf '  <key>stripSwiftSymbols</key><true/>\n'
    if [ -n "$certificate" ]; then
      printf '  <key>signingCertificate</key><string>%s</string>\n' "$(ios_xml_escape "$certificate")"
    fi
    if [ "$kind" = appstore ] && [ "$IOS_APPSTORE_EXPECT_CLOUDKIT_PRODUCTION" = yes ]; then
      printf '%s\n' '  <key>iCloudContainerEnvironment</key><string>Production</string>'
    fi
    if [ -n "$IOS_TEAM_ID" ]; then
      printf '  <key>teamID</key><string>%s</string>\n' "$(ios_xml_escape "$IOS_TEAM_ID")"
    fi
    if [ "$style" = manual ]; then
      printf '  <key>provisioningProfiles</key><dict>\n'
      ios_profiles_xml "$profiles" || return 1
      printf '  </dict>\n'
    fi
    printf '%s\n' '</dict></plist>'
  } > "$output" || return 1
  plutil -lint "$output" >/dev/null 2>&1 || { ios_error "ExportOptions.plist 无效: $output"; return 1; }
}

ios_find_app_in_dir() {
  local base="$1" preferred app
  preferred="$base/$IOS_APP_NAME.app"
  if [ -d "$preferred" ]; then printf '%s\n' "$preferred"; return 0; fi
  app="$(find "$base" -maxdepth 1 -type d -name '*.app' -print -quit 2>/dev/null)"
  [ -n "$app" ] || { ios_error "未找到 App: $base"; return 1; }
  printf '%s\n' "$app"
}

ios_check_signed_tree() {
  local app="$1" part count=0
  [ -d "$app" ] || { ios_error "Bundle 不存在: $app"; return 1; }
  # Independently validate each nested bundle. --deep alone is not sufficient.
  while IFS= read -r part; do
    if ! codesign --verify --strict --verbose=2 "$part" >/dev/null 2>&1; then
      codesign --verify --strict --verbose=2 "$part" >&2 || true
      ios_error "签名完整性失败: $part"
      return 1
    fi
    count=$((count+1))
  done < <(find "$app" -type d \( -name '*.app' -o -name '*.appex' -o -name '*.framework' -o -name '*.xpc' \) -print)
  while IFS= read -r part; do
    [ -L "$part" ] && continue
    if ! codesign --verify --strict --verbose=2 "$part" >/dev/null 2>&1; then
      codesign --verify --strict --verbose=2 "$part" >&2 || true
      ios_error "动态库签名完整性失败: $part"
      return 1
    fi
    count=$((count+1))
  done < <(find "$app" -type f -name '*.dylib' -print)
  [ "$count" -gt 0 ] || { ios_error "未发现待校验的 App Bundle: $app"; return 1; }
  ios_info "独立签名验证通过: $count 个签名对象"
}

ios_check_versions() {
  local app="$1" root_plist app_build app_version appex ext_build ext_version
  root_plist="$app/Info.plist"
  app_build="$(ios_plist_get "$root_plist" CFBundleVersion)" || { ios_error '无法读取 App 构建号'; return 1; }
  app_version="$(ios_plist_get "$root_plist" CFBundleShortVersionString)" || { ios_error '无法读取 App 版本号'; return 1; }
  [ -z "$IOS_EXPECTED_BUILD" ] || [ "$app_build" = "$IOS_EXPECTED_BUILD" ] || { ios_error "Build 不一致: 预期 $IOS_EXPECTED_BUILD，实际 $app_build"; return 1; }
  if [ "$IOS_REQUIRE_EMBEDDED_VERSION_MATCH" = yes ]; then
    while IFS= read -r appex; do
      ext_build="$(ios_plist_get "$appex/Info.plist" CFBundleVersion)" || { ios_error "无法读取扩展 Build: $appex"; return 1; }
      ext_version="$(ios_plist_get "$appex/Info.plist" CFBundleShortVersionString)" || { ios_error "无法读取扩展版本: $appex"; return 1; }
      [ "$app_build" = "$ext_build" ] && [ "$app_version" = "$ext_version" ] || { ios_error "扩展版本不一致: $appex ($ext_version/$ext_build) != ($app_version/$app_build)"; return 1; }
    done < <(find "$app" -type d -name '*.appex' -print)
  fi
  ios_info "版本检查通过: $app_version ($app_build)"
}

ios_appstore_profile_checks() {
  local app="$1" bundle info profile tmp profile_id entitlement env env_has_production expected_team got_team
  ios_require_command security || return 1
  while IFS= read -r bundle; do
    info="$bundle/Info.plist"
    profile="$bundle/embedded.mobileprovision"
    [ -f "$profile" ] || { ios_error "分发产物缺少 Profile: $bundle"; return 1; }
    tmp="$(mktemp "${TMPDIR:-/tmp}/ios-profile.XXXXXX")" || return 1
    if ! security cms -D -i "$profile" > "$tmp" 2>/dev/null; then
      rm -f "$tmp"; ios_error "无法解码 Profile: $profile"; return 1
    fi
    profile_id="$(ios_plist_get "$tmp" 'Entitlements:application-identifier' || true)"
    entitlement="$(ios_plist_get "$tmp" 'Entitlements:get-task-allow' || true)"
    env="$(ios_plist_get "$tmp" 'Entitlements:com.apple.developer.icloud-container-environment' || true)"
    env_has_production=no
    if [ "$env" = Production ] || printf '%s\n' "$env" | grep -Eq '^[[:space:]]+Production[[:space:]]*$'; then
      env_has_production=yes
    fi
    expected_team="${IOS_TEAM_ID:-}"
    got_team="$(ios_plist_get "$tmp" 'TeamIdentifier:0' || true)"
    if [ -n "$expected_team" ] && [ "$got_team" != "$expected_team" ]; then
      rm -f "$tmp"; ios_error "Profile Team 不匹配: $bundle"; return 1
    fi
    case "$entitlement" in false|False|NO|0) ;; *) rm -f "$tmp"; ios_error "分发 Profile 的 get-task-allow 不为 false: $bundle"; return 1 ;; esac
    if ios_plist_get "$tmp" 'ProvisionedDevices' >/dev/null 2>&1 || [ "$(ios_plist_get "$tmp" 'ProvisionsAllDevices' || true)" = true ]; then
      rm -f "$tmp"; ios_error "Profile 可能属于 Ad Hoc / Enterprise，而非 App Store: $bundle"; return 1
    fi
    local bundle_id
    bundle_id="$(ios_plist_get "$info" CFBundleIdentifier)" || { rm -f "$tmp"; ios_error '无法读取 Bundle ID'; return 1; }
    case "$profile_id" in *".$bundle_id") ;; *) rm -f "$tmp"; ios_error "Profile App ID 与 $bundle_id 不匹配: $profile_id"; return 1 ;; esac
    if [ "$IOS_APPSTORE_EXPECT_CLOUDKIT_PRODUCTION" != no ]; then
      if [ -n "$env" ] && [ "$env_has_production" != yes ]; then
        rm -f "$tmp"; ios_error "CloudKit Profile 环境不是 Production: $bundle"; return 1
      fi
      if [ "$IOS_APPSTORE_EXPECT_CLOUDKIT_PRODUCTION" = yes ] && [ "$bundle" = "$app" ] && [ "$env_has_production" != yes ]; then
        rm -f "$tmp"; ios_error '主 App Profile 缺少 CloudKit Production 环境'; return 1
      fi
    fi
    rm -f "$tmp"
  done < <(find "$app" -type d \( -name '*.app' -o -name '*.appex' \) -print)
  local signature_info
  signature_info="$(codesign -d --verbose=4 "$app" 2>&1)" || { ios_error '无法读取 App 签名身份'; return 1; }
  printf '%s\n' "$signature_info" | grep -q 'Authority=Apple Distribution' || { ios_error '导出 IPA 不是 Apple Distribution 签名'; return 1; }
  if [ "$IOS_APPSTORE_EXPECT_CLOUDKIT_PRODUCTION" != no ]; then
    local entitlements_file signed_env
    entitlements_file="$(mktemp "${TMPDIR:-/tmp}/ios-entitlements.XXXXXX")" || return 1
    if ! codesign -d --entitlements - "$app" > "$entitlements_file" 2>/dev/null; then
      rm -f "$entitlements_file"; ios_error '无法读取主 App 签名 Entitlements'; return 1
    fi
    if plutil -lint "$entitlements_file" >/dev/null 2>&1; then
      signed_env="$(ios_plist_get "$entitlements_file" 'com.apple.developer.icloud-container-environment' || true)"
    else
      signed_env="$(awk '$1 == "[Key]" && $2 == "com.apple.developer.icloud-container-environment" { if (getline > 0 && $1 == "[Value]" && getline > 0 && $1 == "[String]") print $2; exit }' "$entitlements_file")"
    fi
    rm -f "$entitlements_file"
    if [ -n "$signed_env" ] && [ "$signed_env" != Production ]; then
      ios_error "App 实际签名的 CloudKit 环境不是 Production: $signed_env"; return 1
    fi
    if [ "$IOS_APPSTORE_EXPECT_CLOUDKIT_PRODUCTION" = yes ] && [ "$signed_env" != Production ]; then
      ios_error 'App 签名缺少 CloudKit Production entitlement'; return 1
    fi
  fi
  ios_info 'App Store Distribution 证书与 Profile 检查通过'
}

ios_audit_app() {
  local app="$1" expected_distribution="${2:-no}"
  ios_check_signed_tree "$app" || return 1
  ios_check_versions "$app" || return 1
  if [ "$expected_distribution" = yes ]; then ios_appstore_profile_checks "$app" || return 1; fi
}
