# Super+/ shows the configured keybindings in an overlay; Super+/ again or any
# other shortcut hides it. GNOME's custom shortcuts (media-keys
# custom-keybindings) appear by themselves, under their names; every other
# binding needs an entry in whichKey.bindings.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  which-key = pkgs.callPackage ../pkgs/which-key { };

  optional =
    description:
    mkOption {
      type = types.nullOr types.str;
      default = null;
      inherit description;
    };

  wm = "org.gnome.desktop.wm.keybindings";
in
{
  options.whichKey.bindings = mkOption {
    default = [ ];
    description = ''
      Bindings to show. The key is either given as accelerator or read from a
      setting when the overlay opens, so it is always the current one.
    '';
    type = types.listOf (
      types.submodule {
        options = {
          label = mkOption {
            type = types.str;
            description = "What the binding does.";
          };
          accelerator = optional "The key itself, such as <Super>t.";
          schema = optional "GSettings schema that holds the key.";
          extension = optional "UUID of the extension whose settings hold the key.";
          setting = optional "Name of the key's setting in schema or extension.";
        };
      }
    );
  };

  config = {
    home.packages = [ which-key ];
    dconf.settings."org/gnome/shell".enabled-extensions = [ which-key.extensionUuid ];

    xdg.configFile."which-key/bindings.json".text = builtins.toJSON config.whichKey.bindings;

    # The GNOME bindings changed in home.nix and machines/gondor/config.nix.
    whichKey.bindings = [
      {
        label = "Next window";
        schema = wm;
        setting = "switch-windows";
      }
      {
        label = "Previous window";
        schema = wm;
        setting = "switch-windows-backward";
      }
      {
        label = "Lock screen";
        schema = "org.gnome.settings-daemon.plugins.media-keys";
        setting = "screensaver";
      }
      {
        label = "Switch display mode";
        schema = "org.gnome.mutter.keybindings";
        setting = "switch-monitor";
      }
    ];
  };
}
