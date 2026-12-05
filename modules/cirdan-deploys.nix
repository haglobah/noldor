# Lets the agent on cirdan (hotlustre, ~/.ssh/<machine>_deploy there) deploy
# the machine that imports this (orthanc, formenos): Flow's `deploy <machine>`
# runs clan from cirdan, built on aule (../machines/aule/deploys.nix,
# ./nix-builder-operator.nix on cirdan). Each machine takes only its own key,
# ../keys/cirdan-agent-<machine>-deploy.pub; aule takes another
# (../keys/cirdan-agent-aule-deploy.pub). Together with the sops user
# `cirdan-agent` (granted only <machine>-age.key and the vars it generates) and
# aule's Hetzner token, that is everything a deploy of the machine needs.
# A NixOS deploy is root on the target either way: the key can push and
# activate any system, so it is not restricted further.
{ config, ... }:
{
  users.users.root.openssh.authorizedKeys.keyFiles = [
    ../keys/cirdan-agent-${config.networking.hostName}-deploy.pub
  ];
}
