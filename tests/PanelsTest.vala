// The plug's panels against a stand-in sound server (fakepulse.c) and stand-in services on the session bus

private delegate bool Condition ();

private static void wait_for (Condition condition) {
    var deadline = get_monotonic_time () + 10 * TimeSpan.SECOND;
    while (!condition ()) {
        assert_true (get_monotonic_time () < deadline);
        if (!MainContext.default ().iteration (false)) {
            Thread.usleep (1000);
        }
    }
}

// Lets pending replies arrive before checking that nothing happened
private static void settle () {
    var end = get_monotonic_time () + 100 * TimeSpan.MILLISECOND;
    while (get_monotonic_time () < end) {
        if (!MainContext.default ().iteration (false)) {
            Thread.usleep (1000);
        }
    }
}

private static string said;

// Waits until the program has asked the sound server for this
private static void wait_call (string call) {
    wait_for (() => {
        said = (said ?? "") + Fake.take_calls ();
        return (call + "\n") in said;
    });
}

private static void forget_calls () {
    settle ();
    Fake.take_calls ();
    said = "";
}

private static void collect (Gtk.Widget root, Type type, GenericArray<Gtk.Widget> into) {
    if (root.get_type ().is_a (type)) {
        into.add (root);
    }

    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect (child, type, into);
    }
}

private static GenericArray<Gtk.Widget> all (Gtk.Widget root, Type type) {
    var found = new GenericArray<Gtk.Widget> ();
    collect (root, type, found);
    return found;
}

private static T nth<T> (Gtk.Widget root, int index = 0) {
    var found = all (root, typeof (T));
    assert_true (index < found.length);
    return (T) found[index];
}

private static bool shows (Gtk.Widget root, string text) {
    var labels = all (root, typeof (Gtk.Label));
    for (int i = 0; i < labels.length; i++) {
        if (((Gtk.Label) labels[i]).label == text) {
            return true;
        }
    }

    return false;
}

private static Gtk.Button button_labelled (Gtk.Widget root, string label) {
    var buttons = all (root, typeof (Gtk.Button));
    for (int i = 0; i < buttons.length; i++) {
        var button = (Gtk.Button) buttons[i];
        if (button.label == label) {
            return button;
        }
    }

    assert_not_reached ();
}

/* ---- Output and Input ---- */

private const int SINK = 0;
private const int SOURCE = 1;
private const int SINK_INPUT = 2;
private const int SERVER = 7;
private const int CARD = 9;
private const int NEW = 0;
private const int CHANGE = 0x10;
private const int REMOVE = 0x20;

private const string DUPLEX = "output:analog-stereo+input:analog-stereo";

private static void a_computer_with_a_headset () {
    Fake.server ("alsa_out", "alsa_in");
    Fake.card (0, "alsa_card.pci", "Built-in Audio", "internal", null, DUPLEX);
    Fake.port (0, "analog-output-speaker", "Speakers", false, true, 100, DUPLEX + "=65,output:analog-stereo=60");
    Fake.port (0, "analog-output-headphones", "Headphones", false, true, 90, DUPLEX + "=65", "headphone");
    Fake.port (0, "analog-input-mic", "Microphone", true, true, 80, "input:analog-stereo=50," + DUPLEX + "=65");
    Fake.port (0, "hdmi-output-0", "HDMI", false, false, 10, "output:hdmi-stereo=5");
    Fake.card (1, "bluez_card", "Headset", "headset", null, "headset-head-unit");
    Fake.port (1, "headset-output", "Headset", false, true, 40, "headset-head-unit=30,a2dp-sink=40");
    Fake.port (1, "headset-input", "Headset Microphone", true, true, 30, "headset-head-unit=30");
    Fake.sink (0, "alsa_out", 0, "analog-output-speaker", false, 50);
    Fake.sink (9, "auto_null", 0, null, false, 100);
    Fake.source (1, "alsa_in", 0, "analog-input-mic", false, 40);
    Fake.source (2, "alsa_out.monitor", 0, null, false, 100, false, true);
    Fake.restore_entry ("sink-input-by-application-name:Music");
    Fake.restore_entry ("source-output-by-application-name:Recorder");
    Fake.restore_entry ("sink-input-module");
}

private static Sound.DeviceRow? row_for (Gtk.Widget panel, string port) {
    var rows = all (panel, typeof (Sound.DeviceRow));
    for (int i = 0; i < rows.length; i++) {
        var row = (Sound.DeviceRow) rows[i];
        if (row.device.port_name == port) {
            return row;
        }
    }

    return null;
}

private static void activate (Sound.DeviceRow row) {
    var list = (Gtk.ListBox) row.get_parent ();
    list.row_activated (row);
}

