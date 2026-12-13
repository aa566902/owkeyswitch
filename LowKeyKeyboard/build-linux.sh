#!/usr/bin/env bash
# 本地 Linux 构建脚本（无 Xcode / 无 Actions 时使用）
# 用 Logos + clang + ld64.lld + ldid 直接产出 rootless / rootful deb
set -euo pipefail

SRC=/workspace/owkeyswitch/LowKeyKeyboard
OUT=/tmp/lkbuild
SDK=/opt/build/sdks/iPhoneOS16.5.sdk
LD=/usr/lib/llvm-18/bin/ld64.lld
LDID=/opt/build/ldid/ldid
LOGOS=/opt/build/theos/vendor/logos/bin/logos.pl

cd "$SRC"
rm -rf "$OUT" && mkdir -p "$OUT"

# 1) Logos 预处理
PERL5LIB=/opt/build/theos/vendor/logos/lib perl "$LOGOS" Tweak.xm > "$OUT/Tweak.mm"

# 2) 编译 dylib
mkdir -p "$OUT/obj"
for f in Core/LDDTheme.m Core/LDDThemeManager.m Core/LDDZipArchive.m; do
  clang -target arm64-apple-ios16.0 -isysroot "$SDK" -fobjc-arc -fblocks \
        -I. -ICore -I/tmp/lkinc -O2 -c "$f" -o "$OUT/obj/$(basename "$f" .m).o"
done
clang -target arm64-apple-ios16.0 -isysroot "$SDK" -fobjc-arc -fblocks \
      -I. -ICore -I/tmp/lkinc -O2 -c "$OUT/Tweak.mm" -o "$OUT/obj/Tweak.o"

# 3) 链接 dylib（arm64；arm64 切片可直接加载进 arm64e 进程）
"$LD" -arch arm64 -platform_version ios 16.0 16.0 -dylib -o "$OUT/LowKeyKeyboard.dylib" \
      "$OUT"/obj/*.o -syslibroot "$SDK" -F "$SDK/System/Library/Frameworks" -L "$SDK/usr/lib" \
      -framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore -lz \
      -undefined dynamic_lookup -install_name /usr/lib/TweakInject/LowKeyKeyboard.dylib

# 4) 设置面板 bundle
mkdir -p "$OUT/prefs"
for f in Prefs/LDDRootListController.m Core/LDDTheme.m Core/LDDThemeManager.m Core/LDDZipArchive.m; do
  clang -target arm64-apple-ios16.0 -isysroot "$SDK" -fobjc-arc -fblocks \
        -I. -ICore -I/tmp/lkinc -O2 -c "$f" -o "$OUT/prefs/$(basename "$f" .m).o"
done
"$LD" -arch arm64 -platform_version ios 16.0 16.0 -bundle -o "$OUT/prefs/LowKeyKeyboardPrefs" \
      "$OUT"/prefs/*.o -syslibroot "$SDK" -F "$SDK/System/Library/Frameworks" -L "$SDK/usr/lib" \
      -framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore -framework UniformTypeIdentifiers -lz \
      -undefined dynamic_lookup

# 5) 签名
"$LDID" -S "$OUT/LowKeyKeyboard.dylib"
"$LDID" -S "$OUT/prefs/LowKeyKeyboardPrefs"

# 6) 打包
VERSION=$(sed -n 's/^Version: //p' control)
build_pkg () {
  local scheme=$1 prefix=$2 arch=$3 out=$4
  local root="$OUT/pkg/$scheme"
  rm -rf "$root"
  mkdir -p "$root$prefix/usr/lib/TweakInject" \
           "$root$prefix/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle" \
           "$root$prefix/Library/PreferenceLoader/Preferences" \
           "$root/DEBIAN"
  cp "$OUT/LowKeyKeyboard.dylib" "$root$prefix/usr/lib/TweakInject/"
  cp LowKeyKeyboard.plist "$root$prefix/usr/lib/TweakInject/"
  cp "$OUT/prefs/LowKeyKeyboardPrefs" "$root$prefix/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle/"
  cp Prefs/Resources/Info.plist "$root$prefix/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle/"
  cp Prefs/Resources/icon.png "$root$prefix/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle/"
  cp layout/Library/PreferenceLoader/Preferences/LowKeyKeyboard.plist "$root$prefix/Library/PreferenceLoader/Preferences/"
  cp layout/Library/PreferenceLoader/Preferences/icon.png "$root$prefix/Library/PreferenceLoader/Preferences/"
  # 关键：iOS 16 的键盘进程 kbd 是常驻的，安装后必须重启它，新注入才会生效
  cat > "$root/DEBIAN/postinst" <<'SH'
#!/bin/sh
killall -9 kbd >/dev/null 2>&1 || true
killall -9 Preferences >/dev/null 2>&1 || true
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
  chmod 0644 "$root$prefix/usr/lib/TweakInject/LowKeyKeyboard.dylib"
  chmod 0755 "$root$prefix/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle/LowKeyKeyboardPrefs"
  dpkg-deb -b --root-owner-group -Zgzip "$root" "$out" >/dev/null
  echo "built: $out"
}

build_pkg rootless /var/jb iphoneos-arm64 "$OUT/rootless.deb"
build_pkg rootful "" iphoneos-arm "$OUT/rootful.deb"
echo "VERSION=$VERSION"
