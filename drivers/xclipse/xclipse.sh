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
cat << 'ACO' > "$W/aco_cxx_shim.cc"
#include <stddef.h>
#include <stdlib.h>

extern "C" void __cxa_pure_virtual() { abort(); }

namespace std {
struct nothrow_t {};
void __throw_invalid_argument(const char*) { abort(); }

enum _Rb_tree_color { _S_red = false, _S_black = true };
struct _Rb_tree_node_base {
  typedef _Rb_tree_node_base* _Base_ptr;
  _Rb_tree_color _M_color;
  _Base_ptr _M_parent, _M_left, _M_right;
};

static _Rb_tree_node_base* rb_inc(_Rb_tree_node_base* x) noexcept {
  if (x->_M_right) {
    x = x->_M_right;
    while (x->_M_left) x = x->_M_left;
  } else {
    _Rb_tree_node_base* y = x->_M_parent;
    while (x == y->_M_right) { x = y; y = y->_M_parent; }
    if (x->_M_right != y) x = y;
  }
  return x;
}

static _Rb_tree_node_base* rb_dec(_Rb_tree_node_base* x) noexcept {
  if (x->_M_color == _S_red && x->_M_parent->_M_parent == x) {
    x = x->_M_right;
  } else if (x->_M_left) {
    _Rb_tree_node_base* y = x->_M_left;
    while (y->_M_right) y = y->_M_right;
    x = y;
  } else {
    _Rb_tree_node_base* y = x->_M_parent;
    while (x == y->_M_left) { x = y; y = y->_M_parent; }
    x = y;
  }
  return x;
}

_Rb_tree_node_base* _Rb_tree_increment(_Rb_tree_node_base* x) noexcept { return rb_inc(x); }
const _Rb_tree_node_base* _Rb_tree_increment(const _Rb_tree_node_base* x) noexcept {
  return rb_inc(const_cast<_Rb_tree_node_base*>(x));
}
_Rb_tree_node_base* _Rb_tree_decrement(_Rb_tree_node_base* x) noexcept { return rb_dec(x); }
const _Rb_tree_node_base* _Rb_tree_decrement(const _Rb_tree_node_base* x) noexcept {
  return rb_dec(const_cast<_Rb_tree_node_base*>(x));
}

static void rotate_left(_Rb_tree_node_base* const x, _Rb_tree_node_base*& root) noexcept {
  _Rb_tree_node_base* const y = x->_M_right;
  x->_M_right = y->_M_left;
  if (y->_M_left) y->_M_left->_M_parent = x;
  y->_M_parent = x->_M_parent;
  if (x == root) root = y;
  else if (x == x->_M_parent->_M_left) x->_M_parent->_M_left = y;
  else x->_M_parent->_M_right = y;
  y->_M_left = x;
  x->_M_parent = y;
}

static void rotate_right(_Rb_tree_node_base* const x, _Rb_tree_node_base*& root) noexcept {
  _Rb_tree_node_base* const y = x->_M_left;
  x->_M_left = y->_M_right;
  if (y->_M_right) y->_M_right->_M_parent = x;
  y->_M_parent = x->_M_parent;
  if (x == root) root = y;
  else if (x == x->_M_parent->_M_right) x->_M_parent->_M_right = y;
  else x->_M_parent->_M_left = y;
  y->_M_right = x;
  x->_M_parent = y;
}

void _Rb_tree_insert_and_rebalance(const bool insert_left, _Rb_tree_node_base* x, _Rb_tree_node_base* p, _Rb_tree_node_base& header) noexcept {
  _Rb_tree_node_base*& root = header._M_parent;
  x->_M_parent = p; x->_M_left = 0; x->_M_right = 0; x->_M_color = _S_red;
  if (insert_left) {
    p->_M_left = x;
    if (p == &header) { header._M_parent = x; header._M_right = x; }
    else if (p == header._M_left) header._M_left = x;
  } else {
    p->_M_right = x;
    if (p == header._M_right) header._M_right = x;
  }
  while (x != root && x->_M_parent->_M_color == _S_red) {
    _Rb_tree_node_base* const xpp = x->_M_parent->_M_parent;
    if (x->_M_parent == xpp->_M_left) {
      _Rb_tree_node_base* const y = xpp->_M_right;
      if (y && y->_M_color == _S_red) {
        x->_M_parent->_M_color = _S_black; y->_M_color = _S_black; xpp->_M_color = _S_red; x = xpp;
      } else {
        if (x == x->_M_parent->_M_right) { x = x->_M_parent; rotate_left(x, root); }
        x->_M_parent->_M_color = _S_black; xpp->_M_color = _S_red; rotate_right(xpp, root);
      }
    } else {
      _Rb_tree_node_base* const y = xpp->_M_left;
      if (y && y->_M_color == _S_red) {
        x->_M_parent->_M_color = _S_black; y->_M_color = _S_black; xpp->_M_color = _S_red; x = xpp;
      } else {
        if (x == x->_M_parent->_M_left) { x = x->_M_parent; rotate_right(x, root); }
        x->_M_parent->_M_color = _S_black; xpp->_M_color = _S_red; rotate_left(xpp, root);
      }
    }
  }
  root->_M_color = _S_black;
}

_Rb_tree_node_base* _Rb_tree_rebalance_for_erase(_Rb_tree_node_base* const z, _Rb_tree_node_base& header) noexcept {
  _Rb_tree_node_base*& root = header._M_parent;
  _Rb_tree_node_base*& leftmost = header._M_left;
  _Rb_tree_node_base*& rightmost = header._M_right;
  _Rb_tree_node_base* y = z;
  _Rb_tree_node_base* x = 0;
  _Rb_tree_node_base* x_parent = 0;
  if (!y->_M_left) x = y->_M_right;
  else if (!y->_M_right) x = y->_M_left;
  else { y = y->_M_right; while (y->_M_left) y = y->_M_left; x = y->_M_right; }
  if (y != z) {
    z->_M_left->_M_parent = y; y->_M_left = z->_M_left;
    if (y != z->_M_right) {
      x_parent = y->_M_parent;
      if (x) x->_M_parent = y->_M_parent;
      y->_M_parent->_M_left = x;
      y->_M_right = z->_M_right; z->_M_right->_M_parent = y;
    } else x_parent = y;
    if (root == z) root = y;
    else if (z->_M_parent->_M_left == z) z->_M_parent->_M_left = y;
    else z->_M_parent->_M_right = y;
    y->_M_parent = z->_M_parent;
    _Rb_tree_color c = y->_M_color; y->_M_color = z->_M_color; z->_M_color = c;
    y = z;
  } else {
    x_parent = y->_M_parent;
    if (x) x->_M_parent = y->_M_parent;
    if (root == z) root = x;
    else if (z->_M_parent->_M_left == z) z->_M_parent->_M_left = x;
    else z->_M_parent->_M_right = x;
    if (leftmost == z) leftmost = !z->_M_right ? z->_M_parent : ([]( _Rb_tree_node_base* n){ while(n->_M_left) n=n->_M_left; return n; })(x);
    if (rightmost == z) rightmost = !z->_M_left ? z->_M_parent : ([]( _Rb_tree_node_base* n){ while(n->_M_right) n=n->_M_right; return n; })(x);
  }
  if (y->_M_color != _S_red) {
    while (x != root && (!x || x->_M_color == _S_black)) {
      if (x == x_parent->_M_left) {
        _Rb_tree_node_base* w = x_parent->_M_right;
        if (w->_M_color == _S_red) { w->_M_color = _S_black; x_parent->_M_color = _S_red; rotate_left(x_parent, root); w = x_parent->_M_right; }
        if ((!w->_M_left || w->_M_left->_M_color == _S_black) && (!w->_M_right || w->_M_right->_M_color == _S_black)) { w->_M_color = _S_red; x = x_parent; x_parent = x_parent->_M_parent; }
        else { if (!w->_M_right || w->_M_right->_M_color == _S_black) { w->_M_left->_M_color = _S_black; w->_M_color = _S_red; rotate_right(w, root); w = x_parent->_M_right; } w->_M_color = x_parent->_M_color; x_parent->_M_color = _S_black; if (w->_M_right) w->_M_right->_M_color = _S_black; rotate_left(x_parent, root); break; }
      } else {
        _Rb_tree_node_base* w = x_parent->_M_left;
        if (w->_M_color == _S_red) { w->_M_color = _S_black; x_parent->_M_color = _S_red; rotate_right(x_parent, root); w = x_parent->_M_left; }
        if ((!w->_M_right || w->_M_right->_M_color == _S_black) && (!w->_M_left || w->_M_left->_M_color == _S_black)) { w->_M_color = _S_red; x = x_parent; x_parent = x_parent->_M_parent; }
        else { if (!w->_M_left || w->_M_left->_M_color == _S_black) { w->_M_right->_M_color = _S_black; w->_M_color = _S_red; rotate_left(w, root); w = x_parent->_M_left; } w->_M_color = x_parent->_M_color; x_parent->_M_color = _S_black; if (w->_M_left) w->_M_left->_M_color = _S_black; rotate_right(x_parent, root); break; }
      }
    }
    if (x) x->_M_color = _S_black;
  }
  return y;
}
} // namespace std

void* operator new(size_t n, const std::nothrow_t&) noexcept { return malloc(n ? n : 1); }
void* operator new[](size_t n, const std::nothrow_t&) noexcept { return malloc(n ? n : 1); }
void operator delete(void* p, const std::nothrow_t&) noexcept { free(p); }
void operator delete[](void* p, const std::nothrow_t&) noexcept { free(p); }
ACO
clang++ -target aarch64-linux-musl -O2 -fPIC -fno-exceptions -fno-rtti -std=c++20 -nostdinc -isystem "$S/cl" -isystem "$S/include" -c "$W/aco_cxx_shim.cc" -o "$W/lib/aco_cxx_shim.o"
"$W/bin/gnuar" csr "$W/lib/libcxxshim.a" "$W/lib/cxx.o" "$W/lib/libc_more.o" "$W/lib/aco_cxx_shim.o"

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
