// Sound devices and the row that shows one

private static Sound.Device device (string name) {
    var d = new Sound.Device ("alsa:" + name, 0, name);
    d.display_name = name;
    d.description = "Built-in Audio";
    d.icon_name = "audio-card";
    d.form_factor = "speaker";
    return d;
}

private static Gtk.Widget? find (Gtk.Widget root, Type type) {
    if (root.get_type ().is_a (type)) {
        return root;
    }

    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find (child, type);
        if (found != null) {
            return found;
        }
    }

    return null;
}

private static void form_factors () {
    var d = device ("out");
    string[] known = { "internal", "speaker", "handset", "tv", "webcam", "microphone", "headset", "headphone",
                       "hands-free", "car", "hifi", "computer", "portable" };
    string[] names = { "Built-in", "Speaker", "Handset", "TV", "Webcam", "Microphone", "Headset", "Headphone",
                       "Hands-Free", "Car", "HiFi", "Computer", "Portable" };
    for (int i = 0; i < known.length; i++) {
        d.form_factor = known[i];
        assert_cmpstr (d.get_nice_form_factor (), EQ, names[i]);
    }

    d.form_factor = "something-new";
    d.input = true;
    assert_cmpstr (d.get_nice_form_factor (), EQ, "Input");
    d.input = false;
    assert_cmpstr (d.get_nice_form_factor (), EQ, "Output");
}

private static void matching_profile () {
    var output = device ("out");
    output.profiles.add ("output:analog-stereo");
    output.profiles.add ("output:analog-stereo+input:mono");
    var input = device ("in");
    input.profiles.add ("output:analog-stereo+input:mono");

    assert_cmpstr (output.get_matching_profile (input), EQ, "output:analog-stereo+input:mono");
    assert_null (output.get_matching_profile (null));
    assert_null (output.get_matching_profile (device ("unrelated")));
}

private static void row_reports_only_the_persons_choice () {
    var d = device ("out");
    var other = device ("other");
    var row = new Sound.DeviceRow (d);
    var second = new Sound.DeviceRow (other);
    second.link_to_row (row);

    int asked = 0;
    row.set_as_default.connect (() => asked++);
    var radio = (Gtk.CheckButton) find (row, typeof (Gtk.CheckButton));

    // The sound server saying it is the default must not ask the server to make it the default
    d.is_default = true;
    assert_true (radio.active);
    assert_cmpint (asked, EQ, 0);

    d.is_default = false;
    radio.active = true;
    assert_cmpint (asked, EQ, 1);
}

private static void row_follows_the_device () {
    var d = device ("out");
    var row = new Sound.DeviceRow (d);
    var label = (Gtk.Label) find (row, typeof (Gtk.Label));
    d.display_name = "Headphones";
    assert_cmpstr (label.label, EQ, "Headphones");
}

public static int main (string[] args) {
    if (!Gtk.init_check ()) {
        return 77;
    }

    Test.init (ref args);
    // Theme and portal warnings of a bare test session are not failures; criticals still are
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    Granite.init ();
    Test.add_func ("/device/form-factors", form_factors);
    Test.add_func ("/device/matching-profile", matching_profile);
    Test.add_func ("/device-row/choice", row_reports_only_the_persons_choice);
    Test.add_func ("/device-row/follows-device", row_follows_the_device);
    return Test.run ();
}
