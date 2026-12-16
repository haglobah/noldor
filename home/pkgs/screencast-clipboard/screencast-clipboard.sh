# Puts every finished GNOME screencast into the clipboard as a file.
# GStreamer keeps the recording open while it runs, so its close ends it.
dir=${1:-$HOME/Videos/Screencasts}
mkdir -p "$dir"

inotifywait --monitor --quiet --event close_write --format '%w%f' "$dir" |
  while IFS= read -r file; do
    case $file in
      *.webm | *.mp4) ;;
      *) continue ;;
    esac
    # A pipeline that failed to start leaves an empty file or none.
    [ -s "$file" ] || continue
    uri=$(jq -rn --arg file "$file" '"file://" + ($file | split("/") | map(@uri) | join("/"))')
    printf '%s\r\n' "$uri" | wl-copy --type text/uri-list || echo "could not copy $file" >&2
  done
