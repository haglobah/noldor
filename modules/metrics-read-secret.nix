# Basic-auth credential for reading metrics from formenos: VictoriaMetrics'
# query API on the ingest host (./metrics-ingest.nix, served by
# ./metrics.nix), apart from the write credential (./metrics-ingest-secret.nix)
# so the shippers can't read and the readers can't write. The user name is
# fixed and not secret: "reader".
#
# Shared: formenos checks the hash, Flow reads with the password
# (./flow-metrics.nix). Import it on both sides.
{ pkgs, ... }:
{
  clan.core.vars.generators.metrics-read = {
    share = true;
    files = {
      "password" = { };
      # METRICS_READ_HASH=<bcrypt>, loaded into Caddy's environment.
      "caddy_env" = { };
    };
    runtimeInputs = [
      pkgs.caddy
      pkgs.openssl
    ];
    script = ''
      openssl rand -hex 32 | tr -d '\n' > "$out/password"
      echo "METRICS_READ_HASH=$(caddy hash-password --plaintext "$(cat "$out/password")")" > "$out/caddy_env"
    '';
  };
}
