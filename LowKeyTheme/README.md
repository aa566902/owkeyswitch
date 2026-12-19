# 低调系统主题（LowKeyTheme）

**多巴胺（Dopamine）rootless 越狱插件**：替换 iOS 原生应用图标与系统 UI。适配 **iOS 16.0 – 17.0**（arm64 / arm64e，Dopamine 2 / palera1n rootless）。

## v1.7.177 修复

- **「运行诊断报告」开关恢复正常**：移除 v1.7.171 起对 `Diagnostics` 偏好强制读写为关闭的写死逻辑（面板 `LKTReadPrefBool` / `LKTWritePref` / `handleDiagnosticsChanged:` 与主题引擎 `LKTReadBool`），开关可正常切换并持久化，首次安装/偏好无值时默认关闭。开启后按需生成诊断报告，关闭时清理诊断目录。

## v1.7.176 修复

- **导入主题不再自动启用**：从 ZIP 导入的主题仅解压到主题目录并归入「未启用的主题」列表（导入后自动展开该列表），不再写入当前主题组合与总开关；需要使用时在「未启用的主题」中左滑点「启动」。导入成功提示同步改为提示用户手动启动。

## v1.7.175 修复

- **文件夹「显首图标」偶尔显示成另一个 App 的图标**（如「文件」文件夹显示成电话图标）：`SBFolderIcon` 并没有 `firstIcon` 方法，旧实现最终取的是 `folder.icons.firstObject`，该数组顺序不等于文件夹当前页网格的显示顺序，遇到重排/多页/隐藏页时会拿到别的 App。现在优先按 SpringBoard 真实布局顺序取 `SBFolder.firstList.firstIcon`（`SBIconListModel` 首格图标），再用 `firstVisibleListIndex + iconAtListIndex:iconIndex:` 兜底，`firstIconImage` 仅在拿不到图标对象时使用。

## v1.7.174 修复

- **设置面板旁路在部分环境失效**：`LKTSetPanelBypass` 改为 `dlsym(RTLD_DEFAULT)` 找不到时，用 `RTLD_NOLOAD` 按安装路径拿到已加载的 `LowKeyTheme.dylib` 句柄再取符号（兼容 ElleKit 以 RTLD_LOCAL 注入的情况）。此前旁路静默失效时面板自身控件会被主题 hook 干扰。
- **禁止主题时总开关被误开**：左滑「禁用」一个主题时，仅当已启用主题清空才关闭总开关；其余情况保持用户原来的开关状态，不再把原本关闭的总开关自动打开。
- **导入提示可能不显示**：导入成功/失败弹窗改为等文档选择器完全消失后再 `present`（`LKTPresentAlert`），避免“already presenting”导致提示丢失。
- 版本号：`control`、`LowKeyThemePrefs Info.plist`、`LKT_VERSION` 统一为 1.7.174。

## v1.7.9 说明（相对 v1.7.8）

- 主题引擎（Tweak.xm）保持与已验证稳定的 v1.7.8 **完全一致**，未改动任何 hook 逻辑。
- `control`、`Info.plist` 版本号统一升到 1.7.9。
- 构建产物由仓库 GitHub Actions 在 macOS 上产出，为 **arm64 + arm64e（PAC00）双架构**，兼容 A12 及更新设备（如 iPhone 14 Pro Max / A16）。

主要实现：
- **注入范围**：仅注入 `SpringBoard / Preferences / Spotlight`，避免影响微信等第三方 App 启动；
- **图标 hook**：`SBHIconImageCache` 取图方法、`SBIconImageView` 取图/布局/最终 `drawRect:` 绘制，以及 `UIImage +_applicationIconImageForBundleIdentifier:format:scale:`；
- **图标命名兼容**：既支持本插件 `Icons/<bundleID>@3x.png`，也支持 IconBundles 风格 `xxx-<bundleID>-large.png`；
- **多资源包**：可同时启动图标、UI、遮罩包，按启动顺序合并，后启动的同名资源覆盖先启动的；
- **遮罩兼容**：支持 `Mask/`、`Masks/`、`IconMask/`、`MaskImages/`，以及 `IconBundles/IconMask.png`、`Bundles/<bundleID>/IconMask.png` 等散放格式；名称含 mask/遮罩且只有一张图片的资源包会自动识别为全局遮罩；
- **依赖**：`preferenceloader` + `ellekit`；
- **应用更改**：偏好面板内重启 `splashboardd` 与 SpringBoard，刷新桌面和搜索图标缓存。

