#!/usr/bin/env bash
# Moves cirdan (Flow, the notes hub, Review) to a new server. The machine keeps
# its name, so its vars come along: host key, machine age key, backup key,
# GitHub key. Run from gondor in the noldor checkout, in this order:
#
#   scripts/move-cirdan.sh hardware NEW_IP  # facter.json + its disks; disko.nix then gets written for them
#   scripts/move-cirdan.sh install NEW_IP   # NixOS on it, the apps held stopped
#   scripts/move-cirdan.sh copy NEW_IP      # while the old one runs; repeat as often as you like
#   scripts/move-cirdan.sh cutover NEW_IP   # old apps stopped, last copy, new one rebooted with the data
#   (DNS: the six A records to NEW_IP)
#   scripts/move-cirdan.sh retire           # old one powered off once the new one works
#
# Root on both through your ssh agent (`ssh-add -l` lists your key): the old
# box pushes straight to the new one with the agent forwarded, so the 47 GB
# never pass through gondor.
set -euo pipefail

OLD=2.29.126.128
OLD_PORT=443
cmd=${1:-}
NEW=${2:-}

ssh_old() { ssh -A -p "$OLD_PORT" "root@$OLD" "$@"; }
ssh_new() { ssh -o StrictHostKeyChecking=accept-new "root@$NEW" "$@"; }
need_new() { [[ -n $NEW ]] || { echo "usage: $0 $cmd NEW_IP" >&2; exit 2; }; }

# What the new box must not run before it has the data: Flow's core would start
# on an empty data dir, the voice worker would take Todos' jobs twice, vmagent
# would report a second cirdan. Masked in /run, so the cutover's reboot lifts it.
APPS=(
  hotlustre.service hotlustre-review.service flow-update-hotlustre.service
  pushout-notes.service pushout-notes-sync.service
  todos-voice-worker.service vmagent.service caddy.service
)

# Everything else in /var/lib comes from the config or the vars.
VAR_LIB=(caddy flow-backup nix-builder notable-apk private/pushout-notes pushout-notes-updater review-backup tor updater-alerts)

hold() {
  "$@" "systemctl mask --runtime --now ${APPS[*]} && systemctl stop '*.timer' && systemctl stop user@1000.service"
}

copy() {
  local dirs=()
  for d in "${VAR_LIB[@]}"; do dirs+=("/var/lib/./$d"); done
  ssh_old "set -e
    ssh -o StrictHostKeyChecking=accept-new root@$NEW true
    rsync -aHAX --numeric-ids --delete --info=progress2 /home/ root@$NEW:/home/
    rsync -aHAXR --numeric-ids --delete ${dirs[*]} root@$NEW:/var/lib/"
}

case $cmd in
  hardware)
    need_new
    nix run .#clan-cli -- machines update-hardware-config cirdan --target-host "root@$NEW" --host-key-check none --yes
    ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "root@$NEW" \
      'lsblk -d -o NAME,SIZE,MODEL,TYPE; ls -l /dev/disk/by-id/ | grep -v part'
    echo "Next: disko.nix for these disks (machines/cirdan/disko.nix), then: $0 install $NEW"
    ;;
  install)
    need_new
    nix run .#clan-cli -- machines install cirdan --target-host "root@$NEW" \
      --update-hardware-config none --host-key-check none --yes
    # The rescue system's host key is gone; the new one is cirdan's.
    ssh-keygen -R "$NEW" >/dev/null 2>&1 || true
    until ssh_new true 2>/dev/null; do sleep 5; done
    hold ssh_new
    echo "Installed and held. Next: $0 copy $NEW"
    ;;
  copy)
    need_new
    copy
    ;;
  cutover)
    need_new
    echo "Stopping Flow, the notes hub and Review on the old cirdan (Flow is down from here)."
    hold ssh_old
    copy
    ssh_new 'systemctl reboot' || true
    sleep 20
    until ssh_new 'systemctl is-active hotlustre.service' 2>/dev/null; do sleep 5; done
    cat <<MSG
The new cirdan runs with the data. Now in Cloudflare (DNS only, grey cloud), the A records to $NEW:
  flow.humane.tools  notes.humane.tools  review.humane.tools
  beathagenlocher.com  www.beathagenlocher.com  preview.beathagenlocher.com
Then clan.nix and modules/flow-gondor.nix get the new IP, and gondor a \`clan machines update gondor\`.
MSG
    ;;
  retire)
    ssh_old 'systemctl poweroff' || true
    echo "Old cirdan powered off. Delete it at Hetzner after a few days."
    ;;
  *)
    sed -n '2,15p' "$0" >&2
    exit 2
    ;;
esac
