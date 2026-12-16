{
  writeShellApplication,
  inotify-tools,
  jq,
  wl-clipboard,
}:
writeShellApplication {
  name = "screencast-clipboard";
  runtimeInputs = [
    inotify-tools
    jq
    wl-clipboard
  ];
  text = builtins.readFile ./screencast-clipboard.sh;
}
