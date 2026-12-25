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
    'EnhancePanelTest.vala', 'PrivateBus.vala', src / 'EnhancePanel.vala',
    config_file,
    dependencies: test_deps,
    build_by_default: false,
))

# The whole plug, with fakepulse.c in place of the sound server and stand-ins on a private bus
subdir('schemas')

panels_env = environment()
panels_env.set('GSETTINGS_BACKEND', 'memory')
panels_env.set('GSETTINGS_SCHEMA_DIR', meson.current_build_dir() / 'schemas')
panels_env.set('XDG_DATA_HOME', meson.current_build_dir() / 'data-home')
# Event sounds go nowhere
panels_env.set('CANBERRA_DRIVER', 'null')
panels_env.set('PULSE_SERVER', 'unix:/nonexistent')

panels = executable(
    'test-panels',
    'PanelsTest.vala', 'PrivateBus.vala', 'FakePulse.vala', 'fakepulse.c',
    plug_files,
    config_file,
    plug_resources,
    dependencies: [
        test_deps,
        dependency('gtk4-x11'),
        dependency('libadwaita-1'),
        dependency('marble-7'),
        dependency('marble-core-1'),
        dependency('libpulse-mainloop-glib'),
        dependency('libcanberra'),
        meson.get_compiler('vala').find_library('libpulse-ext', dirs: meson.project_source_root() / 'vapi'),
        switchboard_dep,
    ],
    build_by_default: false,
)

# One process each, as the program keeps one sound manager; alone, as they own names the other tests look for
foreach name : ['devices', 'applications', 'network', 'plug']
    test(name, panels, args: ['-p', '/' + name], env: panels_env, depends: test_schemas, is_parallel: false)
endforeach