private static void devices () {
    a_computer_with_a_headset ();
    var output = new Sound.OutputPanel ();
    var input = new Sound.InputPanel ();
    var popover = new Sound.TestPopover ();
    var window = new Gtk.Window () { child = output };
    window.present ();
    unowned var pam = Sound.PulseAudioManager.get_default ();
    pam.start ();

    wait_for (() => pam.default_output != null && pam.default_input != null);
    assert_cmpstr (pam.default_output.sink_name, EQ, "alsa_out");
    assert_cmpstr (pam.default_input.source_name, EQ, "alsa_in");
    // Ports that are not connected are left out
    assert_cmpint ((int) all (output, typeof (Sound.DeviceRow)).length, EQ, 3);
    assert_cmpint ((int) all (input, typeof (Sound.DeviceRow)).length, EQ, 2);
    assert_cmpstr (row_for (output, "analog-output-headphones").device.icon_name, EQ, "audio-headphones");
    assert_cmpstr (row_for (output, "headset-output").device.icon_name, EQ, "audio-headset");
    assert_cmpstr (row_for (output, "analog-output-speaker").device.icon_name, EQ, "computer");
    assert_cmpstr (row_for (output, "headset-output").device.profiles[0], EQ, "a2dp-sink");

    // Output volume, balance and mute
    var volume = nth<Gtk.Scale> (output, 0);
    var balance = nth<Gtk.Scale> (output, 1);
    var switches = all (output, typeof (Gtk.Switch));
    var enabled = (Gtk.Switch) switches[0];
    wait_for (() => Math.fabs (volume.get_value () - 50) < 1);
    assert_true (enabled.active);
    forget_calls ();
    volume.set_value (30);
    wait_call ("sink-volume alsa_out 30");
    balance.set_value (0.5);
    wait_call ("sink-volume alsa_out 50");
    enabled.active = false;
    wait_call ("sink-mute alsa_out 1");

    // What the server then says is shown
    forget_calls ();
    Fake.sink (0, "alsa_out", 0, "analog-output-speaker", true, 20);
    Fake.event (SINK, CHANGE, 0);
    wait_for (() => !volume.sensitive && Math.fabs (volume.get_value () - 20) < 1);
    assert_false (enabled.active);
    assert_false (balance.sensitive);
    Fake.sink (0, "alsa_out", 0, "analog-output-speaker", false, 20);
    Fake.event (SINK, CHANGE, 0);
    wait_for (() => volume.sensitive && enabled.active);
    // Showing what the server said asks nothing of it in return, even once the switch has stopped moving
    settle ();
    said = (said ?? "") + Fake.take_calls ();
    assert_false ("sink-mute" in said);

    // Input volume and mute
    var input_volume = nth<Gtk.Scale> (input);
    var input_enabled = nth<Gtk.Switch> (input);
    var input_window = new Gtk.Window () { child = input };
    input_window.present ();
    wait_for (() => Math.fabs (input_volume.get_value () - 40) < 1 && input_enabled.active);
    input_volume.set_value (65);
    wait_call ("source-volume alsa_in 65");
    input_enabled.active = false;
    wait_call ("source-mute alsa_in 1");
    Fake.source (1, "alsa_in", 0, "analog-input-mic", true, 10);
    Fake.event (SOURCE, CHANGE, 1);
    wait_for (() => !input_volume.sensitive && Math.fabs (input_volume.get_value () - 10) < 1);
    assert_false (input_enabled.active);
    forget_calls ();
    Fake.source (1, "alsa_in", 0, "analog-input-mic", false, 10);
    Fake.event (SOURCE, CHANGE, 1);
    wait_for (() => input_volume.sensitive && input_enabled.active);
    settle ();
    said = (said ?? "") + Fake.take_calls ();
    assert_false ("source-mute" in said);

    // The level meter records only while the Input tab is visible
    var level = nth<Gtk.LevelBar> (input);
    forget_calls ();
    input.set_visibility (true);
    wait_call ("record 1");
    Fake.record_level (0.5f);
    assert_true (level.value == 0.5);
    Fake.record_level (1.7f);
    assert_true (level.value == 1);
    Fake.record_level (0.25f, 1);
    assert_true (level.value == 1);
    Fake.record_level (-1f);
    assert_true (level.value == 0);
    Fake.record_level (0.75f);
    Fake.record_suspend ();
    assert_true (level.value == 0);
    Test.expect_message ("com.oculusdesktop.settings.sound", LogLevelFlags.LEVEL_WARNING, "*Failed to read data from stream*");
    Fake.record_level (0.5f, 2);
    Test.assert_expected_messages ();
    input.set_visibility (false);
    wait_call ("record-stop");

    // A button for each speaker of the default output
    var buttons = all (popover, typeof (Sound.TestPopover.PositionButton));
    assert_cmpint ((int) buttons.length, EQ, 2);
    var left = (Sound.TestPopover.PositionButton) buttons[0];
    var image = (Gtk.Image) left.child;
    assert_cmpstr (image.icon_name, EQ, "audio-speaker-left");
    forget_calls ();
    left.clicked ();
    assert_cmpstr (image.icon_name, EQ, "audio-speaker-left-testing");
    wait_call ("play audio-channel-front-left");
    Fake.finish_sound ();
    assert_cmpstr (image.icon_name, EQ, "audio-speaker-left");
    // Headphones are another port of the same sink
    forget_calls ();
    activate (row_for (output, "analog-output-headphones"));
    wait_call ("sink-port alsa_out analog-output-headphones");
    Fake.sink (0, "alsa_out", 0, "analog-output-headphones", false, 20);
    Fake.event (SINK, CHANGE, 0);
    wait_for (() => pam.default_output.port_name == "analog-output-headphones");
    settle ();
    said = (said ?? "") + Fake.take_calls ();
    assert_false ("card-profile" in said);
    assert_false ("default-sink" in said);

    // The buttons follow the speakers of the output, when the same one gets more of them
    Fake.sink (0, "alsa_out", 0, "analog-output-headphones", false, 20, 6);
    Fake.event (SINK, CHANGE, 0);
    wait_for (() => all (popover, typeof (Sound.TestPopover.PositionButton)).length == 6);
    Fake.sink (0, "alsa_out", 0, "analog-output-headphones", false, 20);
    Fake.event (SINK, CHANGE, 0);
    wait_for (() => all (popover, typeof (Sound.TestPopover.PositionButton)).length == 2);

    // The headset's better profile has to be chosen before it has a sink
    forget_calls ();
    var headset = row_for (output, "headset-output");
    activate (headset);
    wait_call ("card-profile 1 a2dp-sink");
    Fake.card (1, "bluez_card", "Headset", "headset", null, "a2dp-sink");
    Fake.event (CARD, CHANGE, 1);
    Fake.sink (5, "bluez_out", 1, "headset-output", false, 70, 6);
    Fake.event (SINK, NEW, 5);
    wait_call ("default-sink bluez_out");
    Fake.server ("bluez_out", "alsa_in");
    Fake.event (SERVER, CHANGE, 0);
    wait_call ("restore sink-input-by-application-name:Music bluez_out");
    wait_for (() => pam.default_output == headset.device);
    assert_false ("restore sink-input-module" in said);

    // The surround headset gets a button for each of its speakers
    wait_for (() => all (popover, typeof (Sound.TestPopover.PositionButton)).length == 6);
    string[] icons = {};
    var positions = all (popover, typeof (Sound.TestPopover.PositionButton));
    foreach (unowned var widget in positions.data) {
        var button = (Sound.TestPopover.PositionButton) widget;
        button.clicked ();
        icons += ((Gtk.Image) button.child).icon_name;
    }
    var joined = " " + string.joinv (" ", icons) + " ";
    foreach (var name in new string[] { "left", "right", "center", "left-back", "right-back" }) {
        assert_true (@" audio-speaker-$name-testing " in joined);
    }
    assert_true (" audio-subwoofer-testing " in joined);

    // Its microphone, on the other profile
    forget_calls ();
    var headset_mic = row_for (input, "headset-input");
    activate (headset_mic);
    wait_call ("card-profile 1 headset-head-unit");
    Fake.card (1, "bluez_card", "Headset", "headset", null, "headset-head-unit");
    Fake.event (CARD, CHANGE, 1);
    Fake.source (6, "bluez_in", 1, "headset-input", false, 80);
    Fake.event (SOURCE, NEW, 6);
    wait_call ("default-source bluez_in");
    Fake.server ("bluez_out", "bluez_in");
    Fake.event (SERVER, CHANGE, 0);
    wait_call ("restore source-output-by-application-name:Recorder bluez_in");
    wait_for (() => pam.default_input == headset_mic.device);

    // A source and a sink that go away
    Fake.event (SOURCE, REMOVE, 6);
    wait_for (() => headset_mic.device.source_name == null);
    assert_false (headset_mic.device.is_default);
    assert_null (headset_mic.device.card_source_name);
    Fake.event (SINK, REMOVE, 5);
    wait_for (() => headset.device.sink_name == null);
    assert_null (headset.device.card_sink_name);

    // Then a card
    Fake.event (CARD, REMOVE, 1);
    wait_for (() => row_for (output, "headset-output") == null);
    assert_null (row_for (input, "headset-input"));

    // A port that is unplugged
    Fake.port (0, "analog-output-headphones", "Headphones", false, false, 90, DUPLEX + "=65", "headphone");
    Fake.event (CARD, CHANGE, 0);
    wait_for (() => row_for (output, "analog-output-headphones") == null);
    assert_nonnull (row_for (output, "analog-output-speaker"));

    every_kind_of_device_has_an_icon (output, input);

    // A lost server is connected to again
    forget_calls ();
    Fake.context_state (PulseAudio.Context.State.FAILED);
    wait_call ("connect-as com.oculusdesktop.settings.sound");
    assert_true ("disconnect\n" in said);

    window.destroy ();
}

