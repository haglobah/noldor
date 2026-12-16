{
  inputs,
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    inputs.vimium-options.homeManagerModules.vimium-options
  ];

  # Sites chromium-app opens as installed web apps. modules/chromium-web-apps.nix
  # installs them by policy, run-or-raise.nix matches their windows by app id.
  options.chromiumApps = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options.appId = lib.mkOption {
          type = lib.types.str;
          description = ''
            Chromium's id of the app with manifest id "https://<host>/": SHA-256
            of that string's SHA-256 digest, its first 32 hex digits as a-p.
            Nix can't hash raw bytes, so it's spelled out (chromium-app computes
            it the same way).
          '';
        };
      }
    );
    default = { };
    description = "Web apps by host.";
  };

  config.chromiumApps = {
    "todos.humane.tools".appId = "blhbelgpfcbaelngdfodkjeilpkkamjm";
    "links.humane.tools".appId = "allbonajpeebhnnehlfndkgkhbmbncoc";
    "mail.humane.tools".appId = "bljcfpkbhjjjcjglcknjnndjpaoedkkk";
    "flow.humane.tools".appId = "alcbjnnfdefohcilaaflckadfneglggi";
  };

  # Sites frameless-app opens (below), by host: each gets a menu entry with its
  # icon (frameless-app/icons/<host>.svg), named after its window's app id, so
  # GNOME shows that icon for the window. run-or-raise.nix gives them keys.
  options.framelessApps = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        {
          options.title = lib.mkOption {
            type = lib.types.str;
            description = "The app's name in the menu.";
          };
          options.background = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = ''
              The page's own background (hex, no "#": run-or-raise's
              shortcuts.conf is not quoted), so the window shows no other color
              before its first paint. null: frameless-app's default, Flow's.
            '';
          };
          options.spellcheck = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Whether Electron underlines misspelled words in the site's fields.";
          };
          options.command = lib.mkOption {
            type = lib.types.str;
            readOnly = true;
            default =
              "frameless-app https://${name}"
              + lib.optionalString (config.background != null) " --frameless-background=${config.background}"
              + lib.optionalString (!config.spellcheck) " --frameless-no-spellcheck";
            description = "What opens the site's window.";
          };
        }
      )
    );
    default = { };
    description = "Sites in frameless windows, by host.";
  };

  config.framelessApps = {
    "todos.humane.tools" = {
      title = "Todos";
      spellcheck = false;
      background = "f4f4f5";
    };
    "mail.humane.tools" = {
      title = "Mail";
      spellcheck = false;
      background = "f6f5f1";
    };
    "time.humane.tools" = {
      title = "Time";
      spellcheck = false;
      background = "f6f5f1";
    };
    "flow.humane.tools".title = "Flow";
  };

  # Opens a URL as a Chromium app window in its own user data dir, so the
  # extensions of the main profile (Bitwarden, Vimium, ...) stay out of it.
  # All app windows share this dir, and with it their logins.
  #
  # When the site is installed there as a web app (see chromiumApps above),
  # it opens as that app: only then does
  # Chromium read its manifest, e.g. a display_override of
  # "window-controls-overlay", which lets the page draw into the title bar
  # (the chevron in the title bar toggles it).
  config.home.packages = [
    (pkgs.writeShellScriptBin "chromium-app" ''
      PATH=${pkgs.coreutils}/bin:$PATH
      dir="''${XDG_CONFIG_HOME:-$HOME/.config}/chromium-apps"
      origin=$(printf '%s' "$1" | ${pkgs.gnused}/bin/sed -E 's#^(https?://[^/]+).*#\1#')
      # Chromium's app id: SHA-256 of the manifest id's SHA-256 digest, its
      # first 32 hex digits as a-p.
      id=$(printf '%s/' "$origin" | sha256sum | cut -c1-64 | tr a-f A-F | basenc --base16 -d | sha256sum | cut -c1-32 | tr 0-9a-f a-p)
      if [ -d "$dir/Default/Web Applications/Manifest Resources/$id" ]; then
        app=(--app-id="$id")
      else
        app=(--app="$1")
      fi
      exec ${pkgs.chromium}/bin/chromium-browser \
        --user-data-dir="$dir" \
        --no-first-run \
        --no-default-browser-check \
        "''${app[@]}"
    '')
    # A site in an Electron window without any frame: no title bar and no
    # window controls, which a Chromium app window always keeps
    # (frameless-app/main.js).
    # Electron names the window after the app's package.json, so each site gets
    # one of its own, named after its host (--class has no effect): its
    # desktopName is the window's class (X11) and app id (Wayland), the host
    # with dashes for dots, and the name of the site's menu entry (below).
    # frameless-app <url> [--frameless-background=rrggbb]
    # frameless-app humane-desktop://open?url=<callback>: a sign-in back from
    # the system browser (ht's ADR-010), for the window of the callback's site.
    (pkgs.writeShellScriptBin "frameless-app" ''
      case "$1" in
        humane-desktop:*) host=$(printf '%s' "$1" | ${pkgs.gnused}/bin/sed -E 's#.*[?&]url=https?(%3A|:)(%2F|/)(%2F|/)([^%/?&]+).*#\4#I') ;;
        *) host=$(printf '%s' "$1" | ${pkgs.gnused}/bin/sed -E 's#^https?://([^/]+).*#\1#') ;;
      esac
      dir="''${XDG_CACHE_HOME:-$HOME/.cache}/frameless-apps/$host"
      mkdir -p "$dir"
      printf '{"name":"%s","desktopName":"%s.desktop","main":"%s/main.js"}\n' "$host" "''${host//./-}" "${./frameless-app}" > "$dir/package.json"
      exec ${pkgs.electron}/bin/electron --ozone-platform-hint=auto "$dir" "$@"
    '')
  ];

  config.xdg.desktopEntries = {
    # The system browser hands humane.tools sign-ins back on humane-desktop://
    # (frameless-app/main.js): this entry makes frameless-app its handler.
    frameless-app = {
      name = "humane.tools sign-in";
      exec = "frameless-app %u";
      noDisplay = true;
      mimeType = [ "x-scheme-handler/humane-desktop" ];
    };
  }
  # A menu entry per frameless site, named as its windows' app id: GNOME takes
  # the windows' icon from it (Wayland ignores the one a window sets itself).
  // lib.mapAttrs' (
    host: site:
    let
      appId = lib.replaceStrings [ "." ] [ "-" ] host;
    in
    lib.nameValuePair appId {
      name = site.title;
      exec = site.command;
      icon = "${./frameless-app/icons}/${host}.svg";
      settings.StartupWMClass = appId;
    }
  ) config.framelessApps;

  config.programs.firefox =
    let
      extensionPkgs = with inputs.firefox-addons.packages."x86_64-linux"; [
        custom-tab-title-from-file
        bitwarden
        darkreader
        videospeed
        vimium
        ublock-origin
      ];
    in
    {
      enable = true;
      # TODO: replace with ${config.xdg.configHome}/mozilla/firefox, and then delete the former at some point
      configPath = ".mozilla/firefox";
      profiles.beat = {
        isDefault = true;
        id = 0;
        name = "beat";
        settings = {
          "signon.rememberSignons" = false;
          "layout.spellcheckDefault" = "0";
        };

        extensions.packages = extensionPkgs;
        extensions.force = true;

        search = {
          force = true;
          engines = {
            "Kagi" = {
              urls = [
                {
                  template = "https://kagi.com/search?";
                  params = [
                    {
                      name = "q";
                      value = "{searchTerms}";
                    }
                  ];
                }
              ];
              icon = "https://assets.kagi.com/v2/favicon-32x32.png";
              updateInterval = 24 * 60 * 60 * 1000; # every day
              definedAliases = [ "@kg" ];
            };
          };
        };
      };
    };

  config.home.vimiumOptions = {
    enable = true;

    outputFilePath = ".cache/vimium-options.json";

    keyMappings = {
      unmapAll = true;
      map = {
        l = "scrollPageDown";
        u = "scrollPageUp";
        f = "LinkHints.activateMode";
        p = "LinkHints.activateModeToOpenInNewTab";
        x = "createTab https://claude.ai";
      };
    };

    exclusionRules = [
      {
        passKeys = "";
        pattern = "https?://mail.google.com/*";
      }
    ];
  };
}
