/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

[DBus (name = "com.oculusdesktop.AudioEnhance1")]
private interface Sound.AudioEnhanceRemote : Object {
    public abstract string capabilities { owned get; }
    public abstract string output_effects { owned get; }
    public abstract string mic_cleanup { owned get; }
    public abstract string[] combined_outputs { owned get; }
    public abstract string output_rules { owned get; }

    public abstract async string list_outputs () throws Error;
    public abstract async string list_inputs () throws Error;
    public abstract async void set_output_effects (string sink, string effects) throws Error;
    public abstract async void set_mic_cleanup (string source) throws Error;
    public abstract async void set_combined_outputs (string[] sinks) throws Error;
    public abstract async void set_output_rules (string rules) throws Error;
}

/* Changes how sound comes out and goes in: an equalizer and night mode for each output, a cleaner microphone, playing on
 * several outputs at once, and switching outputs by itself */
public class Sound.EnhancePanel : Gtk.Box {
    private const string[] PRESETS = { "flat", "bass", "voice", "treble" };
    private const string[] WHEN = { "port", "device", "network" };
    private const string[] BAND_NAMES = { "31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k" };

    private AudioEnhanceRemote? service;
    private Json.Array outputs = new Json.Array ();
    private Json.Array inputs = new Json.Array ();
    private bool loading = false;
    private bool can_compress = true;
    private bool can_clean = true;

    private Gtk.DropDown output_choice;
    private Gtk.DropDown preset_choice;
    private Gtk.Switch night_switch;
    private Gtk.Scale strength_scale;
    private Gtk.Label night_note;
    private Gtk.Scale[] band_scales = {};
    private Gtk.DropDown mic_choice;
    private Gtk.Switch mic_switch;
    private Gtk.Label mic_note;
    private Gtk.ListBox combine_list;
    private Gtk.ListBox rule_list;
    private Gtk.Label message;

