# Humane Time on orthanc (time.humane.tools): prod only, follows v* tags like
# Mail prod (./humane-mail.nix). Module: ht/apps/time/nix/deploy.nix.
{
  config,
  pkgs,
  inputs,
  ...
}:
let
  timePackages = inputs.ht.packages.x86_64-linux;
  sshKey = config.clan.core.vars.generators.openssh.files."ssh.id_ed25519".path;
in
{
  imports = [ ./humane-accounts.nix ];

  # CREDENTIALS_KEY encrypts the accounts provider's tokens Time keeps per
  # session (ht/apps/time/server/accounts-auth.ts); Time's own data is not
  # encrypted with it.
  #
  # NEVER regenerate this without need: a new key makes every stored session
  # unreadable, so everyone signs in to Time once more (silently while their
  # accounts session lasts). Nothing else is lost.
  clan.core.vars.generators.humane-time-prod = {
    files."time_env" = { };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      {
        echo "CREDENTIALS_KEY=$(openssl rand -hex 32)"
        echo "TIME_ADMIN_TOKEN=$(openssl rand -hex 32)"
      } > "$out/time_env"
    '';
  };

  # What Todos and Mail post to Time's omni log for the users they list
  # (timeEventsUsers): one token, held by all three.
  clan.core.vars.generators.humane-time-service = {
    files."time_env" = { };
    files."todo_env" = { };
    files."mail_env" = { };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      token=$(openssl rand -hex 32)
      for f in time_env todo_env mail_env; do echo "TIME_SERVICE_TOKEN=$token" > "$out/$f"; done
    '';
  };

  clan.core.state.humane-time = {
    folders = [ config.services.humane-time.instances.prod.dataDir ];
  };

  # Flow (./flow.nix) changes Beat's Google calendars for its agents: he
  # connects it with one click (ht's apps/time/server/connect.ts).
  systemd.services.humane-time-prod.environment.TIME_CONNECT_CLIENTS =
    "flow=https://flow.humane.tools/api/calendar/callback";

  services.humane-time.instances.prod = {
    enable = true;
    frontend = timePackages.time-frontend;
    backend = timePackages.time-backend;
    domain = "time.humane.tools";
    port = 3401;
    # No /metrics in Time yet; 3409 is kept for it (Mail's ports + 200).
    metricsPort = null;
    # Sign-in through humane.tools accounts (ht's ADR-005); the client secret
    # is in ./humane-accounts.nix.
    accountsUrl = "https://accounts.humane.tools";
    environmentFile = config.clan.core.vars.generators.humane-time-prod.files.time_env.path;
    extraEnvironmentFiles = [
      config.clan.core.vars.generators.humane-accounts-time.files.time_env.path
      config.clan.core.vars.generators.humane-time-service.files.time_env.path
      # Mail's Google client (./humane-mail.nix): Time reads Google calendars
      # with it; its redirect URIs list https://time.humane.tools/api/google/callback.
      config.clan.core.vars.generators.humane-mail-google.files.google_env.path
    ];
    autoUpdate = {
      enable = true;
      repo = "git@github.com:haglobah/ht.git";
      strategy = "tag";
      tagPattern = "v*";
      # The same deploy key Todo's and Mail's updaters use.
      sshKeyFile = sshKey;
      # nix-builds (clanServices/nix-builds) builds ht's buildJobs into R2;
      # orthanc only downloads. 12 ticks of 5 minutes give a build an hour
      # before a commit counts as bad.
      substituteOnly = true;
      buildAttempts = 12;
    };
  };
}
