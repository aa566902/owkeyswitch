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
# LLVM 20 起 ld64.lld 才允许 arm64e 使用 chained fixups（LLVM 18 会直接报
# "-fixup_chains is only supported on x86_64 and arm64"）。
# 优先用 /opt/llvm20；没有就退回系统 llvm-18（arm64e 切片只能用 legacy bindings，
# 那种镜像在 arm64e 进程里不会被加载——设置入口就只剩 plist，排在列表最底部）。
if [ -x /opt/llvm20/usr/lib/llvm-20/bin/ld64.lld ]; then
  LD=/opt/llvm20/usr/lib/llvm-20/bin/ld64.lld
  export LD_LIBRARY_PATH=/opt/llvm20/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
  LLD_MAJOR=20
else
  LD=/usr/lib/llvm-18/bin/ld64.lld
  LLD_MAJOR=18
fi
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

  # LLVM 18 的 ld64.lld 的 -arch 只认 arm64，会把输出头 cpusubtype 统一写成 0，
  # 所以那种情况下链接一律按 arm64 做，arm64e 切片再用 patch_cpusubtype 改回来。
  # LLVM 20 支持 -arch arm64e + -fixup_chains，能直接产出 arm64e 需要的
  # PTR_ARM64E 格式 chained fixups。
  local linkarch=arm64
  local fixupflag=""
  if [ "$arch" = "arm64e" ] && [ "$LLD_MAJOR" = "20" ]; then
    linkarch=arm64e
  fi
  # arm64 切片：chained fixups（iOS 15+ 的 arm64 进程同样只吃这种格式）
  # arm64e 切片：只有 LLVM 20 才能生成合格的 chained fixups；LLVM 18 下不加该参数，
  #               退回 legacy bindings（arm64e 进程会拒绝加载，但绝不会崩溃）。
  if [ "$arch" = "arm64" ] || [ "$LLD_MAJOR" = "20" ]; then
    fixupflag="-fixup_chains"
  fi

  # 2) 链接 dylib（只含键盘渲染与主题逻辑，不含设置界面）
  "$LD" -arch "$linkarch" -platform_version ios 16.0 16.0 -dylib $fixupflag -o "$OUT/LowKeyKeyboard-$arch.dylib" \
        "$objdir"/*.o -syslibroot "$SDK" -F "$SDK/System/Library/Frameworks" -L "$SDK/usr/lib" \
        -framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore \
        -lz -undefined dynamic_lookup -install_name /usr/lib/TweakInject/LowKeyKeyboard.dylib

  if [ "$arch" = "arm64e" ] && [ "$LLD_MAJOR" != "20" ]; then
    patch_cpusubtype "$OUT/LowKeyKeyboard-$arch.dylib"
  fi

}

for arch in $ARCHS; do
  build_arch "$arch"
done

# 4) 合并为 fat binary（dylib 与设置面板都必须双架构）
"$LIPO" -create -output "$OUT/LowKeyKeyboard.dylib" \
        "$OUT"/LowKeyKeyboard-arm64.dylib "$OUT"/LowKeyKeyboard-arm64e.dylib

# 5) 签名（必须在 lipo 之后：签名覆盖 Mach-O 头，先签后合会失效）
"$LDID" -S "$OUT/LowKeyKeyboard.dylib"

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
  # 设置页：单个 plist 同时承载 entry（设置列表里的一行）与 items（点进去的面板）。
  # PreferenceLoader 在没有 bundle 时，会把「入口文件名」当作内容页 plist 名，
  # 去同目录加载 <入口文件名>.plist 的 items —— 因此两者必须同一个文件。
  # 全程无 Mach-O 二进制 → 不会出现 arm64/arm64e 架构或 dyld 绑定问题。
  cp layout/Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist "$root$prefix/Library/PreferenceLoader/Preferences/"
  cp layout/Library/PreferenceLoader/Preferences/icon.png "$root$prefix/Library/PreferenceLoader/Preferences/"
  chmod 0644 "$root$prefix/Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist" \
             "$root$prefix/Library/PreferenceLoader/Preferences/icon.png"
  # 关键：iOS 16 的键盘进程 kbd 是常驻的，安装后必须重启它，新注入才会生效。
  # 同时重启 Preferences 让新的设置面板 plist 立即被读取，再注销一次让注入全部落地。
  cat > "$root/DEBIAN/postinst" <<'SH'
#!/bin/sh
# 1.0.8 及更早装过 PreferenceBundle；1.0.9 装过「低调键盘.plist + Root.plist」。
# 残留会让设置里出现第二条入口，或让面板去加载一个空的 Root.plist，必须清掉。
# 注意：绝不能删 LowKeyKeyboard.plist —— 那是本版新装的入口，postinst 在解包之后执行。
rm -rf /var/jb/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle >/dev/null 2>&1 || true
rm -rf /Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle >/dev/null 2>&1 || true
rm -f "/var/jb/Library/PreferenceLoader/Preferences/低调键盘.plist" >/dev/null 2>&1 || true
rm -f "/Library/PreferenceLoader/Preferences/低调键盘.plist" >/dev/null 2>&1 || true
rm -f /var/jb/Library/PreferenceLoader/Preferences/Root.plist >/dev/null 2>&1 || true
rm -f /Library/PreferenceLoader/Preferences/Root.plist >/dev/null 2>&1 || true
# 有些 rootless 环境里 /Library 是指向 /var/jb/Library 的软链，有些不是；
# 入口 plist 两个目录都放一份，哪边能读到就在哪边显示（失败静默忽略）。
LDD_SRC=""
for f in /var/jb/Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist \
         /Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist; do
  if [ -f "$f" ]; then LDD_SRC="$f"; break; fi
done
if [ -n "$LDD_SRC" ]; then
  for d in /var/jb/Library/PreferenceLoader/Preferences /Library/PreferenceLoader/Preferences; do
    if [ -d "$d" ]; then cp -f "$LDD_SRC" "$d/" >/dev/null 2>&1 || true; fi
  done
fi
killall -9 kbd >/dev/null 2>&1 || true
killall -9 Preferences >/dev/null 2>&1 || true
# 装完把设置入口的实际落盘情况记一份，方便排查「设置里看不到」。
# 用户只需把 /var/mobile/Library/Logs/lowkey_install.log 发回来即可。
mkdir -p /var/mobile/Library/Logs >/dev/null 2>&1 || true
{
  echo "======== lowkey keyboard install $(date) ========"
  echo "[os] $(uname -a)"
  echo "[pkg version] $(dpkg-query -W -f='${Version}' com.lowkey.keyboard 2>&1)"
  echo "[jailbreak root] $(ls -d /var/jb 2>/dev/null || echo 'NO /var/jb')"
  echo "[prefs dir rootless]"; ls -la /var/jb/Library/PreferenceLoader/Preferences 2>&1
  echo "[prefs dir rootful]"; ls -la /Library/PreferenceLoader/Preferences 2>&1
  echo "[preferenceloader files]"; ls -la /var/jb/usr/lib/libprefs.dylib /var/jb/Library/PreferenceLoader 2>&1
  echo "[tweak inject dir]"; ls -la /var/jb/usr/lib/TweakInject 2>&1
  echo "[Preferences.app]"; ls -ld /Applications/Preferences.app /var/jb/Applications/Preferences.app 2>&1
  echo "[entry files]"; ls -la /var/jb/Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist /Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist 2>&1
  echo "[entry md5]"; md5sum /var/jb/Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist /Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist 2>&1
  echo "[entry label]"; grep -A1 "<key>label</key>" /var/jb/Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist 2>&1 | head -4
  echo "[related packages]"; dpkg -l 2>/dev/null | grep -i -E "preferenceloader|ellekit|substrate|lowkey"
} >> /var/mobile/Library/Logs/lowkey_install.log 2>&1 || true
# 按用户要求：安装后不自动注销（不 sbreload、不 killall SpringBoard）。
# 只重启设置与键盘进程，让新面板和新代码在下一次打开时生效；
# 真正的注销由用户自己在 Sileo 里手动执行一次。
echo ""
echo "低调键盘已安装。请手动注销（Respring）一次，"
echo "然后打开「设置」，在「通用」下方找「0 低调键盘」。"
echo ""
exit 0
SH
  cat > "$root/DEBIAN/postrm" <<'SH'
#!/bin/sh
rm -rf /var/jb/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle >/dev/null 2>&1 || true
rm -rf /Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle >/dev/null 2>&1 || true
rm -f "/var/jb/Library/PreferenceLoader/Preferences/低调键盘.plist" >/dev/null 2>&1 || true
rm -f "/Library/PreferenceLoader/Preferences/低调键盘.plist" >/dev/null 2>&1 || true
rm -f /var/jb/Library/PreferenceLoader/Preferences/Root.plist >/dev/null 2>&1 || true
rm -f /Library/PreferenceLoader/Preferences/Root.plist >/dev/null 2>&1 || true
rm -f /Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist >/dev/null 2>&1 || true
rm -f /Library/PreferenceLoader/Preferences/icon.png >/dev/null 2>&1 || true
# 按用户要求：卸载时不自动注销，也不重启 kbd / SpringBoard。
echo "低调键盘已卸载。需要彻底清除内存中的旧代码时，请手动注销一次。"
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
  dpkg-deb -b --root-owner-group -Zgzip "$root" "$out" >/dev/null
  echo "built: $out"
}

build_pkg rootless /var/jb iphoneos-arm64 "$OUT/rootless.deb"
build_pkg rootful "" iphoneos-arm "$OUT/rootful.deb"
echo "VERSION=$VERSION"
