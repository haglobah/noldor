// Which key: Super+/ shows the configured keybindings at the bottom of the
// screen, grouped by modifiers; Super+/ again hides them. The overlay takes
// neither focus nor clicks, so every shortcut works while it is open, and
// using one hides it.
//
// Entries come from ~/.config/which-key/bindings.json (home/modules/which-key.nix)
// and from GNOME's custom shortcuts, read anew each time the overlay opens.
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import St from 'gi://St';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const TOGGLE = 'toggle-which-key';
const MEDIA_KEYS = 'org.gnome.settings-daemon.plugins.media-keys';
const FADE_MS = 100;
const MIN_ROWS = 9;
const MAX_ROWS = 30;

const MODIFIERS = ['Super', 'Ctrl', 'Alt', 'Shift'];
const MODIFIER_NAMES = {primary: 'Ctrl', control: 'Ctrl', ctrl: 'Ctrl', super: 'Super', alt: 'Alt', shift: 'Shift'};
const KEY_NAMES = {
    comma: ',', period: '.', slash: '/', space: 'Space', Escape: 'Esc',
    Up: '↑', Down: '↓', Left: '←', Right: '→',
    XF86MonBrightnessUp: 'Brightness ↑', XF86MonBrightnessDown: 'Brightness ↓',
};

// '<Shift><Super>comma' => {layer: 'Super + Shift', key: ','}
function parseAccelerator(accelerator) {
    const held = new Set();
    const key = accelerator.replace(/<(\w+)>/g, (match, modifier) => {
        held.add(MODIFIER_NAMES[modifier.toLowerCase()] ?? modifier);
        return '';
    });
    const order = modifier => (MODIFIERS.indexOf(modifier) + MODIFIERS.length + 1) % (MODIFIERS.length + 1);
    return {
        layer: [...held].sort((a, b) => order(a) - order(b)).join(' + '),
        key: KEY_NAMES[key] ?? key.replace(/^XF86/, ''),
    };
}

// Gio.Settings aborts the whole shell on an unknown schema, so look first.
function openSettings(schemaId, path = null) {
    const schema = Gio.SettingsSchemaSource.get_default().lookup(schemaId, true);
    if (!schema)
        return null;
    return new Gio.Settings(path ? {settings_schema: schema, path} : {settings_schema: schema});
}

// The first accelerator of a keybinding setting; null when it has none.
function readAccelerator(settings, name) {
    if (!settings?.settings_schema.has_key(name))
        return null;
    return settings.get_strv(name).find(accelerator => accelerator) ?? null;
}

function readBindings() {
    const path = GLib.build_filenamev([GLib.get_user_config_dir(), 'which-key', 'bindings.json']);
    try {
        const [, contents] = GLib.file_get_contents(path);
        return JSON.parse(new TextDecoder().decode(contents));
    } catch (e) {
        console.error(`which-key: cannot read ${path}: ${e}`);
        return [];
    }
}

function resolveBinding({accelerator, schema, extension, setting}) {
    if (accelerator)
        return accelerator;
    if (extension)
        return readAccelerator(Main.extensionManager.lookup(extension)?.stateObj?.getSettings(), setting);
    return readAccelerator(openSettings(schema), setting);
}

function customShortcuts() {
    const paths = openSettings(MEDIA_KEYS)?.get_strv('custom-keybindings') ?? [];
    return paths.map(path => {
        const settings = openSettings(`${MEDIA_KEYS}.custom-keybinding`, path);
        return {
            label: settings?.get_string('name'),
            accelerator: settings?.get_string('binding'),
        };
    });
}

// [layer, [{key, label}]] pairs: fewest modifiers first, Super before others.
function collectLayers(settings) {
    const layers = new Map();
    const entries = [
        ...readBindings().map(binding => ({
            label: binding.label,
            accelerator: resolveBinding(binding),
        })),
        ...customShortcuts(),
        {label: 'Close this', accelerator: readAccelerator(settings, TOGGLE)},
    ];
    for (const {label, accelerator} of entries) {
        if (!accelerator)
            continue;
        const {layer, key} = parseAccelerator(accelerator);
        if (!layers.has(layer))
            layers.set(layer, []);
        layers.get(layer).push({key, label});
    }
    for (const keys of layers.values())
        keys.sort((a, b) => a.key.localeCompare(b.key));
    const rank = layer => layer.split(' + ').length * 2 + (layer.startsWith('Super') ? 0 : 1);
    return [...layers].sort(([a], [b]) => rank(a) - rank(b));
}

