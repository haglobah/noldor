# On Dec 13 the EC sent hard resets during the Anker station attempts.
# AC disappeared within 1.5 s, between polls, without a PD contract.
# The EC records these attempts even when UCSI fails to initialise.
#
# A port in source mode powers an accessory. Five driver
# reloads during discharge failed to restore charging. Retry only if Linux
# has lost all four ports, once per boot, to recover port reporting.
{ pkgs, ... }:
let
  watchdog = pkgs.writeShellApplication {
    name = "charge-watchdog";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.kmod
      pkgs.systemd
      pkgs.framework-tool
    ];
    text = ''
      psy=/sys/class/power_supply
      read_attr() { cat "$1" 2>/dev/null || echo "?"; }

      # The bracketed word of e.g. "source [sink]".
      selected() {
        local value
        value=$(read_attr "$1")
        [[ "$value" == *"["* ]] || { echo "$value"; return; }
        value=''${value#*[}
        echo "''${value%%]*}"
      }

      # A supply can disappear between enumeration and reading its attributes.
      scaled() {
        local value
        value=$(read_attr "$1")
        if [[ "$value" =~ ^[0-9]+$ ]]; then
          echo "$(( value / $2 ))"
        else
          echo "?"
        fi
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
          out+=":$(scaled "$supply/voltage_max" 1000)mV"
          out+="/$(scaled "$supply/current_max" 1000)mA"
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
        local flag hub
        echo "--- EC view ($1); battery $(read_attr $psy/BAT1/capacity)%, $(scaled $psy/BAT1/current_now 1000) mA"
        state
        for hub in /sys/bus/usb/devices/*-*; do
          [[ "$(read_attr "$hub/bDeviceClass")" == 09 ]] || continue
          echo "hub ''${hub##*/} $(read_attr "$hub/idVendor"):$(read_attr "$hub/idProduct")"
        done
        for flag in --power --pdports; do
          timeout 20 framework_tool "$flag" 2>&1 || echo "framework_tool $flag failed"
        done
        echo "--- end ($1)"
      }

      have_ports() {
        local port
        for port in /sys/class/typec/port[0-9]; do
          [[ -e "$port" ]] && return 0
        done
        return 1
      }

      # Coalesce bursts of EC messages into one snapshot after the attempt.
      # Never block the console reader on a framework_tool call.
      runtime=$RUNTIME_DIRECTORY
      journalctl -n0 -f -t ec-console -g 'PORT_CONNECT |PORT_DISCONNECT|HARD_RESET|NEGOTIATION_COMPLETE|CL: p' -o cat |
        while IFS= read -r event; do
          echo "$event" > "$runtime/event"
        done &
      follower=$!

      last_state=""
      last_tick=$(date +%s)
      missing_since=""
      timeout 20 framework_tool --pd-info 2>&1 || echo "framework_tool --pd-info failed"
      dump "start"
      while sleep 10; do
        kill -0 "$follower" || exit 1
        now=$(date +%s)
        if (( now - last_tick > 60 )); then
          echo "Woke after $(( now - last_tick ))s"
          missing_since=""
          sleep 15
          dump "after wake"
          now=$(date +%s)
        fi
        last_tick=$now

        current=$(state)
        if [[ "$current" != "$last_state" ]]; then
          echo "$current"
          last_state=$current
        fi
        if [[ -f "$runtime/event" ]] && mv "$runtime/event" "$runtime/pending" 2>/dev/null; then
          dump "EC event: $(read_attr "$runtime/pending")"
        fi

        if have_ports; then
          missing_since=""
        elif [[ ! -e "$runtime/retried" ]]; then
          [[ -n "$missing_since" ]] || missing_since=$now
          if (( now - missing_since >= 60 )); then
            touch "$runtime/retried"
            dump "UCSI ports missing for 60s"
            if ! have_ports; then
              modprobe -r ucsi_acpi || echo "modprobe -r ucsi_acpi failed"
              modprobe ucsi_acpi || echo "modprobe ucsi_acpi failed"
              sleep 30
              dump "after UCSI retry"
              have_ports || echo "UCSI ports still missing"
              last_tick=$(date +%s)
            fi
          fi
        fi
      done
    '';
  };
in
{
  systemd.services.charge-watchdog = {
    description = "Log charger and USB-C state and retry missing UCSI ports";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      RuntimeDirectory = "charge-watchdog";
      RuntimeDirectoryPreserve = "yes";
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
