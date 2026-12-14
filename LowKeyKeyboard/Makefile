# =====================================================================
#  低调键盘 LowKeyKeyboard —— 构建配置（macOS / Xcode 云构建）
# ---------------------------------------------------------------------
#  为什么必须用 macOS：
#    arm64e 的指针修复表（LC_DYLD_CHAINED_FIXUPS + PTR_ARM64E）只有
#    Xcode 自带的 Apple ld64 能生成。LLVM 的 ld64.lld 只实现了 PTR_64
#    （lld/MachO/SyntheticSections.cpp: pointer_format = DYLD_CHAINED_PTR_64），
#    18/20/21 三个版本都没有 arm64e 分支，本地 Linux 链接出来的 arm64e
#    要么被 dyld 拒绝加载，要么（伪造 cpusubtype 时）直接崩 SpringBoard。
#
#  构建命令（macOS + Xcode + Theos）：
#     ./build-macos.sh                       # 一次产出 rootless + rootful
#   或手动：
#     make clean && THEOS_PACKAGE_SCHEME=rootless make package
#     make clean && THEOS_PACKAGE_SCHEME=        make package
# =====================================================================

export TARGET = iphone:clang:latest:16.0
export ARCHS = arm64 arm64e
# rootless → /var/jb（Dopamine / palera1n rootless）；置空 → 传统根目录
export THEOS_PACKAGE_SCHEME

# 装完只重启键盘进程。
# 不要写 SpringBoard：killall SpringBoard 等于注销，用户明确要求不自动注销；
# 而且 SpringBoard 是 arm64e，本插件完全不需要注入它。
# 也不再重启 Preferences：设置面板现在由 PreferenceBundle 提供，
# 与 dylib 无关，dylib 不再注入设置进程。
INSTALL_TARGET_PROCESSES = kbd

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = LowKeyKeyboard
LowKeyKeyboard_FILES = Tweak.xm Core/LDDTheme.m Core/LDDThemeManager.m Core/LDDZipArchive.m Core/LDDZipWriter.m Core/LDDWeChatSkinAdapter.m
# -Os：1.0.49 起显式开优化。之前没写 -O，Theos 按 -O0 编译（所以旧版体积最小、
# 但每个函数都没有内联和寄存器优化，是「打字卡顿」的一部分原因）。
# 实测三档：-O0 228KB / -Os 230KB / -O2 237KB / -Oz 257KB（deb），
# -Os 在体积几乎不变的前提下拿到绝大部分性能收益，故选它。
LowKeyKeyboard_CFLAGS = -Os -fobjc-arc -I$(SRCROOT)/Core -Wno-unused-function -Wno-deprecated-declarations -Wno-unused-variable
# -fixup_chains：强制 Apple ld64 写 LC_DYLD_CHAINED_FIXUPS。
# arm64e 进程（设置 / Preferences）在 iOS 15+ 只接受这种格式；没有它，
# dylib 在设置进程里会静默不加载（bad bind opcode），入口永远不会出现。
# -not_for_dyld_shared_cache：避免新版 ld64 因链接 CydiaSubstrate 报
#   "Shared cache eligible dylib cannot link to ineligible dylib"。
# -dead_strip：丢掉没被引用的函数/数据，配合 -Os 一起减体积。
LowKeyKeyboard_LDFLAGS = -Wl,-fixup_chains -Wl,-not_for_dyld_shared_cache -Wl,-dead_strip
LowKeyKeyboard_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
LowKeyKeyboard_LIBRARIES = z
# ElleKit（Dopamine / palera1n rootless）只扫 /usr/lib/TweakInject，
# rootless scheme 下 Theos 会自动加 /var/jb 前缀。
LowKeyKeyboard_INSTALL_PATH = /usr/lib/TweakInject

include $(THEOS_MAKE_PATH)/tweak.mk

# ---------------------------------------------------------------------
#  设置面板：标准 PreferenceBundle
# ---------------------------------------------------------------------
#  为什么必须是 bundle，而不是「纯 plist 入口」：
#    纯 plist 入口（entry 里没有 bundle 键）在这种 iOS 16 + Dopamine 环境
#    下从未被 PreferenceLoader 识别过，1.0.9~1.0.16 试了七轮都不显示；
#    而 1.0.8 用 bundle 时入口是能出现在「越狱插件」列表里的（只是当时
#    bundle 二进制是 legacy bindings，点进去报 bad bind opcode）。
#    现在 arm64e 能用 Apple ld64 正常生成，所以回到 bundle 这条路。
BUNDLE_NAME = LowKeyKeyboardPrefs
# 1.0.19 起面板恢复成 1.0.5 那套纯代码卡片式 UI（大标题 / 开关卡 / 皮肤缩略图列表 /
# 导入 ZIP / 皮肤格式说明）。之前用 Root.plist 驱动的原生列表，iOS 16 上 PSGroupCell
# 的多行 footerText 高度算不对，长文本会叠在一起，所以退回自绘。
LowKeyKeyboardPrefs_FILES = Prefs/LDDRootListController.m Core/LDDTheme.m Core/LDDThemeManager.m Core/LDDZipArchive.m Core/LDDZipWriter.m Core/LDDLexiconManager.m Core/LDDWeChatSkinAdapter.m
LowKeyKeyboardPrefs_CFLAGS = -Os -fobjc-arc -I$(SRCROOT)/Core -Wno-unused-function -Wno-deprecated-declarations -Wno-unused-variable
LowKeyKeyboardPrefs_LIBRARIES = z sqlite3
# Preferences 是私有框架，SDK 里没有它的 .tbd，直接 -framework Preferences 会报
# "framework 'Preferences' not found"。设置面板本来就在 Preferences 进程里加载，
# PS* 符号由宿主进程提供，所以用 dynamic_lookup 即可（这也是绝大多数
# PreferenceBundle 的做法）。
LowKeyKeyboardPrefs_LDFLAGS = -Wl,-fixup_chains -Wl,-undefined,dynamic_lookup
LowKeyKeyboardPrefs_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore UniformTypeIdentifiers
LowKeyKeyboardPrefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
