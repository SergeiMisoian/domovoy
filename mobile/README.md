# Domovoy on iPhone

[Back to the Mac plugin](../README.md)

The optional phone companion shows a read-only summary of BB activity. It is separate from the macOS plugin. The web view works in Safari. The experimental native project adds a Live Activity on iOS 17 and later. It still needs a signed build and verification on a physical iPhone.

## Open the status page

Use your own BB Connect link in a signed-in Safari session. Tap the list heading to collapse it. The example mode cycles through fictional states locally. Return to your own threads to exit. The demo leaves the plugin and your real threads unchanged.

White means working, yellow means a question or permission request, red means failure and green means an unread result. The number is a position in the current list and may change when membership changes. Presenting hides all threads. Only the native Live Activity can use the system Dynamic Island.

## Run the companion service

Use the existing service URL if one is already running. A new service needs Node.js 22.15+, the `bb` CLI and a running Domovoy on the Mac. From the repository root, start it with the following command.

```sh
node mobile/server.mjs
```

To make the service available to your BB Connect session, run `bb connect expose PORT` with the port printed by the server. To keep the port stable across restarts, set `PORT` when launching the service. Close the share with `bb connect unexpose PORT` when finished. Regenerate the Xcode project if the URL changes.

The service listens on loopback. A visible page polls every eight seconds. The Mac runs `bb domovoy snapshot --json` locally. Only state and quiet or privacy flags travel to the phone. The service offers no thread actions. If BB disconnects, the page hides the data. Keep the Mac, service and BB Connect reachable.

## Build the native app

Open `Domovoy.xcodeproj` from a generated archive in full Xcode. From a source checkout, first run `node mobile/project.mjs https://YOUR-BB-CONNECT-HOST` with the actual URL of your dedicated page. This stores the address in the local project. To rebuild the pixel resources, use `node mobile/art.mjs`.

1. Add your Apple Account to Xcode. In Signing & Capabilities choose the same team for Domovoy and Island. Keep automatic signing enabled.
2. Pair an unlocked iPhone with the Mac. Enable Developer Mode if prompted. Select the Domovoy scheme and device, then click Run.
3. Open the app and sign in to your BB session if needed. After the data loads, start the Live Activity. Long-press the island for a summary and use the stop control to end it.

The widget receives neither session credentials nor thread text. The open app supplies updates. After one minute without updates it falls back to a clock. Background delivery through Apple Push Notification service is outside this prototype. Verify signing, WebKit login, widget layout and sensor clearance on your device. Safari and WKWebView can have separate login sessions.

## Check the implementation

```sh
node --test mobile/test/phone.test.mjs
swiftc mobile/ios/Shared/Signal.swift mobile/test/main.swift -o /tmp/domovoy-phone-test
/tmp/domovoy-phone-test
python3 mobile/test/project.py
```

The tests cover HTTP, the summary, widget payload limits and the two generated targets. Run the final command after generating the project. A real iOS build is a separate check.
