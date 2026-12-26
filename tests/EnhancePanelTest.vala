// The Sound Quality panel against a stand-in for com.oculusdesktop.AudioNetwork1

[DBus (name = "com.oculusdesktop.AudioEnhance1")]
public class FakeEnhance : Object {
    public string capabilities { owned get; default = "{\"compressor\": true, \"echo_cancel\": false}"; }
    public string output_effects {
        owned get;
        default = "{\"speakers\": {\"preset\": \"custom\", \"gains\": [3.0, 2.0], \"night\": true, \"strength\": 70}}";
    }
    public string mic_cleanup { owned get; default = ""; }
    public string[] combined_outputs { owned get; default = { "speakers" }; }
    public string output_rules {
        owned get;
        default = "[{\"when\": \"device\", \"text\": \"hdmi\", \"sink\": \"tv\"}]";
    }

    [DBus (visible = false)]
    public string[] combined = {};
    [DBus (visible = false)]
    public string rules = "";
    [DBus (visible = false)]
    public string effects = "";

    public async string list_outputs () throws Error {
        return "[{\"name\": \"speakers\", \"description\": \"Speakers\"}, {\"name\": \"tv\", \"description\": \"TV\"}]";
    }

    public async string list_inputs () throws Error {
        return "[{\"name\": \"mic\", \"description\": \"Microphone\"}]";
    }

    public async void set_output_effects (string sink, string effects) throws Error {
        this.effects = sink + " " + effects;
    }

    public async void set_mic_cleanup (string source) throws Error {
    }

    public async void set_combined_outputs (string[] sinks) throws Error {
        combined = sinks;
    }

    public async void set_output_rules (string rules) throws Error {
        this.rules = rules;
    }
}

private FakeEnhance fake;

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

private delegate bool Condition ();

private static void wait_for (Condition condition) {
    var deadline = get_monotonic_time () + 5 * TimeSpan.SECOND;
    while (!condition ()) {
        assert_true (get_monotonic_time () < deadline);
        MainContext.default ().iteration (false);
    }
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

private static Gtk.CheckButton check_labelled (Gtk.Widget root, string label) {
    var buttons = all (root, typeof (Gtk.CheckButton));
    for (int i = 0; i < buttons.length; i++) {
        var button = (Gtk.CheckButton) buttons[i];
        if (button.label == label) {
            return button;
        }
    }

    assert_not_reached ();
}

// The panel, once it has read everything from the service
private static Sound.EnhancePanel loaded_panel () {
    var panel = new Sound.EnhancePanel ();
    wait_for (() => all (panel, typeof (Gtk.Entry)).length == 1 && all (panel, typeof (Gtk.CheckButton)).length == 2);
    return panel;
}

private static void shows_what_the_service_has () {
    var panel = loaded_panel ();

    var scales = all (panel, typeof (Gtk.Scale));
    assert_cmpint (scales.length, EQ, 11);
    // Strength comes before the ten bands or after them, depending on layout: find it by its range
    double[] bands = {};
    double strength = -1;
    for (int i = 0; i < scales.length; i++) {
        var scale = (Gtk.Scale) scales[i];
        if (scale.adjustment.upper == 100) {
            strength = scale.get_value ();
        } else {
            bands += scale.get_value ();
        }
    }

    assert_true (strength == 70);
    assert_true (bands[0] == 3 && bands[1] == 2 && bands[2] == 0);
    assert_true (check_labelled (panel, "Speakers").active);
    assert_false (check_labelled (panel, "TV").active);
    assert_cmpstr (((Gtk.Entry) all (panel, typeof (Gtk.Entry))[0]).text, EQ, "hdmi");
}

private static void ticking_an_output_combines_them () {
    var panel = loaded_panel ();
    check_labelled (panel, "TV").active = true;
    wait_for (() => fake.combined.length == 2);
    assert_cmpstr (string.joinv (",", fake.combined), EQ, "speakers,tv");
}

private static void adding_a_rule_saves_it () {
    var panel = loaded_panel ();
    fake.rules = "";
    button_labelled (panel, "Add Rule").clicked ();
    wait_for (() => fake.rules != "");
    assert_true (fake.rules.contains ("headphone"));
    assert_true (fake.rules.contains ("hdmi"));
}

private static void moving_a_band_saves_custom_effects () {
    var panel = loaded_panel ();
    fake.effects = "";
    var scales = all (panel, typeof (Gtk.Scale));
    for (int i = 0; i < scales.length; i++) {
        var scale = (Gtk.Scale) scales[i];
        if (scale.adjustment.upper == 12) {
            scale.set_value (-6);
            break;
        }
    }

    wait_for (() => fake.effects != "");
    assert_true (fake.effects.has_prefix ("speakers "));
    assert_true (fake.effects.contains ("\"custom\""));
    assert_true (fake.effects.contains ("-6"));
}

private static void says_when_the_service_is_missing () {
    var panel = new Sound.EnhancePanel ();
    wait_for (() => !panel.sensitive);
}

// The stand-in service, on a connection of its own that takes the name with it when it closes
private class Fixture {
    private unowned TestFunc body;
    private DBusConnection? connection = null;

    public Fixture (TestFunc body) {
        this.body = body;
    }

    public void set_up () {
        fake = new FakeEnhance ();
        try {
            connection = new DBusConnection.for_address_sync (
                Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS"),
                DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
            connection.register_object ("/com/oculusdesktop/AudioEnhance1", fake);
            connection.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                  "RequestName", new Variant ("(su)", "com.oculusdesktop.AudioNetwork1", 0), null,
                                  DBusCallFlags.NONE, -1);
        } catch (Error e) {
            error (e.message);
        }
    }

    public void run () {
        body ();
    }

    public void tear_down () {
        if (connection == null) {
            return;
        }
        try {
            connection.close_sync ();
        } catch (Error e) {
            error (e.message);
        }
        connection = null;
        fake = null;
    }
}

private static GenericArray<Fixture> fixtures;

private static void add (TestSuite suite, string name, TestFunc body) {
    var fixture = new Fixture (body);
    fixtures.add (fixture);
    suite.add (new TestCase (name, fixture.set_up, (TestFixtureFunc) fixture.run, fixture.tear_down));
}

public static int main (string[] args) {
    if (!PrivateBus.up ()) {
        return 77;
    }
    if (!Gtk.init_check ()) {
        return 77;
    }

    Test.init (ref args);
    // Theme and portal warnings of a bare test session are not failures; criticals still are
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    Granite.init ();
    // Without the service
    Test.add_func ("/enhance-panel/no-service", says_when_the_service_is_missing);

    fixtures = new GenericArray<Fixture> ();
    var suite = new TestSuite ("enhance-panel-service");
    add (suite, "shows-settings", shows_what_the_service_has);
    add (suite, "combine", ticking_an_output_combines_them);
    add (suite, "add-rule", adding_a_rule_saves_it);
    add (suite, "band", moving_a_band_saves_custom_effects);
    TestSuite.get_root ().add_suite ((owned) suite);
    return Test.run ();
}
