/*
 * Copyright 2026 Oculus Desktop Project
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

[DBus (name = "com.oculusdesktop.AudioNetwork1")]
private interface Sound.AudioNetworkRemote : Object {
    public abstract bool sharing { get; }
    public abstract bool active { get; }
    public abstract string status { owned get; }
    public abstract string tunnels { owned get; }

    public abstract async void set_sharing (bool enabled) throws Error;
    public abstract async string list_remote (string peer_ip) throws Error;
    public abstract async string connect_device (string peer_ip, string kind, string remote, string latency,
                                                 bool always) throws Error;
    public abstract async void disconnect_device (string id) throws Error;

    public abstract bool lan_enabled { get; }
    public abstract string lan_address { owned get; }
    public abstract string lan_devices { owned get; }
    public abstract bool airplay_send { get; }
    public abstract bool airplay_receive { get; }
    public abstract bool airplay_receiver_available { get; }
    public abstract async void set_lan (bool enabled, string address) throws Error;
    public abstract async void add_lan_device (string name, string ip) throws Error;
    public abstract async void remove_lan_device (string ip) throws Error;
    public abstract async string list_addresses () throws Error;
    public abstract async void set_airplay (bool send, bool receive) throws Error;
    public abstract async string list_apps () throws Error;
    public abstract async void move_app (uint index, string tunnel_id) throws Error;
    public abstract async void move_app_back (uint index) throws Error;
    public abstract string cast_devices { owned get; }
    public abstract bool cast_show_now_playing { get; }
    public abstract async void set_cast_show_now_playing (bool show) throws Error;
    public abstract async void set_cast_track_timing (string device_id, double seconds) throws Error;
}

[DBus (name = "com.oculusdesktop.Tailscale1")]
private interface Sound.TailscaleRemote : Object {
    public abstract string state { owned get; }
    public abstract string peers { owned get; }
}

/* Listen to, and play on, your other devices over the tailnet; and let them do the same here */
public class Sound.NetworkPanel : Gtk.Box {
    private const string[] LATENCY_IDS = { "low", "balanced", "high" };

    internal AudioNetworkRemote? service;
    private TailscaleRemote? tailscale;
    private Gtk.Switch share_switch;
    private Granite.HeaderLabel share_header;
    private Gtk.ListBox peer_list;
    private Gtk.Label message;
    private bool loading = false;
    private Json.Array? tunnels = null;
    private SharingExtras extras;

    construct {
        orientation = VERTICAL;
        spacing = 18;

        share_switch = new Gtk.Switch () {
            valign = CENTER
        };
        share_header = new Granite.HeaderLabel (_("Share this computer's audio")) {
            hexpand = true,
            mnemonic_widget = share_switch
        };

        var share_row = new Gtk.Box (HORIZONTAL, 12);
        share_row.append (share_header);
        share_row.append (share_switch);

        var share_note = new Gtk.Label (
            _("Your other devices on the tailnet can listen to what plays here and play to its outputs. Other people's devices cannot.")
        ) {
            wrap = true,
            xalign = 0
        };
        share_note.add_css_class (Granite.CssClass.DIM);

        var share_box = new Gtk.Box (VERTICAL, 6);
        share_box.append (share_row);
        share_box.append (share_note);

        message = new Gtk.Label ("") {
            wrap = true,
            xalign = 0,
            visible = false
        };
        message.add_css_class (Granite.CssClass.DIM);

        peer_list = new Gtk.ListBox () {
            selection_mode = NONE,
            overflow = HIDDEN
        };
        peer_list.add_css_class (Granite.STYLE_CLASS_RICH_LIST);
        peer_list.add_css_class (Granite.STYLE_CLASS_CARD);
        peer_list.add_css_class (Granite.STYLE_CLASS_ROUNDED);
        var placeholder = new Granite.Placeholder (_("No Other Devices Online")) {
            description = _("Devices signed in to your Tailscale account appear here while they are on."),
            icon = new ThemedIcon ("network-workgroup-symbolic")
        };
        peer_list.set_placeholder (placeholder);

        extras = new SharingExtras (this);
        append (share_box);
        append (new Granite.HeaderLabel (_("Your Devices")));
        append (peer_list);
        append (message);
        append (extras);

        share_switch.notify["active"].connect (() => {
            if (!loading && service != null) {
                service.set_sharing.begin (share_switch.active, (obj, res) => {
                    try {
                        service.set_sharing.end (res);
                    } catch (Error e) {
                        show_message (e.message);
                    }
                });
            }
        });

        connect_services.begin ();
    }

