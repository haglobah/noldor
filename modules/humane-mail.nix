# Humane Mail on orthanc: dev follows ht main, prod follows v* tags, like Todo.
# Module and rollout notes: ht/apps/mail/docs/production.md; the Todo-side
# settings this pairs with live in ./todo-home.nix.
{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  mailPackages = inputs.ht.packages.x86_64-linux;
  sshKey = config.clan.core.vars.generators.openssh.files."ssh.id_ed25519".path;

  # One generator per instance: dev and prod must not share a credentials key
  # or bridge token. Two files come out of one run so both sides of the Todo
  # bridge hold the same token: `mail_env` is the Mail engine's environment
  # file, `todo_env` joins the matching Todo instance's envFiles.
  #
  # NEVER regenerate an instance whose Mail database holds accounts: a new
  # CREDENTIALS_KEY makes every stored IMAP credential unreadable and the
  # accounts have to be added again. The engine then logs "Unsupported state
  # or unable to authenticate data".
  bridge = origin: {
    share = true;
    files."mail_env" = { };
    files."todo_env" = { };
    prompts."vapid-subject" = {
      type = "line";
      description = "Web push contact for ${origin}, a mailto: address (VAPID_SUBJECT)";
    };
    runtimeInputs = [
      pkgs.openssl
      pkgs.coreutils
    ];
    # The VAPID pair is what `bunx web-push generate-vapid-keys` produces:
    # P-256, private key = the 32 raw bytes at offset 7 of the SEC1 DER,
    # public key = the 65-byte uncompressed point, both base64url unpadded.
    script = ''
      tmp=$(mktemp -d)
      openssl ecparam -name prime256v1 -genkey -noout -out "$tmp/vapid.pem"
      vapid_private=$(openssl ec -in "$tmp/vapid.pem" -outform DER 2>/dev/null \
        | head -c 39 | tail -c 32 | base64 -w0 | tr '+/' '-_' | tr -d '=')
      vapid_public=$(openssl ec -in "$tmp/vapid.pem" -pubout -outform DER 2>/dev/null \
        | tail -c 65 | base64 -w0 | tr '+/' '-_' | tr -d '=')
      rm -rf "$tmp"
      bridge_token=$(openssl rand -hex 32)
      {
        echo "CREDENTIALS_KEY=$(openssl rand -hex 32)"
        echo "MAIL_BRIDGE_TOKEN=$bridge_token"
        echo "VAPID_PUBLIC_KEY=$vapid_public"
        echo "VAPID_PRIVATE_KEY=$vapid_private"
        echo "VAPID_SUBJECT=$(cat "$prompts/vapid-subject")"
      } > "$out/mail_env"
      {
        echo "MAIL_BRIDGE_TOKEN=$bridge_token"
        echo "MAIL_BRIDGE_ORIGIN=${origin}"
      } > "$out/todo_env"
    '';
  };

  # The Google OAuth client for "Sign in with Google" (ht FDR-003). Its own
  # generator, separate from `bridge`, so entering or rotating the client
  # never regenerates CREDENTIALS_KEY. One client serves both instances; its
  # redirect URIs must list each origin + /api/oauth/google/callback.
  googleOAuth = {
    files."google_env" = { };
    prompts."client-id" = {
      type = "line";
      description = "Google OAuth client ID for Humane Mail (client_id in the downloaded JSON)";
    };
    prompts."client-secret" = {
      type = "hidden";
      description = "Google OAuth client secret for Humane Mail (client_secret in the downloaded JSON)";
    };
    runtimeInputs = [ pkgs.coreutils ];
    script = ''
      {
        echo "GOOGLE_OAUTH_CLIENT_ID=$(cat "$prompts/client-id")"
        echo "GOOGLE_OAUTH_CLIENT_SECRET=$(cat "$prompts/client-secret")"
      } > "$out/google_env"
    '';
  };
  googleEnv = config.clan.core.vars.generators.humane-mail-google.files.google_env.path;

  # Read & review ↔ Links (ht's docs/adr/ADR-007): prod Mail and the Links
  # worker (./links-worker.nix) hold one secret, and Mail names each owner by
  # their humane.tools account, which Links records at sign-in. Its own
  # generator, so it never touches CREDENTIALS_KEY. Prod only: dev Mail signs
  # in against dev Todos, whose users Links does not know, so dev runs
  # without the bridge.
  linksBridge = {
    files."mail_env" = { };
    files."links_env" = { };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      secret=$(openssl rand -hex 32)
      echo "LINKS_BRIDGE_TOKEN=$secret" > "$out/mail_env"
      echo "MAIL_BRIDGE_SECRET=$secret" > "$out/links_env"
    '';
  };

  # Native push to the Mail iOS shell (ht's ADR-008 step 2): the APNs auth
  # key Humane Tools, Inc. made in the developer portal (Keys, Apple Push
  # Notifications service). Its own generator, so it never touches
  # CREDENTIALS_KEY. Prod only: the shell loads mail.humane.tools.
  apns = {
    files."mail_env" = { };
    prompts."key-id" = {
      type = "line";
      description = "APNs auth key ID (the 10 characters in AuthKey_<id>.p8)";
    };
    prompts."team-id" = {
      type = "line";
      description = "Apple Developer team ID of Humane Tools, Inc.";
    };
    prompts."key" = {
      type = "multiline";
      description = "The APNs auth key: the whole AuthKey_<id>.p8 file";
    };
    runtimeInputs = [ pkgs.coreutils ];
    # The engine takes the .p8 base64-encoded on one line (APNS_KEY).
    script = ''
      {
        echo "APNS_KEY_ID=$(cat "$prompts/key-id")"
        echo "APNS_TEAM_ID=$(cat "$prompts/team-id")"
        echo "APNS_KEY=$(base64 -w0 "$prompts/key")"
      } > "$out/mail_env"
    '';
  };

  common = {
    enable = true;
    frontend = mailPackages.mail-frontend;
    backend = mailPackages.mail-backend;
    autoUpdate = {
      enable = true;
      repo = "git@github.com:haglobah/ht.git";
      # The same deploy key Todo's updaters use; it is registered on GitHub.
      sshKeyFile = sshKey;
      # nix-builds (clanServices/nix-builds) builds ht's buildJobs into R2;
      # orthanc only downloads. 12 ticks of 5 minutes give a build an hour
      # before a commit counts as bad.
      substituteOnly = true;
      buildAttempts = 12;
    };
  };
in
{
  imports = [ ./humane-accounts.nix ];

  clan.core.vars.generators = {
    humane-mail-prod = bridge "https://mail.humane.tools";
    humane-mail-dev = bridge "https://dev.mail.humane.tools";
    humane-mail-google = googleOAuth;
    mail-links-bridge = linksBridge;
    humane-mail-apns = apns;
  };

  clan.core.state.humane-mail = {
    folders = [
      config.services.humane-mail.instances.prod.dataDir
      config.services.humane-mail.instances.dev.dataDir
    ];
  };

  # Flow (./flow.nix) reads Beat's mail for its agents: he connects it with one
  # click behind his humane.tools sign-in (ht's apps/mail/server/connect.ts).
  systemd.services.humane-mail-prod.environment.MAIL_CONNECT_CLIENTS =
    "flow=https://flow.humane.tools/api/mail/callback";

  services.humane-mail.instances = {
    prod = common // {
      domain = "mail.humane.tools";
      port = 3201;
      # /metrics on 127.0.0.1, scraped by vmagent (./metrics-shipper.nix).
      metricsPort = 3209;
      authServiceUrl = "https://todos.humane.tools";
      # Sign-in through humane.tools accounts (ht's ADR-005, stage 2); the
      # client secret is in ./humane-accounts.nix.
      accountsUrl = "https://accounts.humane.tools";
      linksWorkerUrl = "https://worker.links.humane.tools";
      environmentFile = config.clan.core.vars.generators.humane-mail-prod.files.mail_env.path;
      extraEnvironmentFiles = [
        googleEnv
        config.clan.core.vars.generators.humane-accounts-mail.files.mail_env.path
        config.clan.core.vars.generators.mail-links-bridge.files.mail_env.path
        config.clan.core.vars.generators.humane-mail-apns.files.mail_env.path
        config.clan.core.vars.generators.humane-time-service.files.mail_env.path
      ];
      # The owner's mail actions go to Time's omni log (ht ADR-012).
      timeEventsUrl = "https://time.humane.tools/api/events";
      timeEventsUsers = [ "hagenlob@posteo.de" ];
      autoUpdate = common.autoUpdate // {
        strategy = "tag";
        tagPattern = "v*";
      };
    };
    dev = common // {
      domain = "dev.mail.humane.tools";
      port = 3301;
      metricsPort = 3309;
      authServiceUrl = "https://dev.todos.humane.tools";
      environmentFile = config.clan.core.vars.generators.humane-mail-dev.files.mail_env.path;
      extraEnvironmentFiles = [ googleEnv ];
      # Dev deploys on every push to main, and orthanc's disk is small: one
      # known-good snapshot to roll back to and one nightly are enough.
      backup = {
        keepKnownGood = 1;
        keepOther = 1;
      };
      autoUpdate = common.autoUpdate // {
        strategy = "branch";
        branch = "main";
      };
    };
  };
}