## 设置面板（先版面后功能）

设置 → 「低调系统主题」，按顺序：

1. **启动主题**（开关）——默认**关闭**；打开后主题引擎才生效。
2. **主题与资源包**——动态扫描主题目录；可同时启动多个，图标、UI、遮罩会合并，后启动的同名资源覆盖先启动的。
3. **从 ZIP 文件导入主题**——调起系统文件选择器，选中 zip 即解压导入并自动启用。
4. **应用更改（重启 SpringBoard）**——图标缓存刷新后彻底生效。

## 主题引擎做了什么

| 功能 | 实现 |
|---|---|
| iOS 原生图标替换 | hook `SBHIconImageCache`、`SBIconImageView` 和 `UIImage +_applicationIconImageForBundleIdentifier:format:scale:`；查找 `Icons/`、`IconBundles/` 内的主题图标 |
| 界面图片替换 | hook `UIImage +imageNamed:`、`_UIAssetManager` 和 `NSBundle pathForResource:`，查 `UI/`、`UIImages/`、`Bundles/` |
| 图标遮罩 | 按 bundleID 或全局遮罩匹配，应用到图标视图 `CALayer.mask`；兼容散放的 `IconMask.png` |
| 最终绘制兜底 | `SBIconImageView drawRect:` 直接绘制主题图，避免缓存命中但屏幕沿用旧图层 |
| 系统 UI 配色换肤 | hook `UIColor` 19 个 system 色类方法（背景/分组背景/标签/分隔线/强调色等） |

设置变更通过 Darwin 分布式通知 `com.yg.lowkeytheme.reload` 即时热重载，偏好域 `com.yg.lowkeytheme` 由两端共享（rootless 下自动落在 `/var/jb/var/mobile/Library/Preferences/`）。

## 自定义主题 ZIP 规范

```
我的主题.zip
├── theme.plist          # 必须：DisplayName + Colors
├── Icons/               # 可选：iOS 原生应用图标（两种命名均可）
│   ├── com.apple.Preferences@3x.png          # 本插件规范，180x180
│   └── inbox-com.apple.mobilesms-large.png   # IconBundles 风格
├── IconBundles/         # 可选：IconBundles 风格图标目录
└── UI/                  # 可选：界面图片（imageNamed 替换）
```

- zip 根目录直接放 `theme.plist`，或整体包在单一子目录里均可（导入时自动上移）。
- `Colors` 支持的键：`SystemBackground / SecondarySystemBackground / TertiarySystemBackground / GroupedBackground / SecondaryGroupedBackground / TertiaryGroupedBackground / Label / SecondaryLabel / Separator / Accent / Red / Green / Orange / Indigo / Purple / Pink / Teal / Yellow / Gray`，值格式 `#RRGGBB`。
- 解压用内置 MiniUnzip（纯 zlib inflate，支持 stored 与 deflate），不依赖第三方库。

## 构建

```bash
dsh-theos build lowkeytheme      # 只编译
dsh-theos package lowkeytheme    # 编译 + ldid 签名 + rootless deb
# 产物：lowkeytheme/export/com.yg.lowkeytheme_1.0.0_iphoneos-arm64.deb
```

安装后重启 SpringBoard 生效（`after-install` 已自动 killall SpringBoard）。

## 目录

```
Tweak.xm                        主题引擎（注入端，UIKit 全域）
LKTRootController.m             偏好面板根控制器（开关/导入/respring）
LKTThemeListController.m        动态主题单选列表
MiniUnzip.m                     纯 C zip 解压（偏好面板内）
layout/                         打包布局（prefs bundle 与 PreferenceLoader 入口）
```
