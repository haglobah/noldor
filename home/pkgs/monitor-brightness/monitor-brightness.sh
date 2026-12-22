case "${1:-}" in
  up) delta=+ ;;
  down) delta=- ;;
  *) echo 'Usage: monitor-brightness up|down (10-point steps)' >&2; exit 2 ;;
esac

export LC_ALL=C
# Serialize key repeats so relative updates cannot race each other.
exec 9>"${XDG_RUNTIME_DIR:?No desktop runtime directory}/monitor-brightness.lock"
flock 9

sysfs_root=${MONITOR_BRIGHTNESS_SYSFS_ROOT:-/sys}

changed=0
failed=0

# asdbctl detects supported Apple Studio Displays over USB itself.
if apple_error=$(asdbctl "$1" --step 10 2>&1); then
  changed=1
fi

# Address DDC only to connected external monitors, never `ddcutil detect`:
# probing every bus sends DDC/CI to the Studio Display, which has none, and
# its Thunderbolt DP receiver answers by dropping the video link.
#
# Each monitor gets its candidate buses in order, and the first one that
# takes the command wins: the connector's own I2C adapters first (a DP
# connector's AUX channel, or the DP-MST port behind a dock or hub, both
# registered under the connector), then the adapter its ddc link names (HDMI
# and DVI; on DP that is the GPU's hardware bus, which usually reaches
# nothing). Globs, not find: /sys/class/drm/card*-* are symlinks, and find
# does not descend a starting point that is a symlink.
ddc_error=''
for connector in "$sysfs_root"/class/drm/card*-*; do
  [[ "$(cat "$connector/status" 2>/dev/null)" == connected ]] || continue
  name=${connector##*/}
  [[ "$name" == *-eDP-* || "$name" == *-LVDS-* || "$name" == *-DSI-* ]] && continue
  # EDID bytes 8-9 pack the PNP vendor ID; 06 10 is APP (Apple).
  vendor=$(od -An -tx1 -j8 -N2 "$connector/edid" 2>/dev/null | tr -d ' ')
  [[ "$vendor" == 0610 ]] && continue

  buses=()
  for adapter in "$connector"/i2c-*; do
    [[ -e "$adapter" ]] && buses+=("${adapter##*/i2c-}")
  done
  if [[ -L "$connector/ddc" ]]; then
    ddc=$(basename "$(readlink "$connector/ddc")")
    buses+=("${ddc#i2c-}")
  fi

  done_here=0
  errors=''
  for bus in "${buses[@]}"; do
    if output=$(ddcutil --bus "$bus" setvcp 10 "$delta" 10 2>&1); then
      done_here=1
      break
    fi
    errors+="  bus $bus: $output"$'\n'
  done
  if (( done_here )); then
    changed=1
  else
    failed=1
    [[ -n "$errors" ]] || errors=$'  no I2C bus found\n'
    ddc_error+="$name:"$'\n'"$errors"
  fi
done
if (( changed && !failed )); then
  exit 0
fi

message='Could not adjust brightness on one or more monitors.'
# The monitor answered on the bus (its EDID reads) but not to DDC/CI: on most
# monitors that is a menu setting, off by default on some.
if [[ "$ddc_error" == *'DDC communication failed'* ]]; then
  message+=' Turn on DDC/CI in the monitor'"'"'s on-screen menu (Dell: Menu → Others → DDC/CI).'
elif [[ "$ddc_error" == *'ermission denied'* ]]; then
  message+=' No access to /dev/i2c-*: is hardware.i2c enabled and the user logged in again since?'
elif [[ -z "$ddc_error" && "$apple_error" == *"No Apple Studio Display found"* ]]; then
  message+=' No external monitor with DDC/CI or Apple Studio Display is connected.'
fi
printf '%s\nApple: %s\nDDC:\n%s' "$message" "$apple_error" "$ddc_error" >&2
notify-send --urgency=critical 'Monitor brightness' "$message" || true
exit 1
