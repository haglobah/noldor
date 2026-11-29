# Lets the agent on cirdan (hotlustre, ~/.ssh/orthanc_deploy there) deploy
# orthanc: `clan machines update orthanc --build-host localhost` from cirdan.
# Root on orthanc only; no other machine takes this key. Together with the
# sops user `cirdan-agent` (granted only orthanc-age.key and the vars it
# generates), that is everything a deploy of orthanc needs and nothing more.
# A NixOS deploy is root on the target either way: the key can push and
# activate any system, so it is not restricted further.
{ ... }:
{
  users.users.root.openssh.authorizedKeys.keyFiles = [ ../keys/cirdan-agent-orthanc-deploy.pub ];
}
