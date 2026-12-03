# The voice worker of Todos' voice notes (ht's apps/todos/docs/fdr/FDR-006,
# apps/todos/backend/voice-worker.ts): asks prod Todos for recordings,
# transcribes them with ElevenLabs (the key Flow's voice input keeps, read
# from Flow's settings file at each use) and titles them with Claude Haiku
# under Beat's subscription (var flow-claude, ./flow.nix). Runs as beat,
# straight from the locked ht source: the worker needs nothing but Bun.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  vars = config.clan.core.vars.generators;
  # nixpkgs' Claude Code (unfree, allowed for this package only); the
  # latest-release override of ../home/pkgs/claude-code follows an unpinned
  # input that does not evaluate afresh once a new release is out.
  claudeCode =
    (import inputs.nixpkgs {
      inherit (pkgs.stdenv.hostPlatform) system;
      config.allowUnfreePredicate = p: lib.getName p == "claude-code";
    }).claude-code;
in
{
  imports = [ ./todos-voice-secret.nix ];

  systemd.services.todos-voice-worker = {
    description = "Todos voice notes: transcripts and titles";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    environment = {
      TODOS_URL = "https://todos.humane.tools";
      ELEVENLABS_KEY_FILE = "/home/beat/projects/hotlustre/data/appdata/voice/elevenlabs.json";
      CLAUDE_BIN = "${claudeCode}/bin/claude";
      VOICE_TITLE_MODEL = "haiku";
      HOME = "/home/beat";
    };
    serviceConfig = {
      User = "beat";
      ExecStart = "${pkgs.bun}/bin/bun ${inputs.ht}/apps/todos/backend/voice-worker.ts";
      EnvironmentFile = [
        vars.flow-claude.files.env.path
        vars.todos-voice.files.worker_env.path
      ];
      Restart = "always";
      RestartSec = 10;
      MemoryMax = "512M";
    };
  };
}
