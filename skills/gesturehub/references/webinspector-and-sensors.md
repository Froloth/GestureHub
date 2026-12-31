# Web views and sensor timelines

## Pages in an app or in Safari on a device

`webinspector` reaches pages of a booted simulator and of a USB device that trusts this Mac. For a browser on the Mac it is
the wrong tool.

1. `webinspector {"action":"list"}` needs no lease. Each page has a `ref`.
2. Get the right to the device:
   - **Simulator:** `device acquire` on this connection. Then leave `token` out, or give it to look only at that simulator.
   - **USB device:** check [`approved`](physical-devices.md#start), then `physical allow` the UUID on this connection, with
     `approved_only:true` when it is approved.
3. Act on one page with its `ref` as `page`:
   `webinspector {"action":"eval","page":"A1/app7/page3","code":"document.title"}`. When a part of a title fits several pages,
   the call fails and does not guess.

The app must be in front with its web view on the screen, else a call can time out.

**An empty list** has several causes: the simulator is off or paused, the device does not trust the Mac, or the app did not set
`isInspectable`. Only the developer can change the last one.

**Console and network** hear only what happens during the call. To see a page load, let the call reload it:
`webinspector {"action":"network","page":"A1/app7/page3","seconds":5,"reload":true}`. A reload loses what was typed.

**After a navigation** the page can still be loading. Check `document.readyState` with `webinspector eval` before you read.

**Secrets.** Known ones are hidden in addresses, headers and bodies, but the answer of `webinspector eval` is not cleaned. Ask
the person before you show cookie values or read the storage of a page.

`webinspector cookies` only reads. Its `name` is any part of the cookie name, ignoring case: `session` also finds a cookie
with the name MySession.

No action changes cookies or takes a picture below the visible part. `help {"tool":"webinspector","action":"full_page"}`
and the action `change_cookies` give the reason and the nearest way.

## Sensor timelines

A timeline gives motion, workout, location, microphone or camera values to an app that contains the package SensorReplay. Without
that package nothing happens, and the answer cannot tell you: it only proves that the file is there. For a place alone,
`app location` works with every app.

1. Write the file. `help {"tool":"sensor_timeline"}` has the format and an example.
2. Simulator: `app {"action":"sensor_replay","token":"T","bundle_id":"com.example.app","timeline":"/tmp/run.json"}`. A real
   device: `physical sensor_replay`.
3. Look in the app whether the values arrived.

On a real device the copies take time. After a timeout the file can still arrive, so do not send it again at once.
