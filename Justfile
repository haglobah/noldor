formenos:
    clan ssh formenos -c fish

# Built on aule like orthanc (deploy-orthanc), which copies the closure to
# formenos itself, so nothing of it lands in the deployer's store.
deploy-formenos:
    nix-builder up
    clan machines update formenos --build-host root@aule --upload-inputs

orthanc:
    clan ssh orthanc -c fish

# orthanc (4GB) OOMs on nix builds. Built on aule, which copies the closure to
# orthanc itself (machines/aule/deploys.nix), so a deploy from cirdan leaves
# nothing in cirdan's small store. --upload-inputs: aule can't read the
# private inputs. aule deletes itself when idle.
deploy-orthanc:
    nix-builder up
    clan machines update orthanc --build-host root@aule --upload-inputs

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
builder_warm := "git+ssh://git@github.com/haglobah/ht.git git+ssh://git@github.com/haglobah/media-inbox.git git+ssh://git@github.com/haglobah/notable.git git+ssh://git@github.com/haglobah/pushout.git"

# Boots the old image, deploys the current config (built on aule itself),
# realises the build inputs of builder_warm, snapshots it, drops older
# snapshots and deletes the server.
# Bake aule's current config and build inputs into a new snapshot.
builder-snapshot:
    nix-builder up
    clan machines update aule
    nix-builder warm {{builder_warm}}
    nix-builder snapshot
