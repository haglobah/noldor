{
  config,
  lib,
  pkgs,
  ...
}:
{
  home.file = {
    ".config/autostart/kitty-autostart.desktop".text = ''
      [Desktop Entry]
      Type=Application
      Name=Kitty Autostart
      Comment=Start kitty at GNOME login
      Exec=${pkgs.kitty}/bin/kitty --listen-on unix:@mykitty
      X-GNOME-Autostart-enabled=true
      OnlyShowIn=GNOME;
    '';
    ".config/autostart/firefox.desktop".source = "${pkgs.firefox}/share/applications/firefox.desktop";
    # ".config/autostart/librewolf.desktop".source =
    #   "${pkgs.librewolf}/share/applications/librewolf.desktop";
    ".config/autostart/chromium.desktop".source =
      "${pkgs.chromium}/share/applications/chromium-browser.desktop";
  }
  # Every humane.tools site in its frameless window (browsers.nix).
  // lib.mapAttrs' (
    host: site:
    lib.nameValuePair ".config/autostart/${lib.replaceStrings [ "." ] [ "-" ] host}.desktop" {
      text = ''
        [Desktop Entry]
        Type=Application
        Name=${site.title}
        Comment=Start ${host} in its frameless window
        Exec=${site.command}
        X-GNOME-Autostart-enabled=true
        OnlyShowIn=GNOME;
      '';
    }
  ) config.framelessApps;
}
