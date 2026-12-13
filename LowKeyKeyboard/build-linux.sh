#!/usr/bin/env bash
# 本地 Linux 构建脚本（无 Xcode / 无 Actions 时使用）
# 用 Logos + clang + ld64.lld + llvm-lipo + ldid 直接产出 rootless / rootful deb
#
# 重要：必须同时产出 arm64 与 arm64e 切片。
# iOS 上 dlopen 一个 bundle（如设置面板 LowKeyKeyboardPrefs）时会校验 cputype，
# Preferences 进程是 arm64e，只有 arm64 切片会直接报
#   "mach-o file, but is an incompatible architecture (have 'arm64', need 'arm64e')"
set -euo pipefail

SRC=/workspace/owkeyswitch/LowKeyKeyboard
OUT=/tmp/lkbuild
SDK=/opt/build/sdks/iPhoneOS16.5.sdk
LD=/usr/lib/llvm-18/bin/ld64.lld
LIPO=/usr/lib/llvm-18/bin/llvm-lipo
LDID=/opt/build/ldid/ldid
LOGOS=/opt/build/theos/vendor/logos/bin/logos.pl

ARCHS="arm64 arm64e"

cd "$SRC"
rm -rf "$OUT" && mkdir -p "$OUT"

# 1) Logos 预处理
PERL5LIB=/opt/build/theos/vendor/logos/lib perl "$LOGOS" Tweak.xm > "$OUT/Tweak.mm"

# ld64.lld 无法输出 arm64e 的 cpusubtype，这里直接改 Mach-O 头的 4 个字节。
# arm64e 是 arm64 的超集，未使用 ptrauth 指令的代码可以在 arm64e 进程中正常执行。
patch_cpusubtype () {
  python3 - "$1" <<'PY'
import sys, struct
path = sys.argv[1]
data = bytearray(open(path, 'rb').read())
magic, cputype, cpusubtype, filetype = struct.unpack_from('<IiiI', data, 0)
if magic != 0xfeedfacf:
    sys.exit('not a thin 64-bit mach-o: %s (%#x)' % (path, magic))
if cputype != 0x0100000C:
    sys.exit('unexpected cputype %#x in %s' % (cputype, path))
struct.pack_into('<i', data, 8, 2)   # CPU_SUBTYPE_ARM64E
open(path, 'wb').write(data)
print('patched -> arm64e: %s' % path)
PY
}

