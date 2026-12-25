# The plug's own schema and a stand-in for the media keys one, neither installed while testing
configure_file(
    input: meson.project_source_root() / 'data' / 'sound.gschema.xml',
    output: 'sound.gschema.xml',
    copy: true,
)
configure_file(
    input: 'media-keys.gschema.xml',
    output: 'media-keys.gschema.xml',
    copy: true,
)
test_schemas = custom_target(
    'test-schemas',
    output: 'gschemas.compiled',
    command: [find_program('glib-compile-schemas'), '--strict', '--targetdir=@OUTDIR@', meson.current_build_dir()],
    build_by_default: false,
)