private static void every_kind_of_device_has_an_icon (Gtk.Widget output, Gtk.Widget input) {
    string[,] kinds = {
        { "car", "audio-car" }, { "computer", "computer" }, { "handset", "phone" },
        { "hands-free", "audio-headset" }, { "hifi", "audio-subwoofer" }, { "microphone", "audio-input-microphone" },
        { "portable", "bluetooth" }, { "speaker", "bluetooth" }, { "tv", "video-display-tv" },
        { "webcam", "camera-web" }, { "something-new", "audio-card" }
    };

    Fake.card (2, "usb_card", "USB", null, null, "p");
    for (int i = 0; i < kinds.length[0]; i++) {
        Fake.port (2, "out-" + kinds[i, 0], kinds[i, 0], false, true, 1, "p=1", kinds[i, 0]);
    }

    Fake.port (2, "named", "Named", false, true, 1, "p=1", null, "its-own-icon");
    Fake.port (2, "plain-in", "Plain", true, true, 1, "p=1");
    Fake.card (3, "card_icon", "Card", null, "audio-card-usb", "p");
    Fake.port (3, "card-in", "Card input", true, true, 1, "p=1");
    Fake.event (CARD, NEW, 2);
    Fake.event (CARD, NEW, 3);
    wait_for (() => row_for (input, "card-in") != null && row_for (output, "named") != null);
    for (int i = 0; i < kinds.length[0]; i++) {
        assert_cmpstr (row_for (output, "out-" + kinds[i, 0]).device.icon_name, EQ, kinds[i, 1]);
    }

    assert_cmpstr (row_for (output, "named").device.icon_name, EQ, "its-own-icon");
    assert_cmpstr (row_for (input, "plain-in").device.icon_name, EQ, "audio-input-microphone");
    assert_cmpstr (row_for (input, "card-in").device.icon_name, EQ, "audio-input-microphone");
}

