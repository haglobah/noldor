{ lib, pkgs, ... }:
let
  screencast-clipboard = pkgs.callPackage ../pkgs/screencast-clipboard { };
in
{
  # GNOME copies a screenshot to the clipboard but only saves a screencast.
  # This copies the finished recording too, as a file to paste.
  systemd.user.services.screencast-clipboard = {
    Unit = {
      Description = "Copy finished screencasts to the clipboard";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = lib.getExe screencast-clipboard;
      Restart = "on-failure";
      RestartSec = 5;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };
}
