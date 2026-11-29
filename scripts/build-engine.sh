#!/bin/sh
set -eu
: "${ENGINE_BUILD_DIR:?set ENGINE_BUILD_DIR to a build folder outside the source tree}"
export MACOSX_DEPLOYMENT_TARGET=13.0
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
mkdir -p "$ENGINE_BUILD_DIR"
WORK=$(cd "$ENGINE_BUILD_DIR" && pwd -P)
ENGINE=$ROOT/MacLensKit/Engine
LOCK=$WORK/lock
export SDKROOT=macosx
SDK=$(xcrun --sdk macosx --show-sdk-path)
MACHINE=$(uname -m | sed 's/arm64/aarch64/')-apple-darwin
ARCHS="arm64 x86_64"
MAP="-ffile-prefix-map=$WORK=/engine"

sha() { shasum -a 256 "$1" | cut -d ' ' -f 1; }

lock() {
  until mkdir "$LOCK" 2>/dev/null; do
    HOLDER=$(cat "$LOCK/pid" 2>/dev/null || true)
    if [ -n "$HOLDER" ] && ! kill -0 "$HOLDER" 2>/dev/null; then
      if [ "$(cat "$LOCK/pid" 2>/dev/null || true)" = "$HOLDER" ]; then
        echo "build-engine: process $HOLDER stopped while it held $LOCK; taking the lock" >&2
        rm -rf "$LOCK"
      fi
    elif [ -z "$HOLDER" ] && [ -n "$(find "$LOCK" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
      echo "build-engine: $LOCK has had no holder for a minute; taking the lock" >&2
      rm -rf "$LOCK"
    else
      sleep 2
    fi
  done
  echo $$ >"$LOCK/pid"
  trap 'rm -rf "$LOCK"' EXIT
  trap 'exit 130' INT TERM
}

fetch() {
  TARBALL=$WORK/$1
  if [ ! -f "$TARBALL" ] || [ "$(sha "$TARBALL")" != "$3" ]; then
    curl -fsSL -o "$TARBALL.$$" "$2"
    mv "$TARBALL.$$" "$TARBALL"
  fi
  if [ "$(sha "$TARBALL")" != "$3" ]; then
    echo "build-engine: $TARBALL does not match SHA-256 $3" >&2
    exit 1
  fi
}

hidden() {
  LEAKS=$(nm -m "$1" | grep -v '(undefined)' | grep ' external ' | grep -v 'private external' | grep -E " _($2)" || true)
  if [ -n "$LEAKS" ]; then
    echo "build-engine: $1 exports symbols that must stay inside MacLensKit:" >&2
    echo "$LEAKS" | head -5 >&2
    exit 1
  fi
}

package() {
  xcodebuild -create-xcframework -library "$BUILD/universal/$2" -headers "$BUILD/Headers" -output "$BUILD/$1.xcframework" >"$BUILD/xcframework.log" 2>&1 \
    || { cat "$BUILD/xcframework.log" >&2; exit 1; }
  [ -d "$PRODUCT" ] || mv "$BUILD/$1.xcframework" "$PRODUCT"
  rm -rf "$BUILD"
}

place() {
  OUT=$ENGINE/$1.xcframework
  rm -rf "$OUT"
  ditto "$WORK/$2/$1.xcframework" "$OUT"
  LIBRARY=$(find "$OUT" -name "$3" | head -1)
  FOUND=$(lipo -archs "$LIBRARY")
  case $FOUND in
    "arm64 x86_64" | "x86_64 arm64") ;;
    *) echo "build-engine: expected arm64 and x86_64 in $LIBRARY, found $FOUND" >&2; exit 1 ;;
  esac
  echo "$2: $FOUND, $(wc -c <"$LIBRARY" | tr -d ' ') bytes, $OUT"
}

