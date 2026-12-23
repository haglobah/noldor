# Zelium (zelium.io), haglobah/colab's own module. It stays on the SurrealDB its
# data was written with (1.5.3, colab's nix/surrealdb.nix).
#
# Pushes to colab's main go live by themselves, by the updater Todos and Mail
# use (ht's nix/updater): built here, the data backed up first, rolled back if
# unhealthy. The colab input only seeds the first release, and brings the
# service and SurrealDB: those change with a deploy.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.zelium;
  package = inputs.colab.packages.x86_64-linux.default;
  updaterLib = import "${inputs.ht}/nix/updater" { inherit lib pkgs; };
  snapshots = "/var/lib/zelium-snapshots";

  # The updater has stopped Zelium; its database's files are only whole while
  # that is stopped too.
  backup = pkgs.writeShellApplication {
    name = "zelium-snapshot";
    runtimeInputs = [ pkgs.gnutar pkgs.zstd pkgs.coreutils pkgs.findutils pkgs.systemd ];
    text = ''
      umask 077
      mkdir -p ${snapshots}
      snapshot=${snapshots}/zelium-$(date -u +%Y%m%dT%H%M%S).tar.zst
      trap 'systemctl start zelium-db; rm -f "$snapshot.part"' EXIT
      systemctl stop zelium-db
      tar -C ${cfg.dataDir} --zstd -cf "$snapshot.part" colab_prod.db priv
      mv "$snapshot.part" "$snapshot"
      find ${snapshots} -name 'zelium-*.tar.zst' | sort | head -n -3 | xargs -r rm --
      echo "$snapshot"
    '';
  };
  restore = pkgs.writeShellApplication {
    name = "zelium-restore";
    runtimeInputs = [ pkgs.gnutar pkgs.zstd pkgs.coreutils pkgs.systemd ];
    text = ''
      new=${cfg.dataDir}/.restore
      failed=${cfg.dataDir}/.before-restore
      rm -rf "$new"
      mkdir -m 700 "$new"
      tar -C "$new" --zstd -xpf "$1"
      systemctl stop zelium zelium-db
      rm -rf "$failed"
      mkdir -m 700 "$failed"
      mv ${cfg.dataDir}/colab_prod.db ${cfg.dataDir}/priv "$failed/"
      mv "$new/colab_prod.db" "$new/priv" ${cfg.dataDir}/
      rmdir "$new"
      systemctl start zelium-db
    '';
  };
  updater = updaterLib.instance {
    serviceName = "zelium";
    au = cfg.autoUpdate;
    frontend = package;
    backend = package;
    healthChecks = [ { url = "http://127.0.0.1:${toString cfg.port}/"; } ];
    backupCommand = lib.getExe backup;
    restoreCommand = lib.getExe restore;
    inherit (cfg) domain;
    metricsPort = null;
  };
in
{
  options.services.zelium.autoUpdate = updaterLib.options {
    repo = "git@github.com:haglobah/colab.git";
    frontendFlakeOutput = "default";
    backendFlakeOutput = "default";
    oneWayFile = "nix/one-way-releases";
    counters = [ ];
  };

  config = {
    assertions = updater.assertions;
    systemd.timers = updater.timers;
    systemd.slices = updater.slices;
    systemd.services = lib.mkMerge [
      updater.services
      {
        zelium = {
          wants = [ updater.initUnit ];
          after = [ updater.initUnit ];
          serviceConfig.ExecStart = lib.mkForce "${updater.currentBackend}/bin/colab start";
        };
      }
    ];

    # From the old server: with another SECRET_KEY_BASE everyone is signed out,
    # with other database credentials the app can't open its data.
    clan.core.vars.generators.zelium = {
      files."env" = { };
      prompts."env" = {
        type = "multiline-hidden";
        description = "Zelium's SECRET_KEY_BASE, DATABASE_USERNAME and DATABASE_PASSWORD, as NAME=value lines";
      };
      script = ''
        cp "$prompts/env" "$out/env"
      '';
    };

    services.zelium = {
      enable = true;
      domain = "zelium.io";
      autoUpdate = {
        enable = true;
        # The key orthanc's other updaters fetch with.
        sshKeyFile = config.clan.core.vars.generators.openssh.files."ssh.id_ed25519".path;
      };
      envFile = config.clan.core.vars.generators.zelium.files."env".path;
    };

    # SurrealDB's files change while it runs: the export (backup/) is what to
    # restore from. The project files and avatars are plain files.
    clan.core.state.zelium = {
      folders = [ cfg.dataDir ];
      preBackupScript = "${cfg.export}";
    };
  };
}
