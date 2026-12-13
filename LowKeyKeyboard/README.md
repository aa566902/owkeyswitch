# 低调键盘 · LowKeyKeyboard

> iOS 16.0 – 17.x 原生键盘皮肤插件 · 作者：**低调**

不替换输入法、不接管输入逻辑，只重绘键盘外观。支持内置皮肤、ZIP 素材导入，并兼容微信输入法 / 百度输入法皮肤包的常见结构。

![效果](render/preview.png)

## 功能

- **原生键盘换肤**：iOS 系统键盘（含第三方 App 内的键盘）整体换色 / 换图，候选栏、联想、滑动输入不受影响
- **总开关**：设置里一键启用 / 关闭，关闭后立刻恢复系统原生外观
- **4 套内置皮肤**：极简白、暗夜、樱、赛博（纯代码绘制，无需素材）
- **ZIP 导入**：`skin.json + assets/` 标准包，或微信 / 百度输入法的皮肤包（自动识别颜色与图片槽位）
- **实时预览**：设置面板内直接看到每套皮肤的迷你键盘
- **简洁 UI**：卡片式布局，无多余开关

## 兼容性

| 项目 | 说明 |
|---|---|
| 系统 | iOS 16.0 – 17.x |
| 架构 | arm64（arm64e 设备可正常运行 arm64 二进制） |
| 越狱 | rootless（Dopamine / palera1n rootless）优先，`/var/jb` 布局 |
| 依赖 | mobilesubstrate、preferenceloader |

## 安装

1. 安装 `低调键盘_1.0.0.deb`
2. 注销或 `killall -9 SpringBoard`
3. 打开「设置 → 低调键盘」，确认总开关为开启
4. 任意输入框唤起键盘即可看到皮肤

## 皮肤格式

```
MySkin.zip
├── skin.json
└── assets/
    ├── bg.png
    └── key.png
```

`skin.json`：

```json
{
  "id": "my.skin",
  "name": "我的皮肤",
  "author": "低调",
  "version": "1.0",
  "appearance": "light",
  "keyboard": {
    "background": "#F1F1F4",
    "backgroundImage": "assets/bg.png"
  },
  "key": {
    "background": "#FFFFFF",
    "backgroundImage": "assets/key.png",
    "pressed": "#E3E3E8",
    "text": "#16161A",
    "secondaryText": "#8B8B93",
    "border": "#00000010",
    "borderWidth": 0.5,
    "cornerRadius": 6
  },
  "specialKey": { "background": "#D6D7DC", "text": "#16161A" },
  "returnKey":  { "background": "#0A84FF", "text": "#FFFFFF" },
  "metrics": { "keyGap": 6, "rowGap": 11, "inset": 3 }
}
```

- 颜色支持 `#RGB` / `#RRGGBB` / `#RRGGBBAA`
- `backgroundImage` 相对皮肤根目录，按 `scaleAspectFill` 填充键帽
- 未写的 `specialKey` / `returnKey` 字段自动继承 `key`

### 微信 / 百度皮肤包

导入时若没有 `skin.json`，插件会：

1. 扫描包内 `json / plist / xml / ini / cfg`，用正则提取 `键 = #颜色`
2. 按文件名关键词映射图片：`keyboard_bg` / `key_bg` / `press` / `space` / `return`
3. 生成标准 `skin.json` 存入 `Skins/`，原素材原样保留

因此两家的皮肤包大多可以直接拖进来用（映射结果可在设置里长按删除重来）。

## 目录结构

```
lowkey_keyboard/
├── Tweak.xm                     # 键盘 hook（UIKBKeyView / UIKeyboardLayoutStar）
├── Core/
│   ├── LDDTheme.{h,m}           # 皮肤模型 + 内置皮肤 + 缩略图绘制
│   ├── LDDThemeManager.{h,m}    # 偏好读写、皮肤库、ZIP 导入、格式适配
│   └── LDDZipArchive.{h,m}      # 轻量 zip 解包（stored / deflate，zlib）
├── Prefs/
│   ├── LDDRootListController.m  # 设置面板（纯代码 UI）
│   └── Resources/Info.plist
├── layout/…                     # PreferenceLoader 入口
├── examples/                    # 两套示例皮肤 zip
└── render/                      # 演示页与效果图（HTML 渲染）
```

## 构建

```bash
export THEOS=~/theos
make package FINALPACKAGE=1
```

- 目标：`iphone:clang:16.5:16.0`，`ARCHS = arm64`
- 依赖 zlib（`libz.tbd`）、UIKit、UniformTypeIdentifiers
- 生成：`packages/com.lowkey.keyboard_1.0.0_iphoneos-arm64.deb`

## 实现要点

- `UIKBKeyView.layoutSubviews` 后按 `key.name` 分流（`Return-Key` / `Shift-Key` / `Delete-Key` …）套用样式
- 键帽底色用插入到 `index 0` 的子视图，避免被键盘自身的 `drawRect:` 覆盖
- 键盘底板挂到 `UIKeyboardLayoutStar.superview`，图片背景 `scaleAspectFill`
- 偏好用 `CFPreferences`（`com.lowkey.keyboard`），跨进程 Darwin 通知触发重绘
- 皮肤变更时递增全局版本号，`layoutSubviews` 里按版本号去重，避免重复绘制

## 说明

- 仅修改外观图层，不读取、不上传任何输入内容
- 导入的皮肤保存在 `/var/mobile/Library/LowKeyKeyboard/Skins`
- 内置皮肤不可删除；导入皮肤长按可删除

## License

MIT
