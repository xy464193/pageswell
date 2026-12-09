# Pageswell iOS 构建与发行脚本

## 分享源码给 ChatGPT

在仓库根目录运行以下命令，ZIP 默认写入 `build/`。

```bash
python3 Scripts/package-sanitized.py
```

默认 `REVIEW` 模式读取 Git 已跟踪文件和未被 Git ignore 的新增文件在工作区的当前内容。排除 `Vendor/Pods/` 的 SDK 源码、`Vendor/MGJRouter/`、`Vendor/RegexKitLite/`；保留 `Vendor/Pods/inventory.json`、`Vendor/Pods/original-Podfile.lock`、`Vendor/SDKPrivacy/`、Podfile/锁文件及项目源码。默认包供代码审查和交接，不是可离线重建的完整工程。

仅需要完整第三方源码审计或工程归档时显式执行：

```bash
python3 Scripts/package-sanitized.py --include-vendor
```

两个模式继续排除 Git 历史、根目录生成的 `Pods/`、本地签名配置、证书、订阅数据、构建产物和项目截图。打包脚本本身含脱敏规则，继续排除；需要审查该脚本或执行 `test-package-sanitized.py` 时须使用真实本地脚本。保留 Vendor 源码和依赖基准原始字节及上游署名，发现私有身份或凭据时拒绝输出。项目源码继续按原规则脱敏。`--check` 只扫描，`--output /path/to/review.zip` 指定新输出文件。打包前审查 `git status --short` 中新增文件，不将非忽略的临时私有文件放进工作区。

使用实际生成的 ZIP 路径，在生成它的原工作区执行相应验证：

```bash
python3 Scripts/verify-vendor-package.py /path/to/review.zip
python3 Scripts/verify-vendor-package.py --include-vendor /path/to/full.zip
```

两种验证模式不可互换：默认要求依赖元数据及项目维护的 SDK 隐私资源、拒绝第三方源码；完整模式另外要求30个本地库输入齐备且字节一致。两者都不认证完整 GPL 对应源码或正式发行合规。

> 本文适用于 Pageswell 的 CocoaPods workspace；真实签名和导出必须在 Mac 验证。

## 1. 文件与分工

```text
<ProjectRoot>/
  Scripts/
    build-ios.sh                  # 模拟器 build / run / test
    build-ipa.sh                  # internal / release / appstore / all / verify
    build-common.sh               # 项目发现、配置、plist、独立签名验证
    build-config.example.env      # 仅为示例，不能直接当作实际签名配置
    build-config.local.env        # 用户自行从示例复制，存放项目真实设置，不纳入交付
    README.md                     # 本文档
    tests/test-build-scripts.sh   # 专项测试，运行时不触发 Xcode 构建
```

前三个 `.sh` 文件是 **通用代码**；不应硬编码工程路径或证书名。每个项目只修改自己的 `build-config.local.env`。

脚本使用独立输出目录，不自动导入证书、安装描述文件或修改第三方源码。

## 2. Pageswell 首次接入

第三方依赖：`Vendor/Pods/` 包含28个已安装版本源码快照及原始 podspec，另保留 MGJRouter 和 RegexKitLite。Mac 已通过30个本地路径安装、Vendor 完整性及迁移后依赖图检查；18个 SPEC CHECKSUM 不变，12个经 CocoaPods CLI 序列化验证为语义一致。空缓存断网首次安装因默认 CDN 初始化失败（退出1）；本地 Specs 修复后，Mac 断网迁移及全新空缓存断网安装均实际通过（退出0）。

正常依赖安装（保留锁文件，使用 CocoaPods 1.16.2）：

```bash
python3 Scripts/install-local-pods.py
```

安装入口先验证原始源码、podspec、依赖图和本地路径，再在 `/tmp` 建立包含29份活跃固定版本配置的临时 Git Specs 仓库（退役候选），使用独立 CP_HOME_DIR、CP_CACHE_DIR、显式 `file://` 源和 `--deployment --no-repo-update` 安装，最后校验锁文件和 Pods/Manifest.lock。Git 临时索引与 CocoaPods 缓存随脚本退出清理；不改变项目 Git 历史、全局 CocoaPods 配置或 SDK 源码。Podfile 缺少本地索引 URL 时拒绝执行，禁止回退默认 CDN。原30根版本已在 Mac 实测通过（2026-11-28 用户终端证据），29根退役候选尚未实测。

旧30根本地化锁（Podfile checksum `05fb758e8554a63dd34ce482552f2780dd25cbbf`）的一次性 KSCrash 退役迁移：先备份 Podfile、Podfile.lock 及本轮修改文件，应用增量后执行 `python3 Scripts/install-local-pods.py --retire-kscrash`。原有28个远程来源快照和两个原有本地 SDK 保留，活跃根为29。CocoaPods 自行生成新锁；验证器仅允许 KSCrash 相关节点、直接依赖、外部来源及 checksum 被移除，同时更新 Podfile checksum。剩余依赖的锁定配置不变。迁移后普通安装不再使用迁移参数。Mac 真实迁移 NOT_RUN；Release 不再链接 KSCrash 待验。禁止手改锁文件或执行 pod update。

