# Lets the agent on cirdan (hotlustre, ~/.ssh/orthanc_deploy there) deploy
# orthanc: `just deploy-orthanc` from cirdan, built on aule
# (../machines/aule/deploys.nix, ./nix-builder-operator.nix on cirdan).
# Root on orthanc only; no other machine takes this key (aule takes its own,
# ../keys/cirdan-agent-aule-deploy.pub). Together with the sops user
# `cirdan-agent` (granted only orthanc-age.key and the vars it generates) and
# aule's Hetzner token, that is everything a deploy of orthanc needs.
# A NixOS deploy is root on the target either way: the key can push and
# activate any system, so it is not restricted further.
{ ... }:
{
  users.users.root.openssh.authorizedKeys.keyFiles = [ ../keys/cirdan-agent-orthanc-deploy.pub ];
}
