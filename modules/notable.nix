# Notable sync server: Automerge sync, blob store and accounts for the
# Notable e-ink app and its PWA. Module and docs live in the notable repo
# (web/nix/module.nix, web/server/README.md).
# Accounts: `notable-admin user add <name>` on formenos; humaneToolsLinks below
# lets a humane tools account sign in as one.
# Needs inputs.notable.nixosModules.default, imported in clan.nix: `inputs`
# arrives via _module.args and can't be used in this module's imports.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  domain = "notable.hagenlocher.me";
  cfg = config.services.notable-server;
  # borg copies files while the server runs; a live WAL-mode SQLite file can
  # be inconsistent, so back up an online snapshot instead.
  snapshot = pkgs.writeShellScript "notable-db-snapshot" ''
    set -eu
    # sqlite3 would create a missing database as root, locking the service out.
    [ -e ${cfg.stateDir}/notable.db ] || exit 0
    mkdir -p ${cfg.stateDir}/backup
    ${lib.getExe pkgs.sqlite} ${cfg.stateDir}/notable.db ".backup '${cfg.stateDir}/backup/notable.db'"
  '';
in
{
  imports = [
    ./humane-accounts-notable-secret.nix
    ./links-notable-bridge-secret.nix
  ];

  services.notable-server = {
    enable = true;
    # 3030 is todo-home's sync port elsewhere in the clan; keep them apart.
    port = 3040;
    # Memory, docs in memory and sockets for the "notable" dashboard; scraped by
    # VictoriaMetrics on this machine (./metrics.nix).
    metricsPort = 3049;
    publicOrigin = "https://${domain}";
    # Behind Caddy every request comes from 127.0.0.1; the login rate limit
    # needs the client address from X-Forwarded-For.
    trustProxy = true;
    # An email in the login form signs in with the humane tools account (Todos' Better Auth on
    # orthanc, ./todo-home.nix) linked to a Notable account. Called server to server without
    # cookies, so todo-home needn't trust this origin.
    humaneToolsUrl = "https://todos.humane.tools";
    # The same humane tools account as Flow's allowlist (./flow.nix).
    humaneToolsLinks.beat = "hagenlob@posteo.de";
    # "Sign in with humane tools" through the accounts provider (ht's
    # ADR-005; todo-home prod on orthanc registers `notable` with
    # notableOrigins). The secret is shared with orthanc.
    accountsUrl = "https://accounts.humane.tools";
    environmentFile = config.clan.core.vars.generators.humane-accounts-notable.files.notable_env.path;
    # Readings: the server and the Links worker on orthanc (./links-worker.nix)
    # call each other with NOTABLE_LINKS_BRIDGE_SECRET; the worker holds the
    # same value as NOTABLE_BRIDGE_SECRET (./links-notable-bridge-secret.nix).
    # environmentFiles needs notable's module from its `readings` branch
    # (web/nix/module.nix); bump the notable input once that is on main.
    environmentFiles = [
      config.clan.core.vars.generators.links-notable-bridge.files.notable_env.path
    ];
    environment.NOTABLE_LINKS_WORKER_URL = "https://worker.links.humane.tools";
    # Flow connects to the library through it (Flow's AGENTS.md "Notable"):
    # on cirdan, and on gondor's local server (./flow-gondor.nix, on
    # 127.0.0.1:8040 and using this Notable), which needs the plain-http
    # localhost URLs. Notable asks before it sends a code to any of them, so
    # no page can have one sent to whatever listens on that port.
    connectClients.flow = [
      "https://flow.humane.tools/api/notable/callback"
      "http://127.0.0.1:8040/api/notable/callback"
      "http://localhost:8040/api/notable/callback"
    ];
  };

  services.caddy = {
    enable = true;
    virtualHosts.${domain}.extraConfig = ''
      reverse_proxy 127.0.0.1:${toString cfg.port}
    '';
  };

  clan.core.state.notable = {
    folders = [ cfg.stateDir ];
    preBackupScript = "${snapshot}";
  };
}
