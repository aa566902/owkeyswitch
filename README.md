# owkeyswitch

低调系列 iOS 越狱插件源码与云构建。

## 目录

| 目录 | 说明 |
|---|---|
| `LowKeyKeyboard/` | **低调键盘**（v1.0.1）— 原生键盘皮肤插件，arm64 + arm64e 双架构云构建 |
| `LowKeySwitch/` | 低调开关（v2.1.0）— 系统开关美化插件 |

## 云构建

每个插件目录内都有 `build-macos.sh`，在 GitHub Actions 的 macOS runner 上
用 Xcode + Theos 编译，产出 rootless / rootful 两种 `.deb`，并校验 arm64e
切片的 PAC 签名（cpusubtype = `0x80000002`）。

- 低调键盘：`.github/workflows/build-keyboard.yml`（`构建低调键盘 deb`）
- 构建入口：仓库顶部 **Actions** → 选择对应工作流 → **Run workflow**
- 构建完成后在本次运行的 **Artifacts** 下载 `.deb`（zip 包，解压即用）

## 低调键盘 v1.0.1 修复说明

针对「装了插件但设置里找不到入口」的问题：

1. **架构**：由纯 `arm64` 改为 `arm64 + arm64e`。iPhone XS 及以后机型的
   「设置」进程是 arm64e，纯 arm64 的偏好面板（PreferenceBundle）不会被
   加载，入口因此不显示。改用 Xcode 自带 ld64 产出带 PAC 签名的 versioned
   arm64e ABI，入口正常显示且不闪退。
2. **PreferenceLoader 配置**：入口 plist 补上 `isController = true`。
3. **Filter plist**：改成标准 XML 格式、空 Filter（注入所有含键盘的进程）。
4. **依赖**：`control` 增加 `Depiction` 字段，安装后自动刷新「设置」与桌面。

安装后请执行 **ldrestart / 注销** 一次，再打开「设置 → 低调键盘」。