    construct {
        orientation = VERTICAL;
        spacing = 18;

        output_choice = new Gtk.DropDown (new Gtk.StringList ({}), null) {
            hexpand = true
        };
        preset_choice = new Gtk.DropDown (new Gtk.StringList ({ _("Flat"), _("Bass boost"), _("Voice"), _("Treble boost"), _("Custom") }), null) {
            valign = CENTER
        };
        night_switch = new Gtk.Switch () {
            valign = CENTER
        };
        strength_scale = new Gtk.Scale.with_range (HORIZONTAL, 0, 100, 5) {
            hexpand = true,
            draw_value = false
        };
        strength_scale.set_value (50);
        night_note = new Gtk.Label (_("Evens out loud and quiet sound, for listening at night.")) {
            wrap = true,
            xalign = 0
        };
        night_note.add_css_class (Granite.CssClass.DIM);

        var bands = new Gtk.Box (HORIZONTAL, 6) {
            homogeneous = true,
            height_request = 130
        };
        for (int i = 0; i < 10; i++) {
            var scale = new Gtk.Scale.with_range (VERTICAL, -12, 12, 1) {
                inverted = true,
                draw_value = false,
                vexpand = true
            };
            scale.add_mark (0, RIGHT, null);
            var band = new Gtk.Box (VERTICAL, 3);
            band.append (scale);
            band.append (new Gtk.Label (BAND_NAMES[i]));
            bands.append (band);
            band_scales += scale;
            var index = i;
            scale.value_changed.connect (() => {
                if (!loading) {
                    preset_choice.selected = 4;
                    apply_effects ();
                }
            });
        }

        var sound_box = new Gtk.Box (VERTICAL, 9);
        sound_box.append (new Granite.HeaderLabel (_("Sound Quality")));
        sound_box.append (labeled (_("Output"), output_choice));
        sound_box.append (labeled (_("Preset"), preset_choice));
        sound_box.append (bands);
        sound_box.append (labeled (_("Night mode"), night_switch));
        sound_box.append (labeled (_("Strength"), strength_scale));
        sound_box.append (night_note);

        mic_choice = new Gtk.DropDown (new Gtk.StringList ({}), null) {
            hexpand = true
        };
        mic_switch = new Gtk.Switch () {
            valign = CENTER
        };
        mic_note = new Gtk.Label (_("Takes out background noise and echo. Choose the cleaned microphone in apps.")) {
            wrap = true,
            xalign = 0
        };
        mic_note.add_css_class (Granite.CssClass.DIM);
        var mic_row = new Gtk.Box (HORIZONTAL, 12);
        mic_row.append (mic_choice);
        mic_row.append (mic_switch);
        var mic_box = new Gtk.Box (VERTICAL, 6);
        mic_box.append (new Granite.HeaderLabel (_("Microphone")));
        mic_box.append (mic_row);
        mic_box.append (mic_note);

        combine_list = new Gtk.ListBox () {
            selection_mode = NONE,
            overflow = HIDDEN,
            visible = false
        };
        combine_list.add_css_class (Granite.STYLE_CLASS_RICH_LIST);
        combine_list.add_css_class (Granite.STYLE_CLASS_CARD);
        combine_list.add_css_class (Granite.STYLE_CLASS_ROUNDED);
        var combine_note = new Gtk.Label (_("Tick two or more outputs to play on all of them at once. Choose “All selected outputs” as the output.")) {
            wrap = true,
            xalign = 0
        };
        combine_note.add_css_class (Granite.CssClass.DIM);
        var combine_box = new Gtk.Box (VERTICAL, 6);
        combine_box.append (new Granite.HeaderLabel (_("Play on Several Outputs")));
        combine_box.append (combine_note);
        combine_box.append (combine_list);

        rule_list = new Gtk.ListBox () {
            selection_mode = NONE,
            overflow = HIDDEN,
            visible = false
        };
        rule_list.add_css_class (Granite.STYLE_CLASS_RICH_LIST);
        rule_list.add_css_class (Granite.STYLE_CLASS_CARD);
        rule_list.add_css_class (Granite.STYLE_CLASS_ROUNDED);
        var add_rule = new Gtk.Button.with_label (_("Add Rule"));
        var rules_note = new Gtk.Label (_("Switch the output by itself, then go back when the reason ends.")) {
            wrap = true,
            xalign = 0
        };
        rules_note.add_css_class (Granite.CssClass.DIM);
        var rules_box = new Gtk.Box (VERTICAL, 6);
        rules_box.append (new Granite.HeaderLabel (_("Automatic Output")));
        rules_box.append (rules_note);
        rules_box.append (rule_list);
        rules_box.append (add_rule);

        message = new Gtk.Label ("") {
            wrap = true,
            xalign = 0,
            visible = false
        };
        message.add_css_class (Granite.CssClass.DIM);

        append (sound_box);
        append (mic_box);
        append (combine_box);
        append (rules_box);
        append (message);

        output_choice.notify["selected"].connect (() => load_effects ());
        preset_choice.notify["selected"].connect (() => {
            if (!loading) {
                if (preset_choice.selected < 4) {
                    set_bands (preset_gains (PRESETS[preset_choice.selected]));
                }

                apply_effects ();
            }
        });
        night_switch.notify["active"].connect (() => apply_effects ());
        strength_scale.value_changed.connect (() => apply_effects ());
        mic_switch.notify["active"].connect (apply_mic);
        mic_choice.notify["selected"].connect (() => {
            if (mic_switch.active) {
                apply_mic ();
            }
        });
        add_rule.clicked.connect (() => {
            var rules = read_rules ();
            var rule = new Json.Object ();
            rule.set_string_member ("when", "port");
            rule.set_string_member ("text", "headphone");
            rule.set_string_member ("sink", outputs.get_length () > 0 ? outputs.get_object_element (0).get_string_member_with_default ("name", "") : "");
            rules.add_object_element (rule);
            save_rules (rules);
        });

        connect_service.begin ();
    }