/* ---- Applications ---- */

private static Sound.AppRow app_row (Gtk.Widget panel, string name) {
    var rows = all (panel, typeof (Sound.AppRow));
    for (int i = 0; i < rows.length; i++) {
        if (shows (rows[i], name)) {
            return (Sound.AppRow) rows[i];
        }
    }

    assert_not_reached ();
}

private static void applications () {
    Fake.server ("alsa_out", "alsa_in");
    Fake.sink_input (10, "A Song", "application.name=player;application.id=fake-player", 50, false);
    Fake.sink_input (11, "Call", "device.api=bluez5", 100, false);
    Fake.sink_input (12, "Beep", "device.product.id=1234;device.icon_name=audio-card", 20, false);
    Fake.sink_input (13, "Noise", "application.icon_name=face-smile", 80, true);
    var panel = new Sound.ApplicationsPanel ();
    var window = new Gtk.Window () { child = panel };
    window.present ();
    unowned var pam = Sound.PulseAudioManager.get_default ();
    pam.start ();
    wait_for (() => pam.apps.get_n_items () == 4);
    wait_for (() => all (panel, typeof (Sound.AppRow)).length == 4);

    var player = app_row (panel, "Fake Player App");
    var call = app_row (panel, "Bluetooth Device");
    var beep = app_row (panel, "Device");
    var noise = app_row (panel, "Unknown");
    assert_cmpstr (((ThemedIcon) nth<Gtk.Image> (beep).gicon).names[0], EQ, "audio-card");
    assert_cmpstr (((ThemedIcon) nth<Gtk.Image> (noise).gicon).names[0], EQ, "face-smile");
    assert_cmpstr (((ThemedIcon) nth<Gtk.Image> (call).gicon).names[0], EQ, "application-default-icon");

    // Installed applications are listed; unknown ones only when asked for
    assert_true (player.visible);
    assert_false (call.visible);
    var settings = new Settings ("io.elementary.switchboard.sound");
    settings.set_boolean ("show-unknown-apps", true);
    wait_for (() => call.visible && beep.visible && noise.visible);
    assert_true (player.visible);

    var scale = nth<Gtk.Scale> (player);
    var mute = nth<Gtk.Switch> (player);
    Gtk.Button icon = nth<Gtk.Button> (player);
    Fake.sink_input (10, "Next Song", "application.name=player;application.id=fake-player", 90, false);
    Fake.event (SINK_INPUT, CHANGE, 10);
    wait_for (() => shows (player, "Next Song"));
    assert_true (mute.active);
    assert_cmpstr (icon.tooltip_text, EQ, "Mute");
    assert_cmpstr (icon.icon_name, EQ, "audio-volume-high");
    foreach (var step in new int[] { 1, 50 }) {
        Fake.sink_input (10, "Next Song", "application.name=player", step, false);
        Fake.event (SINK_INPUT, CHANGE, 10);
        var expected = step == 1 ? "audio-volume-low" : "audio-volume-medium";
        // The server's figure is cubic: what is shown is linear amplitude
        if (step == 1) {
            wait_for (() => icon.icon_name == expected);
        }
    }

    forget_calls ();
    bool handled;
    Signal.emit_by_name (scale, "change-value", Gtk.ScrollType.JUMP, 0.125, out handled);
    wait_call ("app-volume 10 13");
    icon.clicked ();
    wait_call ("app-mute 10 1");
    mute.state_set (false);
    wait_call ("app-mute 10 1");
    forget_calls ();
    mute.state_set (true);
    wait_call ("app-mute 10 0");

    var noise_icon = nth<Gtk.Button> (noise);
    assert_cmpstr (noise_icon.tooltip_text, EQ, "Unmute");
    assert_false (nth<Gtk.Scale> (noise).sensitive);
    noise_icon.clicked ();
    wait_call ("app-mute 13 0");

    forget_calls ();
    button_labelled (panel, "Reset all apps to default").clicked ();
    wait_call ("app-volume 13 100");
    assert_true ("app-volume 10 100\n" in said);

    // A refusal from the server is logged, once the earlier replies are in
    forget_calls ();
    Fake.fail_requests (true);
    Test.expect_message ("com.oculusdesktop.settings.sound", LogLevelFlags.LEVEL_WARNING,
                         "*Failed to change volume of an application.");
    Test.expect_message ("com.oculusdesktop.settings.sound", LogLevelFlags.LEVEL_WARNING,
                         "*Failed to mute an application.");
    pam.change_application_volume ((Sound.App) pam.apps.get_item (0), 0.5);
    pam.mute_application ((Sound.App) pam.apps.get_item (0), true);
    settle ();
    Test.assert_expected_messages ();
    Fake.fail_requests (false);

    Fake.event (SINK_INPUT, REMOVE, 11);
    wait_for (() => pam.apps.get_n_items () == 3);
    assert_false (shows (panel, "Bluetooth Device"));
    window.destroy ();
}

