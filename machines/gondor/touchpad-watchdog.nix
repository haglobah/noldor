# Brings the touchpad back when it drops off its I2C bus.
#
# Every few weeks the touchpad (PIXA3854, an I2C HID device) starts sending
# garbage ("incomplete report (31/65311)") or stops acknowledging (-121, -110),
# mid-session or on resume. A warm reboot doesn't power-cycle it, so it can stay
# dead across restarts with the device present but no driver bound. Rebinding
# i2c_hid_acpi brings it back. It can also wedge silently: driver bound, no
# errors, but its interrupt line stuck asserted (~10,000 IRQs/s of empty
# reports). This rebinds when the device is unbound, when the kernel logs one
# of those errors, or when the interrupt rate stays far above what touches
# produce, with a cooldown so one burst of errors causes one reset.
{ pkgs, ... }:
let
  watchdog = pkgs.writeShellApplication {
    name = "touchpad-watchdog";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.systemd
    ];
    text = ''
      dev=i2c-PIXA3854:00
      drv=/sys/bus/i2c/drivers/i2c_hid_acpi
      cooldown=30
      last_reset=0

      reset() {
        local now
        now=$(date +%s)
        (( now - last_reset >= cooldown )) || return 0
        last_reset=$now
        echo "Touchpad: $1; rebinding $dev"
        [[ -e /sys/bus/i2c/devices/$dev/driver ]] && { echo "$dev" > "$drv/unbind" || true; }
        sleep 1
        echo "$dev" > "$drv/bind" || true
        sleep 2
        if [[ -e /sys/bus/i2c/devices/$dev/driver ]]; then
          echo "Touchpad: driver bound again"
        else
          echo "Touchpad: bind failed; it may need a full power-off"
        fi
      }

      # Sums the touchpad's interrupt count over all CPUs.
      irq_count() {
        awk '/PIXA3854/ { s = 0; for (i = 2; i <= NF && $i ~ /^[0-9]+$/; i++) s += $i; print s }' /proc/interrupts
      }

      storm_limit=2000 # interrupts/s; real touches report at ~100-200/s
      last_check=$(date +%s)
      last_irqs=$(irq_count)

      # Lines time out every 10s so the periodic checks also run while the log is quiet.
      journalctl -k -f -n0 -o cat | while true; do
        if IFS= read -r -t 10 line; then
          if [[ "$line" == *"$dev: "* ]] && [[ "$line" =~ incomplete\ report|failed\ to\ (set\ a\ report|change\ power\ setting|resume) ]]; then
            reset "kernel reported: ''${line#*"$dev: "}"
          fi
        elif (( $? <= 128 )); then
          exit 1 # journalctl went away; let systemd restart us
        fi
        if [[ -e /sys/bus/i2c/devices/$dev && ! -e /sys/bus/i2c/devices/$dev/driver ]]; then
          reset "present but no driver bound"
        fi
        now=$(date +%s)
        if (( now - last_check >= 10 )); then
          irqs=$(irq_count)
          if [[ -n "$irqs" && -n "$last_irqs" ]] && (( irqs >= last_irqs )); then
            rate=$(( (irqs - last_irqs) / (now - last_check) ))
            if (( rate > storm_limit )); then reset "interrupt storm, $rate/s"; fi
          fi
          last_check=$(date +%s)
          last_irqs=$(irq_count)
        fi
      done
    '';
  };
in
{
  systemd.services.touchpad-watchdog = {
    description = "Rebind the touchpad driver when the touchpad drops off I2C";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${watchdog}/bin/touchpad-watchdog";
      Restart = "always";
      RestartSec = 10;
    };
  };
}
