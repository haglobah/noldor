{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  envFiles = [
    config.clan.core.vars.generators.todo-home-better-auth.files.env_file.path
    config.clan.core.vars.generators.todo-home-resend.files.env_file.path
    config.clan.core.vars.generators.todo-home-creem-api.files.env_file.path
    config.clan.core.vars.generators.todo-home-creem-webhook.files.env_file.path
  ];
  sshKey = config.clan.core.vars.generators.openssh.files."ssh.id_ed25519".path;
  # The Mail bridge token and origin, minted per instance in ./humane-mail.nix
  # so both sides of the bridge hold the same token.
  mailBridgeEnv =
    instance: config.clan.core.vars.generators."humane-mail-${instance}".files.todo_env.path;
  # The accounts provider's client secrets (./humane-accounts.nix), prod only.
  accountsEnv = map (gen: config.clan.core.vars.generators.${gen}.files.todo_env.path) [
    "humane-accounts-todos"
    "humane-accounts-mail"
    "humane-accounts-notable"
    "humane-accounts-links"
    "humane-accounts-time"
  ];
in
{
  imports = [
    ./humane-accounts.nix
    # Voice notes' worker token (ht FDR-006); the worker runs on cirdan.
    ./todos-voice-secret.nix
  ];

  clan.core.vars.generators = {
    todo-home-better-auth = {
      share = true;
      files."env_file" = { };
      runtimeInputs = [ pkgs.openssl ];
      script = ''
        echo "BETTER_AUTH_SECRET=$(openssl rand -base64 32)" > "$out/env_file"
      '';
    };
    todo-home-resend = {
      share = true;
      files."env_file" = { };
      prompts."resend-api-key" = {
        type = "line";
        description = "The resend api key";
      };
      script = ''
        echo "RESEND_API_KEY=$(cat $prompts/resend-api-key)" > "$out/env_file"
      '';
    };
    todo-home-creem-api = {
      share = true;
      files."env_file" = { };
      prompts."creem-api-key" = {
        type = "line";
        description = "The creem api key";
      };
      script = ''
        echo "CREEM_API_KEY=$(cat $prompts/creem-api-key)" > "$out/env_file"
      '';
    };
    todo-home-creem-webhook = {
      share = true;
      files."env_file" = { };
      prompts."creem-webhook-secret" = {
        type = "line";
        description = "The creem webhook secret";
      };
      script = ''
        echo "CREEM_WEBHOOK_SECRET=$(cat $prompts/creem-webhook-secret)" > "$out/env_file"
      '';
    };

  };

  # Who may record voice notes in prod Todos (ht FDR-006): Beat's account
  # (hagenlob@posteo.de), by its id. The work is done on cirdan
  # (./todos-voice-worker.nix).
  systemd.services.todo-home-prod.environment.VOICE_NOTES_USERS = "tzt7lUIH6N05pj8Q9lWZj5wMlAQWWksa";

  # Preserve the current test-mode behavior explicitly. Switch production only
  # together with matching live credentials and HT's public product configuration.
  systemd.services.todo-home-prod.environment.CREEM_TEST_MODE = lib.mkDefault "true";
  systemd.services.todo-home-dev.environment.CREEM_TEST_MODE = lib.mkDefault "true";

  clan.core.state.todo-home = {
    folders = [
      config.services.todo-home.prod.dataDir
      config.services.todo-home.dev.dataDir
    ];
  };
  services.todo-home.prod = {
    enable = true;
    domain = "todos.humane.tools";
    frontend = inputs.ht.packages.x86_64-linux.frontend-deploy;
    backend = inputs.ht.packages.x86_64-linux.backend;
    envFiles =
      envFiles
      ++ [
        (mailBridgeEnv "prod")
        config.clan.core.vars.generators.todos-voice.files.todo_env.path
        config.clan.core.vars.generators.humane-time-service.files.todo_env.path
      ]
      ++ accountsEnv;
    # The owner's todo actions go to Time's omni log (ht ADR-012).
    timeEventsUrl = "https://time.humane.tools/api/events";
    timeEventsUsers = [ "hagenlob@posteo.de" ];
    # humane.tools accounts as an OIDC provider (ht's docs/adr/ADR-005, stage
    # 2): sign-in moves to accounts.humane.tools (DNS: A record to orthanc,
    # DNS-only). Todos, Mail, Notable, Links and Time are its clients. The shared cookie
    # below stays until stage 3: Flow's core and notes.humane.tools still sign
    # in with it.
    accountsDomain = "accounts.humane.tools";
    mailOrigins = [ "https://mail.humane.tools" ];
    # Notable on formenos (./notable.nix).
    notableOrigins = [ "https://notable.hagenlocher.me" ];
    # Links (./links-worker.nix): the app takes the callback, the worker
    # exchanges the code (media-inbox's ADR-007).
    linksOrigins = [ "https://links.humane.tools" ];
    # Time (./humane-time.nix): OIDC_TIME_REDIRECT_URLS.
    timeOrigins = [ "https://time.humane.tools" ];
    # Shared sessions with mail.humane.tools (ht/apps/mail/README.md, "Running
    # against a real account"): the parent cookie domain lets a Todo login
    # carry over to Mail; the prefix is new, so every user signs in once more
    # after the first rollout. Mail's origin must be trusted or Better Auth
    # refuses its proxied cookie-bearing requests (sign-out) as "Invalid origin".
    # Notes on pushout (./pushout-notes.nix) signs in the same way.
    sharedCookieDomain = "humane.tools";
    cookiePrefix = "humane-shared";
    trustedOrigins = [
      "https://mail.humane.tools"
      "https://notes.humane.tools"
      # hotlustre on cirdan (./flow.nix), and its Review app (./review.nix)
      "https://flow.humane.tools"
      "https://review.humane.tools"
    ];
    # Apps of Beat's that connect his whole list with one click (ht ADR-006
    # §6, /api/connect): Flow's callback per instance, exact URLs. cirdan
    # (./flow.nix) keeps notes' task lines and todos in step; gondor's
    # (./flow-gondor.nix) is opened at either loopback name.
    connectClients.flow = [
      "https://flow.humane.tools/api/objects/callback"
      "http://127.0.0.1:8040/api/objects/callback"
      "http://localhost:8040/api/objects/callback"
    ];
    # Time lists each project's todos beside its plan.
    connectClients.time = [ "https://time.humane.tools/api/todos/callback" ];
    authPort = 3001;
    syncPort = 3030;
    # Loopback only; vmagent scrapes it (./metrics-shipper.nix).
    metricsPort = 3039;
    # The module turns the boot-time topology split on by default. Prod stays
    # off until the runbook (ht/apps/todos/docs/design/topology-deploy.md: backup,
    # copy, dry run) has been walked for the M3 tag.
    topologyMigrateOnBoot = true;

    autoUpdate = {
      enable = true;
      repo = "git@github.com:haglobah/ht.git";
      strategy = "tag";
      tagPattern = "v*";
      interval = "*:0/1";
      # This key is added to github
      sshKeyFile = sshKey;
      # nix-builds (clanServices/nix-builds) builds ht's buildJobs into R2;
      # orthanc only downloads. 60 ticks of a minute give a build an hour
      # before a commit counts as bad.
      substituteOnly = true;
      buildAttempts = 60;
      # NOTE: This is the derivation the autoupdater tries to build.
      # Optimally, I'd like this to be derived from `services.todo-home.<name>.frontend`,
      # and get rid of the sync server coupling in ht/flake.nix
      frontendFlakeOutput = "frontend-deploy";
    };
  };
  services.todo-home.dev = {
    enable = true;
    domain = "dev.todos.humane.tools";
    frontend = inputs.ht.packages.x86_64-linux.frontend-deploy-dev;
    backend = inputs.ht.packages.x86_64-linux.backend;
    envFiles = envFiles ++ [ (mailBridgeEnv "dev") ];
    # No parent cookie domain here: every humane.tools subdomain would join
    # the trust boundary, and production cookies must never reach dev. The
    # distinct prefix keeps prod's shared cookies unreadable here regardless.
    # Mail's proxied login still works without shared cookies; only seamless
    # session hand-over between dev.todos and dev.mail is lost.
    cookiePrefix = "humane-dev";
    trustedOrigins = [ "https://dev.mail.humane.tools" ];
    authPort = 3101;
    syncPort = 3130;
    metricsPort = 3139;

    autoUpdate = {
      enable = true;
      repo = "git@github.com:haglobah/ht.git";
      branch = "main";
      interval = "*:0/1";
      # This key is added to github
      sshKeyFile = sshKey;
      # nix-builds (clanServices/nix-builds) builds ht's buildJobs into R2;
      # orthanc only downloads. 60 ticks of a minute give a build an hour
      # before a commit counts as bad.
      substituteOnly = true;
      buildAttempts = 60;
      # NOTE: This is the derivation the autoupdater tries to build.
      # Optimally, I'd like this to be derived from `services.todo-home.<name>.frontend`,
      # and get rid of the sync server coupling in ht/flake.nix
      frontendFlakeOutput = "frontend-deploy-dev";
    };
  };
}