build_arch () {
  local arch=$1
  local objdir="$OUT/obj-$arch"
  mkdir -p "$objdir"

  for f in Core/LDDTheme.m Core/LDDThemeManager.m Core/LDDZipArchive.m; do
    clang -target "$arch-apple-ios16.0" -isysroot "$SDK" -fobjc-arc -fblocks \
          -I. -ICore -I/tmp/lkinc -O2 -c "$f" -o "$objdir/$(basename "$f" .m).o"
  done
  clang -target "$arch-apple-ios16.0" -isysroot "$SDK" -fobjc-arc -fblocks \
        -I. -ICore -I/tmp/lkinc -O2 -c "$OUT/Tweak.mm" -o "$objdir/Tweak.o"

  # ld64.lld 的 -arch 只认 arm64，会把输出头的 cpusubtype 统一写成 0。
  # 所以链接一律按 arm64 做，arm64e 的切片在下面用 patch_cpusubtype 改回来。
  local linkarch=arm64

  # 2) 链接 dylib（只含键盘渲染与主题逻辑，不含设置界面）
  "$LD" -arch "$linkarch" -platform_version ios 16.0 16.0 -dylib -o "$OUT/LowKeyKeyboard-$arch.dylib" \
        "$objdir"/*.o -syslibroot "$SDK" -F "$SDK/System/Library/Frameworks" -L "$SDK/usr/lib" \
        -framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore \
        -lz -undefined dynamic_lookup -install_name /usr/lib/TweakInject/LowKeyKeyboard.dylib

  if [ "$arch" = "arm64e" ]; then
    patch_cpusubtype "$OUT/LowKeyKeyboard-$arch.dylib"
  fi

  # 3) 设置面板 bundle（极简 PSListController 子类）
  local pobj="$OUT/prefs-$arch"
  mkdir -p "$pobj"
  clang -target "$arch-apple-ios16.0" -isysroot "$SDK" -fobjc-arc -fblocks \
        -I. -ICore -I/tmp/lkinc -I/opt/build/theos/vendor/include -O2 -c Prefs/LDDSimplePrefsController.m \
        -o "$pobj/LDDSimplePrefsController.o"
  "$LD" -arch "$linkarch" -platform_version ios 16.0 16.0 -bundle \
        -o "$OUT/LowKeyKeyboardPrefs-$arch" "$pobj"/*.o \
        -syslibroot "$SDK" -F "$SDK/System/Library/Frameworks" -L "$SDK/usr/lib" \
        -framework UIKit -framework Foundation -undefined dynamic_lookup
  if [ "$arch" = "arm64e" ]; then
    patch_cpusubtype "$OUT/LowKeyKeyboardPrefs-$arch"
  fi
}

for arch in $ARCHS; do
  build_arch "$arch"
done

# 4) 合并为 fat binary（dylib 与设置面板都必须双架构）
"$LIPO" -create -output "$OUT/LowKeyKeyboard.dylib" \
        "$OUT"/LowKeyKeyboard-arm64.dylib "$OUT"/LowKeyKeyboard-arm64e.dylib
"$LIPO" -create -output "$OUT/LowKeyKeyboardPrefs" \
        "$OUT"/LowKeyKeyboardPrefs-arm64 "$OUT"/LowKeyKeyboardPrefs-arm64e

# 5) 签名（必须在 lipo 之后：签名覆盖 Mach-O 头，先签后合会失效）
"$LDID" -S "$OUT/LowKeyKeyboard.dylib"
"$LDID" -S "$OUT/LowKeyKeyboardPrefs"

# 6) 打包
VERSION=$(sed -n 's/^Version: //p' control)
build_pkg () {
  local scheme=$1 prefix=$2 arch=$3 out=$4
  local root="$OUT/pkg/$scheme"
  rm -rf "$root"
  mkdir -p "$root$prefix/Library/PreferenceLoader/Preferences" "$root/DEBIAN"

  # rootless(ElleKit) 只扫 /usr/lib/TweakInject；rootful 下 Substrate/libhooker 扫
  # /Library/MobileSubstrate/DynamicLibraries，ElleKit rootful 扫 /usr/lib/TweakInject，
  # 因此有根版两个位置都放，避免"装了不生效"。
  local tweakdirs="$prefix/usr/lib/TweakInject"
  if [ "$scheme" = "rootful" ]; then
    tweakdirs="/Library/MobileSubstrate/DynamicLibraries $prefix/usr/lib/TweakInject"
  fi
  for td in $tweakdirs; do
    mkdir -p "$root$td"
    cp "$OUT/LowKeyKeyboard.dylib" "$root$td/"
    cp LowKeyKeyboard.plist "$root$td/"
    chmod 0644 "$root$td/LowKeyKeyboard.dylib" "$root$td/LowKeyKeyboard.plist"
  done
  cp layout/Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist "$root$prefix/Library/PreferenceLoader/Preferences/"
  cp layout/Library/PreferenceLoader/Preferences/icon.png "$root$prefix/Library/PreferenceLoader/Preferences/"

  # 设置面板：极简控制器 + Root.plist。
  # 二进制为 arm64 + arm64e 双架构，签名在 lipo 之后完成，
  # 因此 Preferences(arm64e) dlopen 时不会再报 incompatible architecture。
  local pfb="$root$prefix/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle"
  mkdir -p "$pfb"
  cp "$OUT/LowKeyKeyboardPrefs" "$pfb/LowKeyKeyboardPrefs"
  cp Prefs/Resources/Info.plist "$pfb/Info.plist"
  cp Prefs/Resources/Root.plist "$pfb/Root.plist"
  cp Prefs/Resources/icon.png "$pfb/icon.png"
  # 关键：iOS 16 的键盘进程 kbd 是常驻的，安装后必须重启它，新注入才会生效。
  # 同时重启 Preferences 让新的设置面板 plist 立即被读取，再注销一次让注入全部落地。
  cat > "$root/DEBIAN/postinst" <<'SH'
#!/bin/sh
killall -9 kbd >/dev/null 2>&1 || true
killall -9 Preferences >/dev/null 2>&1 || true
if [ -x /var/jb/usr/bin/sbreload ]; then
    /var/jb/usr/bin/sbreload >/dev/null 2>&1 &
elif [ -x /usr/bin/sbreload ]; then
    /usr/bin/sbreload >/dev/null 2>&1 &
else
    killall -9 SpringBoard >/dev/null 2>&1 || true
fi
exit 0
SH
  cat > "$root/DEBIAN/postrm" <<'SH'
#!/bin/sh
killall -9 kbd >/dev/null 2>&1 || true
exit 0
SH
  chmod 0755 "$root/DEBIAN/postinst" "$root/DEBIAN/postrm"
  python3 - control "$root/DEBIAN/control" "$arch" "$root" <<'PY'
import sys, os
src, dst, arch, root = sys.argv[1:5]
lines = [l for l in open(src, encoding='utf-8').read().splitlines() if l.strip() and not l.startswith('#')]
lines = [l for l in lines if not l.startswith('Architecture:') and not l.startswith('Installed-Size:')]
total = sum(os.path.getsize(os.path.join(dp, f)) for dp, dn, fn in os.walk(root) for f in fn)
out = []
for l in lines:
    out.append(l)
    if l.startswith('Version:'):
        out.append('Architecture: %s' % arch)
        out.append('Installed-Size: %d' % (total // 1024 + 1))
open(dst, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
PY
  chmod 0755 "$root$prefix/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle/LowKeyKeyboardPrefs"
  dpkg-deb -b --root-owner-group -Zgzip "$root" "$out" >/dev/null
  echo "built: $out"
}

build_pkg rootless /var/jb iphoneos-arm64 "$OUT/rootless.deb"
build_pkg rootful "" iphoneos-arm "$OUT/rootful.deb"
echo "VERSION=$VERSION"
