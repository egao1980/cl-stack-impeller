#!/usr/bin/env bash
# Take the Impeller shared library for this machine (linux-amd64, linux-arm64
# or darwin-arm64) from Flutter's own CI artifact into lib/<os>-<arch>/.
# Windows: fetch-impeller.ps1, which also refreshes vendor/.
# Usage: ./scripts/fetch-impeller.sh [os-arch]
#   os-arch  another pair than this machine's, e.g. linux-arm64
# Env: DEST_DIR (optional; default lib/<os>-<arch>)
# Needs: curl, unzip, sha256sum or shasum.
#
# Impeller is not built here: see fetch-impeller.ps1, whose twin this is. The
# zip is checked against a pinned size and SHA-256 before it is opened, and the
# script stops on a mismatch. Nothing else is downloaded. The SHA-256 of each
# zip is the subject digest of the SLSA provenance published beside it
# (impeller_sdk.zip.intoto.jsonl), read 2026-12-27 before the zip was fetched.
# There is no darwin-amd64: its zip was never fetched or checked.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FLUTTER_VERSION="3.50.4"
ENGINE_SHA="9cd60c2018612c4602571f959abc20236181c996"
IMPELLER_VERSION="1.4.0"
# impeller.h with LF line ends: the same text as vendor/impeller/include, which
# came from the Windows zip with CR LF.
HEADER_SHA256="2e6a1341d8b53c4252f8649f2df28a65b84347e94f66a3d840fac0470dd0f1ae"

pair="${1:-}"
if [[ -z "$pair" ]]; then
  case "$(uname -s)" in Linux) os=linux ;; Darwin) os=darwin ;; *) os=other ;; esac
  case "$(uname -m)" in x86_64|amd64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; *) arch=other ;; esac
  pair="$os-$arch"
fi
case "$pair" in
  linux-amd64)
    platform=linux-x64 lib=libimpeller.so zip_bytes=23035443 lib_bytes=8829536
    zip_sha256=f8d5e246f190aecae7d46bf4bd8152ffd06e400295c60166f37914c40dca4d87
    lib_sha256=c4502821789a04b0d3746e2cd6cffbe34a6819c1ccb7ce795f643aabec8fee3c ;;
  linux-arm64)
    platform=linux-arm64 lib=libimpeller.so zip_bytes=22526952 lib_bytes=8384120
    zip_sha256=c761f4ff49e656ed7ce7a43b0db0a178fe3697ab195c99a27e26e4c0d4502209
    lib_sha256=e6ab2f7fec5a7d422b09b1c0b0336155cad2f81542a2c0ccde8e352b345ea0be ;;
  darwin-arm64)
    platform=darwin-arm64 lib=libimpeller.dylib zip_bytes=252237594 lib_bytes=11722608
    zip_sha256=3bf68f710df10beef3b9d90237d8a4d5b33297ce26f0102c94ca35564a9554b9
    lib_sha256=420201308a170a99d846e9eba69596de52a96a139b2cd85517203db685dc8e00 ;;
  *) echo "no Impeller library is pinned for $pair (Windows: fetch-impeller.ps1)" >&2; exit 1 ;;
esac

sha256() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
size() { wc -c < "$1" | tr -d '[:space:]'; }
check() { # file name bytes sha256
  if [[ "$(size "$1")" != "$3" || "$(sha256 "$1")" != "$4" ]]; then
    echo "$2 is not the pinned file" >&2
    echo "  expected $3 bytes $4" >&2
    echo "  got      $(size "$1") bytes $(sha256 "$1")" >&2
    return 1
  fi
}

out="${DEST_DIR:-$ROOT/lib/$pair}"
zip="$ROOT/build/impeller_sdk-$ENGINE_SHA-$platform.zip"
url="https://storage.googleapis.com/flutter_infra_release/flutter/$ENGINE_SHA/$platform/impeller_sdk.zip"
mkdir -p "$ROOT/build"
if [[ ! -f "$zip" ]]; then
  echo "==> download $url"
  curl -fsSL --retry 3 -o "$zip.part" "$url"
  mv "$zip.part" "$zip"
fi
check "$zip" "$url" "$zip_bytes" "$zip_sha256" || { rm -f "$zip"; echo "The file was deleted; nothing was unpacked." >&2; exit 1; }
echo "==> sha256 ok: $(basename "$zip") ($zip_bytes bytes)"

work="$ROOT/build/impeller-$ENGINE_SHA-$pair"
rm -rf "$work"
mkdir -p "$work"
# Only the two files used are taken out: the static library in the macOS zip is
# a gigabyte.
unzip -q "$zip" "lib/$lib" include/impeller.h -d "$work"
check "$work/lib/$lib" "$lib" "$lib_bytes" "$lib_sha256"
[[ "$(sha256 "$work/include/impeller.h")" == "$HEADER_SHA256" ]] || { echo "impeller.h is not the pinned file" >&2; exit 1; }
# The binding is generated from the vendored header: it must be the same text.
if ! diff -q <(tr -d '\r' < "$ROOT/vendor/impeller/include/impeller.h") "$work/include/impeller.h" >/dev/null; then
  echo "impeller.h differs from vendor/impeller/include/impeller.h" >&2
  exit 1
fi
echo "==> impeller.h is the vendored one, version $IMPELLER_VERSION (Flutter $FLUTTER_VERSION, engine $ENGINE_SHA)"

# Shipped as it is in the zip, byte for byte: the ELF libraries have no debug
# sections and no symbol table left, and stripping the dylib would break the
# signature arm64 needs.
echo "==> stage $lib into $out"
rm -rf "$out"
mkdir -p "$out"
cp "$work/lib/$lib" "$out/$lib"
chmod 755 "$out/$lib"

# The library must stand alone on any system of its kind.
if [[ "$pair" == linux-* ]] && command -v readelf >/dev/null; then
  needed="$(readelf -d "$out/$lib" | sed -n 's/.*(NEEDED).*\[\(.*\)\].*/\1/p')"
  echo "==> needs: $(tr '\n' ' ' <<<"$needed")"
  if grep -vE '^(lib(c|m|dl|pthread|rt)\.so\.[0-9]+|ld-linux-(x86-64|aarch64)\.so\.[0-9]+)$' <<<"$needed"; then
    echo "$lib needs a library a plain Linux may lack" >&2
    exit 1
  fi
elif [[ "$pair" == darwin-* ]] && command -v otool >/dev/null; then
  needed="$(otool -L "$out/$lib" | tail -n +3 | awk '{print $1}')"
  echo "==> needs: $(tr '\n' ' ' <<<"$needed")"
  if grep -vE '^(/System/Library/Frameworks/|/usr/lib/)' <<<"$needed"; then
    echo "$lib needs a library macOS does not have" >&2
    exit 1
  fi
fi
ls -l "$out"
echo "OK: Impeller $IMPELLER_VERSION (engine $ENGINE_SHA) -> $pair"