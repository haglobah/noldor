# GNOME VM test of the keybinding overlay (home/pkgs/which-key). Alice logs in
# to GNOME with it, zen and run-or-raise enabled. The test types keys
# through QEMU and reads the shell's state over org.gnome.Shell.Eval.
{ pkgs, ... }:
let
  whichKey = pkgs.callPackage ../home/pkgs/which-key { };
  zen = pkgs.callPackage ../home/pkgs/zen { };
  runOrRaise = pkgs.gnomeExtensions.run-or-raise;
  # Super+B raises the window titled "beta".
  shortcuts = pkgs.writeText "shortcuts.conf" ''
    <Super>b,true,,/^beta$/
  '';
  wm = "org.gnome.desktop.wm.keybindings";
  bindings = pkgs.writeText "bindings.json" (
    builtins.toJSON (
      [
        {
          label = "Beta";
          accelerator = "<Super>b";
        }
        {
          label = "Next window";
          schema = wm;
          setting = "switch-windows";
        }
        {
          label = "Zen mode";
          extension = zen.extensionUuid;
          setting = "enter-zen";
        }
        # None of these has a key to show, and none may break the overlay.
        {
          label = "Unset";
          schema = wm;
          setting = "minimize";
        }
        {
          label = "No such schema";
          schema = "org.example.missing";
          setting = "x";
        }
        {
          label = "No such setting";
          schema = wm;
          setting = "missing";
        }
        {
          label = "No such extension";
          extension = "missing@example.org";
          setting = "x";
        }
      ]
      # About as many as Beat has, for the layout.
      ++ map (key: {
        label = "Application ${key}";
        accelerator = "<Super>${key}";
      }) (pkgs.lib.stringToCharacters "cdefghijkmoprstuvwy")
    )
  );
