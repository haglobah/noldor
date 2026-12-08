{ config, pkgs, ... }:
let
  # Claude Code and Codex have no native kitty actions for these, so kitty types them.
  # ctrl+l clears a partial prompt so it does not corrupt the command.
  # Codex treats >=3 chars inside 8ms as a paste and turns an Enter that arrives
  # within 120ms after it into a newline. One send_text burst therefore never
  # submits in Codex; a background process sends Enter after a delay instead.
  slashCommand =
    cmd:
    "launch --type=background --allow-remote-control sh -c 'kitten @ send-key ctrl+l; kitten @ send-text /${cmd}; sleep 0.2; kitten @ send-key enter'";

  # kitty follows the desktop color scheme (GNOME color-scheme, via the portal)
  # with these files. It parses them as colors only (no include) and resets
  # every color to kitty's defaults first, so each file carries the whole
  # palette plus the tab bar: plain text tabs on the terminal background,
  # the active one bold in the text color, the rest dimmer.
  theme =
    name: tabs:
    builtins.readFile "${pkgs.kitty-themes}/share/kitty-themes/themes/${name}.conf"
    + ''

      tab_bar_background ${tabs.base}
      tab_bar_margin_color ${tabs.base}
      active_tab_foreground ${tabs.active}
      active_tab_background ${tabs.base}
      inactive_tab_foreground ${tabs.inactive}
      inactive_tab_background ${tabs.base}
    '';
  dark = theme "Catppuccin-Mocha" {
    base = "#1E1E2E";
    active = "#FFFFFF";
    inactive = "#9399B2";
  };
  # Catppuccin Latte's pastels were unreadable in sunlight.
  light = theme "GitHub_Light_High_Contrast" {
    base = "#FFFFFF";
    active = "#0E1116";
    inactive = "#4B535D";
  };