断网验收应使用已迁移锁的独立工程副本，排除 `.git/`、根 `Pods/`、构建产物和本地签名配置。在该副本根目录，确认 `Pods/` 不存在，再用 macOS `sandbox-exec -p '(version 1) (allow default) (deny network*)' "$(command -v python3)" Scripts/install-local-pods.py` 禁止进程网络访问；核对退出码0、`LOCAL_PODS_POSTINSTALL=PASS`、`LOCAL_PODS_INSTALL=PASS` 以及全部当前 SDK 隐私资源记录（历史4个通过；扩展至7个后 Mac 安装退出0，最终资源仍待 Release 检查）。不得使用原有缓存或取消网络限制冒充通过。此验证仅涵盖依赖安装，不等同于 Release 编译或离线阅读验收。

不提交根目录 `Pods/`。本地 SDK 源码或配置变更必须重新审计、更新 inventory，不手改哈希绕过检查。

### P3-A1 对应源码依赖安装模式（2026-11-30）

基线 `1aad07b4a8cd60980ad43d81ba2eb9a30dd4ccbc` 已在 Owner Mac 通过一次无签名 Release（81 项次历史原生验收保留）。P3-A1 仅修改依赖安装/校验工具；不改变 Podfile、锁、SDK、Xcode 工程、资源或业务代码。默认开发模式仍强制校验 28 个快照、30 个历史根，不允许以缺失目录隐式切换模式。

仅在排除 KSCrash、MMKV、oc-util、ui-util 四个退役源码目录的隔离源码树中使用显式模式（保留 `Vendor/Pods/inventory.json` 和 `Vendor/Pods/original-Podfile.lock` 作为历史元数据）：

```bash
ruby Scripts/verify-local-pods.rb --install-input --corresponding-source
python3 Scripts/install-local-pods.py --corresponding-source
ruby Scripts/verify-local-pods.rb --after --corresponding-source
```

仍需 CocoaPods 1.16.2；24 个活跃快照的完整文件集合和 SHA-256、原始 spec 与序列化校验、26 根锁/依赖图/本地路径、生成 Manifest.lock 及退役链接检查保持原标准。另两个既有本地根 MGJRouter/RegexKitLite 的完整源码文件哈希由后续归档清单覆盖，本轮不扩展原有 inventory。模式与历史退役迁移参数互斥，若退役目录或符号链接存在、活跃快照缺失或校验不一致则拒绝。断网验证须在隔离副本中使用上述 sandbox-exec 配置，不能删除开发仓库的退役档案。新增专项 `python3 Scripts/tests/test-local-pods-source-mode.py` 使用合成锁和模拟 pod CLI；20 项分批通过，另有 20 项既有退役锁差异测试通过（容器）；2026-11-30 Owner Mac 实测：新增专项 20/20 PASS；默认开发模式、26 根锁与生成集成校验通过；独立副本禁网安装 `P3_A1_OFFLINE_INSTALL=PASS;ACTIVE_ROOTS=26;LOCK_UNCHANGED=YES;NETWORK_SANDBOX=YES`，原源码不变。原始日志 `/private/tmp/pageswell-p3a1-native-cioyccgg/`。未构建 Release。

P3-A1 不生成对应源码发行包。39 份许可材料仍保持原样，许可路径解耦（P3-A2）、Web 上游源码（P3-A3）、归档清单与非 Git 验证（P3-A4）、独立 Release（P3-A5）及权利确认（P3-A6）仍开放。`CORRESPONDING_SOURCE_READY=NO;LEGAL_SIGNOFF=NOT_DONE;RELEASE_ALLOWED=NO`。


### P3-A2 许可索引与归档边界（2026-11-30）

现行许可校验统一使用 `Vendor/Licenses/notice-inventory.json`；6 份补充声明和 1 份历史 ui-util 许可原文以原字节镜像至 `Vendor/Licenses/`。开发仓库中的 `replica/E-F-notice-inventory-20261129.json`、原始补充声明与退役源码不删除、不再作为现行校验输入。原索引哈希保存在新索引中；原39项内容、源码归属哈希、26项活跃依赖分类及 App 内汇总资源保持不变。历史 ui-util 声明不是活跃依赖。历史索引中未解决的授权问题仍保留在原研究记录中。

```bash
python3 Scripts/install-pageswell-notices.py
python3 Scripts/tests/test-pageswell-notices.py
```

已构建 `.app` 可通过 `python3 Scripts/install-pageswell-notices.py --app /path/to/rework-reader.app` 核对 Bundle；本次不触发构建。现行索引缺失、重复路径、路径越界、符号链接或哈希不符均失败，不回退历史索引。独立归档应保留现行索引及其所有引用、根 LICENSE、汇总资源和验证器，而无需 `replica/` 或退役源码。此处仅解决校验路径依赖，尚非正式对应源码包。P3-A3–A6 仍开放；未签署法律/隐私义务，未授权发行。


### P3-A4 本地对应源码候选归档（2026-11-30）

Owner Mac P3-A2 验收：13/13 PASS；`P3_A2_ISOLATED_NOTICE_TEST=PASS;REPLICA=ABSENT;RETIRED_SOURCE=ABSENT;GIT=ABSENT`，原始工作区不变。A1/A2 保留。A3 停止扩大历史版本溯源，已有未决材料与分发权利仍开放；不替换 Web 运行时。

从真实开发 checkout（不是脱敏 REVIEW）执行，输出必须位于 checkout 外且不存在。默认只接受 clean commit；`--candidate` 明确允许本地未暂存候选，用于 A4/A5 验收，不代表发行版本。归档保留实际 Bundle ID、源文件字节及执行位；不包含本机签名配置、证书、Git 历史、根 Pods、退役源码及 replica 研究目录。保留原有许可、依赖锁、测试 Target、构建脚本和现行许可索引；现有历史文档中的内部链接不属于独立构建步骤。新增未分类脚本时必须审查归档范围，不能默认为已排除。路径与私钥标记检查不是完整隐私/分发许可认证。