/* ---- Network ---- */

[DBus (name = "com.oculusdesktop.AudioNetwork1")]
public class FakeNetwork : Object {
    [DBus (visible = false)]
    public Gee.ArrayList<string> calls = new Gee.ArrayList<string> ();
    [DBus (visible = false)]
    public bool refuse = false;
    [DBus (visible = false)]
    public bool unreachable = false;

    public bool sharing { get { return false; } }
    public bool active { get; set; default = false; }
    public string status { owned get; set; default = "off"; }
    public string tunnels {
        owned get; set;
        default = """[{"id": "t1", "peer": "100.1.1.1", "remote": "spk", "kind": "sink"}]""";
    }
    public bool lan_enabled { get; set; default = false; }
    public string lan_address { owned get; set; default = "192.168.1.5"; }
    public string lan_devices { owned get; set; default = """[{"ip": "192.168.1.9", "name": "Kitchen"}]"""; }
    public bool airplay_send { get; set; default = false; }
    public bool airplay_receive { get; set; default = false; }
    public bool airplay_receiver_available { get; set; default = true; }
    public string cast_devices {
        owned get; set;
        default = """[{"id": "cc1", "name": "Living Room", "timing": 0.5}]""";
    }
    public bool cast_show_now_playing { get { return true; } }

    private void note (string call) throws Error {
        calls.add (call);
        if (refuse) {
            throw new IOError.FAILED ("It said no");
        }
    }