    private Gtk.Box labeled (string text, Gtk.Widget widget) {
        var row = new Gtk.Box (HORIZONTAL, 12);
        row.append (new Gtk.Label (text) {
            xalign = 0,
            width_chars = 14
        });
        row.append (widget);
        return row;
    }

    private static double[] preset_gains (string preset) {
        switch (preset) {
            case "bass": return { 6, 5, 4, 2, 0, 0, 0, 0, 0, 0 };
            case "voice": return { -3, -2, -1, 1, 3, 4, 3, 1, 0, -1 };
            case "treble": return { 0, 0, 0, 0, 0, 1, 2, 4, 5, 6 };
            default: return { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
        }
    }

    private void show_message (string text) {
        message.label = text;
        message.visible = text != "";
    }

    private string? selected_output () {
        var index = output_choice.selected;
        if (index < outputs.get_length ()) {
            return outputs.get_object_element (index).get_string_member_with_default ("name", "");
        }

        return null;
    }

    private async void connect_service () {
        try {
            service = yield Bus.get_proxy (BusType.SESSION, "com.oculusdesktop.AudioNetwork1",
                                           "/com/oculusdesktop/AudioEnhance1");
            ((DBusProxy) service).g_properties_changed.connect (() => refresh.begin ());
        } catch (Error e) {
            warning ("Reaching the audio enhancement service: %s", e.message);
        }

        yield refresh ();
    }

    private async void refresh () {
        if (service == null || ((DBusProxy) service).get_name_owner () == null) {
            sensitive = false;
            show_message (_("The audio service is not running."));
            return;
        }

        sensitive = true;
        loading = true;
        try {
            var caps = Json.from_string (service.capabilities).get_object ();
            can_compress = caps.get_boolean_member_with_default ("compressor", false);
            can_clean = caps.get_boolean_member_with_default ("echo_cancel", false);
            outputs = Json.from_string (yield service.list_outputs ()).get_array ();
            inputs = Json.from_string (yield service.list_inputs ()).get_array ();
        } catch (Error e) {
            show_message (e.message);
            loading = false;
            return;
        }

        night_switch.sensitive = can_compress;
        strength_scale.sensitive = can_compress;
        night_note.label = can_compress
            ? _("Evens out loud and quiet sound, for listening at night.")
            : _("Night mode needs the “swh-plugins” sound effects package, which is not installed.");
        mic_switch.sensitive = can_clean;
        if (!can_clean) {
            mic_note.label = _("Noise and echo removal is not available on this computer.");
        }

        var names = new string[outputs.get_length ()];
        for (uint i = 0; i < outputs.get_length (); i++) {
            names[i] = outputs.get_object_element (i).get_string_member_with_default ("description", "");
        }

        var previous = selected_output ();
        output_choice.model = new Gtk.StringList (names);
        for (uint i = 0; i < outputs.get_length (); i++) {
            if (outputs.get_object_element (i).get_string_member_with_default ("name", "") == previous) {
                output_choice.selected = i;
            }
        }

        var mic_names = new string[inputs.get_length ()];
        for (uint i = 0; i < inputs.get_length (); i++) {
            mic_names[i] = inputs.get_object_element (i).get_string_member_with_default ("description", "");
        }

        mic_choice.model = new Gtk.StringList (mic_names);
        var cleaned = service.mic_cleanup;
        mic_switch.active = cleaned != "";
        for (uint i = 0; i < inputs.get_length (); i++) {
            if (inputs.get_object_element (i).get_string_member_with_default ("name", "") == cleaned) {
                mic_choice.selected = i;
            }
        }

        fill_combine ();
        fill_rules ();
        loading = false;
        load_effects ();
        show_message ("");
    }

    private void set_bands (double[] gains) {
        for (int i = 0; i < 10 && i < gains.length; i++) {
            band_scales[i].set_value (gains[i]);
        }
    }

    private void load_effects () {
        var sink = selected_output ();
        if (sink == null || service == null) {
            return;
        }

        var was_loading = loading;
        loading = true;
        double[] gains = preset_gains ("flat");
        uint preset = 0;
        bool night = false;
        double strength = 50;
        try {
            var all = Json.from_string (service.output_effects).get_object ();
            if (all.has_member (sink)) {
                var entry = all.get_object_member (sink);
                var name = entry.get_string_member_with_default ("preset", "flat");
                preset = 4;
                for (int i = 0; i < PRESETS.length; i++) {
                    if (PRESETS[i] == name) {
                        preset = i;
                    }
                }

                if (entry.has_member ("gains")) {
                    var list = entry.get_array_member ("gains");
                    for (uint i = 0; i < list.get_length () && i < 10; i++) {
                        gains[i] = list.get_double_element (i);
                    }
                }

                night = entry.get_boolean_member_with_default ("night", false);
                strength = entry.get_int_member_with_default ("strength", 50);
            }
        } catch (Error e) {
            debug ("Effects: %s", e.message);
        }

        preset_choice.selected = preset;
        set_bands (gains);
        night_switch.active = night;
        strength_scale.set_value (strength);
        loading = was_loading;
    }

    private uint effects_timeout = 0;

    private void apply_effects () {
        if (loading || service == null) {
            return;
        }

        // A slider moves many times a second: wait until it rests
        if (effects_timeout != 0) {
            Source.remove (effects_timeout);
        }

        effects_timeout = Timeout.add (400, () => {
            effects_timeout = 0;
            var sink = selected_output ();
            if (sink == null) {
                return Source.REMOVE;
            }

            var entry = new Json.Object ();
            var custom = preset_choice.selected >= 4;
            entry.set_string_member ("preset", custom ? "custom" : PRESETS[preset_choice.selected]);
            var gains = new Json.Array ();
            foreach (var scale in band_scales) {
                gains.add_double_element (scale.get_value ());
            }

            entry.set_array_member ("gains", gains);
            entry.set_boolean_member ("night", night_switch.active && can_compress);
            entry.set_int_member ("strength", (int64) strength_scale.get_value ());
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (entry);
            service.set_output_effects.begin (sink, Json.to_string (node, false), (obj, res) => {
                try {
                    service.set_output_effects.end (res);
                    show_message ("");
                } catch (Error e) {
                    DBusError.strip_remote_error (e);
                    show_message (e.message);
                }
            });
            return Source.REMOVE;
        });
    }

    private void apply_mic () {
        if (loading || service == null) {
            return;
        }

        string source = "";
        if (mic_switch.active && mic_choice.selected < inputs.get_length ()) {
            source = inputs.get_object_element (mic_choice.selected).get_string_member_with_default ("name", "");
        }

        service.set_mic_cleanup.begin (source, (obj, res) => {
            try {
                service.set_mic_cleanup.end (res);
            } catch (Error e) {
                DBusError.strip_remote_error (e);
                show_message (e.message);
            }
        });
    }

    private void fill_combine () {
        for (var row = combine_list.get_first_child (); row != null; row = combine_list.get_first_child ()) {
            combine_list.remove (row);
        }

        var chosen = service.combined_outputs;
        for (uint i = 0; i < outputs.get_length (); i++) {
            var output = outputs.get_object_element (i);
            var name = output.get_string_member_with_default ("name", "");
            var check = new Gtk.CheckButton.with_label (output.get_string_member_with_default ("description", name)) {
                active = name in chosen
            };
            check.toggled.connect (() => {
                if (loading) {
                    return;
                }

                string[] list = {};
                for (var row = combine_list.get_first_child (); row != null; row = row.get_next_sibling ()) {
                    var box = (Gtk.ListBoxRow) row;
                    var button = (Gtk.CheckButton) box.child;
                    if (button.active) {
                        list += (string) button.get_data<string> ("sink");
                    }
                }

                service.set_combined_outputs.begin (list, (obj, res) => {
                    try {
                        service.set_combined_outputs.end (res);
                        show_message (list.length == 1 ? _("Tick at least two outputs.") : "");
                    } catch (Error e) {
                        DBusError.strip_remote_error (e);
                        show_message (e.message);
                    }
                });
            });
            check.set_data<string> ("sink", name);
            combine_list.append (check);
        }

        combine_list.visible = combine_list.get_first_child () != null;
    }

    private Json.Array read_rules () {
        try {
            return Json.from_string (service.output_rules).get_array ();
        } catch (Error e) {
            return new Json.Array ();
        }
    }

    private void save_rules (Json.Array rules) {
        var node = new Json.Node (Json.NodeType.ARRAY);
        node.set_array (rules);
        service.set_output_rules.begin (Json.to_string (node, false), (obj, res) => {
            try {
                service.set_output_rules.end (res);
            } catch (Error e) {
                DBusError.strip_remote_error (e);
                show_message (e.message);
            }
        });
    }

    private void fill_rules () {
        for (var row = rule_list.get_first_child (); row != null; row = rule_list.get_first_child ()) {
            rule_list.remove (row);
        }

        var rules = read_rules ();
        rule_list.visible = rules.get_length () > 0;
        var when_names = new Gtk.StringList ({ _("a connector is in use:"), _("an output appears:"), _("on the network:") });
        var sink_names = new string[outputs.get_length ()];
        for (uint i = 0; i < outputs.get_length (); i++) {
            sink_names[i] = outputs.get_object_element (i).get_string_member_with_default ("description", "");
        }

        for (uint index = 0; index < rules.get_length (); index++) {
            var rule = rules.get_object_element (index);
            var position = index;
            var when = new Gtk.DropDown (when_names, null) {
                valign = CENTER
            };
            for (int i = 0; i < WHEN.length; i++) {
                if (WHEN[i] == rule.get_string_member_with_default ("when", "")) {
                    when.selected = i;
                }
            }

            var text = new Gtk.Entry () {
                text = rule.get_string_member_with_default ("text", ""),
                hexpand = true,
                tooltip_text = _("Part of the name, such as headphone, hdmi, or a network name")
            };
            var target = new Gtk.DropDown (new Gtk.StringList (sink_names), null) {
                valign = CENTER
            };
            for (uint i = 0; i < outputs.get_length (); i++) {
                if (outputs.get_object_element (i).get_string_member_with_default ("name", "") == rule.get_string_member_with_default ("sink", "")) {
                    target.selected = i;
                }
            }

            var remove = new Gtk.Button.from_icon_name ("edit-delete-symbolic") {
                tooltip_text = _("Remove"),
                valign = CENTER
            };
            var line = new Gtk.Box (HORIZONTAL, 6) {
                margin_top = 3,
                margin_bottom = 3
            };
            line.append (new Gtk.Label (_("When")));
            line.append (when);
            line.append (text);
            line.append (new Gtk.Label (_("play on")));
            line.append (target);
            line.append (remove);
            rule_list.append (line);

            SourceFunc update = () => {
                if (loading) {
                    return Source.REMOVE;
                }

                var current = read_rules ();
                if (position < current.get_length ()) {
                    var entry = current.get_object_element (position);
                    entry.set_string_member ("when", WHEN[when.selected]);
                    entry.set_string_member ("text", text.text);
                    if (target.selected < outputs.get_length ()) {
                        entry.set_string_member ("sink", outputs.get_object_element (target.selected).get_string_member_with_default ("name", ""));
                    }

                    save_rules (current);
                }

                return Source.REMOVE;
            };
            when.notify["selected"].connect (() => { update (); });
            target.notify["selected"].connect (() => { update (); });
            text.activate.connect (() => { update (); });
            remove.clicked.connect (() => {
                var current = read_rules ();
                if (position < current.get_length ()) {
                    current.remove_element (position);
                    save_rules (current);
                }
            });
        }
    }
}
