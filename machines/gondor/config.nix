# NOTE: This file is very consciously _not_ named configuration.nix, as otherwise
# clan auto-imports it, which breaks because of my dependence on inputs.
# (Same for `./hardware.nix`, which could/should be called `hardware-configuration.nix`)
{ inputs, ... }:
{
  config,
  pkgs,
  lib,
  ...
}:
{
  imports = [
    ./hardware.nix
    ./studio-display-watchdog.nix
    ./touchpad-watchdog.nix
    ./charge-debug.nix
    ./bluetooth-debug.nix
    ../../modules/storagebox-secret.nix
    ../../modules/storagebox-share.nix
    ../../modules/nix-access-tokens.nix
    # ../../modules/ollama.nix
    ../../modules/catppuccin-cache.nix
    ../../modules/nix-builder-operator.nix
    ../../modules/gnome.nix
    ../../modules/chromium-web-apps.nix
    ../../modules/protonvpn.nix
    ../../modules/airplay-receiver.nix
    inputs.home-manager.nixosModules.home-manager
    # Puts `iets` on PATH; iets.classic below routes nix, nix-build,
    # nix-shell and nixos-rebuild through it.
    inputs.iets.nixosModules.default
    # inputs.orca.nixosModules.default
  ];

  # Allow unfree packages (obsidian, discord, etc.)
  nixpkgs.config.allowUnfree = true;
  nixpkgs.overlays = [
    inputs.agenix.overlays.default
    (final: prev: {
      alles = inputs.alles.packages.${final.stdenv.hostPlatform.system}.default;
    })
  ];

  # Home Manager configuration
  home-manager.useGlobalPkgs = true;
  home-manager.useUserPackages = true;
  home-manager.users."beat" = import ../../home/home.nix;

  home-manager.extraSpecialArgs = { inherit inputs; };

  networking.hostName = "gondor";
  clan.core.networking.targetHost = "localhost";

  # Bootloader
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.kernelParams = [
    # router can't do ipv6 at home
    # but enable it again for zerotier
    # "ipv6.disable=1"
    # 0x410 disables PSR and Panel Replay against eDP flicker:
    # https://www.reddit.com/r/framework/comments/1goh7hc/anyone_else_get_this_screen_flickering_issue/
    # 0x4 disables DSC (experiment): the Studio Display ran 5K@60 at 10 bpc
    # with DSC and kept dropping its DP link; 8 bpc fits HBR3 x4 uncompressed.
    "amdgpu.dcdebugmask=0x414"
    # Log Thunderbolt tunnel setup/teardown and DP adapter unplugs, to see
    # whether the Studio Display or the host drops the link first.
    "thunderbolt.dyndbg=+p"
  ];

  # Networking
  networking.networkmanager.enable = true;

  # The school FortiGate MITMs TCP 443 but can't inspect QUIC; reject outbound
  # UDP 443 on that SSID so browsers fall back to TCP immediately.
  networking.networkmanager.dispatcherScripts = [
    {
      type = "basic";
      source = pkgs.writeText "quic-blocker" ''
        #!/bin/sh
        NFT=${pkgs.nftables}/bin/nft
        SSID="DSA-Kursleiter"

        case "$2" in
          up)
            [ "$CONNECTION_ID" = "$SSID" ] || exit 0
            $NFT destroy table inet block-quic
            $NFT add table inet block-quic
            $NFT add chain inet block-quic out '{ type filter hook output priority 0; policy accept; }'
            $NFT add rule inet block-quic out udp dport 443 reject
            ;;
          down)
            [ "$CONNECTION_ID" = "$SSID" ] || exit 0
            $NFT destroy table inet block-quic
            ;;
        esac
      '';
    }
  ];

  # Bluetooth
  hardware.bluetooth.enable = true;
  # BlueZ 5.87 drops all cached A2DP endpoints when the EarFun reconnects.
  hardware.bluetooth.package = lib.mkIf (pkgs.bluez.version == "5.87") (
    pkgs.bluez.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        (pkgs.fetchurl {
          url = "https://github.com/bluez/bluez/commit/b7d71e5067856b0daf2f1f73b3fc95483236610e.patch";
          hash = "sha256-xwiE0vJLVuXJL9o0PMkGPzPp/ugQWEStkpB0mfYjeYA=";
        })
      ];
    })
  );
  # Apply a changed bluetoothd on switch, including the cache fix above.
  systemd.services.bluetooth.restartIfChanged = lib.mkForce true;

  systemd.user.services.earfun-recover = {
    description = "Reconnect the EarFun Air Pro 4 when a playback request stalls";
    wantedBy = [ "default.target" ];
    path = [ pkgs.systemd config.hardware.bluetooth.package pkgs.coreutils ];
    serviceConfig = {
      Restart = "always";
      RestartSec = 3;
    };
    script = ''
      address=70:5A:6F:6C:AB:91
      device=/org/bluez/hci0/dev_70_5A_6F_6C_AB_91
      transport_path="$device/(sep[0-9]+/)?fd[0-9]+"
      request="State changed ($transport_path): TRANSPORT_STATE_IDLE -> TRANSPORT_STATE_REQUESTING$"
      failure="Acquire ($transport_path) returned error: (org[.]bluez[.]Error[.]NotAuthorized|org[.]freedesktop[.]DBus[.]Error[.]NoReply)$"
      next_attempt=0

      journalctl -b --follow --lines=0 --output=short-unix --grep="$request|$failure" \
        _SYSTEMD_UNIT=bluetooth.service + _SYSTEMD_USER_UNIT=wireplumber.service "_UID=$UID" |
      while read -r timestamp message; do
        # Ignore queued errors from before a reconnect, and rate-limit retries.
        (( EPOCHSECONDS - ''${timestamp%%.*} <= 5 && SECONDS >= next_attempt )) || continue
        if [[ $message =~ $request ]]; then
          transport=''${BASH_REMATCH[1]}
          # BlueZ reports both idle and requesting as "idle" over D-Bus.
          # Only act if this exact request is still the latest transition.
          for check in 1 2; do
            sleep 1
            latest=$(journalctl -b -u bluetooth.service --since="@''${timestamp%%.*}" \
              --lines=1 --output=short-unix --grep="State changed $transport: ") || continue 2
            [[ $latest == "$timestamp "*' -> TRANSPORT_STATE_REQUESTING' ]] || continue 2
          done
        elif [[ $message =~ $failure ]]; then
          transport=''${BASH_REMATCH[1]}
        else
          continue
        fi
        state=$(busctl --system get-property org.bluez "$transport" org.bluez.MediaTransport1 State) || continue
        [[ $state == 's "idle"' ]] || continue
        next_attempt=$((SECONDS + 60))
        echo "Playback request stalled on $transport. Reconnecting EarFun Air Pro 4."
        timeout 10 bluetoothctl disconnect "$address" && timeout 15 bluetoothctl connect "$address" || :
      done
    '';
  };

  # Timezone and Locale
  time.timeZone = null; # so that I can set it imperatively from GNOME
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "de_DE.UTF-8";
    LC_IDENTIFICATION = "de_DE.UTF-8";
    LC_MEASUREMENT = "de_DE.UTF-8";
    LC_MONETARY = "de_DE.UTF-8";
    LC_NAME = "de_DE.UTF-8";
    LC_NUMERIC = "de_DE.UTF-8";
    LC_PAPER = "de_DE.UTF-8";
    LC_TELEPHONE = "de_DE.UTF-8";
    LC_TIME = "de_DE.UTF-8";
  };

  # dbus
  services.dbus.implementation = "broker";

  # X11 and GNOME
  services.xserver.enable = true;
  # gdm and gnome.enable come from modules/gnome.nix
  services.desktopManager.gnome = {
    extraGSettingsOverrides = ''
      [org.gnome.mutter.keybindings]
      switch-monitor=['<Shift><Super>p', 'XF86Display']
    '';
  };

  # Keyboard
  services.xserver.xkb = {
    layout = "us-lozenge,de";
    variant = "";
    # US with Right Alt as AltGr and AltGr+L typing ◊. GNOME picks the
    # layout up through XKB_CONFIG_ROOT, which extraLayouts sets; the input
    # source itself is chosen in home/home.nix.
    extraLayouts.us-lozenge = {
      description = "English (US, AltGr+L lozenge)";
      languages = [ "eng" ];
      symbolsFile = pkgs.writeText "us-lozenge" ''
        default partial alphanumeric_keys
        xkb_symbols "basic" {
          include "us(basic)"
          name[Group1] = "English (US, AltGr+L lozenge)";
          key <AC09> { [ l, L, U25CA ] };
          include "level3(ralt_switch)"
        };
      '';
    };
  };

  # Swap caps lock and esc on the internal keyboard only. keyd works at the
  # evdev level and matches by USB id, so external keyboards are untouched.
  # The Framework 16 keyboard modules are swappable; a different module has a
  # different product id and needs its own entry in `ids`.
  services.keyd = {
    enable = true;
    keyboards.framework-internal = {
      ids = [ "32ac:0018" ]; # Framework Laptop 16 Keyboard Module - ISO
      settings.main = {
        capslock = "esc";
        esc = "capslock";
      };
    };
  };

  # Sound
  security.rtkit.enable = true;
  services.pulseaudio.enable = false;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # Bluetooth headsets stay in A2DP: any app recording from the headset
    # mic (e.g. Claude's voice input) switches it to HFP, which turns
    # playback into mono call audio for as long as the app records.
    # Without the HFP/HSP roles there is nothing to switch to; the laptop
    # mic is the input.
    wireplumber.extraConfig."51-bluetooth-a2dp-only" = {
      "monitor.bluez.properties" = {
        "bluez5.roles" = [
          "a2dp_sink"
          "a2dp_source"
        ];
      };
    };
  };

  # User
  programs.fish.enable = true;
  users.users.beat = {
    isNormalUser = true;
    description = "Beat Hagenlocher";
    extraGroups = [
      "networkmanager"
      "wheel"
      "docker"
      "dialout"
      "tty"
    ];
    shell = pkgs.fish;
  };

  # Nix settings
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
      "pipe-operators"
    ];
    trusted-users = [
      "root"
      "beat"
    ];
  };
  # Age-only GC can leave zero rollback targets after a quiet week.
  # nh clean keeps the 3 newest generations regardless of age, plus
  # anything younger than 7d. It also drops direnv gcroots older than
  # 7d (stale .direnv/flake-inputs pinned ~1100 roots) and hard-links
  # duplicate store paths afterwards.
  programs.nh = {
    enable = true;
    clean = {
      enable = true;
      dates = "weekly";
      extraArgs = "--keep 3 --keep-since 7d --optimise";
    };
  };

  # Docker
  virtualisation.docker.enable = true;
  virtualisation.docker.daemon.settings = {
    default-address-pools = [
      {
        base = "172.30.0.0/16";
        size = 24;
      }
    ];
  };

  # Services
  services.fwupd.enable = true;
  # Goodix 27c6:609c reader. fprintd turns on fprintAuth for every PAM service;
  # keep sudo password-only so a touch alone never grants root.
  services.fprintd.enable = true;
  security.pam.services.sudo.fprintAuth = false;
  services.printing.enable = true;
  services.upower.percentageLow = 30;
  services.upower.percentageCritical = 15;

  # Fonts
  fonts.packages = with pkgs; [
    nerd-fonts.fira-code
    nerd-fonts.droid-sans-mono
  ];

  # Packages
  environment.systemPackages = with pkgs; [
    git
    asdbctl
    inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.clan-cli
    # Links' desktop app (media-inbox desktop/, Electron): `links-desktop` and
    # its menu entry. It updates itself from media-inbox main over ssh into
    # ~/.local/state/links-desktop, so this pin only seeds the first build.
    inputs.media-inbox.packages.${pkgs.stdenv.hostPlatform.system}.desktop
  ];

  # Apple Studio Display brightness: asdbctl ships a hidraw rule with
  # TAG+="uaccess", so the seated user gets an ACL on /dev/hidraw* for
  # 05ac:1114/1116/1118. Without it the nodes are root-only (0600).
  services.udev.packages = [ pkgs.asdbctl ];
  # Loads i2c-dev and grants the local desktop user access for ddcutil.
  hardware.i2c.enable = true;
  # Keep the USB4 path awake: the USB4 host interfaces, their PCIe tunnel
  # ports and the Thunderbolt routers. Runtime suspend on this path drops
  # the whole Studio Display link now and then; it does not stop the
  # display's own DP drops (see ./studio-display-watchdog.nix).
  services.udev.extraRules = ''
    # bind too: the thunderbolt driver re-enables runtime PM when it (re)probes,
    # which follows add at boot and every rebind by studio-display-watchdog.
    ACTION=="add|bind", SUBSYSTEM=="pci", ATTR{class}=="0x0c0340", ATTR{power/control}="on"
    ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x1022", ATTR{device}=="0x14ef", ATTR{power/control}="on"
    ACTION=="add", SUBSYSTEM=="thunderbolt", ENV{DEVTYPE}=="thunderbolt_device", ATTR{power/control}="on"
    # The display's own USB side: its two hubs (8013, 8014) and the function
    # carrying speakers, camera and the brightness control (1114/1116/1118).
    # That function autosuspends after 2 s, and waking it makes the display
    # pull HPD on both DP outputs about 0.2 s later: the journal shows it after
    # a brightness shortcut (asdbctl) and after Slack notifications, each time
    # with nothing else going on. Kept awake, these also hold the xHCI
    # controller behind them awake, but only while the display is attached.
    ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="05ac", ATTR{idProduct}=="1114|1116|1118|8013|8014", ATTR{power/control}="on"
  '';

  # Tailscale
  services.tailscale = {
    enable = true;
    # Tailscale's own firewall chain drops anything from 100.64.0.0/10 that
    # doesn't arrive on tailscale0. Captive portals and carrier NAT use that
    # range too (WIFIonICE's login page is 100.64.1.2), so their replies were
    # dropped and the login never loaded. nodivert keeps Tailscale from hooking
    # its chains into INPUT/FORWARD; the NixOS firewall alone decides inbound.
    extraSetFlags = [ "--netfilter-mode=nodivert" ];
  };

  environment.gnome.excludePackages = with pkgs; [
    nautilus
    gnome-tour
    gedit
    cheese
    gnome-music
    epiphany
    geary
    gnome-characters
    tali
    iagno
    hitori
    atomix
    yelp
    gnome-contacts
    gnome-initial-setup
  ];

  programs.appimage.enable = true;
  programs.appimage.binfmt = true;

  programs.dconf.enable = true;

  programs.nix-ld.enable = true;

  # iets answers to the classic Nix names and falls back to the real nix
  # for what it doesn't implement. It sets nix.package, so don't set that here.
  iets.classic.enable = true;
  # Except to swap in an iets that hands shell completion (NIX_GET_COMPLETIONS)
  # to the real nix: unpatched, completing `nix develop -c clan vars ge` in
  # fish runs `clan vars ge` and prints its usage errors at the prompt.
  nix.package = lib.mkForce (
    inputs.iets.lib.mkClassic pkgs (
      inputs.iets.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs
        (old: {
          patches = (old.patches or [ ]) ++ [ ../../patches/iets-nix-completions.patch ];
        })
    ) config.iets.classic.nix
  );

  programs.steam = {
    enable = true;
    remotePlay.openFirewall = true;
    dedicatedServer.openFirewall = true;
  };

  programs.ausweisapp.enable = true;
  programs.ausweisapp.openFirewall = true;

  system.stateVersion = "23.05";
}
