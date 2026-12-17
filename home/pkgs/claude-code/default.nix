# Claude Code from its latest release, ahead of nixpkgs.
#
# manifest.zst.json is Anthropic's release manifest: a version and the
# checksum of its binary per platform. The binary's URL contains the version,
# so a new release never invalidates it. `just update-claude` moves it to the
# latest release.
#
# When nixpkgs has caught up (its version >= the manifest's), we return the
# nixpkgs derivation unchanged and get its cached build.
{
  lib,
  claude-code,
  manifest ? lib.importJSON ./manifest.zst.json,
}:
if lib.versionAtLeast claude-code.version manifest.version then
  claude-code
else
  claude-code.override { inherit manifest; }
