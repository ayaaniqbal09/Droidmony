#!/bin/sh
# Experimental Xclipse 940 (Exynos 2400) RADV driver for HarmonyOS: output build/vulkan.radv.so
set -e
cd "$(dirname "$0")"
H=$PWD
R=$(cd "$H/../.." && pwd)
cd "$R"
. tools/env.sh
S=$(cd "$SYSROOT" && pwd)
mkdir -p build/xclipse
W=$R/build/xclipse

DRM=libdrm-2.4.133
OC=$(dirname "$LLD")/rust-objcopy
mkdir -p "$W/bin" "$W/lib"
ln -sf "$LLD" "$W/bin/ld.lld"
cp "$R/drivers/mesa/gnuar" "$W/bin/"
chmod 755 "$W/bin/gnuar"

export GIT_AUTHOR_NAME=msh GIT_AUTHOR_EMAIL=msh@localhost GIT_COMMITTER_NAME=msh GIT_COMMITTER_EMAIL=msh@localhost

quiet() {
  L=$W/$1.log; shift
  "$@" > "$L" 2>&1 || { grep -E 'error|ERROR|FAILED|undefined' "$L" | head -40; tail -25 "$L"; exit 1; }
}

if [ ! -d "$W/radv" ]; then
  git clone --depth 1 https://github.com/JimVulkan/radv-xclipse.git "$W/radv"
fi

# Apply shared HarmonyOS patches where they fit cleanly (log mismatches without aborting early)
awk '/^diff /{ on=0; next } /^--- /{ on=$2 ~ /^a\/(meson\.build|src\/compiler\/spirv\/spirv_to_nir\.c|src\/util\/(compress|disk_cache_os|log)\.c|src\/vulkan\/runtime\/vk_device\.c)$/ } on' "$R/drivers/mesa/mesa.patch" > "$W/common.patch"
patch -s -N -p1 -d "$W/radv" < "$W/common.patch" > "$W/patch.log" 2>&1 || echo "Note: some common.patch hunks skipped (check build/xclipse/patch.log)"
if [ ! -f "$W/radv/include/vulkan/vulkan_ohos.h" ] && [ -f "$R/build/mesa/mesa/include/vulkan/vulkan_ohos.h" ]; then
  cp "$R/build/mesa/mesa/include/vulkan/vulkan_ohos.h" "$W/radv/include/vulkan/"
fi

PKG=pkg-config
PKGDIR=$W/drm/lib/pkgconfig
. "$R/drivers/mesa/cross.sh"
cat << 'SHIM' > "$W/mallinfo_shim.h"
#ifndef MSH_MALLINFO_SHIM_H
#define MSH_MALLINFO_SHIM_H
#include <stddef.h>
struct mallinfo {
  int arena, ordblks, smblks, hblks, hblkhd, usmblks, fsmblks, uordblks, fordblks, keepcost;
};
static inline struct mallinfo mallinfo(void) {
  struct mallinfo m = {0};
  return m;
}
#endif
SHIM
sed -i "s|,'-DVK_USE_PLATFORM_OHOS'|,'-include','$W/mallinfo_shim.h'|g" "$W/cross.ini"
clang -target aarch64-linux-musl -O2 -fPIC -ffreestanding -c "$R/drivers/mali/libc.c" -o "$W/lib/libc_more.o"
"$W/bin/gnuar" csr "$W/lib/libcxxshim.a" "$W/lib/cxx.o" "$W/lib/libc_more.o"

# Build static libdrm with amdgpu enabled (for Samsung sgpu / Xclipse)
if [ ! -f "$PKGDIR/libdrm.pc" ]; then
  rm -rf "$W/libdrm" "$W/drmout"
  git clone -q --depth 1 -b "$DRM" https://gitlab.freedesktop.org/mesa/libdrm.git "$W/libdrm"
  if [ -f "$W/radv/subprojects/packagefiles/libdrm-xclipse-mmr-cache.patch" ]; then
    patch -s -N -p1 -d "$W/libdrm" < "$W/radv/subprojects/packagefiles/libdrm-xclipse-mmr-cache.patch" >> "$W/patch.log" 2>&1 || true
  fi
  quiet drm-setup meson setup "$W/drmout" "$W/libdrm" --cross-file "$W/cross.ini" --prefix="$W/drm" --libdir=lib -Dbuildtype=release -Ddefault_library=static -Dintel=disabled -Dradeon=disabled -Damdgpu=enabled -Dnouveau=disabled -Dvmwgfx=disabled -Domap=disabled -Dexynos=disabled -Dfreedreno=disabled -Dtegra=disabled -Dvc4=disabled -Detnaviv=disabled -Dcairo-tests=disabled -Dman-pages=disabled -Dvalgrind=disabled -Dtests=false -Dudev=false
  quiet drm ninja -C "$W/drmout" install
fi

export PATH="$W/bin:$PATH"
if [ ! -f "$W/out/build.ninja" ]; then
  quiet setup meson setup "$W/out" "$W/radv" --cross-file "$W/cross.ini" --wrap-mode=nodownload -Dbuildtype=release -Dplatforms= -Dgallium-drivers= -Dvulkan-drivers=amd -Dopengl=false -Dgles1=disabled -Dgles2=disabled -Degl=disabled -Dglx=disabled -Dgbm=disabled -Dzstd=disabled -Dllvm=disabled -Dshader-cache=enabled -Dshader-cache-max-size=256M -Dzlib=disabled -Dexpat=disabled -Dxmlconfig=disabled -Dlibunwind=disabled -Dvalgrind=disabled -Dbuild-tests=false -Dvideo-codecs= -Dtools= -Dvulkan-icd-dir=x
fi
quiet link ninja -C "$W/out" src/amd/vulkan/libvulkan_radeon.so
DYLD_LIBRARY_PATH=${OC%/lib/rustlib*}/lib LD_LIBRARY_PATH=${OC%/lib/rustlib*}/lib "$OC" --strip-unneeded "$W/out/src/amd/vulkan/libvulkan_radeon.so" "$R/build/vulkan.radv.so"
ls -la "$R/build/vulkan.radv.so"
N=$(ls /usr/bin/llvm-nm /usr/lib/llvm-*/bin/llvm-nm 2>/dev/null | head -1)
if [ -n "$N" ] && "$N" -D --undefined-only "$R/build/vulkan.radv.so" | grep -E ' pthread_(cancel|setcancel)'; then
  echo "HarmonyOS' C library does not have these"
  rm "$R/build/vulkan.radv.so"
  exit 1
fi
