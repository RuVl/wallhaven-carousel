#!/bin/sh
# Downloads one wallpaper to PATH. It is written to PATH.part and renamed when
# complete, so the folder never shows half a file.
# Arguments are passed separately by QML; paths and URLs are never shell code.
# COPY is an already fetched original, used instead if it is there.
if [ "$#" -lt 4 ] || [ "$#" -gt 5 ]; then
    echo 'Usage: download.sh PATH URL USER_AGENT SECONDS [COPY]' >&2
    exit 2
fi
case "$4" in
    ''|*[!0-9]*) exit 2 ;;
esac

# shellcheck source=fetch.sh
. "$(dirname -- "$0")/fetch.sh"

part="$1.part"
mkdir -p -- "$(dirname -- "$1")" || exit 1
trap 'stop_fetch; rm -f -- "$part"' 0
trap 'exit 1' 1 2 15

if [ -n "${5-}" ] && is_image "$5" && cp -- "$5" "$part"; then
    mv -- "$part" "$1" && exit 0
fi

fetch_image "$2" "$part" "$3" "$4" 3 && mv -- "$part" "$1"
