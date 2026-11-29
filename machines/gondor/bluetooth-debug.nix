# Records what happens when the EarFun Air Pro 4 stop playing.
#
# Since their first day (2026-10-14) the earbuds now and then connect but
# never play: the first AVDTP START after connecting gets no answer,
# bluetoothd keeps that Acquire pending, and every later Acquire fails with
# org.bluez.Error.NotAuthorized until the earbuds reconnect. The journal at
# default levels only shows that aftermath, not why START went unanswered.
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