libraw() {
  PRODUCT=$WORK/LibRaw-0.22.3/LibRaw.xcframework
  [ -d "$PRODUCT" ] && return
  fetch LibRaw-0.22.3.tar.gz https://www.libraw.org/data/LibRaw-0.22.3.tar.gz \
    789f3c33466210a1a0907f747a97c715d21bbf4af712f257fcbbd90111b227e4
  BUILD=$WORK/LibRaw-0.22.3/build-$$
  rm -rf "$BUILD"
  mkdir -p "$BUILD/src" "$BUILD/universal" "$BUILD/Headers/LibRaw"
  tar -xzf "$TARBALL" -C "$BUILD/src"
  SRC=$BUILD/src/LibRaw-0.22.3
  for ARCH in $ARCHS; do
    TRIPLE=$(echo "$ARCH" | sed 's/arm64/aarch64/')-apple-darwin
    FLAGS="-arch $ARCH -mmacosx-version-min=13.0 -isysroot $SDK"
    mkdir -p "$BUILD/$ARCH"
    (
      cd "$BUILD/$ARCH"
      CC="clang $FLAGS" CXX="clang++ $FLAGS" CPPFLAGS="" LDFLAGS="" \
        CFLAGS="-O2 -fvisibility=hidden $MAP" CXXFLAGS="-O2 -fvisibility=hidden -fvisibility-inlines-hidden $MAP" \
        "$SRC/configure" --host="$TRIPLE" --build="$MACHINE" --disable-openmp --disable-jpeg --disable-zlib \
        --disable-lcms --disable-examples --disable-shared --enable-static --disable-dependency-tracking \
        >"$BUILD/configure-$ARCH.log" 2>&1
      make -j4 V=1 lib/libraw.la >"$BUILD/make-$ARCH.log" 2>&1
    ) || { echo "build-engine: the LibRaw $ARCH build failed; logs in $BUILD" >&2; exit 1; }
    if grep -q LIBRAW_NOTHREADS "$BUILD/make-$ARCH.log"; then
      echo "build-engine: LIBRAW_NOTHREADS must stay undefined, because MacLens decodes several pictures at once and that flag shares decoder state between them" >&2
      exit 1
    fi
    if nm "$BUILD/$ARCH/lib/.libs/libraw.a" 2>/dev/null | grep -qE ' _(omp_|GOMP_|__kmpc)'; then
      echo "build-engine: the LibRaw $ARCH library links OpenMP" >&2
      exit 1
    fi
  done
  lipo -create "$BUILD/arm64/lib/.libs/libraw.a" "$BUILD/x86_64/lib/.libs/libraw.a" -output "$BUILD/universal/libraw.a"
  cp "$SRC"/libraw/*.h "$BUILD/Headers/LibRaw/"
  printf 'module LibRaw {\n    header "libraw.h"\n    export *\n}\n' >"$BUILD/Headers/LibRaw/module.modulemap"
  package LibRaw libraw.a
}

webp() {
  PRODUCT=$WORK/libwebp-1.6.0/WebP.xcframework
  [ -d "$PRODUCT" ] && return
  fetch libwebp-1.6.0.tar.gz https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-1.6.0.tar.gz \
    e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564
  BUILD=$WORK/libwebp-1.6.0/build-$$
  rm -rf "$BUILD"
  mkdir -p "$BUILD/src" "$BUILD/universal" "$BUILD/Headers/WebP"
  tar -xzf "$TARBALL" -C "$BUILD/src"
  SRC=$BUILD/src/libwebp-1.6.0
  for ARCH in $ARCHS; do
    TRIPLE=$(echo "$ARCH" | sed 's/arm64/aarch64/')-apple-darwin
    mkdir -p "$BUILD/$ARCH"
    (
      cd "$BUILD/$ARCH"
      CC="clang -arch $ARCH -mmacosx-version-min=13.0 -isysroot $SDK" CPPFLAGS="" LDFLAGS="" \
        CFLAGS="-O2 -fvisibility=hidden -DWEBP_EXTERN=extern $MAP" \
        "$SRC/configure" --host="$TRIPLE" --build="$MACHINE" --disable-shared --enable-static --disable-dependency-tracking \
        --disable-libwebpdemux --disable-png --disable-jpeg --disable-tiff --disable-gif --disable-gl --disable-sdl --disable-wic \
        >"$BUILD/configure-$ARCH.log" 2>&1
      make -j4 V=1 -C sharpyuv >"$BUILD/make-$ARCH.log" 2>&1
      make -j4 V=1 -C src >>"$BUILD/make-$ARCH.log" 2>&1
    ) || { echo "build-engine: the libwebp $ARCH build failed; logs in $BUILD" >&2; exit 1; }
    libtool -static -o "$BUILD/$ARCH/libwebp-all.a" \
      "$BUILD/$ARCH/src/.libs/libwebp.a" "$BUILD/$ARCH/src/mux/.libs/libwebpmux.a" "$BUILD/$ARCH/sharpyuv/.libs/libsharpyuv.a"
  done
  lipo -create "$BUILD/arm64/libwebp-all.a" "$BUILD/x86_64/libwebp-all.a" -output "$BUILD/universal/libwebp.a"
  hidden "$BUILD/universal/libwebp.a" 'WebP|VP8|SharpYuv'
  cp "$SRC"/src/webp/encode.h "$SRC"/src/webp/mux.h "$SRC"/src/webp/mux_types.h "$SRC"/src/webp/types.h "$BUILD/Headers/WebP/"
  printf 'module WebP {\n    header "encode.h"\n    header "mux.h"\n    export *\n}\n' >"$BUILD/Headers/WebP/module.modulemap"
  package WebP libwebp.a
}

cmake_tool() {
  CMAKE=$WORK/cmake-4.4.5/CMake.app/Contents/bin/cmake
  [ -x "$CMAKE" ] && return
  fetch cmake-4.4.5-macos-universal.tar.gz https://github.com/Kitware/CMake/releases/download/v4.4.5/cmake-4.4.5-macos-universal.tar.gz \
    679e77a96b9ef9484cc6c1445255fc4f84206b48a65420efbedf16bdab55fbff
  rm -rf "$WORK/cmake-4.4.5.$$"
  mkdir -p "$WORK/cmake-4.4.5.$$"
  tar -xzf "$TARBALL" -C "$WORK/cmake-4.4.5.$$" --strip-components 1
  rm -rf "$WORK/cmake-4.4.5"
  mv "$WORK/cmake-4.4.5.$$" "$WORK/cmake-4.4.5"
}

nasm_tool() {
  NASM=$WORK/nasm-3.02/nasm
  [ -x "$NASM" ] && return
  fetch nasm-3.02.tar.xz https://www.nasm.us/pub/nasm/releasebuilds/3.02/nasm-3.02.tar.xz \
    87336eba53b4acfe917424ab5d500d2b0054d9f5148d35c2273ccf2cfb712f0d
  BUILD=$WORK/nasm-3.02.$$
  rm -rf "$BUILD"
  mkdir -p "$BUILD"
  tar -xJf "$TARBALL" -C "$BUILD"
  (
    cd "$BUILD/nasm-3.02"
    CC="clang -isysroot $SDK" CFLAGS="-O2" ./configure --disable-dependency-tracking >"$BUILD/configure.log" 2>&1
    make -j4 nasm >"$BUILD/make.log" 2>&1
  ) || { echo "build-engine: the NASM 3.02 build failed; logs in $BUILD" >&2; exit 1; }
  mkdir -p "$WORK/nasm-3.02"
  mv "$BUILD/nasm-3.02/nasm" "$NASM"
  rm -rf "$BUILD"
}

turbojpeg() {
  PRODUCT=$WORK/libjpeg-turbo-3.2.1/TurboJPEG.xcframework
  [ -d "$PRODUCT" ] && return
  cmake_tool
  nasm_tool
  fetch libjpeg-turbo-3.2.1.tar.gz https://github.com/libjpeg-turbo/libjpeg-turbo/releases/download/3.2.1/libjpeg-turbo-3.2.1.tar.gz \
    c27ad72a68da151177929aa969ae773a2da5ac2af9ce946079314fdac8cece7f
  BUILD=$WORK/libjpeg-turbo-3.2.1/build-$$
  rm -rf "$BUILD"
  mkdir -p "$BUILD/src" "$BUILD/universal" "$BUILD/Headers/TurboJPEG"
  tar -xzf "$TARBALL" -C "$BUILD/src"
  SRC=$BUILD/src/libjpeg-turbo-3.2.1
  for ARCH in $ARCHS; do
    mkdir -p "$BUILD/$ARCH"
    (
      cd "$BUILD/$ARCH"
      "$CMAKE" -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER="$(xcrun --find clang)" \
        -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES="$ARCH" -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
        -DCMAKE_C_FLAGS="-fvisibility=hidden $MAP" -DCMAKE_ASM_NASM_COMPILER="$NASM" \
        -DCMAKE_ASM_NASM_FLAGS='--pragma "macho build_version macos,13,0"' \
        -DENABLE_SHARED=0 -DENABLE_STATIC=1 -DWITH_TURBOJPEG=1 -DWITH_TOOLS=0 -DWITH_TESTS=0 -DREQUIRE_SIMD=1 \
        "$SRC" >"$BUILD/configure-$ARCH.log" 2>&1
      "$CMAKE" --build . --target turbojpeg-static -j4 -- VERBOSE=1 >"$BUILD/make-$ARCH.log" 2>&1
    ) || { echo "build-engine: the libjpeg-turbo $ARCH build failed; logs in $BUILD" >&2; exit 1; }
    nm -m "$BUILD/$ARCH/libturbojpeg.a" | grep -q ' _jsimd_' || { echo "build-engine: the libjpeg-turbo $ARCH build has no SIMD code" >&2; exit 1; }
    printf 'extern void *tjInitCompress(void);\nint main(void) { return tjInitCompress() == 0; }\n' >"$BUILD/link-$ARCH.c"
    LINK=$(clang -arch "$ARCH" -mmacosx-version-min=13.0 -isysroot "$SDK" "$BUILD/link-$ARCH.c" -Xlinker -force_load -Xlinker "$BUILD/$ARCH/libturbojpeg.a" -o "$BUILD/link-$ARCH" 2>&1) \
      && [ -z "$LINK" ] || { echo "build-engine: linking the libjpeg-turbo $ARCH archive prints:" >&2; echo "$LINK" | head -5 >&2; exit 1; }
  done
  lipo -create "$BUILD/arm64/libturbojpeg.a" "$BUILD/x86_64/libturbojpeg.a" -output "$BUILD/universal/libturbojpeg.a"
  hidden "$BUILD/universal/libturbojpeg.a" 'tj|jpeg_|jsimd'
  cp "$SRC/src/turbojpeg.h" "$BUILD/Headers/TurboJPEG/"
  printf 'module TurboJPEG {\n    header "turbojpeg.h"\n    export *\n}\n' >"$BUILD/Headers/TurboJPEG/module.modulemap"
  package TurboJPEG libturbojpeg.a
}

jxl() {
  PRODUCT=$WORK/libjxl-0.12.0/JXL.xcframework
  [ -d "$PRODUCT" ] && return
  cmake_tool
  BUILD=$WORK/libjxl-0.12.0/build-$$
  rm -rf "$BUILD"
  mkdir -p "$BUILD/src" "$BUILD/universal" "$BUILD/Headers/jxl"
  fetch libjxl-0.12.0.tar.gz https://github.com/libjxl/libjxl/archive/refs/tags/v0.12.0.tar.gz \
    03e9be69a30be4011f559da75328b6d7cea8ad921fabfbd551ce10bf45cdc992
  tar -xzf "$TARBALL" -C "$BUILD/src"
  SRC=$BUILD/src/libjxl-0.12.0
  fetch brotli-028fb5a2.tar.gz https://github.com/google/brotli/archive/028fb5a23661f123017c060daa546b55cf4bde29.tar.gz \
    0afe09a53c8bad9861c8dd1fc1284308d54f19d2979ba3541cfdcc9b05fe360f
  tar -xzf "$TARBALL" -C "$SRC/third_party/brotli" --strip-components 1
  fetch highway-457c8917.tar.gz https://github.com/google/highway/archive/457c891775a7397bdb0376bb1031e6e027af1c48.tar.gz \
    5124b0501c98d9930dbb065bfa1a5bbbd59ce0f12facb7e1e33aaef01a5f1f1a
  tar -xzf "$TARBALL" -C "$SRC/third_party/highway" --strip-components 1
  fetch skcms-96d9171c.tar.gz https://github.com/google/skcms/archive/96d9171c94b937a1b5f0293de7309ac16311b722.tar.gz \
    9bb4b5bba0b7c04f6c2bce9ff713d61e23c9a20c4945161ae16290498ad74627
  tar -xzf "$TARBALL" -C "$SRC/third_party/skcms" --strip-components 1
  PARTS="lib/libjxl.a lib/libjxl_cms.a lib/libjxl_threads.a third_party/brotli/libbrotlienc.a third_party/brotli/libbrotlidec.a third_party/brotli/libbrotlicommon.a third_party/highway/libhwy.a"
  for ARCH in $ARCHS; do
    mkdir -p "$BUILD/$ARCH"
    (
      cd "$BUILD/$ARCH"
      "$CMAKE" -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER="$(xcrun --find clang)" -DCMAKE_CXX_COMPILER="$(xcrun --find clang++)" \
        -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES="$ARCH" -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
        -DCMAKE_C_FLAGS="-fvisibility=hidden $MAP" -DCMAKE_CXX_FLAGS="-fvisibility=hidden -fvisibility-inlines-hidden $MAP" \
        -DCMAKE_DISABLE_FIND_PACKAGE_PNG=ON \
        -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF -DJPEGXL_ENABLE_TOOLS=OFF -DJPEGXL_ENABLE_EXAMPLES=OFF \
        -DJPEGXL_ENABLE_BENCHMARK=OFF -DJPEGXL_ENABLE_MANPAGES=OFF -DJPEGXL_ENABLE_DOXYGEN=OFF -DJPEGXL_ENABLE_SJPEG=OFF \
        -DJPEGXL_ENABLE_OPENEXR=OFF -DJPEGXL_ENABLE_JNI=OFF -DJPEGXL_ENABLE_FUZZERS=OFF -DJPEGXL_BUNDLE_LIBPNG=OFF \
        -DJPEGXL_ENABLE_SKCMS=ON \
        "$SRC" >"$BUILD/configure-$ARCH.log" 2>&1
      "$CMAKE" --build . --target jxl jxl_threads -j8 -- VERBOSE=1 >"$BUILD/make-$ARCH.log" 2>&1
    ) || { echo "build-engine: the libjxl $ARCH build failed; logs in $BUILD" >&2; exit 1; }
    set --
    for PART in $PARTS; do
      set -- "$@" "$BUILD/$ARCH/$PART"
    done
    libtool -static -o "$BUILD/$ARCH/libjxl-all.a" "$@"
  done
  lipo -create "$BUILD/arm64/libjxl-all.a" "$BUILD/x86_64/libjxl-all.a" -output "$BUILD/universal/libjxl.a"
  hidden "$BUILD/universal/libjxl.a" 'Jxl|Brotli|skcms|_Z.*3(hwy|jxl)'
  cp "$SRC"/lib/include/jxl/*.h "$BUILD"/arm64/lib/include/jxl/*.h "$BUILD/Headers/jxl/"
  printf 'module JXL {\n    header "encode.h"\n    header "decode.h"\n    header "resizable_parallel_runner.h"\n    export *\n}\n' >"$BUILD/Headers/jxl/module.modulemap"
  package JXL libjxl.a
}

lock
libraw
webp
turbojpeg
jxl
place LibRaw LibRaw-0.22.3 libraw.a
place WebP libwebp-1.6.0 libwebp.a
place TurboJPEG libjpeg-turbo-3.2.1 libturbojpeg.a
place JXL libjxl-0.12.0 libjxl.a
