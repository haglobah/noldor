# Zen mode: Super+Z blurs every window but the focused one, blocks window
# switching (including run-or-raise) and mutes notification banners.
# Ctrl+Alt+Super+Escape ends it, as do clicking its top bar notice and closing
# the window.
{ pkgs, ... }:
let
  zen = pkgs.callPackage ../pkgs/zen { };
in
{
  home.packages = [ zen ];
  dconf.settings."org/gnome/shell".enabled-extensions = [ zen.extensionUuid ];
  whichKey.bindings = [
    {
      label = "Zen mode";
      extension = zen.extensionUuid;
      setting = "enter-zen";
    }
    {
      label = "Leave zen mode";
      extension = zen.extensionUuid;
      setting = "exit-zen";
    }
  ];
}
