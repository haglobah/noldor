{ config, pkgs, lib, ... }:
{
  home.packages = with pkgs; [
    wget
    curl
    traceroute
    dnsutils
    jq
    tmux
    cachix
    dua
    nix-output-monitor
    # systemctl-tui
    # lazyjournal
    lazygit
  ];

  programs.direnv = {
    enable = true;
    enableBashIntegration = true; # see note on other shells below
    nix-direnv.enable = true;
  };

  programs.btop = {
    enable = true;
    package = pkgs.btop.override { rocmSupport = true; };
    # The builtin TTY theme uses only the 16 ANSI colors, so btop follows
    # kitty's dark/light palette (see programs/kitty.nix) like the other
    # terminal tools. Without the theme background the terminal's shows.
    settings = {
      # Over the catppuccin module's theme where it is on (root on the servers).
      color_theme = lib.mkForce "TTY";
      theme_background = false;
    };
  };
  # btop wrote this file itself before; it only held defaults.
  xdg.configFile."btop/btop.conf".force = true;
  programs.bat = {
    enable = true;
  };
  programs.eza = {
    enable = true;
    enableBashIntegration = true;
    enableFishIntegration = true;
    git = true;
  };
  programs.zoxide = {
    enable = true;
    enableBashIntegration = true;
    enableFishIntegration = true;
  };
  programs.fzf = {
    enable = true;
    enableBashIntegration = true;
    enableFishIntegration = true;
  };
  programs.broot = {
    enable = true;
  };
  programs.nix-search-tv = {
    enable = true;
  };
}
