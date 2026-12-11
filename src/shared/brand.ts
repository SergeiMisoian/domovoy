// Every product name in one place (SPEC §1.2). Owned by WP-0 (lead); the Swift mirror is
// native/Sources/App/Brand.swift and test/server/brand.test.ts keeps both and package.json in step.
//
// Outside this file a rename also touches:
//   - package.json "name" (bb derives the plugin id from it: bb-plugin-<id>) and "bb.name";
//   - the skills/<id>/ directory name and its SKILL.md front matter;
//   - native/Sources/App/Brand.swift.

/** bb plugin id; must equal package.json name without the "bb-plugin-" prefix. */
export const PLUGIN_ID = 'domovoy'

/** Product name, Russian (the default UI language) and Latin. */
export const DISPLAY_NAME = 'Домовой'
export const DISPLAY_NAME_EN = 'Domovoy'

/** Top-level CLI command: `bb domovoy status|doctor|restart|rebuild|logs|quiet|present|snapshot|demo`. */
export const CLI_NAME = 'domovoy'

/** Native helper: bundle `Domovoy.app`, executable `Contents/MacOS/Domovoy`. */
export const HELPER_NAME = 'Domovoy'

/** CFBundleIdentifier of the helper (stable across rebuilds; TCC grants key off it). */
export const HELPER_BUNDLE_ID = 'local.domovoy.helper'

/** Bundle id of bb.app, for the doctor report and the helper's focus logic (SPEC §10.8). */
export const BB_APP_BUNDLE_ID = 'dev.bb.desktop'

/** Log prefixes (SPEC §10.12). */
export const LOG_PREFIX = `[${PLUGIN_ID}]`
export const HELPER_LOG_PREFIX = `[${PLUGIN_ID}:helper]`

/** Set to "1" to skip the tests that compile Swift (no toolchain on the machine). */
export const SKIP_SWIFT_ENV = 'DOMOVOY_SKIP_SWIFT'