```bash
out="$(mktemp -d /tmp/pageswell-source-candidate.XXXXXX)"
python3 Scripts/export-corresponding-source.py export --candidate --output "$out/Pageswell-source-candidate.tar.gz"
```

记录外部 `ARCHIVE_SHA256` 与 `SOURCE_MANIFEST_SHA256`。确定性 tar.gz（固定排序、时间戳、权限及 gzip 头）只以本次快照为依据；同一工具链、同一输入应得到同一字节。先核对归档哈希，再解压到全新目录（以下 `manifest_sha` 必须使用可信的导出记录，而不是事后直接信任解包内文件计算的哈希）：

```bash
mkdir "$out/extracted"
tar -xzf "$out/Pageswell-source-candidate.tar.gz" -C "$out/extracted"
cd "$out/extracted/Pageswell-source"
python3 Scripts/export-corresponding-source.py verify --manifest-sha256 "$manifest_sha"
```

独立 A5 验收（需要 Mac、Xcode、Python 3、Ruby、CocoaPods 1.16.2 和 Git CLI；无需项目 `.git`。以下两个命令在网络禁止沙箱中执行，暂不在 A4 运行）：

```bash
sandbox-exec -p '(version 1) (allow default) (deny network*)' "$(command -v python3)" Scripts/install-local-pods.py --corresponding-source
sandbox-exec -p '(version 1) (allow default) (deny network*)' "$(command -v python3)" Scripts/verify-pageswell-unsigned-release.py --source-manifest-sha256 "$manifest_sha"
```

Git-free 模式固定外部清单摘要，重验所有源码及执行位、拒绝额外源文件（仅允许明确生成的 Pods 和 Xcode/Python 本地缓存），构建前后比较源文件及 Pods 集成快照。原有开发仓库验证命令不变。不要伪造 Git 仓库，不覆盖源码哈希以适配构建变更。若 CocoaPods 生成过程改变任何归档源文件，先保留失败证据。新专项：`python3 -B Scripts/tests/test-corresponding-source.py`。

A4 仅提供本地工程候选，尚无完整对应源码/分发权利验收；MathJax 完整优先修改形式、DOMPurify 上游构建材料、Marked/Highlight.js 原始来源及既有资产授权遗留按 A3/A6 保持开放。A5 独立 Release 的历史候选验收已完成，详见下节；任何新归档均须独立绑定其验收证据。`CORRESPONDING_SOURCE_READY=NO;LEGAL_SIGNOFF=NOT_DONE;RELEASE_ALLOWED=NO`，不公开源码、不签名、不上传。A4 不重复已通过的81项次原生测试、A1/A2 Mac 验收。

### P3-A5 独立源码构建及收尾（2026-11-30）

Owner Mac 证据：A4 21/21 PASS；两次本地候选归档字节一致，2,238 个源码文件。A5 从该非 Git 候选在网络禁止沙箱中重建 26 个 Pod，锁不变，执行一次无签名 Release（BUILD_EXIT=0）。39 份许可材料、8 份隐私清单、MathJax 617 个 Bundle 文件及 22 个 WOFF（346,684 bytes）、阅读器 JS、退役依赖排除全部通过。

原验收在最后的源码快照检查因 `rework-reader.xcworkspace/xcshareddata/swiftpm` 阻塞。Owner Mac 续验确认其仅含空目录，隔离该目录后，以原版验证器对账源码、Pods 集成及产物清单，得到 `P3_A5_FINAL_RECHECK=PASS;BUILD_COUNT=1;REBUILT=NO`。历史候选证据绑定如下：

- HEAD: `1aad07b4a8cd60980ad43d81ba2eb9a30dd4ccbc`（未暂存本地候选）。
- Archive SHA-256: `f0b7da3a91d58a823f63a36d355a5c8d9171f38cc24e5b9817ab6c9c232b005d`。
- Source manifest SHA-256: `779397fb201378c443a3ed4d99616f0631c4ac5c43bdffd097dad92d007f74b0`。
- Before-build source snapshot SHA-256: `d21158f8bf2825f7ae58983e51867418545e92129ff74dbca10b6586a4e124e0`。
- Product file manifest SHA-256: `bb4de8f75ed9c4fa98d3e14e8ce2081c2418f09091b543f725863855ea1a3cc8`。

收尾修复仅在 `--after-install` 模式允许上述精确路径下未登记的空目录树；逐层遍历，不跳过子目录，拒绝任何文件、符号链接、特殊文件及遍历错误。若清单本来包含该路径的源码，则继续严格按清单验证。解压后的初次验证仍不允许额外目录。原 21 项及新增 6 项测试在容器通过（27/27）；收尾后的 Mac 专项复验待执行。未改变任何运行时、Pod 锁、Xcode 工程或许可资源。本次修复后的新快照没有执行 Release；不把旧候选的产物证据冒充新候选验收，也不为本次验证器收尾重建 App。未来实际发行候选必须重新绑定并通过必要门禁。

A1/A2/A4/A5 工程闭环已验证；A3 历史 Web 源码溯源停止扩大，已有缺口与 A6 分发权利问题仍开放。`CORRESPONDING_SOURCE_READY=NO;LEGAL_SIGNOFF=NOT_DONE;RELEASE_ALLOWED=NO`。下一阶段准备隐私政策、商店资料和发行配置，不公开源码、不签名、不上传。

