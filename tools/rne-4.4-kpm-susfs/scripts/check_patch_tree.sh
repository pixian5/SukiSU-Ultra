#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "PATCH GUARD FAILED: usage: check_patch_tree.sh <source-tree> <patch-file>" >&2
    exit 1
fi

SRC="$1"
PATCHFILE="$2"
PATCH_SHA256="$(shasum -a 256 "$PATCHFILE" | awk '{print $1}')"
if [ ! -f "$SRC/.repro_patch_sha256" ]; then
    echo "PATCH GUARD FAILED: cached source has no patch fingerprint; remove $SRC and rerun" >&2
    exit 1
fi
CACHED_PATCH_SHA256="$(cat "$SRC/.repro_patch_sha256")"
if [ "$CACHED_PATCH_SHA256" != "$PATCH_SHA256" ]; then
    echo "PATCH GUARD FAILED: cached source patch fingerprint differs; remove $SRC and rerun" >&2
    exit 1
fi

FALLBACK_C="$SRC/drivers/kernelsu/extension/dynamic_sig_fallback.c"
FIND_OUTPUT="$(mktemp "${TMPDIR:-/tmp}/rne-patch-guard.XXXXXX")"
trap 'rm -f "$FIND_OUTPUT"' EXIT HUP INT TERM

if ! find "$SRC" \( -name '*.rej' -o -name '*.orig' \) -print > "$FIND_OUTPUT"; then
    echo "PATCH GUARD FAILED: unable to scan source tree for .rej/.orig files" >&2
    exit 1
fi
if [ -s "$FIND_OUTPUT" ]; then
    echo "PATCH GUARD FAILED: patch left reject/original files:" >&2
    cat "$FIND_OUTPUT" >&2
    exit 1
fi

if [ ! -f "$FALLBACK_C" ]; then
    echo "PATCH GUARD FAILED: missing $FALLBACK_C" >&2
    exit 1
fi
for guard in \
    'void __init ksu_sig_fallback_init(void)' \
    'void __exit ksu_sig_fallback_exit(void)' \
    'candidate_path'; do
    if ! grep -Fq "$guard" "$FALLBACK_C"; then
        echo "PATCH GUARD FAILED: missing in dynamic_sig_fallback.c: $guard" >&2
        exit 1
    fi
done
