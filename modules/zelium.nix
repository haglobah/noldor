# Zelium (zelium.io), haglobah/colab's own module. It stays on the SurrealDB its
# data was written with (1.5.3, colab's nix/surrealdb.nix).
{ config, ... }:
let
  cfg = config.services.zelium;
in
{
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
    envFile = config.clan.core.vars.generators.zelium.files."env".path;
  };

  # SurrealDB's files change while it runs: the export (backup/) is what to
  # restore from. The project files and avatars are plain files.
  clan.core.state.zelium = {
    folders = [ cfg.dataDir ];
    preBackupScript = "${cfg.export}";
  };
}
