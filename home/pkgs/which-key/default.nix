# Keybinding overlay GNOME Shell extension; see extension/extension.js.
{ stdenvNoCC, glib }:
stdenvNoCC.mkDerivation {
  pname = "gnome-shell-extension-which-key";
  version = "1";
  src = ./extension;
  nativeBuildInputs = [ glib ];
  installPhase = ''
    dir=$out/share/gnome-shell/extensions/which-key@noldor
    mkdir -p $dir
    cp -r . $dir
    glib-compile-schemas $dir/schemas
  '';
  passthru.extensionUuid = "which-key@noldor";
}