in
pkgs.testers.runNixOSTest {
  name = "which-key";

  nodes.machine = {
    imports = [ "${pkgs.path}/nixos/tests/common/user-account.nix" ];

    virtualisation.memorySize = 2048;

    services.displayManager.gdm.enable = true;
    services.displayManager.autoLogin = {
      enable = true;
      user = "alice";
    };
    services.desktopManager.gnome.enable = true;

    # Eval only works in unsafe mode.
    systemd.user.services."org.gnome.Shell@".serviceConfig.ExecStart = [
      ""
      "${pkgs.gnome-shell}/bin/gnome-shell --unsafe-mode"
    ];

    environment.systemPackages = [
      whichKey
      zen
      runOrRaise
      pkgs.zenity
    ];

    programs.dconf.profiles.user.databases = [
      {
        settings = {
          "org/gnome/shell" = {
            enabled-extensions = [
              whichKey.extensionUuid
              zen.extensionUuid
              runOrRaise.extensionUuid
            ];
            welcome-dialog-last-shown-version = "999";
          };
          "org/gnome/desktop/wm/keybindings" = {
            switch-windows = [ "<Super>Tab" ];
            minimize = pkgs.lib.gvariant.mkEmptyArray pkgs.lib.gvariant.type.string;
          };
          "org/gnome/settings-daemon/plugins/media-keys".custom-keybindings = [
            "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/"
          ];
          "org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0" = {
            name = "Warmer";
            binding = "<Shift><Super>comma";
            command = "true";
          };
        };
      }
    ];

    systemd.tmpfiles.rules = [
      "d /home/alice/.config 0755 alice users -"
      "d /home/alice/.config/run-or-raise 0755 alice users -"
      "L+ /home/alice/.config/run-or-raise/shortcuts.conf - - - - ${shortcuts}"
      "d /home/alice/.config/which-key 0755 alice users -"
      "L+ /home/alice/.config/which-key/bindings.json - - - - ${bindings}"
    ];
  };

  testScript =
    { nodes, ... }:
    let
      uid = toString nodes.machine.users.users.alice.uid;
    in
    ''
      import json
      import shlex
      import time

      def js(code):
          """Evaluate code in GNOME Shell and return its JSON result."""
          out = machine.succeed(
              "runuser -u alice -- env XDG_RUNTIME_DIR=/run/user/${uid} "
              "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/${uid}/bus "
              "busctl --user --json=short call org.gnome.Shell /org/gnome/Shell "
              f"org.gnome.Shell Eval s {shlex.quote(code)}"
          )
          ok, result = json.loads(out)["data"]
          assert ok, f"Eval failed: {code}: {result}"
          return json.loads(result) if result else None

      def state():
          return js("""(() => {
              const texts = a => [...(a.text ? [a.text] : []), ...a.get_children().flatMap(texts)];
              const panels = Main.layoutManager.uiGroup.get_children().filter(a => a.name === 'which-key');
              const m = Main.layoutManager.currentMonitor;
              return {
                  focus: global.display.focus_window?.title ?? null,
                  panels: panels.length,
                  opaque: panels.every(a => a.opacity === 255),
                  inside: panels.every(a => a.width > 0 && a.x >= m.x && a.y >= m.y &&
                      a.x + a.width <= m.x + m.width && a.y + a.height <= m.y + m.height),
                  clickThrough: panels.every(a => !a.contains(global.stage.get_actor_at_pos(
                      imports.gi.Clutter.PickMode.REACTIVE, a.x + a.width / 2, a.y + a.height / 2))),
                  texts: panels.flatMap(texts),
                  overview: Main.overview.visible,
              };
          })()""")

      def wait_for(predicate, what, timeout=30):
          deadline = time.monotonic() + timeout
          while time.monotonic() < deadline:
              if predicate(state()):
                  return
              time.sleep(0.5)
          print(machine.execute("journalctl -b --no-pager -o cat _COMM=gnome-shell + _COMM=.gnome-shell-wr | tail -n 60")[1])
          raise AssertionError(f"Timed out waiting for {what}: {state()}")

      def focus_is(title):
          return lambda s: s["focus"] == title

      def spawn(title):
          js(f"GLib.spawn_command_line_async('${pkgs.zenity}/bin/zenity --info --title={title} --text={title}')")

      def activate(title):
          js(f"Main.activateWindow(global.display.list_all_windows().find(w => w.title === '{title}'))")

      def press(keys):
          machine.send_key(keys)

      toggle = "meta_l-slash"

      def is_open(s):
          return s["panels"] == 1 and s["opaque"]

      def is_closed(s):
          return s["panels"] == 0

      def shows(s, key, label):
          return (key, label) in zip(s["texts"], s["texts"][1:])

      with subtest("GNOME starts with the extensions enabled"):
          machine.wait_for_unit("display-manager.service")
          machine.wait_for_file("/run/user/${uid}/wayland-0")
          machine.wait_until_succeeds(
              "runuser -u alice -- env DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/${uid}/bus "
              "gdbus call --session -d org.gnome.Shell -o /org/gnome/Shell "
              "-m org.gnome.Shell.Eval Main.layoutManager._startingUp | grep -q 'true,..false'"
          )
          for uuid in ["${whichKey.extensionUuid}", "${zen.extensionUuid}", "${runOrRaise.extensionUuid}"]:
              assert js(f"Main.extensionManager.lookup('{uuid}')?.state") == 1, uuid
          js("Main.overview.hide()")
          spawn("beta")
          wait_for(focus_is("beta"), "beta")
          spawn("alpha")
          wait_for(focus_is("alpha"), "alpha")

      with subtest("Super+/ shows the bindings and leaves the focus alone"):
          press(toggle)
          wait_for(is_open, "the overlay")
          s = state()
          assert s["focus"] == "alpha", s
          assert s["inside"], s
          assert s["clickThrough"], s
          for layer in ["Super", "Super + Shift"]:
              assert layer in s["texts"], s
          for key, label in [("b", "Beta"), ("Tab", "Next window"), ("z", "Zen mode"),
                             (",", "Warmer"), ("/", "Close this")]:
              assert shows(s, key, label), (key, label, s)
          for label in ["Unset", "No such schema", "No such setting", "No such extension"]:
              assert label not in s["texts"], (label, s)
          machine.screenshot("which-key")

      with subtest("Super+/ hides it again"):
          press(toggle)
          wait_for(is_closed, "the overlay to close")
          assert not state()["overview"], "Super opened the overview"

      with subtest("A shortcut works while the overlay is open and hides it"):
          press(toggle)
          wait_for(is_open, "the overlay")
          press("meta_l-b")
          wait_for(lambda s: is_closed(s) and s["focus"] == "beta", "run-or-raise to raise beta")
          press(toggle)
          wait_for(is_open, "the overlay")
          press("meta_l-tab")
          wait_for(lambda s: is_closed(s) and s["focus"] == "alpha", "Super+Tab to alpha")

      with subtest("A changed key shows the next time it opens"):
          js("""new Gio.Settings({schema_id: '${wm}'})
              .set_strv('switch-windows', ['<Super>n'])""")
          press(toggle)
          wait_for(lambda s: is_open(s) and shows(s, "n", "Next window"), "the new key")

      with subtest("Disabling the extension removes the overlay"):
          js("Main.extensionManager.disableExtension('${whichKey.extensionUuid}')")
          wait_for(is_closed, "the overlay to go")
    '';
}
