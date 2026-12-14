# Generates ~/.config/run-or-raise/shortcuts.conf for the run-or-raise GNOME
# extension. To reload the config, turn the extension off and on.
#
# Line format: shortcut[:mode],command,[wm_class],[title]
# wm_class and title are case sensitive; regexes go between slashes.
# How to know a window's wm_class? Use xprop or the looking glass tool.
{ config, lib, ... }:

let
  inherit (lib) concatMap concatStringsSep escapeRegex;

  mode = "switch-back-when-focused";

  # Title regexes: match windows whose title contains any / none of the patterns.
  anyOf = patterns: "/^.*(${concatStringsSep "|" patterns}).*$/";
  noneOf = patterns: "/^((?!${concatStringsSep "|" patterns}).)*$/";

  # A site opened with chromium-app: an --app window's class is the host, an
  # installed web app's carries its app id (crx_<id> under X11,
  # chrome-<id>-Default under Wayland).
  chromiumApp = host: {
    command = "chromium-app https://${host}";
    wmClass = "/^(${escapeRegex host}|.*${config.chromiumApps.${host}.appId}.*)$/";
  };

  # A site in a window without any frame (frameless-app, browsers.nix): its
  # class is the host with dashes for dots.
  framelessApp = host: {
    inherit (config.framelessApps.${host}) command;
    wmClass = "/^${escapeRegex (lib.replaceStrings [ "." ] [ "-" ] host)}$/";
  };

  flow = framelessApp "flow.humane.tools";

  line =
    {
      key,
      command,
      wmClass ? "",
      title ? "",
    }:
    "${key}:${mode},${command},${wmClass},${title}";

  # Shortcuts that raise an app (or launch it if it has no window yet).
  apps = [
    {
      key = "<Super>t";
      command = "kitty --listen-on unix:@mykitty";
      wmClass = "kitty";
    }
    {
      key = "<Super>y";
      command = "linphone";
    }
    {
      key = "<Super>s";
      command = "signal-desktop";
      wmClass = "signal";
    }
    {
      key = "<Super>v";
      command = "discord";
      wmClass = "discord";
    }
    {
      key = "<Super>k";
      command = "slack";
      wmClass = "slack";
    }
    {
      key = "<Super>p";
      command = "pcmanfm";
      wmClass = "pcmanfm";
    }
    ({ key = "<Super>h"; } // framelessApp "todos.humane.tools")
    # Super+u is a placeholder until Beat picks Time's key (free: a, q, u, x;
    # GNOME has Super+a).
    ({ key = "<Super>u"; } // framelessApp "time.humane.tools")
    # Links' desktop app (machines/gondor/config.nix); its X11 class and
    # Wayland app id are links-desktop.
    {
      key = "<Super>comma";
      command = "links-desktop";
      wmClass = "links-desktop";
    }
    ({ key = "<Super>m"; } // framelessApp "mail.humane.tools")
  ];

  # Apps whose windows are split between shortcuts: each claim grabs the
  # windows whose titles match its patterns; the generic shortcut gets every
  # window the claims leave over. The generic exclusion regex is derived from
  # the claims, so adding a claim automatically takes its windows out of the
  # generic shortcut's reach.
  #
  # Claims inherit the generic wmClass unless they set their own.
  splitApps = [
    # Flow's windows share one class: Super+i is the main window, the pop-outs
    # have keys of their own, by the titles their pages set (Flow's
    # client/extensions/preview-window.ts; Review's page). With none open, the
    # key opens one (frameless-app --frameless-window).
    {
      generic = {
        key = "<Super>i";
      }
      // framelessApp "flow.humane.tools";
      claims = [
        {
          # As the preview pane's Mod-b in Flow.
          key = "<Super>b";
          command = "${flow.command} --frameless-window=https://flow.humane.tools/#preview";
          titles = [ "^Preview · flow$" ];
        }
        {
          key = "<Super>r";
          command = "${flow.command} --frameless-window=https://review.humane.tools/review";
          titles = [ "Review$" ];
        }
      ];
    }
    {
      generic = {
        key = "<Super>f";
        command = "firefox";
        wmClass = "firefox";
      };
      claims = [
        {
          key = "<Super>d";
          command = "firefox --new-window=https://calendar.google.com";
          titles = [ "Google Calendar" ];
        }
        {
          key = "<Super>c";
          command = "firefox --new-window=https://claude.ai";
          titles = [
            "claude\\.ai"
            "chatgpt\\.com"
            "gemini\\.google\\.com"
            "aistudio\\.google\\.com"
          ];
        }
        {
          key = "<Super>w";
          command = "firefox --new-window=https://web.whatsapp.com";
          titles = [
            "active-group\\.de"
            "Nirvana"
            "element\\.io"
            "Plausible"
            "PostHog"
            "Grafana"
            "web\\.whatsapp\\.com"
          ];
        }
      ];
    }
    {
      generic = {
        key = "<Super>g";
        command = "chromium";
        wmClass = "chromium-browser";
      };
      claims = [
        {
          key = "<Super>j";
          command = "chromium-browser --new-window=https://jitsi.active-group.de";
          titles = [
            "Jitsi"
            "BigBlueButton"
          ];
        }
      ];
    }
    {
      generic = {
        key = "<Super>e";
        command = "emacs";
        # The Lucid build under Xwayland reported WM_CLASS "Emacs"; the pgtk
        # build reports its Wayland app_id, which is lowercase.
        wmClass = "/^[Ee]macs$/";
      };
      claims = [
        {
          key = "<Super>o";
          command = ''emacs --name "mycelium"'';
          wmClass = "";
          titles = [ "mycelium" ];
        }
      ];
    }
  ];

  splitAppLines =
    { generic, claims }:
    [ (line (generic // { title = noneOf (concatMap (claim: claim.titles) claims); })) ]
    ++ map (
      claim:
      line {
        inherit (claim) key command;
        wmClass = claim.wmClass or generic.wmClass or "";
        title = anyOf claim.titles;
      }
    ) claims;
in
{
  home.file.".config/run-or-raise/shortcuts.conf".text =
    concatStringsSep "\n" (map line apps ++ concatMap splitAppLines splitApps) + "\n";
}
