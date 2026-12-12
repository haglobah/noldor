# Records why the laptop sometimes won't charge, and tries a driver reload.
#
# On Dec 8, 10 and 11, 2026 the battery kept discharging in the evening after
# a wake from suspend, away from the Studio Display, with a USB-C hub attached
# (and, as far as remembered, a charger). The kernel logged no charger attach
# (the display's attach logs "UCSI_GET_PDOS failed (-95)"; these evenings had
# only "unknown error 256"). On Dec 12 the hub wasn't even enumerated after
# the wake. A reboot brought charging back; so did plugging into the display,
# without a reboot. Whether a charger is taken is decided by the EC and its PD
# controllers, and their log was not kept.
#
# This keeps the EC console in the journal (journalctl -t ec-console), logs
# every change of battery, charger and USB-C port state (journalctl -u
# charge-watchdog), with the EC's own view of the ports at each wake, and when
# the battery discharges for two minutes while something is attached to a
# USB-C port, reloads ucsi_acpi (which resets the EC's UCSI side) once and logs
# whether charging came back. A hub or phone on battery triggers that too; the
# reload is harmless then.
# Remove this module once the fault is understood.
{ pkgs, ... }:
let
  watchdog = pkgs.writeShellApplication {
    name = "charge-watchdog";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.kmod
      pkgs.framework-tool
    ];
    text = ''
      psy=/sys/class/power_supply
      # Seconds discharging with a USB-C partner attached before the reload.
      grace=120

      read_attr() { cat "$1" 2>/dev/null || echo "?"; }

      # The bracketed word of e.g. "source [sink]".
      selected() {
        local value
        value=$(read_attr "$1")
        [[ "$value" == *"["* ]] || { echo "$value"; return; }
        value=''${value#*[}
        echo "''${value%%]*}"
      }

      partner_attached() {
        local partner
        for partner in /sys/class/typec/port*-partner; do
          [[ -e "$partner" ]] && return 0
        done
        return 1
      }

      # One line that changes when the charging situation does: the battery
      # level only in steps of 5%, no currents.
      state() {
        local out capacity supply port
        capacity=$(read_attr $psy/BAT1/capacity)
        [[ "$capacity" =~ ^[0-9]+$ ]] && capacity=$(( capacity / 5 * 5 ))
        out="battery=$(read_attr $psy/BAT1/status)/$capacity% ac=$(read_attr $psy/ACAD/online)"
        for supply in "$psy"/ucsi-source-psy-*; do
          [[ -e "$supply" ]] || continue
          out+=" ''${supply##*:}=$(read_attr "$supply/online")"
          out+=":$(( $(read_attr "$supply/voltage_max") / 1000000 ))V"
          out+="/$(( $(read_attr "$supply/current_max") / 1000 ))mA"
        done
        for port in /sys/class/typec/port?; do
          [[ -e "$port" ]] || continue
          out+=" ''${port##*/}=$(selected "$port/power_role")"
          out+="/$(read_attr "$port/power_operation_mode")"
          [[ -e "$port-partner" ]] && out+="+partner"
        done
        echo "$out"
      }

      # What the EC and the PD controllers say, bypassing the kernel's UCSI view.
      dump() {
        local flag
        echo "--- EC view ($1); battery $(read_attr $psy/BAT1/capacity)%, $(( $(read_attr $psy/BAT1/current_now) / 1000 )) mA"
        for flag in --power --pdports --pd-info; do
          timeout 20 framework_tool "$flag" 2>&1 || echo "framework_tool $flag failed"
        done
        echo "--- end ($1)"
      }

      reload_ucsi() {
        dump "stuck, before reload"
        echo "Discharging for ''${grace}s with a USB-C partner attached; reloading ucsi_acpi"
        modprobe -r ucsi_acpi || echo "modprobe -r ucsi_acpi failed"
        sleep 2
        modprobe ucsi_acpi || echo "modprobe ucsi_acpi failed"
        sleep 30
        echo "After reload: $(state)"
        if [[ "$(read_attr $psy/BAT1/status)" == Discharging ]]; then
          echo "Reload did not bring charging back"
        else
          echo "Reload brought charging back"
        fi
        dump "after reload"
      }

      last_state=""
      last_tick=$(date +%s)
      discharging_since=""
      tried=""
      dump "start"
      while sleep 10; do
        now=$(date +%s)
        if (( now - last_tick > 60 )); then
          echo "Woke after $(( now - last_tick ))s"
          # Count the grace period in time awake.
          discharging_since=""
          sleep 15 # let the ports settle
          dump "after wake"
          now=$(date +%s)
        fi
        last_tick=$now

        current=$(state)
        if [[ "$current" != "$last_state" ]]; then
          echo "$current"
          last_state=$current
        fi

        if [[ "$(read_attr $psy/BAT1/status)" == Discharging ]] && partner_attached; then
          [[ -n "$discharging_since" ]] || discharging_since=$now
          if [[ -z "$tried" ]] && (( now - discharging_since >= grace )); then
            tried=1
            reload_ucsi
            last_tick=$(date +%s)
          fi
        else
          discharging_since=""
          tried=""
        fi
      done
    '';
  };
in
{
  systemd.services.charge-watchdog = {
    description = "Log charger and USB-C state; reload ucsi_acpi when charging looks stuck";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${watchdog}/bin/charge-watchdog";
      Restart = "always";
      RestartSec = 10;
    };
  };

  # The EC keeps only a small ring of its console; reading blocks until it
  # has more, so this follows it.
  systemd.services.ec-console-log = {
    description = "Copy the EC console to the journal";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.coreutils}/bin/cat /sys/kernel/debug/cros_ec/console_log";
      SyslogIdentifier = "ec-console";
      Restart = "always";
      RestartSec = 10;
    };
  };
}
