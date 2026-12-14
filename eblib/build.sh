#!/bin/sh
# EB ライブラリ (コトノコ用に修正済み) を arm64 + x86_64 のユニバーサル静的ライブラリとしてビルドする．
# 生成物: eblib/eb-4.4.3/eb/.libs/libeb.a (Xcode プロジェクトはこれをリンクする)
set -eu

cd "$(dirname "$0")/eb-4.4.3"

ARCHS="-arch arm64 -arch x86_64"
MIN="-mmacosx-version-min=12.0"

if [ ! -f Makefile ] || [ configure -nt Makefile ]; then
    ./configure --disable-shared --enable-static --disable-nls \
        CFLAGS="$ARCHS $MIN -O2" LDFLAGS="$ARCHS $MIN"
fi

make -C eb -j"$(sysctl -n hw.ncpu)"

lipo -info eb/.libs/libeb.a
