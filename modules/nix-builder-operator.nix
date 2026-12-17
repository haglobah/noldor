# Operator tools for aule, the nix-builds build machine
# (clanServices/nix-builds), on gondor and cirdan: the `nix-builder` CLI
# behind the `builder-*` recipes (status, down, snapshot refresh) and the ssh
# alias `aule` that `clan machines update aule` and `just deploy-orthanc`
# (built on aule) use. Builds for the cache are the scheduler's on orthanc.
# See docs/nix-builder.md.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  generators = config.clan.core.vars.generators;
  stateDir = "/var/lib/nix-builder";
  # The CLI's user owns the file; ssh refuses an included file owned by
  # anyone but root or the user running it, so root's ssh (every updater's
  # git fetch) failed while aule was up. Each user includes only its own.
  sshConfig = "${stateDir}/ssh_config.beat";

  # aule's host key is a clan var, so it is the same on every server made
  # from the snapshot. Read from the repo: gondor's config cannot see
  # aule's vars otherwise.
  hostKeyFile = ../vars/per-machine/aule/openssh/ssh.id_ed25519.pub/value;
  hostKeyReady = builtins.pathExists hostKeyFile;

  nix-builder = pkgs.writeShellApplication {
    name = "nix-builder";
    runtimeInputs = [
      pkgs.hcloud
      pkgs.jq
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gnused
      pkgs.openssh
      config.nix.package
    ];
    text = ''
      token_file=${generators.hcloud-token.files.token.path}
      ssh_config=${sshConfig}
    ''
    + builtins.readFile ./nix-builder/nix-builder.sh;
  };
in
{
  imports = [ ../clanServices/nix-builds/builder-vars.nix ];

  # The CLI runs as beat.
  clan.core.vars.generators.hcloud-token.files.token.owner = "beat";

  environment.systemPackages = [ nix-builder ];

  warnings = lib.optional (!hostKeyReady) ''
    nix-builder: aule's host key is not generated yet, so gondor cannot
    verify it. Run `clan vars generate aule` (docs/nix-builder.md).
  '';

  # `nix-builder up` writes `Host aule / HostName <ip>` to ${sshConfig}; ssh
  # takes the first value it sees, so the include wins over the fallback
  # below. Without the file, aule.invalid fails to resolve at once (RFC
  # 6761), so ssh fails at once. HostKeyAlias makes ssh
  # check the pinned key under `aule` instead of the changing IP.
  # Keepalives notice a server that deleted itself mid-build in ~1 min.
  programs.ssh.extraConfig = ''
    Match all
    Include ${stateDir}/ssh_config.%u
    Host aule
      HostName aule.invalid
      HostKeyAlias aule
      ConnectTimeout 5
      ServerAliveInterval 15
      ServerAliveCountMax 4
  '';
  programs.ssh.knownHosts.aule = lib.mkIf hostKeyReady {
    publicKey = lib.fileContents hostKeyFile;
  };

  systemd.tmpfiles.rules = [
    "d ${stateDir} 0755 beat users -"
    "r ${stateDir}/ssh_config"
  ];

  # aule deletes itself without telling gondor; this drops the stale
  # address within a minute. It only calls the API while an address is
  # recorded.
  systemd.services.nix-builder-sync = {
    description = "Forget aule's address once the server is gone";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      Type = "oneshot";
      User = "beat";
      ExecStart = "${lib.getExe nix-builder} sync";
    };
  };
  systemd.timers.nix-builder-sync = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "1min";
    };
  };
}
