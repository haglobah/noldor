# Readings, Notable ↔ Links: Notable's server on formenos calls the Links
# worker on orthanc, and the worker calls Notable's server back, both with
# `Authorization: Bearer <secret>`. Its own generator, so it never touches the
# OIDC client secrets. It mirrors the Mail ↔ Links bridge (./humane-mail.nix,
# `linksBridge`), which needs no sharing since both its ends run on orthanc.
#
# Shared, so both machines hold the same generated value. Import this module
# on both sides (./notable.nix, ./links-worker.nix). Both files reach both
# machines; each side loads only its own.
{ pkgs, ... }:
{
  clan.core.vars.generators.links-notable-bridge = {
    share = true;
    files = {
      # For notable-server's environmentFiles.
      "notable_env" = { };
      # For the Links worker's environmentFiles.
      "links_env" = { };
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      secret=$(openssl rand -hex 32)
      echo "NOTABLE_LINKS_BRIDGE_SECRET=$secret" > "$out/notable_env"
      echo "NOTABLE_BRIDGE_SECRET=$secret" > "$out/links_env"
    '';
  };
}