    private async void connect_services () {
        try {
            service = yield Bus.get_proxy (BusType.SESSION, "com.oculusdesktop.AudioNetwork1",
                                           "/com/oculusdesktop/AudioNetwork1");
            ((DBusProxy) service).g_properties_changed.connect (() => refresh.begin ());
        } catch (Error e) {
            warning ("Reaching the audio network service: %s", e.message);
        }

        try {
            tailscale = yield Bus.get_proxy (BusType.SESSION, "com.oculusdesktop.tailscale",
                                             "/com/oculusdesktop/Tailscale1", DBusProxyFlags.DO_NOT_AUTO_START);
            ((DBusProxy) tailscale).g_properties_changed.connect (() => refresh.begin ());
        } catch (Error e) {
            debug ("Reaching Tailscale: %s", e.message);
        }

        yield refresh ();
    }

    internal void show_message (string text) {
        message.label = text;
        message.visible = text != "";
    }

    private async void refresh () {
        loading = true;
        var peers = new Json.Array ();
        tunnels = null;
        string state = "";
        if (service == null || ((DBusProxy) service).get_name_owner () == null) {
            share_switch.sensitive = false;
            share_header.secondary_text = _("The audio sharing service is not running.");
        } else {
            share_switch.sensitive = true;
            share_switch.active = service.sharing;
            switch (service.status) {
                case "": share_header.secondary_text = _("On. Your own devices can connect."); break;
                case "no-tailscale": share_header.secondary_text = _("Waiting for Tailscale to connect."); break;
                case "no-devices": share_header.secondary_text = _("On. None of your other devices are online yet."); break;
                case "failed": share_header.secondary_text = _("The sound system would not share its audio."); break;
                default: share_header.secondary_text = _("Off"); break;
            }

            try {
                tunnels = Json.from_string (service.tunnels).get_array ();
            } catch (Error e) {
                debug ("Tunnels: %s", e.message);
            }
        }

        try {
            if (tailscale != null && ((DBusProxy) tailscale).get_name_owner () != null) {
                state = tailscale.state;
                peers = Json.from_string (tailscale.peers).get_array ();
            }
        } catch (Error e) {
            debug ("Peers: %s", e.message);
        }

        extras.refresh ();
        loading = false;
        if (state != "Running") {
            show_message (_("Tailscale is not connected. Connect it in Tailscale settings to share audio between devices."));
        } else {
            show_message ("");
        }

        for (var row = peer_list.get_first_child (); row != null; row = peer_list.get_first_child ()) {
            peer_list.remove (row);
        }

        if (state == "Running") {
            foreach (var element in peers.get_elements ()) {
                var peer = element.get_object ();
                if (peer.get_boolean_member_with_default ("owner", false)
                    && peer.get_boolean_member_with_default ("online", false)) {
                    peer_list.append (new PeerRow (this, peer));
                }
            }
        }
    }

    /* A device of yours: its outputs and inputs appear when it is opened */
    private class PeerRow : Gtk.Box {
        private unowned NetworkPanel panel;
        private string ip;
        private Gtk.DropDown latency;
        private Gtk.Switch always;
        private Gtk.ListBox remote_list;
        private Gtk.Revealer revealer;
        private Gtk.Label note;
        private Gtk.Button toggle;

