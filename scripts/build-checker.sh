#!/bin/bash
# Build a private ntfsck that needs only libc, so system updates cannot break it.
set -euo pipefail
out=$(realpath -m "${1:?usage: build-checker.sh OUTPUT}")
url=https://api.github.com/repos/ntfsprogs-plus/ntfsprogs-plus/tarball/refs/tags/1.0.0
sum=28f24aa673a81bf84d339cd0842dc7afd571bfa5345b6554fe3760ed6a71e343
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
if [[ -n ${NTFSPROGS_TARBALL:-} ]]; then cp "$NTFSPROGS_TARBALL" "$work/src.tar.gz"; else curl -fsSL "$url" -o "$work/src.tar.gz"; fi
echo "$sum  $work/src.tar.gz" | sha256sum -c --quiet -
mkdir "$work/src"; tar -xzf "$work/src.tar.gz" -C "$work/src" --strip-components=1
cd "$work/src"
# configure.ac names a libgcrypt macro even though encryption support is off. Define it, so libgcrypt is not needed.
mkdir -p m4; echo 'AC_DEFUN([AM_PATH_LIBGCRYPT], [$3])' >m4/no-libgcrypt.m4
{ ./autogen.sh && ./configure --disable-shared --enable-static --disable-crypto --without-hd --without-uuid --disable-ldconfig \
  && make -j"$(nproc)"; } >"$work/log" 2>&1 || { tail -30 "$work/log"; exit 1; }
mkdir -p "$(dirname "$out")"
install -m755 src/ntfsck "$out"
ldd "$out"
