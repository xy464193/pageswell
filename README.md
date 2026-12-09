本仓是一个完整项目

## 构建

使用 Xcode 26.4.1 或兼容版本，最低支持 iOS 18.0。原30个 Pod 源码快照保留在 `Vendor/`，KSCrash、MMKV、oc-util、ui-util 已实际退役，活跃依赖为26个。Mac 依赖迁移已通过；冻结 HEAD `1aad07b` 已通过无签名 Release 验收，后续发行候选仍须验收。安装 CocoaPods 1.16.2 后，在项目根目录执行 `python3 Scripts/install-local-pods.py`，然后打开 `rework-reader.xcworkspace`。安装入口使用临时本地 Specs Git 索引和独立缓存；不直接调用 `pod install`，不使用 `pod update`。旧本地化锁的一次性迁移及完全断网验收见 [Scripts/README.md](Scripts/README.md)。 P3-A1 已实测排除4项退役源码的隔离副本使用 `python3 Scripts/install-local-pods.py --corresponding-source` 断网安装26项活跃依赖，锁文件不变；开发仓库继续使用默认模式。P3-A2 使用独立许可目录，正式源码归档及独立 Release 尚待验收。Mac 已完成全新工程、隔离缓存、禁止网络访问的依赖安装（30/30，退出0）；这不是 Xcode 离线编译或运行时离线阅读的验收。

无签名 Release 编译验证：