        public PeerRow (NetworkPanel panel, Json.Object peer) {
            this.panel = panel;
            ip = peer.get_string_member_with_default ("ip", "");
            orientation = VERTICAL;
            spacing = 6;
            margin_top = 6;
            margin_bottom = 6;
            margin_start = 6;
            margin_end = 6;

            var name = new Gtk.Label (peer.get_string_member_with_default ("name", ip)) {
                xalign = 0,
                hexpand = true
            };
            var direct = peer.get_boolean_member_with_default ("direct", false);
            var how = new Gtk.Label (direct ? _("Direct connection") : _("Through a relay: expect more delay")) {
                xalign = 0
            };
            how.add_css_class (Granite.CssClass.DIM);
            var text = new Gtk.Box (VERTICAL, 2) {
                hexpand = true
            };
            text.append (name);
            text.append (how);

            toggle = new Gtk.Button.with_label (_("Show Audio")) {
                valign = CENTER
            };

            var top = new Gtk.Box (HORIZONTAL, 12);
            top.append (text);
            top.append (toggle);

            latency = new Gtk.DropDown (new Gtk.StringList ({ _("Lowest delay"), _("Balanced"), _("Steadiest") }), null) {
                selected = direct ? 1 : 2,
                valign = CENTER,
                tooltip_text = _("Less delay can cut out on a slow connection")
            };
            always = new Gtk.Switch () {
                valign = CENTER
            };
            var always_label = new Gtk.Label (_("Connect at login")) {
                xalign = 0
            };
            var options = new Gtk.Box (HORIZONTAL, 12);
            options.append (latency);
            options.append (always_label);
            options.append (always);

            remote_list = new Gtk.ListBox () {
                selection_mode = NONE
            };
            note = new Gtk.Label ("") {
                xalign = 0,
                wrap = true
            };
            note.add_css_class (Granite.CssClass.DIM);
            var inside = new Gtk.Box (VERTICAL, 6);
            inside.append (options);
            inside.append (note);
            inside.append (remote_list);
            revealer = new Gtk.Revealer () {
                child = inside
            };

            append (top);
            append (revealer);

            toggle.clicked.connect (() => {
                if (revealer.reveal_child) {
                    revealer.reveal_child = false;
                    toggle.label = _("Show Audio");
                } else {
                    revealer.reveal_child = true;
                    toggle.label = _("Hide");
                    load_remote.begin ();
                }
            });
        }

        private async void load_remote () {
            note.label = _("Looking…");
            for (var row = remote_list.get_first_child (); row != null; row = remote_list.get_first_child ()) {
                remote_list.remove (row);
            }

            try {
                var list = Json.from_string (yield panel.service.list_remote (ip)).get_array ();
                note.label = list.get_length () == 0 ? _("Nothing to connect to.") : "";
                foreach (var element in list.get_elements ()) {
                    add_remote (element.get_object ());
                }
            } catch (Error e) {
                DBusError.strip_remote_error (e);
                note.label = _("Could not reach it: %s. Turn on sharing on that device too.").printf (e.message);
            }
        }

        /* The programs playing here, each with a button to play it on that device or back on this computer */
        private async void fill_apps (Gtk.MenuButton button, string tunnel_id) {
            var box = new Gtk.Box (VERTICAL, 6) {
                margin_top = 9,
                margin_bottom = 9,
                margin_start = 9,
                margin_end = 9
            };
            try {
                var apps = Json.from_string (yield panel.service.list_apps ()).get_array ();
                if (apps.get_length () == 0) {
                    box.append (new Gtk.Label (_("Nothing is playing sound right now.")));
                }

                foreach (var element in apps.get_elements ()) {
                    var app = element.get_object ();
                    var index = (uint) app.get_int_member_with_default ("index", 0);
                    var line = new Gtk.Box (HORIZONTAL, 9);
                    line.append (new Gtk.Label (app.get_string_member_with_default ("name", "")) {
                        xalign = 0,
                        hexpand = true
                    });
                    var there = new Gtk.Button.with_label (_("Send"));
                    var back = new Gtk.Button.with_label (_("Bring Back"));
                    line.append (there);
                    line.append (back);
                    there.clicked.connect (() => {
                        panel.service.move_app.begin (index, tunnel_id, (obj, res) => {
                            try {
                                panel.service.move_app.end (res);
                            } catch (Error e) {
                                DBusError.strip_remote_error (e);
                                panel.show_message (e.message);
                            }
                        });
                    });
                    back.clicked.connect (() => {
                        panel.service.move_app_back.begin (index, (obj, res) => {
                            try {
                                panel.service.move_app_back.end (res);
                            } catch (Error e) {
                                DBusError.strip_remote_error (e);
                                panel.show_message (e.message);
                            }
                        });
                    });
                    box.append (line);
                }
            } catch (Error e) {
                DBusError.strip_remote_error (e);
                box.append (new Gtk.Label (e.message));
            }

            button.popover.child = box;
        }

