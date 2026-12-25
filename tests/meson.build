# Built only for `meson test`
src = meson.project_source_root() / 'src'

test_deps = [
    dependency('glib-2.0'),
    dependency('gio-2.0'),
    dependency('gobject-2.0'),
    dependency('gee-0.8'),
    dependency('granite-7'),
    dependency('gtk4'),
    dependency('json-glib-1.0'),
    dependency('libpulse'),
]

test('device', executable(
    'test-device',
    'DeviceTest.vala', src / 'Device.vala', src / 'DeviceRow.vala',
    config_file,
    dependencies: test_deps,
    build_by_default: false,
))

test('enhance-panel', executable(
    'test-enhance-panel',
    'EnhancePanelTest.vala', src / 'EnhancePanel.vala',
    config_file,
    dependencies: test_deps,
    build_by_default: false,
))