    public async void set_sharing (bool enabled) throws Error { note (@"sharing $enabled"); }
    public async string list_remote (string peer_ip) throws Error {
        if (unreachable) {
            throw new IOError.FAILED ("No route");
        }

        return """[{"kind": "sink", "name": "spk", "description": "Desk Speakers"},
                   {"kind": "sink", "name": "tv", "description": "TV"},
                   {"kind": "source", "name": "mon", "description": "Monitor of TV", "monitor": true},
                   {"kind": "source", "name": "mic", "description": "Webcam"}]""";
    }
    public async string connect_device (string peer_ip, string kind, string remote, string latency,
                                        bool always) throws Error {
        note (@"connect $peer_ip $kind $remote $latency $always");
        return "t2";
    }
    public async void disconnect_device (string id) throws Error { note (@"disconnect $id"); }
    public async void set_lan (bool enabled, string address) throws Error { note (@"lan $enabled $address"); }
    public async void add_lan_device (string name, string ip) throws Error { note (@"add $name $ip"); }
    public async void remove_lan_device (string ip) throws Error { note (@"remove $ip"); }
    public async string list_addresses () throws Error { return """["10.0.0.2", "192.168.1.5"]"""; }
    public async void set_airplay (bool send, bool receive) throws Error { note (@"airplay $send $receive"); }
    public async string list_apps () throws Error {
        return """[{"index": 7, "name": "Music"}]""";
    }
    public async void move_app (uint index, string tunnel_id) throws Error { note (@"move $index $tunnel_id"); }
    public async void move_app_back (uint index) throws Error { note (@"back $index"); }
    public async void set_cast_show_now_playing (bool show) throws Error { note (@"now-playing $show"); }
    public async void set_cast_track_timing (string device_id, double seconds) throws Error {
        note ("timing %s %.1f".printf (device_id, seconds));
    }
}

[DBus (name = "com.oculusdesktop.Tailscale1")]
public class FakeTailscale : Object {
    public string state { owned get; set; default = "Running"; }
    public string peers {
        owned get; set;
        default = """[{"name": "laptop", "ip": "100.1.1.1", "owner": true, "online": true, "direct": true},
                      {"name": "phone", "ip": "100.1.1.2", "owner": true, "online": false},
                      {"name": "friend", "ip": "100.1.1.3", "owner": false, "online": true}]""";
    }
}

private static uint serve<T> (string name, string path, T object) {
    uint registered = 0;
    bool owned = false;
    Bus.own_name (BusType.SESSION, name, BusNameOwnerFlags.NONE,
                  (connection) => {
                      try {
                          if (object is FakeNetwork) {
                              registered = connection.register_object (path, (FakeNetwork) object);
                          } else {
                              registered = connection.register_object (path, (FakeTailscale) object);
                          }
                      } catch (IOError e) {
                          error (e.message);
                      }
                  },
                  () => owned = true);
    wait_for (() => owned);
    return registered;
}

private static void changed (string path, string iface, string property, Variant value) {
    var builder = new VariantBuilder (VariantType.VARDICT);
    builder.add ("{sv}", property, value);
    try {
        Bus.get_sync (BusType.SESSION).emit_signal (
            null, path, "org.freedesktop.DBus.Properties", "PropertiesChanged",
            new Variant ("(sa{sv}as)", iface, builder, null)
        );
    } catch (Error e) {
        error (e.message);
    }
}

private static void network () {
    var alone = new Sound.NetworkPanel ();
    wait_for (() => shows (alone, "The audio sharing service is not running."));
    assert_false (nth<Gtk.Switch> (alone).sensitive);

    var fake = new FakeNetwork ();
    var tailscale = new FakeTailscale ();
    serve ("com.oculusdesktop.AudioNetwork1", "/com/oculusdesktop/AudioNetwork1", fake);
    serve ("com.oculusdesktop.tailscale", "/com/oculusdesktop/Tailscale1", tailscale);

    var panel = new Sound.NetworkPanel ();
    var window = new Gtk.Window () { child = panel };
    window.present ();
    wait_for (() => shows (panel, "laptop") && shows (panel, "Kitchen  (192.168.1.9)") && shows (panel, "Living Room"));
    // Only your own devices that are on
    assert_false (shows (panel, "phone"));
    assert_false (shows (panel, "friend"));
    assert_true (shows (panel, "Off"));

    var switches = all (panel, typeof (Gtk.Switch));
    var share = (Gtk.Switch) switches[0];
    share.active = true;
    wait_for (() => "sharing true" in fake.calls);

    string[,] states = {
        { "", "On. Your own devices can connect." },
        { "no-tailscale", "Waiting for Tailscale to connect." },
        { "no-devices", "On. None of your other devices are online yet." },
        { "failed", "The sound system would not share its audio." }
    };
    for (int i = 0; i < states.length[0]; i++) {
        fake.status = states[i, 0];
        changed ("/com/oculusdesktop/AudioNetwork1", "com.oculusdesktop.AudioNetwork1", "Status",
                 new Variant.string (states[i, 0]));
        var text = states[i, 1];
        wait_for (() => shows (panel, text));
    }

    a_peers_audio (panel, fake);
    sharing_beyond_the_tailnet (panel, fake);

    tailscale.state = "Stopped";
    changed ("/com/oculusdesktop/Tailscale1", "com.oculusdesktop.Tailscale1", "State", new Variant.string ("Stopped"));
    wait_for (() => !shows (panel, "laptop"));
    assert_true (shows (panel,
        "Tailscale is not connected. Connect it in Tailscale settings to share audio between devices."));
    window.destroy ();
}

