/*
 * SPDX-License-Identifier: LGPL-2.0-or-later
 * SPDX-FileCopyrightText: 2016-2023 elementary, Inc. (https://elementary.io)
 *
 * Authored by: Corentin Noël <corentin@elementary.io>
 */

public class Sound.Plug : Switchboard.Plug {
    private Adw.ToolbarView toolbarview;
    private Gtk.Stack stack;
    private InputPanel input_panel;

    public Plug () {
        GLib.Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
        GLib.Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");

        var settings = new Gee.TreeMap<string, string?> (null, null);
        settings.set ("sound", null);
        settings.set ("sound/applications", "applications");
        settings.set ("sound/input", "input");
        settings.set ("sound/output", "output");
        settings.set ("sound/network", "network");
        settings.set ("sound/enhance", "enhance");
        Object (category: Category.HARDWARE,
                code_name: "com.oculusdesktop.settings.sound",
                display_name: _("Sound"),
                description: _("Change sound and microphone volume"),
                icon: "multimedia-volume-control",
                supported_settings: settings);
    }

    public override Gtk.Widget get_widget () {
        if (toolbarview == null) {
            var output_panel = new OutputPanel ();
            input_panel = new InputPanel ();
            var applications_panel = new ApplicationsPanel ();

            stack = new Gtk.Stack () {
                hexpand = true,
                vexpand = true
            };
            add_tab (output_panel, "output", _("Output"));
            add_tab (input_panel, "input", _("Input"));
            add_tab (applications_panel, "applications", _("Applications"));
            add_tab (new NetworkPanel (), "network", _("Network"));
            add_tab (new EnhancePanel (), "enhance", _("Enhancements"));

            var stack_switcher = new Gtk.StackSwitcher () {
                stack = stack
            };

            var size_group = new Gtk.SizeGroup (HORIZONTAL);
            unowned var switcher_child = stack_switcher.get_first_child ();
            while (switcher_child != null) {
                size_group.add_widget (switcher_child);
                switcher_child = switcher_child.get_next_sibling ();
            }

            var headerbar = new Adw.HeaderBar () {
                title_widget = stack_switcher
            };
            headerbar.add_css_class (Granite.STYLE_CLASS_FLAT);

            toolbarview = new Adw.ToolbarView () {
                content = stack
            };
            toolbarview.add_top_bar (headerbar);

            var pam = PulseAudioManager.get_default ();
            pam.start ();

            stack.notify["visible-child"].connect (() => {
                input_panel.set_visibility (stack.visible_child_name == "input");
            });
        }

        return toolbarview;
    }

    // Each tab scrolls as a whole, at the same width and margins as the other tabbed plugs
    private void add_tab (Gtk.Widget panel, string name, string title) {
        panel.margin_top = 12;
        panel.margin_end = 12;
        panel.margin_bottom = 12;
        panel.margin_start = 12;

        var clamp = new Adw.Clamp () {
            child = panel,
            maximum_size = 600,
            tightening_threshold = 600
        };

        var scrolled = new Gtk.ScrolledWindow () {
            child = clamp,
            hscrollbar_policy = NEVER
        };

        stack.add_titled (scrolled, name, title);
    }

    public override void shown () {
        if (stack.visible_child_name == "input") {
            input_panel.set_visibility (true);
        }
    }

    public override void hidden () {
    }

    public override void search_callback (string location) {
        stack.set_visible_child_name (location);
    }

    // 'search' returns results like ("Keyboard → Behavior → Duration", "keyboard<sep>behavior")
    public override async Gee.TreeMap<string, string> search (string search) {
        var search_results = new Gee.TreeMap<string, string> ();
        search_results.set ("%s → %s".printf (display_name, _("Output")), "output");
        search_results.set ("%s → %s → %s".printf (display_name, _("Output"), _("Device")), "output");
        search_results.set ("%s → %s → %s".printf (display_name, _("Output"), _("Event Alerts")), "output");
        search_results.set ("%s → %s → %s".printf (display_name, _("Output"), _("Port")), "output");
        search_results.set ("%s → %s → %s".printf (display_name, _("Output"), _("Volume")), "output");
        search_results.set ("%s → %s → %s".printf (display_name, _("Output"), _("Balance")), "output");
        search_results.set ("%s → %s → %s".printf (display_name, _("Output"), _("Screen Reader")), "output");
        search_results.set ("%s → %s → %s".printf (display_name, _("Output"), _("Test Speakers")), "output");
        search_results.set ("%s → %s".printf (display_name, _("Input")), "input");
        search_results.set ("%s → %s → %s".printf (display_name, _("Input"), _("Device")), "input");
        search_results.set ("%s → %s → %s".printf (display_name, _("Input"), _("Port")), "input");
        search_results.set ("%s → %s → %s".printf (display_name, _("Input"), _("Volume")), "input");
        search_results.set ("%s → %s → %s".printf (display_name, _("Input"), _("Enable")), "input");
        search_results.set ("%s → %s".printf (display_name, _("Applications")), "applications");
        search_results.set ("%s → %s".printf (display_name, _("Network")), "network");
        search_results.set ("%s → %s → %s".printf (display_name, _("Network"), _("Share Audio")), "network");
        search_results.set ("%s → %s → %s".printf (display_name, _("Network"), _("AirPlay")), "network");
        search_results.set ("%s → %s".printf (display_name, _("Enhancements")), "enhance");
        search_results.set ("%s → %s → %s".printf (display_name, _("Enhancements"), _("Equalizer")), "enhance");
        search_results.set ("%s → %s → %s".printf (display_name, _("Enhancements"), _("Night mode")), "enhance");
        search_results.set ("%s → %s → %s".printf (display_name, _("Enhancements"), _("Microphone")), "enhance");
        return search_results;
    }
}


public Switchboard.Plug get_plug (Module module) {
    debug ("Activating Sound plug");
    var plug = new Sound.Plug ();
    return plug;
}
