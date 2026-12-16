# Flow's resource monitor shows the other machines too (hotlustre's
# server/plugins/machines.ts): memory, CPU, load, disk and the apps' RSS, read
# from VictoriaMetrics on formenos (./metrics.nix) with the reader credential
# (./metrics-read-secret.nix), as HOTLUSTRE_METRICS_AUTH=reader:<password>.
# Imported by ./flow.nix (cirdan).
{
  config,
  lib,
  ...
}:
let
  vars = config.clan.core.vars.generators;
in
{
  imports = [ ./metrics-read-secret.nix ];

  # The Flow user reads it; the shared password itself stays root's.
  clan.core.vars.generators.flow-metrics = {
    dependencies = [ "metrics-read" ];
    files.env.owner = "beat";
    script = ''
      echo "HOTLUSTRE_METRICS_AUTH=reader:$(cat "$in/metrics-read/password")" > "$out/env"
    '';
  };

  # The module's environmentFile holds one file; systemd takes several.
  systemd.services.hotlustre.serviceConfig.EnvironmentFile = lib.mkForce (
    lib.optional (config.services.hotlustre.environmentFile != null) config.services.hotlustre.environmentFile
    ++ [ vars.flow-metrics.files.env.path ]
  );
}