        private void add_remote (Json.Object device) {
            var kind = device.get_string_member_with_default ("kind", "");
            var monitor = device.get_boolean_member_with_default ("monitor", false);
            var raw = device.get_string_member_with_default ("name", "");
            var description = device.get_string_member_with_default ("description", raw);
            string label;
            if (kind == "sink") {
                label = _("Play to: %s").printf (description);
            } else if (monitor) {
                label = _("Listen to what plays on: %s").printf (description.replace ("Monitor of ", ""));
            } else {
                label = _("Listen to input: %s").printf (description);
            }

            var line = new Gtk.Label (label) {
                xalign = 0,
                hexpand = true,
                wrap = true
            };
            var connected = new Gtk.Switch () {
                valign = CENTER
            };
            var row = new Gtk.Box (HORIZONTAL, 12) {
                margin_top = 3,
                margin_bottom = 3
            };
            row.append (line);
            Gtk.MenuButton? send = null;
            if (kind == "sink") {
                send = new Gtk.MenuButton () {
                    label = _("Send an App…"),
                    valign = CENTER,
                    sensitive = false,
                    popover = new Gtk.Popover ()
                };
                row.append (send);
            }

            row.append (connected);
            remote_list.append (row);

            // The tunnel's id is made by the service from the peer and device, so a connected one is found by what it is for
            string? id = null;
            if (panel.tunnels != null) {
                foreach (var element in panel.tunnels.get_elements ()) {
                    var entry = element.get_object ();
                    if (entry.get_string_member_with_default ("peer", "") == ip
                        && entry.get_string_member_with_default ("remote", "") == raw
                        && entry.get_string_member_with_default ("kind", "") == (kind == "sink" ? "sink" : "source")) {
                        id = entry.get_string_member_with_default ("id", "");
                    }
                }
            }

            connected.active = id != null;
            if (send != null) {
                send.sensitive = id != null;
                var menu_button = send;
                menu_button.notify["active"].connect (() => {
                    if (menu_button.active && id != null) {
                        fill_apps.begin (menu_button, id);
                    }
                });
            }

            connected.state_set.connect ((state) => {
                if (state && id == null) {
                    panel.service.connect_device.begin (ip, kind, raw, LATENCY_IDS[latency.selected], always.active,
                                                        (obj, res) => {
                        try {
                            id = panel.service.connect_device.end (res);
                        if (send != null) {
                            send.sensitive = true;
                        }
                        } catch (Error e) {
                            DBusError.strip_remote_error (e);
                            panel.show_message (e.message);
                            connected.state = false;
                            connected.active = false;
                        }
                    });
                } else if (!state && id != null) {
                    var gone = id;
                    id = null;
                    if (send != null) {
                        send.sensitive = false;
                    }

                    panel.service.disconnect_device.begin (gone);
                }

                return false;
            });
        }
    }
}

/* Sharing beyond your own tailnet: chosen devices on the local network, and AirPlay */
private class Sound.SharingExtras : Gtk.Box {
    private unowned NetworkPanel panel;
    private Gtk.Switch lan_switch;
    private Gtk.DropDown address_choice;
    private Gtk.ListBox device_list;
    private Gtk.Entry device_name;
    private Gtk.Entry device_address;
    private Gtk.Switch airplay_send_switch;
    private Gtk.Switch airplay_receive_switch;
    private Gtk.Label airplay_note;
    private Gtk.Switch cast_now_playing_switch;
    private Gtk.ListBox cast_list;
    private string[] addresses = {};
    private bool loading = false;