在 Mac 项目目录执行：

```bash
cd "$HOME/Work/Rework-Reader"
test -e Scripts/build-config.local.env || cp Scripts/build-config.example.env Scripts/build-config.local.env
vim Scripts/build-config.local.env
```

使用 `rework-reader.xcworkspace`、`rework-reader` Scheme 和 `rework-reader.app` 产品名。主 App 的 Team、Bundle ID、Development/App Store Profile 必须按真实本机工程填写；不要使用脱敏身份。固定 Build 校验可按实际编号填写，默认空值不递增版本。现有本地配置不得覆盖。

确认本机具备 Xcode、有效签名身份、正确的目标 Provisioning Profiles。只读查看：

```bash
xcodebuild -version
security find-identity -v -p codesigning
xcodebuild -list -workspace rework-reader.xcworkspace
```

建议在项目 `.gitignore` 中排除 `Scripts/build-config.local.env`（即使其中只写证书和 Profile 名称，也不应混入通用模板）。不要把私钥、`.p12` 密码、明文账号或 API Key 放进 `.env`。

### 预演（不会编译、重签、覆盖文件）

```bash
bash Scripts/build-ios.sh run --dry-run
bash Scripts/build-ipa.sh release --dry-run
bash Scripts/build-ipa.sh appstore --dry-run
```

上面只验证配置和打印计划，不代表证书、签名或 Archive 已通过测试。

## 3. 模拟器：`build-ios.sh`

```bash
bash Scripts/build-ios.sh
bash Scripts/build-ios.sh build
bash Scripts/build-ios.sh run
bash Scripts/build-ios.sh test
bash Scripts/build-ios.sh run --simulator "实际模拟器UUID"
```

- `build`：只构建模拟器，不安装、不启动。
- `run`（默认）：构建、安装、启动 App。优先使用 `--simulator` / `IOS_SIMULATOR_UDID`，否则选第一个可用 iPhone/iPad。
- `test`：执行 Xcode 工程已有测试计划；目标 Scheme 未配置 test action 时会真实报错，不会伪造 PASS。
- 不强制关闭模拟器 arm64，不覆盖部署目标、不强塞其他 linker flags；默认继承项目工程设置。
- 日志保存在 `build/ios/`，DerivedData 为 `build/DerivedData-ios/`。

### 数据库快照安全专项

```bash
bash Scripts/verify-pageswell-database-snapshot.sh "实际已启动 iPhone 模拟器 UUID"
```

仅执行 `RRDatabaseSnapshotTests` 5 个新增 XCTest，使用已有 `org.pageswell.unitaudit` 隔离身份、模拟器原生本地测试签名、临时 SQLite 及唯一目录，不运行旧 17 项测试、不上传 iCloud。需要已集成的本地 Pods 及一致锁文件。检查 WAL 已提交数据、源与副本隔离、禁止覆盖、非法源/目标拒绝、恢复 fail-closed 及无云端单次失败回调。真实云端上传、完整冷启动恢复和 Release 尚待独立验收。

## 4. IPA：`build-ipa.sh`

```bash
bash Scripts/build-ipa.sh internal
bash Scripts/build-ipa.sh release
bash Scripts/build-ipa.sh all
bash Scripts/build-ipa.sh appstore
```

| 模式 | 采用的配置 | 导出与签名 | 用途 |
|---|---|---|---|
| `internal` | `IOS_INTERNAL_CONFIGURATION` | Development | 内部诊断测试 |
| `release` | `IOS_RELEASE_CONFIGURATION` | Development | 正式功能的开发设备验证 |
| `all`（默认） | 先 internal、后 release | 两个 Development IPA | 保留旧双包习惯，不包含 appstore |
| `appstore` | `IOS_APPSTORE_CONFIGURATION`（默认 Release） | App Store Connect Distribution | TestFlight / App Store 候选包，**不会上传** |

`release` **不等于** App Store 包。`appstore` 会先创建并严格验证 Archive，再导出并严格检查 Distribution IPA。**Archive 可以使用项目原有有效的开发签名**，由 Xcode 导出时依据 Distribution Certificate 和 App Store Connect Profiles 重新签名；不要把开发 Profile 误当成分发 Profile。当前 Pageswell 主 Scheme 不含键盘扩展。Apple 当前手动分发签名文档允许在导出阶段为各 Target 指定 Distribution Profile。

**要求：**手动导出需要先安装适用的 Apple Distribution 证书及私钥，并配置 `IOS_TEAM_ID`、`IOS_APPSTORE_PROFILES` 中所有 Target 的实际 Bundle ID 和 Profile 名称。若同一团队存在多个证书，可通过 `IOS_APPSTORE_SIGNING_CERTIFICATE` 明确指定。自动签名模式仅用于工程本身已经正确采用 Xcode 自动签名的项目；对于 Xcode 手动签名的 Archive，不要在导出阶段盲目选择自动签名。

> Xcode 的 `ExportOptions.plist` 方法名称可能随版本发生变化。默认使用 `app-store-connect`；如果实际 `xcodebuild -help` 显示该版本使用其他枚举值，请修改 **项目配置** 中的 `IOS_APPSTORE_METHOD`，不要修改通用脚本。出错时保留 `export.log`。

### 只归档、只导出、只验证

