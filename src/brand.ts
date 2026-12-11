// Every product name in one place. A rename is a change here plus the things
// bb derives from the package itself (see the list below); the Swift side keeps
// its mirror in native/Sources/Brand.swift.
//
// Outside this file a rename also touches:
//   - package.json "name" (bb derives the plugin id from it: bb-plugin-<id>)
//     and "bb.name" (the display name in bb's plugin list);
//   - the skills/<id>/ directory name and its SKILL.md front matter;
//   - native/Sources/Brand.swift.
// test/brand.test.ts fails when package.json and PLUGIN_ID disagree.

/** bb plugin id; must equal package.json name without the "bb-plugin-" prefix. */
export const PLUGIN_ID = 'notchwip'

/** Human-facing product name (settings page, status lines, Info.plist). */
export const DISPLAY_NAME = 'Notchwip'

/** Top-level CLI command: `bb <CLI_NAME> status|restart|rebuild|snapshot|doctor`. */
export const CLI_NAME = 'notchwip'

/** Native helper: bundle `<HELPER_NAME>.app`, executable `Contents/MacOS/<HELPER_NAME>`. */
export const HELPER_NAME = 'NotchWIP'

/** CFBundleIdentifier of the helper (stable across rebuilds; TCC grants key off it). */
export const HELPER_BUNDLE_ID = 'app.local.notchwip.helper'

/** Bundle id of bb.app, for the doctor report and the helper's focus logic. */
export const BB_APP_BUNDLE_ID = 'dev.bb.desktop'