    public SharingExtras (NetworkPanel panel) {
        this.panel = panel;
        orientation = VERTICAL;
        spacing = 12;

        lan_switch = new Gtk.Switch () {
            valign = CENTER
        };
        address_choice = new Gtk.DropDown (new Gtk.StringList ({}), null) {
            valign = CENTER,
            tooltip_text = _("The address of this computer on your local network")
        };
        var lan_note = new Gtk.Label (
            _("Share with devices on your local network that you add below. This is less safe than your own tailnet: only add devices you trust, and use it on networks you trust.")
        ) {
            wrap = true,
            xalign = 0
        };
        lan_note.add_css_class (Granite.CssClass.DIM);

        device_list = new Gtk.ListBox () {
            selection_mode = NONE,
            overflow = HIDDEN,
            visible = false
        };
        device_list.add_css_class (Granite.STYLE_CLASS_RICH_LIST);
        device_list.add_css_class (Granite.STYLE_CLASS_CARD);
        device_list.add_css_class (Granite.STYLE_CLASS_ROUNDED);
        device_name = new Gtk.Entry () {
            placeholder_text = _("Name"),
            hexpand = true
        };
        device_address = new Gtk.Entry () {
            placeholder_text = _("Address, such as 192.168.1.20"),
            hexpand = true
        };
        var add = new Gtk.Button.with_label (_("Add"));
        var add_row = new Gtk.Box (HORIZONTAL, 6);
        add_row.append (device_name);
        add_row.append (device_address);
        add_row.append (add);

        var lan_top = new Gtk.Box (HORIZONTAL, 12);
        lan_top.append (new Gtk.Label (_("Share on the local network")) {
            xalign = 0,
            hexpand = true
        });
        lan_top.append (address_choice);
        lan_top.append (lan_switch);

        airplay_send_switch = new Gtk.Switch () {
            valign = CENTER
        };
        airplay_receive_switch = new Gtk.Switch () {
            valign = CENTER
        };
        airplay_note = new Gtk.Label ("") {
            wrap = true,
            xalign = 0
        };
        airplay_note.add_css_class (Granite.CssClass.DIM);

        var send_row = new Gtk.Box (HORIZONTAL, 12);
        send_row.append (new Gtk.Label (_("Find AirPlay speakers to play to")) {
            xalign = 0,
            hexpand = true
        });
        send_row.append (airplay_send_switch);
        var receive_row = new Gtk.Box (HORIZONTAL, 12);
        receive_row.append (new Gtk.Label (_("Let phones and computers play here over AirPlay")) {
            xalign = 0,
            hexpand = true
        });
        receive_row.append (airplay_receive_switch);

        cast_now_playing_switch = new Gtk.Switch () {
            valign = CENTER
        };
        var cast_row = new Gtk.Box (HORIZONTAL, 12);
        cast_row.append (new Gtk.Label (_("Show what is playing on the device")) {
            xalign = 0,
            hexpand = true
        });
        cast_row.append (cast_now_playing_switch);
        var cast_note = new Gtk.Label (
            _("Each song is sent to a Chromecast as its own item with its title, artist and cover, so the device shows the song it is playing. If your player announces a song a little before it is heard, delay the change for that device below.")
        ) {
            wrap = true,
            xalign = 0
        };
        cast_note.add_css_class (Granite.CssClass.DIM);
        cast_list = new Gtk.ListBox () {
            selection_mode = NONE,
            overflow = HIDDEN,
            visible = false
        };
        cast_list.add_css_class (Granite.STYLE_CLASS_RICH_LIST);
        cast_list.add_css_class (Granite.STYLE_CLASS_CARD);
        cast_list.add_css_class (Granite.STYLE_CLASS_ROUNDED);

        append (new Granite.HeaderLabel (_("Casting")));
        append (cast_row);
        append (cast_note);
        append (cast_list);
        append (new Granite.HeaderLabel (_("Local Network")));
        append (lan_top);
        append (lan_note);
        append (device_list);
        append (add_row);
        append (new Granite.HeaderLabel (_("AirPlay")));
        append (send_row);
        append (receive_row);
        append (airplay_note);

        lan_switch.notify["active"].connect (apply_lan);
        address_choice.notify["selected"].connect (() => {
            if (lan_switch.active) {
                apply_lan ();
            }
        });
        add.clicked.connect (() => {
            panel.service.add_lan_device.begin (device_name.text, device_address.text.strip (), (obj, res) => {
                try {
                    panel.service.add_lan_device.end (res);
                    device_name.text = "";
                    device_address.text = "";
                } catch (Error e) {
                    DBusError.strip_remote_error (e);
                    panel.show_message (e.message);
                }
            });
        });
        airplay_send_switch.notify["active"].connect (apply_airplay);
        airplay_receive_switch.notify["active"].connect (apply_airplay);
        cast_now_playing_switch.notify["active"].connect (() => {
            if (!loading && panel.service != null) {
                panel.service.set_cast_show_now_playing.begin (cast_now_playing_switch.active, (obj, res) => {
                    try {
                        panel.service.set_cast_show_now_playing.end (res);
                    } catch (Error e) {
                        DBusError.strip_remote_error (e);
                        panel.show_message (e.message);
                    }
                });
            }
        });
    }

    private void apply_lan () {
        if (loading || panel.service == null) {
            return;
        }

        var chosen = address_choice.selected < addresses.length ? addresses[address_choice.selected] : "";
        panel.service.set_lan.begin (lan_switch.active, chosen, (obj, res) => {
            try {
                panel.service.set_lan.end (res);
            } catch (Error e) {
                DBusError.strip_remote_error (e);
                panel.show_message (e.message);
                loading = true;
                lan_switch.active = false;
                loading = false;
            }
        });
    }