```bash
bash Scripts/build-ipa.sh appstore --archive-only
bash Scripts/build-ipa.sh appstore --export-only --archive "/实际路径/rework-reader.xcarchive"
bash Scripts/build-ipa.sh verify --archive "/实际路径/rework-reader.xcarchive"
bash Scripts/build-ipa.sh verify --ipa "/实际路径/Pageswell-0.0.1-1.ipa" --expect-appstore
```

只读 `verify` 不会调用 Xcode 构建、不修改或重新签名产物。`--export-only` 使用已存在的 Archive，并在导出前先执行签名完整性检查。检查内容包括：

1. 主 App、所有 `.appex`、所有嵌入 `.framework` 与 `.dylib` **逐个**运行 `codesign --verify --strict`，任一失败即中止（防止重现此前 Framework 资源缺失却仍导出 IPA 的情况）。
2. 检查主 App 与嵌入扩展的 `CFBundleVersion` 和 `CFBundleShortVersionString`，必要时与 `IOS_EXPECTED_BUILD` 对比。
3. App Store IPA 进一步验证 Apple Distribution 签名、Profile 中 `get-task-allow=false`、Team、Bundle ID 及是否存在 Ad Hoc/Enterprise 特征，并按配置核对 CloudKit Production 环境。
4. IPA 使用临时目录解压验证，不会改变源 Archive 或 IPA。只有全部检查通过才把最终 IPA 复制到独立输出目录并生成 SHA-256。

**结果路径**（每次生成独立目录，不删除旧 Archive）：

```text
build/ipa/<模式>/<时间戳>-<进程号>/<显示名称>-<版本号>-<构建号>.ipa
```

文件名读取已验证 IPA 内的 App 信息。例如 `Pageswell-0.0.1-1.ipa`。缺少显示名称时使用 `IOS_APP_NAME`，它仍用于定位 Xcode 的 `.app` 产物。通过父目录区分导出模式。

同时保留 `archive.log`、`export.log`、`ExportOptions.plist`、`.xcarchive`、`*.sha256`。可以用 `--output-dir "/其他路径/本次运行"` 指定全新的目录；若已存在会直接拒绝覆盖。

## 5. Pageswell 配置边界

当前项目只有 Debug 和 Release。示例不启用 `IOS_INTERNAL_CONFIGURATION`，因此默认 `all` 或 `internal` 会拒绝；使用 `release`，或保留已经验证的本机 Internal 配置映射。不得自动新增 Xcode Configuration。正式发布前必须核对隐私清单、许可证与真实签名；见 `replica/release-readiness.md`。

## 6. 本次测试与正式验收

在 Bash 环境下执行（只运行本交付新增的专项测试）：

```bash
bash Scripts/tests/test-build-scripts.sh
bash -n Scripts/build-common.sh Scripts/build-ios.sh Scripts/build-ipa.sh
```

上述命令是现有脚本验证入口。**真实 macOS Xcode Archive、App Store 导出、真机安装仍为 NOT RUN**；需要在 Mac 上基于真实 Team、Profile 和 Pageswell 工程验证。此版本不宣称已经通过 App Store Connect 审核。

### Apple 官方参考