// The switch of the row labelled like this
private static Gtk.Switch switch_beside (Gtk.Widget panel, string label) {
    var labels = all (panel, typeof (Gtk.Label));
    for (int i = 0; i < labels.length; i++) {
        if (((Gtk.Label) labels[i]).label == label) {
            return nth<Gtk.Switch> (labels[i].get_parent ());
        }
    }

    assert_not_reached ();
}

private static void a_peers_audio (Gtk.Widget panel, FakeNetwork fake) {
    var toggle = button_labelled (panel, "Show Audio");
    toggle.clicked ();
    assert_cmpstr (toggle.label, EQ, "Hide");
    wait_for (() => shows (panel, "Play to: Desk Speakers"));
    assert_true (shows (panel, "Listen to what plays on: TV"));
    assert_true (shows (panel, "Listen to input: Webcam"));

    // Already connected according to the service
    assert_true (switch_beside (panel, "Play to: Desk Speakers").active);
    var tv = switch_beside (panel, "Play to: TV");
    assert_false (tv.active);

    var menus = all (panel, typeof (Gtk.MenuButton));
    var desk_menu = (Gtk.MenuButton) menus[0];
    var tv_menu = (Gtk.MenuButton) menus[1];
    assert_true (desk_menu.sensitive);
    assert_false (tv_menu.sensitive);

    bool handled;
    Signal.emit_by_name (tv, "state-set", true, out handled);
    wait_for (() => "connect 100.1.1.1 sink tv balanced false" in fake.calls);
    wait_for (() => tv_menu.sensitive);
    Signal.emit_by_name (tv, "state-set", false, out handled);
    wait_for (() => "disconnect t2" in fake.calls);
    assert_false (tv_menu.sensitive);

    desk_menu.active = true;
    wait_for (() => desk_menu.popover.child != null && shows (desk_menu.popover.child, "Music"));
    var box = desk_menu.popover.child;
    button_labelled (box, "Send").clicked ();
    wait_for (() => "move 7 t1" in fake.calls);
    button_labelled (box, "Bring Back").clicked ();
    wait_for (() => "back 7" in fake.calls);

    fake.refuse = true;
    button_labelled (box, "Send").clicked ();
    wait_for (() => shows (panel, "It said no"));
    button_labelled (box, "Bring Back").clicked ();
    var mic = switch_beside (panel, "Listen to input: Webcam");
    mic.active = true;
    wait_for (() => "connect 100.1.1.1 source mic balanced false" in fake.calls);
    wait_for (() => !mic.active);
    fake.refuse = false;
    desk_menu.active = false;

    toggle.clicked ();
    assert_cmpstr (toggle.label, EQ, "Show Audio");
    fake.unreachable = true;
    toggle.clicked ();
    wait_for (() => shows (panel, "Could not reach it: No route. Turn on sharing on that device too."));
    fake.unreachable = false;
}

