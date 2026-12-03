# Todos' voice notes (ht's apps/todos/docs/fdr/FDR-006): prod Todos on orthanc
# keeps the jobs, the voice worker on cirdan (./todos-voice-worker.nix) does
# them, presenting `Authorization: Bearer <token>`. Shared, so both machines
# hold the same generated value; import this module on both sides
# (./todo-home.nix, ./todos-voice-worker.nix). Each side loads only its file.
{ pkgs, ... }:
{
  clan.core.vars.generators.todos-voice = {
    share = true;
    files = {
      # For todo-home-prod's envFiles.
      "todo_env" = { };
      # For the worker on cirdan. Owned by root (systemd reads an
      # EnvironmentFile before it drops to the unit's user): the file reaches
      # orthanc too, which has no user beat to own it.
      "worker_env" = { };
    };
    runtimeInputs = [ pkgs.openssl ];
    script = ''
      token=$(openssl rand -hex 32)
      echo "VOICE_WORKER_TOKEN=$token" > "$out/todo_env"
      echo "VOICE_WORKER_TOKEN=$token" > "$out/worker_env"
    '';
  };
}
