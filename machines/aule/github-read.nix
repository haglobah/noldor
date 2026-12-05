# aule fetches the flake inputs of the deploys it builds itself, so the
# deploying machine uploads only noldor's own source, not every input
# (`--upload-inputs` pushed hundreds of MB from home on each deploy).
#
# A fine-grained GitHub token, read-only on all of haglobah's repos (so a
# new private input needs no new token), opens the private repos:
#   - git+ssh inputs (ht, hotlustre, ...): git rewrites
#     ssh://git@github.com/ to https and asks the credential helper below.
#     Nix fetches with the git CLI, so the rewrite applies, and the locked
#     URL stays ssh://, so flake.lock is unchanged.
#   - github: inputs: nix's access-tokens, which also lifts the anonymous
#     API limit (60 requests/h) that a fresh aule fetching ~40 inputs hits.
#
# Generate on gondor (prompts for the token):
#   clan vars generate aule -g aule-github-read
# then bake it into the snapshot: `just builder-snapshot`.
{ config, pkgs, ... }:
let
  generator = config.clan.core.vars.generators.aule-github-read;
  token = generator.files.token.path;

  credentialHelper = pkgs.writeShellScript "github-read-credential" ''
    # git calls helpers with get, store or erase; only get answers.
    [ "$1" = get ] || exit 0
    echo username=x-access-token
    echo "password=$(< ${token})"
  '';
in
{
  clan.core.vars.generators.aule-github-read = {
    # Root only: clan's `nix build` and its fetches run as root on aule.
    files.token = { };
    files."nix.conf" = { };
    prompts.token = {
      type = "hidden";
      description = "GitHub fine-grained token: All repositories, Contents read-only";
    };
    script = ''
      tr -d '[:space:]' < "$prompts/token" > "$out/token"
      echo "access-tokens = github.com=$(< "$out/token")" > "$out/nix.conf"
    '';
  };

  programs.git = {
    enable = true;
    config = {
      url."https://github.com/".insteadOf = [
        "ssh://git@github.com/"
        "git@github.com:"
      ];
      credential."https://github.com".helper = "${credentialHelper}";
    };
  };

  # `!include` skips a missing file, so nix keeps working without the var.
  nix.extraOptions = ''
    !include ${generator.files."nix.conf".path}
  '';
}
