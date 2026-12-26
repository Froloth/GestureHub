# Test an app on a simulator, and care for the simulators

Parameters and limits: `help {"tool":"app"}`, `help {"tool":"device"}`, `help {"tool":"library"}`.

## Bring a build to the screen

1. `app {"action":"app_cache","token":"T","op":"install","path":"/tmp/Demo.app"}` skips an app whose code is the same. It does
   not compare resources: after a change of only images or texts, use `app install`.
2. `app {"action":"launch","token":"T","bundle_id":"com.example.app","describe":true}` waits for the opening animation.
3. In a shell, `gesturectl app launch com.example.app` finds the newest build in DerivedData and installs it when the app is
   missing.

Installing again replaces the app and keeps its data. No action uninstalls an app, empties its data or passes launch arguments;
`xcrun simctl uninstall` removes the app with its data. `help {"query":"uninstall"}` names the commands of Xcode for that; ask
the person before you delete data.

## Prepare the situation

Set everything before the launch: an app reads language and region when it starts.

- Language, region, appearance in one call: `app env`. `reboot` lets every app see it. Apps do not see its `timezone`: start one app in another time zone with `SIMCTL_CHILD_TZ=Asia/Seoul xcrun simctl launch <udid> <bundle-id>`.
- Dark mode, text size and contrast alone: `app ui_appearance`, `app ui_content_size`, `app ui_contrast`.
- Permissions without a dialog: `app privacy`. To test the dialog itself, leave the permission alone.
- A clean status bar for pictures: `app status_bar`, and off again at the end.
- These settings stay on the device after your lease. Put them back.

`app fidelity` changes the graphics of *all* simulators on this Mac. Do not use it while others work.

## Logs

`inspect logs` hears only what the app writes *during* the call, and the call lasts that long. Therefore:

- For the output of a start: `inspect {"action":"logs","token":"T","bundle_id":"com.example.app","console":true}`. It starts
  the app again and ends it with the call.
- For one action: run `gesturectl logs com.example.app --seconds 20` in the background, act, then read its output.
- Narrow with `filter`: an MCP answer keeps the first lines and leaves out the later ones.

## Network without a proxy

1. Add answers with `mock_add`, for example `app {"action":"net","token":"T","op":"mock_add","url":"/login","status":503}` or
   `"fail":"timeout"`. The first rule that fits wins. Do this first when the app sends requests at its start: the next step
   starts it at once. The rules stay over restarts.
2. `app {"action":"net","token":"T","op":"capture","bundle_id":"com.example.app","enabled":true,"relaunch":true}`. The app must
   start again, so what was not saved is lost.
3. Act, and read with `op` set to `log`.
4. `mock_clear` at the end. It removes the rules, not the log.

It sees HTTP and HTTPS of `URLSession` and `NSURLConnection`. WebSockets, web views, Network.framework, sockets and background
sessions are not seen, and the log has no headers or bodies. For a page in a web view use `webinspector network`.

## Repeatable tests

- A scenario file holds steps and compares pictures. `help {"tool":"scenario_file"}` has the format; `gesturectl example demo.json`
  writes a first one. Run it with `app scenario`, or in CI with `gesturectl run demo.json --junit report.xml`.
- The first run saves the missing baseline pictures and calls those steps *recorded*. That is not a pass. Look at the pictures,
  and run it again.
- `--update-baselines` replaces the truth. Use it only after the person agreed with the new look.
- One picture: `inspect compare`. Prepare the same status bar, language and appearance first.
- `gesturectl export-xctest demo.json` turns the file into XCUITest code. `gesturectl monkey --app com.example.app --seed 42`
  repeats the same random gestures.

## Slow app

`inspect ps` shows which process uses the CPU, `inspect profile` which functions. Act on the app while it samples, otherwise you
measure a resting app. `inspect benchmark` measures GestureHub, not your app.

## Simulators as a shared thing

- Before you start several: `device budget`. A lease on a device that is off can take a place too.
- A protected device refuses `device acquire` at once. For a busy one the call waits, and the budget counts only after that,
  when the device must be started. In a shell `gesturectl lease acquire --udid U` starts it only with `--boot`, and does not
  look at the budget.
- Who uses what: `device sessions` has connections, leases, queues and handoff requests. In a shell `gesturectl sessions` has
  the first three, `gesturectl lease list` the leases, and `gesturectl handoff list` the requests.
- `device notices` has what is pending now. An empty list does not say that nobody answered before.
- `device freeze` stops the CPU use of a device that you keep for later. It stays on, and the next call wakes it. Other
  programs such as simctl can hang on it.
- `device saved` keeps the data of a device under a name, to go back to a clean state. Saving restarts a running device, and is
  refused when the others fill the budget; a device that is off needs no place. All agents share the names: choose one that is
  yours, and never replace or delete one that you did not make.
- `device pool` prepares devices for several agents. `down` ends the whole pool, not one device. To get one, use
  `device acquire`.
- `create` with `device acquire` makes a pool device that stays. For a certain model use `library create_device`; no action
  deletes that one later.
- `device shutdown` ends running apps. Shut down only what you started.
- `library install_runtime` downloads several GB. `library runtimes` lists what is installed, and with `"available":true` the
  downloads of Apple with their size; it changes nothing. Ask the person first.
- A Watch app that needs its iPhone: `library pair`.

## Commands and leases

A command without `--lease` takes a short lease for itself, which can choose another device than the last command did. For
several commands, name the device: `gesturectl tap 0.5 0.9 --udid U`, or give the token of your open MCP connection with
`--lease`. The MCP tools do not take a token of `gesturectl lease acquire`.

## Web hub and other computers

`gesturectl serve start --port 8080` shows the simulators in a browser and serves MCP over HTTP. Without `--lan` only this Mac
reaches it. Share one device for a limited time, in seconds:
`gesturectl serve link --device U --ttl 1800`. Such a link only shows; `--control` also lets the other person touch. With
`--lan` or a hub with a token, give the token to the link command too. Links and tokens are secrets, and `--lan` is not
encrypted: ask the person before you open the hub.
