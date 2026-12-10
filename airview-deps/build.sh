#!/usr/bin/env bash
set -euo pipefail
kind="$1"
sdk="$2"
out="$3"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export SDKROOT="$sdk"
cat > "$work/arm-clang" <<'EOF'
#!/bin/sh
exec clang -target armv7-apple-ios5.1 -isysroot "$SDKROOT" -fno-stack-protector "$@"
EOF
chmod 755 "$work/arm-clang"
case "$kind" in
crypto)
  git clone --depth 1 --branch openssl-3.5.5 https://github.com/openssl/openssl.git "$work/openssl"
  test "$(git -C "$work/openssl" rev-parse HEAD)" = 67b5686b4419b4cb8caa502711c41815f5279751
  cd "$work/openssl"
  cat > Configurations/99-lab-ios.conf <<'EOF'
my %targets = (
    "lab-ios-armv7" => {
        inherit_from => [ "ios-common" ],
        asm_arch => "armv4",
        perlasm_scheme => "ios32",
        cflags => add("-fno-common"),
    },
);
EOF
  CC="$work/arm-clang" AR=llvm-ar RANLIB=llvm-ranlib perl Configure lab-ios-armv7 no-asm no-shared no-tests no-apps no-module no-dso no-async no-engine -DBROKEN_CLANG_ATOMICS --prefix="$work/prefix"
  make -j2 build_generated
  make -j2 libcrypto.a
  cp libcrypto.a "$out/"
  mkdir -p "$out/include"
  cp -R include/openssl "$out/include/"
  cp LICENSE.txt "$out/OPENSSL-LICENSE.txt"
  llvm-ar t libcrypto.a > "$out/archive-members.txt"
  first="$(head -n 1 "$out/archive-members.txt")"
  llvm-ar p libcrypto.a "$first" > "$work/probe.o"
  ;;
plist)
  git clone --depth 1 --branch 2.3.0 https://github.com/libimobiledevice/libplist.git "$work/plist"
  cd "$work/plist"
  test "$(git rev-parse HEAD)" = 72480212cd8ec0ab8d0b5064df52c146cac603b4
  mkdir "$work/objects"
  for f in src/*.c libcnary/*.c; do
    "$work/arm-clang" -std=gnu99 -O2 -D__LITTLE_ENDIAN__=1 -DHAVE_STRNDUP=1 -DHAVE_ATTRIBUTE_CONSTRUCTOR=1 -DHAVE_TM_TM_GMTOFF=1 -DHAVE_TM_TM_ZONE=1 -DPACKAGE_VERSION='"2.3.0"' -Iinclude -Ilibcnary/include -Isrc -Wno-error=implicit-function-declaration -c "$f" -o "$work/objects/$(basename "$f" .c).o"
  done
  llvm-ar rcs "$out/libplist.a" "$work"/objects/*.o
  llvm-ar t "$out/libplist.a" > "$out/archive-members.txt"
  cp "$work/objects/plist.o" "$work/probe.o"
  mkdir -p "$out/include"
  cp -R include/plist "$out/include/"
  cp COPYING "$out/PLIST-LICENSE.txt"
  ;;
*) exit 2;;
esac
file "$work/probe.o" | tee "$out/architecture.txt"
grep -q 'Mach-O armv7' "$out/architecture.txt"
echo "STATIC_ARCHIVE_ARMV7_OK; link and runtime compatibility not tested"
