# scenario_file

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## scenario_file (document): Steps for app scenario and gesturectl run. Every key is needed, also in a gesture. gesturectl example <file> writes a complete one
Rule: every id is a UUID, and a step with its pause takes at most 86100 seconds
  name: text; required
  steps: list of object; required
    id: text; A different UUID for each step; required
    action: object; required
      gesture: object; A gesture. pinchRotate pinches and turns in one movement
        _0: object; required
          kind: one of tap, longPress, drag, swipe, pinch, rotate, pinchRotate, edgeSwipe, dragAndDrop; A key that this kind does not use has no effect; required
          center: object; required
            x: number; Fraction 0-1 of the portrait screen, also after a rotation; required
            y: number; required
          end: object; required
            x: number; Fraction 0-1 of the portrait screen, also after a rotation; required
            y: number; required
          fingers: whole number 1 to 10; required
          spacing: number at least 0; required
          taps: whole number 1 to 20; required
          tapInterval: number 0 to 3600; required
          pressDuration: number 0 to 3600; required
          holdBefore: number 0 to 3600; required
          duration: number 0 to 3600; required
          holdAfter: number 0 to 3600; required
          direction: one of up, down, left, right; required
          distance: number at least 0; required
          startRadius: number at least 0; required
          endRadius: number at least 0; required
          rotation: number; Degrees, positive is clockwise; required
          edge: one of top, bottom, left, right; required
          easing: one of linear, easeIn, easeOut, easeInOut; required
      touches: object; Recorded fingers
        _0: object; required
          samples: list of object; required
            t: number 0 to 3600; Seconds from the start; required
            phase: one of began, moved, ended; required
            points: list of object, 1 to 10 items; required
              x: number; Fraction 0-1 of the portrait screen, also after a rotation; required
              y: number; required
            edge: one of top, bottom, left, right, or null
      wait: object; Seconds
        _0: number 0 to 86100; required
      button: object; A hardware button
        _0: one of home, lock, side, siri, volumeUp, volumeDown, applePay; required
        hold: number 0 to 3600; required
      text: object; Type text
        _0: text, may be empty; required
      orientation: object; Rotate the device
        _0: one of portrait, landscapeLeft, landscapeRight, portraitUpsideDown; required
      shake: object; Shake the device
      appearance: object; Dark or light mode
        dark: true or false; required
      openURL: object; Open an address
        _0: text; required
      launchApp: object; Start an app by its bundle identifier
        _0: text; required
      expectScreen: object; Compare the screen with the picture <name>.png in the folder <file without .json>.baselines. Without that picture it is saved, and the step is recorded, not passed
        name: text; Every sign but letters, digits, - and _ becomes - in the file name; required
        tolerance: number 0 to 1; Part of the pixels that may differ; required
        region: object, or null; Fractions 0-1 of the portrait screen. Without it the top 6 % are not compared; with it the whole region is
          x: number; required
          y: number; required
          width: number; required
          height: number; required
      captureScreenshot: object; Keep a picture as <name>.png in <file without .json>.results, or in the folder of gesturectl run --artifacts; the name changes as for expectScreen
        name: text; required
      terminateApp: object; Stop an app by its bundle identifier
        _0: text; required
      location: object; Set the place
        latitude: number -90 to 90; required
        longitude: number -180 to 180; required
      push: object; Send a notification; payload is JSON text
        bundleID: text; required
        payload: text; required
      privacy: object; Give or take a permission
        grant: true or false; required
        service: text; required
        bundleID: text; required
      statusBarOverride: object; Fix the status bar at 9:41
        _0: true or false; required
      contentSize: object; Text size
        _0: one of extra-small, small, medium, large, extra-large, extra-extra-large, extra-extra-extra-large, accessibility-medium, accessibility-large, accessibility-extra-large, accessibility-extra-extra-large, accessibility-extra-extra-extra-large; required
      increaseContrast: object; Increase Contrast
        _0: true or false; required
      control: object; Hinge, crown, side buttons, TV remote, Watch gestures
        _0: object; required
          hinge: object; 0 is closed, 1 is open
            position: number 0 to 1; required
            duration: number 0 to 3600; required
          crown: object; Negative turns down
            steps: whole number -120000 to 120000, not 0; required
          crownPress: object
            hold: number 0 to 3600; required
          sideButton: object
            hold: number 0 to 3600; required
          actionButton: object
            hold: number 0 to 3600; required
          cameraControl: object
          watchGesture: object
            _0: one of doubletap, wristflick; required
          remote: object
            _0: one of up, down, left, right, select, back, playPause, home; required
          Exactly one of: hinge, or crown, or crownPress, or sideButton, or actionButton, or cameraControl, or watchGesture, or remote
      vision: object; Eyes, hands and head on Apple Vision Pro
        _0: object; required
          tap: object
            at: object; required
              x: number; fraction 0-1 of the view, from the top left, not pixels; required
              y: number; fraction 0-1 of the view, from the top left, not pixels; required
            hold: number 0 to 3600; required
          drag: object
            from: object; required
              x: number; fraction 0-1 of the view, from the top left, not pixels; required
              y: number; fraction 0-1 of the view, from the top left, not pixels; required
            to: object; required
              x: number; fraction 0-1 of the view, from the top left, not pixels; required
              y: number; fraction 0-1 of the view, from the top left, not pixels; required
            duration: number 0 to 3600; required
            style: one of follow, scroll; required
          zoom: object
            at: object; required
              x: number; fraction 0-1 of the view, from the top left, not pixels; required
              y: number; fraction 0-1 of the view, from the top left, not pixels; required
            scale: number; required
            rotation: number; degrees; Positive is clockwise; required
            duration: number 0 to 3600; required
          camera: object; A pose, from the starting place
            _0: object; required
              x: number; meters; Negative is left; required
              y: number; meters; Negative is down; required
              z: number; meters; Negative is ahead of the starting place; required
              yaw: number; degrees; Positive looks to the left; required
              pitch: number; degrees; Positive looks up; required
          cameraMove: object; A step, seen from the head
            right: number; meters; Negative is left; required
            up: number; meters; Negative is down; required
            forward: number; meters; Negative is back; required
          cameraRotate: object; Turn the head in place
            yaw: number; degrees; Positive looks to the left; required
            pitch: number; degrees; Positive looks up; required
          cameraOrbit: object; Go around the point ahead
            yaw: number; degrees; Positive goes to the right; required
            pitch: number; degrees; Positive goes up and looks down; required
            distance: number at least 0; meters; To the point ahead; required
          cameraReset: object; Back to the starting pose
          Exactly one of: tap, or drag, or zoom, or camera, or cameraMove, or cameraRotate, or cameraOrbit, or cameraReset
      Exactly one of: gesture, or touches, or wait, or button, or text, or orientation, or shake, or appearance, or openURL, or launchApp, or expectScreen, or captureScreenshot, or terminateApp, or location, or push, or privacy, or statusBarOverride, or contentSize, or increaseContrast, or control, or vision
    enabled: true or false; false skips the step; required
    pauseAfter: number 0 to 86100; seconds; Rest after the step; required
Example: {"name":"Demo","steps":[{"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","enabled":true,"pauseAfter":0.6,"action":{"launchApp":{"_0":"com.example.app"}}},{"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FE","enabled":true,"pauseAfter":0,"action":{"expectScreen":{"name":"home","tolerance":0.01}}}]}