in
{
  # Custom kitten; tests: nix run nixpkgs#python3Packages.pytest -- home/programs/kitty
  xdg.configFile."kitty/balance_splits.py".source = ./kitty/balance_splits.py;
  xdg.configFile."kitty/toggle_tab_bar.py".source = ./kitty/toggle_tab_bar.py;
  # Provides draw_title() for {custom} in the tab title template.
  xdg.configFile."kitty/tab_bar.py".source = ./kitty/tab_bar.py;
  xdg.configFile."kitty/tab_bar_refresh.py".source = ./kitty/tab_bar_refresh.py;
  xdg.configFile."kitty/dark-theme.auto.conf".text = dark;
  xdg.configFile."kitty/light-theme.auto.conf".text = light;
  # GNOME reports its light style ("Default") as no preference.
  xdg.configFile."kitty/no-preference-theme.auto.conf".text = light;
  # Called by Claude Code hooks in ~/.claude/settings.json (not Nix-managed).
  home.file.".claude/hooks/kitty-state.sh".source = pkgs.writeShellScript "claude-kitty-state" ''
    PATH=${config.programs.kitty.package}/bin:$PATH
    ${builtins.readFile ./kitty/claude-kitty-state.sh}
  '';

  programs.kitty = {
    enable = true;
    shellIntegration.enableBashIntegration = true;
    shellIntegration.enableFishIntegration = true;

    settings = {
      enabled_layouts = "splits:split_axis=horizontal";
      allow_remote_control = "yes";
      hide_window_decorations = "yes";
      font_size = 16;
      # "<majority cwd> <windows> <state>" with the git branch below it, see kitty/tab_bar.py.
      tab_title_template = "{custom}";
      watcher = "tab_bar_refresh.py";
      # Vertical so that all tabs fit; a horizontal bar cuts off tabs past its width.
      tab_bar_edge = "left";
      tab_title_max_lines = 2;
      # Tab colors are in the *-theme.auto.conf files above.
      tab_bar_style = "separator";
      # Left/right of the bar for a vertical bar (outer inner, in pts).
      tab_bar_margin_height = "4 2";
      # Above/below the bar for a vertical bar.
      tab_bar_margin_width = 8;
      active_tab_font_style = "bold";
      inactive_tab_font_style = "normal";
      # This is for enabling a global visual bell. However, this doesn't seem to work (only makes the screen brighter, not less bright again)
      # enable_audio_bell = "no";
      # visual_bell_duration = 0;
      # command_on_bell = "${pkgs.brightnessctl}/bin/brightnessctl s +10%; sleep 0.05; ${pkgs.brightnessctl}/bin/brightnessctl s 10%-";
    };

    keybindings = {
      "ctrl+shift+space" = "push_keyboard_mode scroll";
      "ctrl+t" = "launch --cwd=current --type=tab";
      "ctrl+alt+c" =
        "launch --cwd=current --type=tab fish --interactive --init-command \"direnv exec . claude\"";
      "alt+left" = "prev_tab";
      "alt+right" = "next_tab";
      # Up/down too, for the vertical tab bar.
      "alt+up" = "prev_tab";
      "alt+down" = "next_tab";
      "alt+shift+left" = "move_tab_backward";
      "alt+shift+right" = "move_tab_forward";
      "ctrl+]" = "launch --cwd=current --location=vsplit";
      "ctrl+[" = "launch --cwd=current --location=hsplit";
      # Doom-style window leader (SPC w ...) with Ctrl+Space (keyboard N+I combo) as leader.
      # Same keys as in ~/.config/doom/config/keybindings.el.
      "ctrl+space>w>s" = "launch --cwd=current --location=hsplit";
      "ctrl+space>w>t" = "launch --cwd=current --location=vsplit";
      "ctrl+space>w>colon" = "kitten balance_splits.py workspace";
      # SPC t b: toggle the tab bar, Doom's SPC t toggle prefix.
      "ctrl+space>t>b" = "kitten toggle_tab_bar.py";
      # `resize_window reset` only sets each split to 50/50 (A | (B | C) -> 1/2|1/4|1/4).
      # The kitten weights each split by column/row count, so all columns get equal width.
      "ctrl+space>w>equal" = "kitten balance_splits.py";
      "ctrl+space>w>plus" = "resize_window taller 2";
      "ctrl+space>w>minus" = "resize_window shorter 2";
      "ctrl+space>w>greater" = "resize_window wider 2";
      "ctrl+space>w>less" = "resize_window narrower 2";
      "shift+left" = "neighboring_window left";
      "shift+right" = "neighboring_window right";
      "shift+up" = "neighboring_window up";
      "shift+down" = "neighboring_window down";
      "ctrl+shift+left" = "move_window left";
      "ctrl+shift+right" = "move_window right";
      "ctrl+shift+up" = "move_window up";
      "ctrl+shift+down" = "move_window down";
      "ctrl+plus" = "change_font_size all +1.0";
      # On a US layout ctrl+plus arrives as ctrl+shift+equal, which kitty's
      # default binds to +2.0 and would outrank ctrl+plus.
      "ctrl+shift+equal" = "change_font_size all +1.0";
      "ctrl+equal" = "change_font_size all 10.0";
      "ctrl+minus" = "change_font_size all -1.0";
      "ctrl+s" = "send_text all \\x17";
      "ctrl+g" = "send_key alt+d";
      "ctrl+h" = "remote_control scroll-window 0.5p+";
      "ctrl+," = "remote_control scroll-window 0.5p-";
      # Fullscreen TUIs handle these keys without relying on mouse coordinates.
      "alt+h" = "send_key ctrl+alt+d";
      "alt+," = "send_key ctrl+alt+u";
      "ctrl+alt+l" = slashCommand "clear";
      "ctrl+alt+r" = slashCommand "resume";
    };

    extraConfig = ''
      # Scroll mode: bare arrows scroll, escape exits
      keyboard_mode scroll
          up         scroll_line_up
          down       scroll_line_down
          page_up    scroll_page_up
          page_down  scroll_page_down
          k          scroll_line_up
          j          scroll_line_down
          u          scroll_half_page_up
          l          scroll_half_page_down
          g          scroll_to_top
          shift+g    scroll_to_bottom
          escape     pop_keyboard_mode
          q          pop_keyboard_mode
          ctrl+c     pop_keyboard_mode
      end_keyboard_mode
    '';
  };
}
