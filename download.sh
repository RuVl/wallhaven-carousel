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

# An error page or an empty answer with status 200 is not a wallpaper.
is_image() {
    [ -s "$1" ] || return 1
    case "$(od -An -tx1 -N1 -- "$1" | tr -d ' ')" in
        3c|7b|0a|0d|20) return 1 ;; # "<", "{" or a blank
    esac
}

part="$1.part"
mkdir -p -- "$(dirname -- "$1")" || exit 1
trap 'rm -f -- "$part"' 0
trap 'exit 1' 1 2 15

if [ -n "${5-}" ] && is_image "$5" && cp -- "$5" "$part"; then
    mv -- "$part" "$1" && exit 0
fi

# Up to three tries share one time limit. A slow download can use all of it:
# every try starts from zero, so cutting it short would never let it finish.
end=$(($(date +%s) + $4))
for attempt in 1 2 3; do
    left=$((end - $(date +%s)))
    [ "$left" -gt 0 ] || break
    if dms dl --connect-timeout 10 --timeout "$left" --user-agent "$3" \
        -o "$part" "$2" >/dev/null 2>&1 && is_image "$part"; then
        mv -- "$part" "$1" && exit 0
    fi
    [ "$attempt" -eq 3 ] || sleep 1
done
exit 1
