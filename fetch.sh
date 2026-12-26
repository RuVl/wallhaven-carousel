# shellcheck shell=sh
# Sourced by download.sh and preview-cache.sh.

# An error page or an empty answer with status 200 is not a wallpaper.
is_image() {
    [ -s "$1" ] || return 1
    case "$(od -An -tx1 -N1 -- "$1" | tr -d ' ')" in
        3c|7b|0a|0d|20) return 1 ;; # "<", "{" or a blank
    esac
}

# Ends process $1 once file $2 hasn't grown for $3 seconds.
watch_stall() {
    size=0
    quiet=0
    while [ "$quiet" -lt "$3" ]; do
        sleep 2
        now=$(stat -c %s -- "$2" 2>/dev/null) || now=0
        if [ "$now" = "$size" ]; then
            quiet=$((quiet + 2))
        else
            size=$now
            quiet=0
        fi
    done
    kill "$1"
}

# Usage: fetch_image URL PART USER_AGENT SECONDS TRIES
# All tries share one time limit: each starts from zero, so cutting a slow one
# short would never let it finish. One that stands still is given up sooner.
# On exit the caller has to run stop_fetch and remove PART.
downloader=
watcher=
fetch_image() {
    end=$(($(date +%s) + $4))
    try=$5
    while [ "$try" -gt 0 ]; do
        left=$((end - $(date +%s)))
        [ "$left" -gt 0 ] || return 1
        rm -f -- "$2"
        dms dl --connect-timeout 10 --timeout "$left" --user-agent "$3" -o "$2" "$1" >/dev/null 2>&1 &
        downloader=$!
        watch_stall "$downloader" "$2" "${FETCH_STALL:-30}" >/dev/null 2>&1 &
        watcher=$!
        code=0
        wait "$downloader" || code=$?
        downloader=
        stop_fetch
        [ "$code" -eq 0 ] && is_image "$2" && return 0
        try=$((try - 1))
        [ "$try" -eq 0 ] || sleep 1
    done
    return 1
}

stop_fetch() {
    [ -z "$downloader" ] || kill "$downloader" 2>/dev/null
    [ -z "$watcher" ] || kill "$watcher" 2>/dev/null
    downloader=
    watcher=
}
