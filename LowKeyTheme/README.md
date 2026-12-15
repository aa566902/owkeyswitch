# 低调系统主题（LowKeyTheme）

**多巴胺（Dopamine）rootless 越狱插件**：替换 iOS 原生应用图标与系统 UI。适配 **iOS 16.0 – 17.0**（arm64 / arm64e，Dopamine 2 / palera1n rootless）。

## v1.7.9 修复说明（相对 v1.7.8）

1. **根治安全模式/无限递归崩溃**：旧版所有动态 hook 共用一个 C 函数，运行时用 `LKTOrigFor` 按 `[self class]` 的类深度找原实现。当父类与子类的同名方法都被 hook（如 `SBIconImageView` 各代视图），子类原实现里的 `[super ...]` 会重入父类 hook，而 `LKTOrigFor` 又按 self 的动态类取回子类原 IMP，形成无限递归 → SpringBoard 安全模式/白苹果。现改为每个 `(class, selector)` 用 `imp_implementationWithBlock` 生成独立 IMP，block 捕获**自己的**原实现，`[super ...]` 只沿继承链走到父类 orig，永不绕回。
2. **扩大图标覆盖范围**：图标视图 hook 由“仅基类+直接子类”放宽到 `SBIconImageView` 全部后代，覆盖时钟等自定义图标视图；由于递归已根治，放宽范围不再带来崩溃风险。
3. **热重载即时生效**：model/缓存等运行时 hook 改为无条件安装、由各 hook 入口的 `gEnabled` 门控实时判断。旧版仅在“启动时主题已开启”才安装 model hook，导致在设置面板里中途开启主题后图标不生效，必须注销/重启桌面。现在开关主题后图标立即响应。
4. **配色解析兼容**：注入端颜色解析与设置面板统一，兼容可选 `#` 前缀、大小写、6 位 `RRGGBB` 与 8 位 `AARRGGBB/RRGGBBAA`。旧版强制 `#RRGGBB`，写不带 `#` 的值时预览正常但实际不换肤。
5. **版本同步**：`control`、`Info.plist` 统一升到 1.7.9。

实现参考 SnowBoard 1.5.50（用户提供的 deb 样本）：
- **注入范围**：仅注入 `SpringBoard / Preferences / Spotlight`，避免影响微信等第三方 App 启动；
- **图标 hook**：`SBHIconImageCache` 取图方法、`SBIconImageView` 取图/布局/最终 `drawRect:` 绘制，以及 `UIImage +_applicationIconImageForBundleIdentifier:format:scale:`；
- **图标命名兼容**：既支持本插件 `Icons/<bundleID>@3x.png`，也支持 SnowBoard/IconBundles 风格 `xxx-<bundleID>-large.png`；
- **多资源包**：可同时启动图标、UI、遮罩包，按启动顺序合并，后启动的同名资源覆盖先启动的；
- **遮罩兼容**：支持 `Mask/`、`Masks/`、`IconMask/`、`MaskImages/`，以及 `IconBundles/IconMask.png`、`Bundles/<bundleID>/IconMask.png` 等散放格式；名称含 mask/遮罩且只有一张图片的资源包会自动识别为全局遮罩；
- **依赖**：`preferenceloader` + `ellekit`（对应 SnowBoard 的 mobilesubstrate + preferenceloader）；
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

设置变更通过 Darwin 分布式通知 `com.yg.lowkeytheme.reload` 即时热重载（对应 SnowBoard 的 refresh 通知机制），偏好域 `com.yg.lowkeytheme` 由两端共享（rootless 下自动落在 `/var/jb/var/mobile/Library/Preferences/`）。

## 自定义主题 ZIP 规范

```
我的主题.zip
├── theme.plist          # 必须：DisplayName + Colors
├── Icons/               # 可选：iOS 原生应用图标（两种命名均可）
│   ├── com.apple.Preferences@3x.png          # 本插件规范，180x180
│   └── inbox-com.apple.mobilesms-large.png   # SnowBoard/IconBundles 风格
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
snowboard-ref/                  （解包分析用，不在项目内）
```
