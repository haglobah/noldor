{
  pkgs,
  inputs,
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
    ".config/autostart/todos-humane-tools.desktop".text = ''
      [Desktop Entry]
      Type=Application
      Name=todos.humane.tools
      Comment=Start todos.humane.tools in its frameless window
      Exec=frameless-app https://todos.humane.tools --frameless-background=f4f4f5
      X-GNOME-Autostart-enabled=true
      OnlyShowIn=GNOME;
    '';

    ".config/autostart/linphone.desktop".source = "${
      inputs.nixpkgs-24-11.legacyPackages."x86_64-linux".linphone
    }/share/applications/linphone.desktop";
    ".config/autostart/firefox.desktop".source = "${pkgs.firefox}/share/applications/firefox.desktop";
    # ".config/autostart/librewolf.desktop".source =
    #   "${pkgs.librewolf}/share/applications/librewolf.desktop";
    ".config/autostart/chromium.desktop".source =
      "${pkgs.chromium}/share/applications/chromium-browser.desktop";
    # ".config/autostart/obsidian.desktop".source =
    # "${pkgs.obsidian}/share/applications/obsidian.desktop";
  };
}