    private void apply_airplay () {
        if (!loading && panel.service != null) {
            panel.service.set_airplay.begin (airplay_send_switch.active, airplay_receive_switch.active, (obj, res) => {
                try {
                    panel.service.set_airplay.end (res);
                } catch (Error e) {
                    DBusError.strip_remote_error (e);
                    panel.show_message (e.message);
                }
            });
        }
    }

    public void refresh () {
        if (panel.service == null || ((DBusProxy) panel.service).get_name_owner () == null) {
            sensitive = false;
            return;
        }

        sensitive = true;
        load.begin ();
    }

    private async void load () {
        var service = panel.service;
        loading = true;
        string[] found = {};
        try {
            foreach (var element in Json.from_string (yield service.list_addresses ()).get_array ().get_elements ()) {
                found += element.get_string ();
            }
        } catch (Error e) {
            debug ("Addresses: %s", e.message);
        }

        addresses = found;
        address_choice.model = new Gtk.StringList (found);
        for (int i = 0; i < found.length; i++) {
            if (found[i] == service.lan_address) {
                address_choice.selected = i;
            }
        }

        lan_switch.active = service.lan_enabled;
        lan_switch.sensitive = found.length > 0;
        airplay_send_switch.active = service.airplay_send;
        airplay_receive_switch.active = service.airplay_receive;
        airplay_receive_switch.sensitive = service.airplay_receiver_available;
        airplay_note.label = service.airplay_receiver_available
            ? _("To let other devices find this one, the local network has to allow it: the firewall must let AirPlay through.")
            : _("To let others play here, install the shairport-sync package.");

        for (var row = device_list.get_first_child (); row != null; row = device_list.get_first_child ()) {
            device_list.remove (row);
        }

        try {
            foreach (var element in Json.from_string (service.lan_devices).get_array ().get_elements ()) {
                var device = element.get_object ();
                var ip = device.get_string_member_with_default ("ip", "");
                var line = new Gtk.Box (HORIZONTAL, 12) {
                    margin_top = 3,
                    margin_bottom = 3
                };
                line.append (new Gtk.Label ("%s  (%s)".printf (device.get_string_member_with_default ("name", ip), ip)) {
                    xalign = 0,
                    hexpand = true
                });
                var remove = new Gtk.Button.from_icon_name ("edit-delete-symbolic") {
                    tooltip_text = _("Remove"),
                    valign = CENTER
                };
                remove.clicked.connect (() => {
                    service.remove_lan_device.begin (ip);
                });
                line.append (remove);
                device_list.append (line);
            }
        } catch (Error e) {
            debug ("Devices: %s", e.message);
        }

        device_list.visible = device_list.get_first_child () != null;

        cast_now_playing_switch.active = service.cast_show_now_playing;
        for (var row = cast_list.get_first_child (); row != null; row = cast_list.get_first_child ()) {
            cast_list.remove (row);
        }

        try {
            foreach (var element in Json.from_string (service.cast_devices).get_array ().get_elements ()) {
                var device = element.get_object ();
                var id = device.get_string_member_with_default ("id", "");
                var line = new Gtk.Box (HORIZONTAL, 12) {
                    margin_top = 3,
                    margin_bottom = 3
                };
                line.append (new Gtk.Label (device.get_string_member_with_default ("name", id)) {
                    xalign = 0,
                    hexpand = true
                });
                var timing = new Gtk.SpinButton.with_range (0.0, 2.0, 0.1) {
                    valign = CENTER,
                    digits = 1,
                    value = device.get_double_member_with_default ("timing", 0.0),
                    tooltip_text = _("Seconds to wait before each song changes on the device. Raise it if your player announces a song before you hear it.")
                };
                timing.value_changed.connect (() => {
                    if (!loading) {
                        service.set_cast_track_timing.begin (id, timing.value);
                    }
                });
                line.append (new Gtk.Label (_("Song change timing (s)")) {
                    xalign = 1
                });
                line.append (timing);
                cast_list.append (line);
            }
        } catch (Error e) {
            debug ("Cast devices: %s", e.message);
        }

        cast_list.visible = cast_list.get_first_child () != null;

        loading = false;
    }
}