private static void sharing_beyond_the_tailnet (Gtk.Widget panel, FakeNetwork fake) {
    var address = nth<Gtk.DropDown> (panel, (int) all (panel, typeof (Gtk.DropDown)).length - 1);
    wait_for (() => address.selected == 1);
    var lan = switch_beside (panel, "Share on the local network");
    var send = switch_beside (panel, "Find AirPlay speakers to play to");
    var receive = switch_beside (panel, "Let phones and computers play here over AirPlay");
    var now_playing = switch_beside (panel, "Show what is playing on the device");
    assert_true (now_playing.active);

    lan.active = true;
    wait_for (() => "lan true 192.168.1.5" in fake.calls);
    address.selected = 0;
    wait_for (() => "lan true 10.0.0.2" in fake.calls);
    send.active = true;
    wait_for (() => "airplay true false" in fake.calls);
    receive.active = true;
    wait_for (() => "airplay true true" in fake.calls);
    now_playing.active = false;
    wait_for (() => "now-playing false" in fake.calls);
    nth<Gtk.SpinButton> (panel).value = 1.2;
    wait_for (() => "timing cc1 1.2" in fake.calls);

    var entries = all (panel, typeof (Gtk.Entry));
    var name = (Gtk.Entry) entries[0];
    var ip = (Gtk.Entry) entries[1];
    name.text = "Den";
    ip.text = " 192.168.1.20 ";
    button_labelled (panel, "Add").clicked ();
    wait_for (() => name.text == "" && ip.text == "");
    assert_true ("add Den 192.168.1.20" in fake.calls);

    var buttons = all (panel, typeof (Gtk.Button));
    for (int i = 0; i < buttons.length; i++) {
        if (((Gtk.Button) buttons[i]).icon_name == "edit-delete-symbolic") {
            ((Gtk.Button) buttons[i]).clicked ();
        }
    }
    wait_for (() => "remove 192.168.1.9" in fake.calls);

    // Refusals are shown, and a local network that could not be shared is switched off again
    fake.refuse = true;
    lan.active = false;
    wait_for (() => "lan false 10.0.0.2" in fake.calls);
    wait_for (() => shows (panel, "It said no"));
    lan.active = true;
    wait_for (() => !lan.active);
    name.text = "Den";
    ip.text = "nonsense";
    button_labelled (panel, "Add").clicked ();
    wait_for (() => "add Den nonsense" in fake.calls);
    send.active = false;
    wait_for (() => "airplay false true" in fake.calls);
    now_playing.active = true;
    wait_for (() => "now-playing true" in fake.calls);
    settle ();
    assert_cmpstr (name.text, EQ, "Den");
    fake.refuse = false;
}

/* ---- The plug ---- */

private static void plug () {
    Fake.server ("alsa_out", "alsa_in");
    Fake.card (0, "alsa_card.pci", "Built-in Audio", "internal", null, DUPLEX);
    Fake.port (0, "analog-input-mic", "Microphone", true, true, 80, DUPLEX + "=65");
    Fake.source (1, "alsa_in", 0, "analog-input-mic", false, 40);

    var plug = new Sound.Plug ();
    assert_cmpstr (plug.code_name, EQ, "com.oculusdesktop.settings.sound");
    assert_true (plug.supported_settings.has_key ("sound/network"));
    var widget = plug.get_widget ();
    assert_true (plug.get_widget () == widget);
    var window = new Gtk.Window () { child = widget };
    window.present ();
    unowned var pam = Sound.PulseAudioManager.get_default ();
    wait_for (() => pam.default_input != null);
    Gtk.Stack? found = null;
    var stacks = all (widget, typeof (Gtk.Stack));
    foreach (unowned var candidate in stacks.data) {
        if (((Gtk.Stack) candidate).get_child_by_name ("output") != null) {
            found = (Gtk.Stack) candidate;
        }
    }
    assert_nonnull (found);
    unowned var stack = found;
    assert_cmpstr (stack.visible_child_name, EQ, "output");

    // The microphone is listened to only on the Input tab
    forget_calls ();
    plug.search_callback ("input");
    wait_call ("record 1");
    var input = nth<Sound.InputPanel> (widget);
    var microphone = nth<Gtk.Switch> (input);
    wait_for (() => microphone.active);
    plug.shown ();
    wait_call ("record 1");
    forget_calls ();
    plug.search_callback ("network");
    wait_call ("record-stop");
    plug.hidden ();

    var results = new Gee.TreeMap<string, string> ();
    bool searched = false;
    plug.search.begin ("vol", (obj, res) => {
        results = plug.search.end (res);
        searched = true;
    });
    wait_for (() => searched);
    assert_cmpstr (results["Sound → Input → Volume"], EQ, "input");
    assert_cmpstr (results["Sound → Network → AirPlay"], EQ, "network");
    window.destroy ();
}

private static void desktop_file_of_an_installed_app () throws Error {
    var apps = Path.build_filename (Environment.get_variable ("XDG_DATA_HOME"), "applications");
    DirUtils.create_with_parents (apps, 0700);
    FileUtils.set_contents (
        Path.build_filename (apps, "fake-player.desktop"),
        "[Desktop Entry]\nType=Application\nName=Fake Player App\nExec=true\n"
    );
}

public static int main (string[] args) {
    if (!PrivateBus.up ()) {
        return 77;
    }

    try {
        desktop_file_of_an_installed_app ();
    } catch (Error e) {
        error (e.message);
    }

    if (!Gtk.init_check ()) {
        return 77;
    }

    Test.init (ref args);
    // Theme and portal warnings of a bare test session are not failures; criticals still are
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    Granite.init ();
    Adw.init ();
    Test.add_func ("/devices", devices);
    Test.add_func ("/applications", applications);
    Test.add_func ("/network", network);
    Test.add_func ("/plug", plug);
    return Test.run ();
}