```sh
xcodebuild -workspace rework-reader.xcworkspace -scheme rework-reader -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

正式 IPA 使用 `Scripts/build-ipa.sh`。该脚本需要先配置本项目的 `Scripts/build-config.local.env`，并在本机安装相应的签名证书与描述文件。

Reeder Classic 竞品功能侦察、Reader 原生架构与逐屏更新计划见 [replica/recon.md](replica/recon.md)、[replica/architecture.md](replica/architecture.md) 和 [replica/design/components.md](replica/design/components.md)。这些是研究和实施基线，不代表第三方帐号功能已经交付。

## 协议

本项目采用 GNU General Public License v3（GPLv3），完整许可条款见 [LICENSE](LICENSE)。GPLv3 不禁止收费，但分发受 GPLv3 约束的修改作品时，须遵守对应源码提供、版权与许可声明保留等适用条款；不得将 GPLv3 许可范围内的权利擅自改为闭源限制。

Pageswell 是基于原 [Rework-Reader](https://github.com/zsy78191/Rework-Reader) 工程的修改版本。原上游仓库不等同于 Pageswell 当前发行版本的对应源码；[Pageswell 对应源码页面](https://xy464193.github.io/pageswell/source/) 为计划公开入口，正式分发前须验证实际页面及版本绑定归档可用。原始源码中的作者、版权及许可声明保留（例如 `rework-reader/AppDelegate.m` 中的 2019 orzer 声明）；2026 年的修改包括 SQLite 数据权威与迁移、账户及阅读器改进、退役依赖替换、离线 Web 资源与隐私资源集成，以及设置和关于页面更新。此说明不新增版权权利人，不替代各文件适用的修改声明或上游许可。

第三方许可与归属材料见 [现行许可索引](Vendor/Licenses/notice-inventory.json) 和 App 内完整许可声明；各第三方组件仍保留其适用许可。39 项许可材料包含历史 ui-util 归属，并不表示它仍被构建。完整对应源码、历史资产权利链、App Store 分发条款兼容性仍待确认；本说明不构成法律签署或额外分发许可。

## Pods

依赖的第三方库包括

`Classy` UI配置文件 

`DateTools` 相对时间计算工具 

`DZNEmptyDataSet` 空白tableview样式

`Fork-MWFeedParser` 我fork MWFeedParser的仓，修改了网络协议、解析协议、时间格式等内容

`IQKeyboardManager` 自动键盘收缩

`MagicalRecord` CoreData封装

`Masonry` autolayout简化工具

`MGJRouter` 蘑菇街团队的路由插件

`MMKV` 历史高速缓存工具（已退役，仅保留档案）

`Fork-MWPhotoBrowser` 图片浏览器，因为原作者不更新了，为了用上最新的SDWebImage，这个是我修改过的库

`pop` Facebook的动画库

`ReactiveObjC` github团队的函数编程框架

`RegexKitLite` 正则表达式

`SDWebImage` 网络图片缓存

`SVProgressHUD` HUD控件

`YYKit` 一个大杂库，主要用到字符串相关内容

依赖的第一方库（我自己封装的）

`oc-base` 提供OC的几个Runtime功能扩展，主要用到取类属性数组。

`oc-date` 时间计算，农历，这个项目基本没用到

`oc-string` 字符串处理，另外给NSArray提供 filter，map等函数支持

`oc-util`（已退役，仅保留档案）包含两个工具，`GCDQuene`多线程对象化，`MVCKeyValue`是对MMKV的封装

`ui-base` 比较杂，主要用到对ViewController的简化封装，对UIAlertController的封装

`ui-util` 提供一个UI简化测试模型`UUTest`

`mvc-base` 这个是整个项目的设计构架基础库，原本设想设计一个MVC标准模版，结果实际成型以后类似VIPER构架，更多关于这个库的内容，稍后会出文档。

## 2026-11-29 E-A–E-F 原生验收检查点

2026-11-29 用户 Mac 实测：`MMKV_LOCK_DELTA=PASS;ONLY_MMKV_OC_UTIL_REMOVED`，27/27 活跃本地根，原30根档案保留，17个 spec checksum 不变、10个序列化核验通过；`RETIRED_PODS_GENERATED_INTEGRATION=ABSENT`。MathJax 2.7.5 安装3362文件、工程身份保留；`NUMERIC_UPGRADE_COLD_LAUNCH=PASS;LAUNCHES=2;BUILD_COUNT=1;DEFAULT_CUTOVER=SQLITE`（PID 14348、14626，旧 pair 不变）；`NEW_E_XCTEST=PASS;TESTS=10;BUILD_COUNT=1`；Debug 退役链接不存在、8份隐私资源及 MathJax Bundle 哈希通过。证据目录 `/tmp/pageswell-numeric-upgrade.pf98k9aq`。此前38项专项与本轮10项为累计通过记录（含受影响回归，非48个独立测试、非最终全量回归）。真实用户升级、真实 iCloud 冷恢复、真机、Release 均 NOT_RUN；E-G 不实施。合规盘点 `MISSING_ACTIVE_SOURCE=0`，ui-base 缺独立许可证，其他许可证差异及权限/数据流仍需复核；`LEGAL_AND_PRIVACY_SIGNOFF=NOT_DONE`。正常 Pod 安装不再使用退役参数。 见 [E-A–E-F 检查点](replica/E-A-F-checkpoint-20261128.md)。

2026-11-29 system font and notices audit: 3/3 native PASS, zero ordinary bundle fonts. MathJax compact CommonHTML/WOFF profile reduces the verified resource tree from 60,627,025 to 5,121,479 bytes; original 2.7.5 integrity retained. Run the installer and targeted audit per [Scripts/README.md](Scripts/README.md). Compact native runtime and bundle PASS (one isolated build, one targeted XCTest); legal signoff and E-G remain open.

实际验收：`MATHJAX_COMPACT_NATIVE=PASS`；普通字体 0，数学字体 22 个 WOFF / 346,684 bytes。详情见 [E-A–E-F 检查点](replica/E-A-F-checkpoint-20261128.md)。

### 2026-11-29 full-source consolidated candidate

See `replica/E-F-full-source-audit-20261129.md` and its full-source inventory. 2026-11-29 user Mac: ui-util retirement and the consolidated Debug acceptance passed; 26 active Pod roots, 37 notices, 8 privacy manifests, 53 accumulated E native pass instances (not distinct tests). 2026-11-30 approved minimal E-F candidate: replace the restricted MWFeedParser implementation and add local DOMPurify 3.5.0, with 38 active notices. Pod lock, data storage, MathJax 2.7.5 and existing rendering dependencies unchanged. New native tests NOT_RUN; legal/privacy signoff and E-G remain open. See the audit for unresolved rights and verification boundaries.

## 2026-11-30 A–F 冻结与 E-G 关于页准备

冻结基线 `626eb73435f18b661f99bc065c5f2f8b9d59a161`（用户本机分支 `codex/ios-build-signing-baseline`、clean、diff check 退出0）。最终 E-F 原生 8/8 PASS（0失败、0跳过），38份致谢、8份隐私资源、DOMPurify Bundle 及 MathJax 本地资源通过；累计 A–D 17 + E 61 = 78 项次，不等同最终全量回归。原始证据 `/tmp/pageswell-ef-closeout.3M0VFvrx`。本轮用户批准关于页最小修改候选：增加本地隐私政策与开源代码入口，复用原生致谢样式，保留版本、清理缓存和既有致谢。新文案是发行准备说明，正式政策、联系方式和对应源码地址仍未确定；不改变签名、权限、依赖、数据或业务架构。新专项 `bash Scripts/verify-pageswell-about-release-ui.sh`（复用已启动 iPhone 模拟器，可选 UDID），原生已通过（见本节后续实测）；不重跑历史78项次。PW-301–304 发行准入仍开放，法律/隐私签署及正式发行均未获准。

2026-11-30 用户 Mac 实测：`ABOUT_RELEASE_UI=PASS;TESTS=1;BUILD_COUNT=1;PRIVACY_SIGNOFF=NOT_DONE;RELEASE=NOT_RUN;APPLE_WRITE=NO`，`/tmp/pageswell-about-release-ui.X7nVTgnf`，iPhone 17e / iOS 26.4.1，0失败/0跳过。累计79项次（A–F 78 + G1 1），非全量回归。

## 2026-11-30 G1-G2 最终工程验收

用户 Mac 实测：UNSIGNED_RELEASE=PASS，BUILD_COUNT=1，
SOURCE_SNAPSHOT_UNCHANGED=YES。26项活跃 Pod、39份致谢、
8份隐私清单、MathJax 617个文件及22个 WOFF、
阅读器 JavaScript、退役依赖链接检查全部通过。
Release Bundle 包含 Base、en、zh-Hans、zh-Hant。
累计79项次原生测试通过，另加一次无签名 Release 验收。

对应源码归档、法律签署、完整隐私签署、正式 IPA 及发行授权仍未完成。
APPLE_WRITE=NO；RELEASE_ALLOWED=NO。

## 2026-11-30 关于页面视觉收尾（候选）

基线 `eb85250720c24da525b28b02f1bdb6110dd0399d`。关于页取消独立开源代码入口；开源许可使用设置列表展示29个上游项目（26项活跃 Pod 中 cocore/coobjc 共用上游，另含4个 Web 组件），点击复用 RRSafariViewController。39份原始许可汇总保留在列表末尾的完整许可声明入口。隐私说明按标题和正文排版，正式隐私政策与对应源码网址仍待确认。共享普通导航箭头内缩，选择菜单及开关保持原有实现。执行 `bash Scripts/verify-pageswell-about-visual.sh`，一次构建，浅深模式分别截图；本候选原生验收尚未执行。此前79项次及无签名 Release 证据为历史候选，不代表本次变更已通过。

## 2026-11-30 About UI 最终验收

- 关于页面及共享导航箭头修复完成。
- 开源许可采用29个项目链接列表，复用 App 内 Safari。
- 保留39份完整许可材料及统一查看入口。
- 隐私政策原生页面排版完成。
- 模拟器深浅模式专项测试2/2通过，编译1次，自动截图22张。
- 用户确认真机实际显示及交互正常。
- 累计81项次原生验收通过，不再重复历史测试。
- 既有无签名 Release PASS 属于上一候选，当前 UI 候选尚未重新执行 Release/IPA 验收。
- 正式隐私签署、对应源码及分发权利仍待完成。
- RELEASE_ALLOWED=NO；APPLE_WRITE=NO。