- [Manually manage distribution signing](https://help.apple.com/xcode/mac/current/en.lproj/devcac6ab5b3.html)
- [Create an App Store Connect provisioning profile](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile)
- [Distribution signing options](https://help.apple.com/xcode/mac/current/en.lproj/devff5ececf8.html)

### E 批次隐私资源及脱敏包验证

`python3 Scripts/install-local-pods.py` 重新生成七个 SDK 的资源引用（原4个实际安装通过；新增 ChameleonFramework、ReactiveObjC、ui-base 后 Mac 依赖安装退出0，新增3个资源的逐项输出未提供，Release 产物仍待检查）。不改变 Podfile、锁文件或 Vendor/Pods 源码。`ui-base` 的 Framework 产品名称为 `ui_base.framework`，依据实际 CocoaPods embed script。

```bash
PYTHONDONTWRITEBYTECODE=1 python3 Scripts/tests/test-release-privacy.py
PYTHONDONTWRITEBYTECODE=1 python3 Scripts/tests/test-vendor-package.py
PYTHONDONTWRITEBYTECODE=1 python3 Scripts/tests/test-package-sanitized.py
python3 Scripts/verify-release-privacy.py /path/to/rework-reader.app
python3 Scripts/verify-vendor-package.py /path/to/review.zip
python3 Scripts/verify-vendor-package.py --include-vendor /path/to/full.zip
```

最终产物也可传入 `.xcarchive`。资源验证仅检查主 App 与7个 SDK 的8份项目维护清单及实际内容，不代表 Apple 隐私合规。脱敏包验证在生成该包的真实工作区执行，默认检查交接元数据，完整模式检查 Vendor 快照及安装输入原始字节；不读取用户凭据、不解压或写入 ZIP，不替代真实打包脚本、安全扫描、GPL 对应源码及许可认证。若失败应先审查真实 `Scripts/package-sanitized.py` 规则，禁止整体关闭脱敏检查。


### 2026-11-28 数据库快照复测检查点

Mac 首次5项 XCTest 实际4项通过、1项失败（3个断言，`/tmp/pageswell-database-snapshot.9wTeettw/DatabaseSnapshot.xcresult`）。失败为临时快照残留 `-shm` 导致单文件检查拒绝，不是模拟器启动失败。修复候选：Core Data 独立中间副本及实体读取验证结束后，用系统 SQLite Backup API 导出新单文件，检查 journal_mode=DELETE、integrity_check 和连接关闭结果；不手动删除 WAL/SHM，不操作活跃库。失败用例增加只复制主文件到另一空目录后读取的断言。使用 `bash Scripts/verify-pageswell-database-snapshot.sh <UDID> --wal-only` 仅复测该用例；原生复测 NOT_RUN。旧4项历史 PASS 保留，不等于新版本完整回归。真实 iCloud、冷启动恢复及 Release 仍未验收。

2026-11-28：Mac 16:07 WAL 定向复测 1/1 PASS（`/tmp/pageswell-database-snapshot.G683ANZU/DatabaseSnapshot.xcresult`）；累计5项通过，非新源码一次性全量回归。

恢复预检候选独立验收：

```bash
bash Scripts/verify-pageswell-database-snapshot.sh <UDID> --restore-preflight-only
```

仅运行 RRRestorePreflightTests 的5项新测试；恢复暂存只保存非激活候选与检查记录，不接入真实云端、冷启动或数据库替换。历史快照测试不重复执行。

### 恢复候选二次核验及下载请求专项

`bash Scripts/verify-pageswell-database-snapshot.sh <booted-iPhone-UDID> --restore-revalidate-only` 只运行新增6项 XCTest（候选重新核验、数据库变化、伪造账户标记、额外伴随文件、新旧格式下载请求）。测试仅用隔离 SQLite 和模拟下载请求，不访问真实 iCloud，不替换活跃数据库；`RESTORE_REVALIDATE_XCTEST=PASS TESTS=6` 不能替代完整恢复事务验收。旧 `--restore-preflight-only` 保持原5项选择器。


### MMKV 兼容迁移阶段一专项

`bash Scripts/verify-pageswell-database-snapshot.sh <booted-iPhone-UDID> --numeric-state-only` 仅执行 RRNumericStateTests 五项隔离用例。测试使用随机命名的 MMKV fixture 和独立临时 SQLite 目录，不读取实际默认 MMKV 的用户记录；旧存储仍为权威，SQLite 为可重建镜像。`NUMERIC_STATE_XCTEST=PASS TESTS=5` 不表示依赖退役、真实历史用户迁移或冷恢复已完成。

可先执行 `python3 Scripts/tests/test-numeric-state-sqlite.py`（本机 C 编译器与 SQLite 开发库），实际编译项目同一份 C helper 并验证6组合同，不替代 Objective-C/MMKV 原生 XCTest。


### MMKV 1.0.24 direct-upgrade decoder candidate

`python3 Scripts/tests/test-legacy-numeric-import.py` compiles the exact C decoder and exercises independently encoded fixture pairs (six groups). `bash Scripts/verify-pageswell-database-snapshot.sh <UDID> --legacy-import-only` runs four native tests using isolated MMKV-produced files, not user files. The importer requires an explicitly unencrypted, quiescent data/CRC pair; rejects unknown final keys, invalid lengths, versions and CRC; publishes only a new candidate file, never a live store. It does not activate SQLite or remove MMKV.


### SQLite numeric authority lifecycle candidate

`python3 Scripts/tests/test-numeric-authority-sqlite.py` exercises the exact C authority lifecycle helpers (five cases). `bash Scripts/verify-pageswell-database-snapshot.sh <UDID> --numeric-authority-only` runs eight native tests together: four import regressions affected by the new transaction marker and four new activation/read/write/reopen/error tests. Only an isolated complete import may be activated; a mirror or absent store must not open. The marker is local lifecycle metadata, not authentication. Production startup still uses MMKV.

### SQLite numeric startup cutover candidate

`bash Scripts/verify-pageswell-database-snapshot.sh <UDID> --numeric-cutover-only` runs five isolated startup-function and business-route tests. It does not enable the application-wide cutover. `PW_NUMERIC_SQLITE_CUTOVER` defaults to 0; do not enable it for real user data until integration and upgrade acceptance. A selected fixed authority directory wins over legacy, and a missing database in that directory is an error. The secondary preferences marker protects a previously selected directory missing at normal startup; neither mechanism protects arbitrary deletion of both records or downgrade to an older binary. Reading/scroll offsets still use optional default-zero reads on error (diagnostics only); sort insertion requires successful reservation and refresh stops on checked-read error.

`bash Scripts/verify-pageswell-database-snapshot.sh <UDID> --numeric-reconcile-only` runs three isolated Core Data sort-floor tests and one actual Debug host launch test using the distinct `org.pageswell.numericaudit.rework-reader` identity. This audit identity alone opts into SQLite; the production default remains disabled. The launch test verifies authority selection, completed reconciliation, and reservation in the audit sandbox. It does not prove a real user upgrade, downgrade compatibility, or full uniqueness against future explicit sort writes. The snapshot runner rejects SQLite lifecycle violations in the complete XCTest log even when assertions pass; the sort fixture explicitly closes its persistent store before deleting its directory.

### Numeric authority: seeded cold-launch upgrade audit

Run `python3 Scripts/tests/test-numeric-upgrade-audit.py` for the three local fixture/evidence contract tests. On the Mac run `python3 Scripts/verify-pageswell-numeric-upgrade.py <booted-iPhone-UDID>`. The script validates the current Pods lock, builds once using the existing `PW_INTERNAL_DEFINITIONS=PW_NUMERIC_SQLITE_CUTOVER=1` override and a fresh random `org.pageswell.numericupgradeaudit.run*.rework-reader` simulator identity, installs only that identity, seeds synthetic unencrypted MMKV bytes before first launch, and runs the same XCTest in two separate processes via test-without-building. Both launches must pass, retain the original MMKV pair byte-for-byte, publish an authority database, and have no SQLite lifecycle violations. The test verifies old values, tombstones, exact large integers, and new persisted values. Logs, fixture hashes, and xcresults remain in the printed `/tmp/pageswell-numeric-upgrade.*` directory. The isolated test app is retained for inspection; the script never erases or uninstalls existing apps. Production default remains disabled. This is a synthetic legacy fixture and not a real customer upgrade, downgrade or device test.

### Latest E-A–E-F increment (supersedes earlier historical cutover candidates)

See [checkpoint](../replica/E-A-F-checkpoint-20261128.md). `--numeric-state-only` is retired (obsolete mirror tests), `--retire-kscrash` is historical. Run `python3 Scripts/install-local-pods.py --retire-mmkv` once against the actual 29-root lock, then `python3 Scripts/install-pageswell-mathjax.py --apply`; both must succeed before building. Normal later install omits retirement flag. `python3 Scripts/verify-pageswell-numeric-upgrade.py <UDID> --complete-e` builds once and runs two default SQLite upgrade launches plus 10 new/affected native tests, then read-only Debug link/privacy/math resource checks. No historical full suite or Release build. `python3 Scripts/audit-pageswell-e-compliance.py` inventories permission and license evidence, does not certify compliance.

## 2026-11-29 Mac 实际验收（覆盖此前候选状态）

2026-11-29 用户 Mac 实测：`MMKV_LOCK_DELTA=PASS;ONLY_MMKV_OC_UTIL_REMOVED`，27/27 活跃本地根，原30根档案保留，17个 spec checksum 不变、10个序列化核验通过；`RETIRED_PODS_GENERATED_INTEGRATION=ABSENT`。MathJax 2.7.5 安装3362文件、工程身份保留；`NUMERIC_UPGRADE_COLD_LAUNCH=PASS;LAUNCHES=2;BUILD_COUNT=1;DEFAULT_CUTOVER=SQLITE`（PID 14348、14626，旧 pair 不变）；`NEW_E_XCTEST=PASS;TESTS=10;BUILD_COUNT=1`；Debug 退役链接不存在、8份隐私资源及 MathJax Bundle 哈希通过。证据目录 `/tmp/pageswell-numeric-upgrade.pf98k9aq`。此前38项专项与本轮10项为累计通过记录（含受影响回归，非48个独立测试、非最终全量回归）。真实用户升级、真实 iCloud 冷恢复、真机、Release 均 NOT_RUN；E-G 不实施。合规盘点 `MISSING_ACTIVE_SOURCE=0`，ui-base 缺独立许可证，其他许可证差异及权限/数据流仍需复核；`LEGAL_AND_PRIVACY_SIGNOFF=NOT_DONE`。正常 Pod 安装不再使用退役参数。

剩余 E-F 审查可执行 `python3 Scripts/export-pageswell-e-evidence.py --output /tmp/pageswell-e-evidence.zip`（目标必须不存在）。仅导出许可证原文、锁定来源元数据、隐私清单、权限 key、API token 与行号，以及与原始 inventory 哈希一致的命中 SDK 源文件；不复制 App 源码、用户数据、签名和配置，不生成 Release，不作法律或隐私签署。

## 2026-11-29 E-F 源证据复核

见 [E-F 合规审查](../replica/E-F-compliance-review-20261129.md)。31 份许可原文与 10 个 SDK 命中文件哈希复核通过；26/27 活跃 Pod 有原文（ui-base 缺失），MagicalRecord 有明确 App credits 链接要求。新增本地致谢入口及原文汇总资源；Mac 上执行 `python3 Scripts/install-pageswell-notices.py --apply` 安装 PBX 资源引用，`python3 Scripts/tests/test-pageswell-notices.py` 2026-11-29 用户 Mac 实际 3/3 PASS（0.080s）；新增 `bash Scripts/verify-pageswell-notices-ui.sh <booted-iPhone-UDID>` 只验证致谢页面和 Bundle 资源，原生 UI/Bundle NOT_RUN。MathJax 部分字体、非 Pod 资源、GPLv3 分发、权限及真实数据流仍需证据；原有三项权限保留。E-F 未签署，E-G 未实施。此前通过测试不重跑。

### System reading font retirement (E-F)
Run `python3 Scripts/retire-pageswell-fonts.py --apply` after applying the font source increment; it backs up and removes only verified retired font files, obsolete font loader/picker, exact PBX references and UIAppFonts block. Run `bash Scripts/verify-pageswell-fonts.sh <booted-iPhone-UDID>` for the affected font migration, reading choice and notices return tests with one isolated Debug build. MathJax unchanged.

### Compact offline MathJax profile (E-F)
The user Mac font/notice audit passed 3/3 with zero ordinary fonts. Use `python3 Scripts/install-pageswell-mathjax.py --apply` once on the installed verified 2.7.5 full tree; it requires the pinned original 3362-file manifest, copies an independently verified backup to `/tmp/pageswell-mathjax-full-*/MathJax`, stages the derived tree on the same volume, and replaces only the MathJax resource directory. It does not download when the verified tree already exists; fresh installation still checks the pinned npm archive SHA512 and generates the same profile. If a previous interrupted swap left `Vendor/.pageswell-mathjax-original-pending`, do not build or reapply until the retained original is recovered. Keep the full backup and source increment backup until native acceptance; restoring full resources also requires restoring the pre-profile RRWebView loader (the new loader requires the new profile config). No Pod, signature or entitlement changes. Verify with `python3 Scripts/install-pageswell-mathjax.py`, `python3 Scripts/tests/test-mathjax-profile.py` (optional `--source` with full backup for the real migration case), `node Scripts/tests/test-mathjax-profile.js`, then `bash Scripts/verify-pageswell-mathjax-profile.sh <booted-iPhone-UDID>` for one isolated build and one affected XCTest only. The runtime profile and both derived/full integrity pins are documented in `Scripts/pageswell_mathjax_profile.py`. Accepted compact bundle 617 files / 5,121,479 bytes; 22 WOFF / 346,684 bytes. Original archived sources can be reconstructed from pinned npm; retain archive for corresponding-source/notice obligations. No Release/IPA or Apple write.

Mac acceptance: `MATHJAX_COMPACT_NATIVE=PASS;TESTS=1;BUILD_COUNT=1`, `/tmp/pageswell-mathjax-audit.aIhUFYTO`. Do not repeat this audit unless affected code or resources change. Keep the pinned full archive or verified backup for reproducibility; legal signoff and E-G remain open.


### E-F legacy resource and permission retirement (2026-11-29)

Run `python3 Scripts/tests/test-pageswell-legacy-resources.py`, then `python3 Scripts/retire-pageswell-legacy-resources.py --apply` in the complete local checkout. The tool requires the 27-root active Pod graph, inventoried SDK source hashes, no calendar API/old loader references, and exact PBX/plist/catalog changes. It backs up the affected files, retires only `Functions/HTML/latex.js` and `NSCalendarsUsageDescription` (including localization), and preserves other permissions and project identity. Normal verification: `python3 Scripts/retire-pageswell-legacy-resources.py`; add `--app /path/to/rework-reader.app` at the next authorized build to verify the actual Bundle. No new build or repeat of existing XCTest is required for source-level retirement. Full SDK preflight and actual Mac application pending; not legal/privacy signoff.

### 2026-11-29 full-source consolidated candidate

See `replica/E-F-full-source-audit-20261129.md` and its full-source inventory. 2026-11-29 user Mac: ui-util retirement and the consolidated Debug acceptance passed; 26 active Pod roots, 37 notices, 8 privacy manifests, 53 accumulated E native pass instances (not distinct tests). 2026-11-30 approved minimal E-F candidate: replace the restricted MWFeedParser implementation and add local DOMPurify 3.5.0, with 38 active notices. Pod lock, data storage, MathJax 2.7.5 and existing rendering dependencies unchanged. New native tests NOT_RUN; legal/privacy signoff and E-G remain open. See the audit for unresolved rights and verification boundaries.

Historical ui-util migration and consolidated native test already passed on the user Mac. Do not repeat the migration. For the new E-F candidate, run `bash Scripts/verify-pageswell-ef-closeout.sh <booted-iPhone-UDID>`; this verifies one isolated Debug build and the targeted parser/reader/credits cases. No Release, signing, or Apple writes.

### Web component refresh (Pageswell 1.0.0 candidate)

Marked 18.3.0 and Highlight.js 11.12.0 use official browser distribution bytes; `Vendor/WebComponents/` contains the pinned upstream source archives, distribution inputs, licenses and assembly metadata. Run `python3 -B Vendor/WebComponents/verify.py` to verify the shipped JS bytes without npm or network access. The `nimrod` alias is registered by the reader, not by modifying the upstream bundle. Bundled Markdown uses Base64 transport and DOMPurify with a separate help-document policy; RSS article sanitization is unchanged. The launch/empty-state asset uses the approved Pageswell RSS redraw: a gray dot and two rounded arcs on a transparent 200 x 200 canvas, preserving the historical icon footprint. Its editable SVG is retained in Vendor/WebComponents/Artboard.svg; the app uses nodata.imageset/Artboard.png. Launch layout and empty-state behavior remain unchanged. Legal signoff and native acceptance remain separate gates.

### Dedicated launch resource

The main app now selects PageswellLaunchScreen and PageswellLaunchRSS, independently of the nodata empty-state asset. The two obsolete main-app LaunchScreen source files are removed after the dedicated resource passed device visual acceptance; Devtest is unchanged. The 2026-12-06 device recording still showed the earlier document image after reboot, despite identical new nodata rendition digests in the rebuilt IPA and simulator. A new launch storyboard and asset name avoid reusing the previous resource identities; the user confirmed that the fresh internal IPA showed the correct RSS cold-start image on the physical iPhone (iOS 27.0) after the resource separation. The two identical source PNG files compile to distinct named rendition digests: nodata 1A97BFAA1ACA503DFDE5E9B5EE17EBEC6763F8D68967CD490A7D243215D7E737 and PageswellLaunchRSS D2AABC7F2B503336A80D720F4F85D4BE6B38CDA857485D9BBA522247099DFF99; the latter is independently checked for the tested IPA. The exact OS cache mechanism remains unconfirmed. No changes to app identity, version, design, or user storage.

Closure scope: original Web component byte reproduction, 39 notices, 26 local Pod roots and unsigned isolated Release verification remain required. Prior native WKWebView 7/7 and the physical cold-launch user acceptance are historical runtime evidence; legal and full privacy signoff, source publication and App Store release remain separately gated.

The final staged-diff check removes one redundant EOF blank line from each local WebComponents NOTICE wrapper and updates only those two inventory digests. Copyright/license text, official upstream archives, the aggregated in-app notice and browser runtime bytes remain unchanged.