// Fill columns top to bottom, each a list of {title} and {key, label} rows.
function layOut(layers, rows) {
    const columns = [];
    let column = null;
    const startColumn = title => {
        column = [{title}];
        columns.push(column);
    };
    for (const [layer, keys] of layers) {
        // Keep a title together with at least one key.
        if (!column || column.length + 2 > rows)
            startColumn(layer);
        else
            column.push({title: layer});
        for (const key of keys) {
            if (column.length >= rows)
                startColumn('');
            column.push(key);
        }
    }
    return columns;
}

function buildColumn(rows) {
    const grid = new Clutter.GridLayout({
        orientation: Clutter.Orientation.VERTICAL,
        row_spacing: 6,
        column_spacing: 12,
    });
    const column = new St.Widget({
        layout_manager: grid,
        y_align: Clutter.ActorAlign.START,
    });
    rows.forEach((row, i) => {
        if (row.title !== undefined) {
            grid.attach(new St.Label({style_class: 'which-key-title', text: row.title}), 0, i, 2, 1);
            return;
        }
        grid.attach(new St.Label({
            style_class: 'which-key-key',
            text: row.key,
            x_align: Clutter.ActorAlign.END,
        }), 0, i, 1, 1);
        grid.attach(new St.Label({text: row.label}), 1, i, 1, 1);
    });
    return column;
}

export default class WhichKeyExtension extends Extension {
    enable() {
        this._settings = this.getSettings();
        this._panel = null;
        this._fading = new Set();
        Main.wm.addKeybinding(TOGGLE, this._settings, Meta.KeyBindingFlags.IGNORE_AUTOREPEAT,
            Shell.ActionMode.NORMAL | Shell.ActionMode.OVERVIEW, () => this._toggle());
        // Sees every shortcut before it runs, run-or-raise's and media keys too.
        this._filterId = global.window_manager.connect('filter-keybinding', (wm, binding) => {
            if (binding.get_name() !== TOGGLE)
                this._hide();
            return false;
        });
        this._monitorsId = Main.layoutManager.connect('monitors-changed', () => this._hide());
    }

    disable() {
        Main.wm.removeKeybinding(TOGGLE);
        global.window_manager.disconnect(this._filterId);
        Main.layoutManager.disconnect(this._monitorsId);
        this._panel?.destroy();
        this._panel = null;
        for (const panel of [...this._fading])
            panel.destroy();
        this._fading = null;
        this._settings = null;
    }

    _toggle() {
        if (this._panel)
            this._hide();
        else
            this._show();
    }

    _show() {
        const monitor = Main.layoutManager.currentMonitor;
        if (!monitor)
            return;
        const layers = collectLayers(this._settings);
        const panel = new St.BoxLayout({name: 'which-key', style_class: 'which-key', opacity: 0});
        // Not reactive, so clicks go to the window below.
        Main.layoutManager.addTopChrome(panel);

        // Use taller columns when they would not fit side by side.
        for (let rows = MIN_ROWS; rows <= MAX_ROWS; rows++) {
            panel.destroy_all_children();
            for (const column of layOut(layers, rows))
                panel.add_child(buildColumn(column));
            if (panel.get_preferred_width(-1)[1] <= monitor.width * 0.95)
                break;
        }
        const [, width] = panel.get_preferred_width(-1);
        const [, height] = panel.get_preferred_height(width);
        panel.set_position(
            monitor.x + Math.round((monitor.width - width) / 2),
            monitor.y + monitor.height - height);

        this._panel = panel;
        panel.ease({opacity: 255, duration: FADE_MS, mode: Clutter.AnimationMode.EASE_OUT_QUAD});
    }

    _hide() {
        const panel = this._panel;
        if (!panel)
            return;
        this._panel = null;
        const fading = this._fading;
        fading.add(panel);
        panel.connect('destroy', () => fading.delete(panel));
        panel.ease({
            opacity: 0,
            duration: FADE_MS,
            mode: Clutter.AnimationMode.EASE_OUT_QUAD,
            onComplete: () => panel.destroy(),
        });
    }
}
