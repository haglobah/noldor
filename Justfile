formenos:
    clan ssh formenos -c fish

# Built on aule like orthanc (deploy-orthanc), which copies the closure to
# formenos itself, so nothing of it lands in the deployer's store.
deploy-formenos: (deploy-detached "formenos")

orthanc:
    clan ssh orthanc -c fish

# orthanc (4GB) OOMs on nix builds. Built on aule, which copies the closure to
# orthanc itself (machines/aule/deploys.nix), so a deploy from cirdan leaves
# nothing in cirdan's small store. aule fetches the flake inputs itself
# (machines/aule/github-read.nix), so only noldor's source is uploaded.
# aule deletes itself when idle.
deploy-orthanc: (deploy-detached "orthanc")

# Deploys main as committed (not the working tree) from a worktree of it,
# in the background: the recipe returns once aule is up and the deploy has
# started. A second deploy of the same machine waits for the first. The
# worktree is removed afterwards unless the deploy failed or left changes
# in it (generated vars): then the log names it, so they can be kept.
[private]
deploy-detached machine:
    #!/usr/bin/env bash
    set -euo pipefail
    state=${XDG_STATE_HOME:-$HOME/.local/state}/noldor-deploy
    mkdir -p "$state"
    log=$state/{{machine}}.log
    rev=$(git rev-parse --short main)
    nix-builder up
    tree=$(mktemp -d -t noldor-deploy-{{machine}}-XXXXXX)
    git worktree add --quiet --detach "$tree" "$rev"
    repo=$PWD
    setsid nohup bash -c '
      machine=$1 tree=$2 repo=$3 rev=$4 lock=$5
      exec 9>"$lock"
      flock 9
      echo "$(date -Is) deploying $machine at main $rev"
      if (cd "$tree" && clan machines update "$machine" --build-host root@aule); then
        status=done
      else
        status=FAILED
      fi
      if [ "$status" = done ] && [ -z "$(git -C "$tree" status --porcelain)" ]; then
        git -C "$repo" worktree remove "$tree"
      else
        echo "kept the worktree $tree (remove: git worktree remove --force $tree)"
      fi
      echo "$(date -Is) $status: $machine at main $rev"
    ' deploy {{machine}} "$tree" "$repo" "$rev" "$state/{{machine}}.lock" >>"$log" 2>&1 </dev/null &
    echo "aule started, rebuilding {{machine}} at main $rev (log: just deploy-log {{machine}})"

# Follow the background deploys of a machine.
deploy-log machine:
    tail -n 40 -f ${XDG_STATE_HOME:-$HOME/.local/state}/noldor-deploy/{{machine}}.log

storage-box:
    ssh -p 23 u366465@u366465.your-storagebox.de

# Tunnel the formenos dashboards to localhost. Ctrl-C closes them.
dash:
    @echo "vmui            http://localhost:18428/vmui  (Dashboards tab)"
    @echo "VictoriaLogs    http://localhost:19428/select/vmui"
    @echo "vmalert         http://localhost:18880"
    @echo "Alertmanager    http://localhost:19093"
    @echo "Gatus           http://localhost:18085"
    ssh -N -o ExitOnForwardFailure=yes \
        -L 18428:127.0.0.1:8428 \
        -L 19428:127.0.0.1:9428 \
        -L 18880:127.0.0.1:8880 \
        -L 19093:127.0.0.1:9093 \
        -L 18085:127.0.0.1:8085 \
        formenos

# Only aule pushes to the R2 cache (clanServices/nix-builds). Evaluates
# without building, so a missing output shows as missing.
# Show whether an installable's outputs are in the R2 cache, with signatures.
cache-check installable:
    nix eval --raw {{installable}}.outPath | xargs sudo nix-cache-info

# aule, the on-demand build machine (docs/nix-builder.md). The scheduler on
# orthanc starts it; it deletes itself when idle. Billed per started hour.
# Delete aule now.
builder-down:
    nix-builder down

# Show aule, its snapshots and the address `clan machines update aule` uses.
builder-status:
    nix-builder status

# Repos whose buildJobs' build inputs go into aule's snapshot, so a fresh
# aule doesn't download them for every build. Missing a repo only costs time.
builder_warm := "git+ssh://git@github.com/haglobah/ht.git git+ssh://git@github.com/haglobah/media-inbox.git git+ssh://git@github.com/haglobah/notable.git"

# Boots the old image, deploys the current config (built on aule itself),
# realises the build inputs of builder_warm, snapshots it, drops older
# snapshots and deletes the server.
# Bake aule's current config and build inputs into a new snapshot.
builder-snapshot:
    nix-builder up
    clan machines update aule
    nix-builder warm {{builder_warm}}
    nix-builder snapshot

# Pin the latest Claude Code release (home/pkgs/claude-code).
update-claude:
    #!/usr/bin/env bash
    set -euo pipefail
    base=https://downloads.claude.ai/claude-code-releases
    manifest=home/pkgs/claude-code/manifest.zst.json
    version=$(curl -fsSL "$base/latest")
    new=$(curl -fsSL "$base/$version/manifest.zst.json")
    printf '%s\n' "$new" > "$manifest"
    echo "claude-code $version"
