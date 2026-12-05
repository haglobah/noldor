# Records what happens when the EarFun Air Pro 4 stop playing.
#
# On Dec 3–4, 2026, three earbud-initiated aptX setups on Gondor stopped at
# AVDTP CONFIGURED. BlueZ received SET_CONFIGURATION but never saw OPEN.
# WirePlumber's Acquire then waited for the stream to open. Later retries
# could report NotAuthorized. Reconnecting from Gondor opened the stream
# and playback worked with the same codec.
#
# This keeps a rotating HCI trace (every packet between the laptop and the
# radio) and turns on debug logging for the A2DP paths of bluetoothd and
# WirePlumber's bluez5 monitor. Read the trace with
#   btmon -r /var/log/bluetooth/hci.log.<n> -t
# Remove this module once the hang is understood.
{ config, lib, ... }:
let
  bluez = config.hardware.bluetooth.package;
in
{
  systemd.services.btmon-logger = {
    description = "Bluetooth HCI trace";
    wantedBy = [ "bluetooth.service" ];
    before = [ "bluetooth.service" ];
    serviceConfig = {
      # Audio packets are in the trace too: ~40 kB/s while playing, so
      # 10 x 100 MB keeps several hours of playback.
      ExecStart = "${bluez}/bin/btmon-logger -b /var/log/bluetooth/hci.log -l 100M -c 10";
      LogsDirectory = "bluetooth";
      Restart = "on-failure";
    };
  };

  # bluetoothd matches these against the source file of each debug message.
  systemd.services.bluetooth.serviceConfig.ExecStart = lib.mkForce [
    ""
    "${bluez}/libexec/bluetooth/bluetoothd -f /etc/bluetooth/main.conf --debug=*avdtp.c:*a2dp.c:*avctp.c:*transport.c:*media.c:*policy.c:*service.c:*device.c"
  ];

  # spa.bluez5.sink.media/source.media are left out: they log per packet.
  systemd.user.services.wireplumber.environment.WIREPLUMBER_DEBUG =
    "2,spa.bluez5:4,spa.bluez5.device:4,spa.bluez5.codecs:4,spa.bluez5.quirks:4";
}
