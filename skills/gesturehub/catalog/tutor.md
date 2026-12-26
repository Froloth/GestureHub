# tutor

Shows a person step by step what to do in a Mac app, and sees when a step is done.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## tutor start: Show a person how to do something on this Mac: a pane with steps and a highlight on the control. The person does each step; tutor never clicks or types
Not to be confused with act, which operates the app itself
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; state: no walkthrough of another session is active: there is one at a time on the Mac
Changes: starts the app, brings it and its window to the front, and shows a pane and a highlight. A walkthrough of your own session is replaced
The result proves: the answer has status (active, completed or cancelled), currentStep, steps with the status of each one (pending, active, verified, completed or skipped), revision, lastEvent (such as user_next, verified, auto_next, target_lost, expect_lost or expect_refused) and resolution (focused, window_only, offscreen, window_hidden or target_not_found). On the new list searchLimitReached true beside target_not_found says that only the first 2500 elements of the window were looked at, and there are more. appFrontmost says whether the app is in front, ownedBySession whether the walkthrough is of your session. targetFrame is the place of the highlight in points from the top left of the main display. expectRefusal says why expect is not compared, in a password field or a sign-in sheet
Not checked: whether the person sees it. No approval of the app is asked, and nothing is operated
Limits: elements that are searched for a target: 2500; time between two looks at expect: 0.35 s, and about 1 s while its target is not found; time from the look that finds expect met to the next step with auto_advance: 0.9 s
Rule: the id of each step is different, also from the step-1, step-2 and so on of the steps without one, and each target names something
  app: text; Name or bundle identifier. It is started when it is not running. System Settings and other protected apps work too; required
  steps: list of object, 1 to 20 items; required
    id: text; Without it step-1, step-2 and so on
    title: text, at most 240 characters; One line that says what the person does; required
    detail: text, may be empty, at most 2000 characters; More text under it
    target_label: text, may be empty, at most 80 characters; Name of the control in the pane. Without it the title or the identifier of the target; old spelling targetLabel
    target: object; What to highlight. Without it the whole window
      element: whole number at least 0; Its number in the latest get_app_state of your session. Protected apps cannot be read, so use title there. For a number that is not there identifier, title or rect are used; without one of them it is an error, also with role. While a window without it is in front, resolution is target_not_found
      identifier: text, may be empty; Its accessibility identifier, the id in the tree
      title: text, may be empty; Its title, description or help text. The whole text wins over a part, in any case
      role: text, may be empty; Only elements with this accessibility role, with or without AX, in any case. The role, not the subrole: a switch is AXCheckBox, and AXSwitch is an error that says so
      rect: object; A place in the window, used when nothing else is found. It is highlighted, and it is no control for expect
        x: number; points from the top left of the window; required
        y: number; points from the top left of the window; required
        width: number 0 to 20000, not 0, not 20000; points; required
        height: number 0 to 20000, not 0, not 20000; points; required
      window_only: true or false; true highlights the whole window; default false; old spelling windowOnly
      At least one of: element, identifier, title, role, rect, window_only
    action_hint: one of click, toggle, type, select, menu, review; The verb in the pane; default click; old spelling actionHint
    expect: object, or null; How tutor sees that the step is done. Without it only the person or next goes on
      kind: one of checked, value_equals, element_appears, element_disappears, window_title_contains, any_change; required; old spelling valueEquals for value_equals, elementAppears for element_appears, elementDisappears for element_disappears, windowTitleContains for window_title_contains, anyChange for any_change
      target: object; Where to look. Without it the target of the step
        element: whole number at least 0; Its number in the latest get_app_state of your session. Protected apps cannot be read, so use title there. For a number that is not there identifier, title or rect are used; without one of them it is an error, also with role. While a window without it is in front, resolution is target_not_found
        identifier: text, may be empty; Its accessibility identifier, the id in the tree
        title: text, may be empty; Its title, description or help text. The whole text wins over a part, in any case
        role: text, may be empty; Only elements with this accessibility role, with or without AX, in any case. The role, not the subrole: a switch is AXCheckBox, and AXSwitch is an error that says so
        rect: object; A place in the window, used when nothing else is found. It is highlighted, and it is no control for expect
          x: number; points from the top left of the window; required
          y: number; points from the top left of the window; required
          width: number 0 to 20000, not 0, not 20000; points; required
          height: number 0 to 20000, not 0, not 20000; points; required
        window_only: true or false; true highlights the whole window; default false; old spelling windowOnly
        At least one of: element, identifier, title, role, rect, window_only
      With kind checked: A checkbox, radio button or switch is on, or with value false off. The target of expect, or without it that of the step, must name a control with element, identifier, title or role. In a password field or a sign-in sheet nothing is compared: expectRefusal in the answer says so, and tutor wait returns once for it, with lastEvent expect_refused. Then ask the person, and use tutor next
        value: true or false; default true
      With kind value_equals: The control has exactly this value. Spaces at both ends do not count. The target of expect, or without it that of the step, must name a control with element, identifier, title or role. In a password field or a sign-in sheet nothing is compared: expectRefusal in the answer says so, and tutor wait returns once for it, with lastEvent expect_refused. Then ask the person, and use tutor next
        value: text, may be empty, or number; required
      With kind element_appears: The target is there. The target of expect, or without it that of the step, must name a control with element, identifier, title or role. With window_only true in the target of expect itself, the window is what counts
      With kind element_disappears: The target is gone. It must have been there when the step began, and another window in front does not make it gone. The target of expect, or without it that of the step, must name a control with element, identifier, title or role. With window_only true in the target of expect itself, the window is what counts
      With kind window_title_contains: The title of the window has this text, in any case
        value: text; required
      With kind any_change: Value, title, state or place of the control, or the title of the window, is different from the start of the step. Without a control only the title of the window and the number of its direct parts count
    auto_advance: true or false; true goes on by itself 0.9 s after a look has found expect met; the last step then completes the walkthrough. Otherwise the step waits for the person or for next; default false; old spelling autoAdvance
  title: text, may be empty; Name of the walkthrough. Without it the name of the app
  window: text, may be empty; Part of the title of the window to work in, in any case. Without it the focused, else the main, else the first window. When no title has it, nothing is highlighted and resolution is window_hidden
  queue_seconds: number 0 to 120; seconds; How long to wait when another session shows a walkthrough. There is one at a time on the Mac. While a call of another session runs in the same place, the call can wait up to 120 s more; that time is fixed; default 0; old spelling wait
  persist: true or false; true keeps it open after your connection ends. Then any session may go on with it; default false
Error accessibility_required: the permission Accessibility is missing. Ask the user to enable GestureHub in System Settings > Privacy & Security > Accessibility or pause. Check permission before resuming.
Error resource_busy: another session shows a walkthrough, and the wait in the queue is over. Wait for the current owner to finish. Check the target again before continuing.
Example: tutor {"action":"start","app":"System Settings","title":"Turn off Bluetooth","steps":[{"title":"Open Bluetooth in the sidebar","target":{"title":"Bluetooth"},"expect":{"kind":"window_title_contains","value":"Bluetooth"},"auto_advance":true},{"title":"Turn off the switch","target":{"title":"Bluetooth","role":"AXCheckBox"},"action_hint":"toggle","expect":{"kind":"checked","value":false},"auto_advance":true}]}
Command: none, MCP only

## tutor update: Change a step or the name of the walkthrough while it runs
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; state: a walkthrough that tutor start began in your session. That of another session is refused while its connection is there; after that any session may use it, if it was started with persist true
Changes: the pane. When target or expect of the current step changes, or its element now is another control, a step that was verified is open again. Other fields leave the automatic next step alone. auto_advance true on a step that is verified already goes on after 0.9 s, or opens the step again when the thing was undone
The result proves: the answer has status (active, completed or cancelled), currentStep, steps with the status of each one (pending, active, verified, completed or skipped), revision, lastEvent (such as user_next, verified, auto_next, target_lost, expect_lost or expect_refused) and resolution (focused, window_only, offscreen, window_hidden or target_not_found). On the new list searchLimitReached true beside target_not_found says that only the first 2500 elements of the window were looked at, and there are more. appFrontmost says whether the app is in front, ownedBySession whether the walkthrough is of your session. targetFrame is the place of the highlight in points from the top left of the main display. expectRefusal says why expect is not compared, in a password field or a sign-in sheet
Rule: each target names something
  step: whole number 1 to 20; The first step is 1; a number above totalSteps is an error. Without it the current step
  step_patch: object; Only the fields to change; the others stay. A field is replaced as a whole
    title: text, at most 240 characters; One line that says what the person does
    detail: text, may be empty, at most 2000 characters; More text under it. An empty text removes it
    target_label: text, may be empty, at most 80 characters; Name of the control in the pane. Without it the title or the identifier of the target. An empty text removes it; old spelling targetLabel
    target: object; What to highlight. Without it the whole window
      element: whole number at least 0; Its number in the latest get_app_state of your session. Protected apps cannot be read, so use title there. For a number that is not there identifier, title or rect are used; without one of them it is an error, also with role. While a window without it is in front, resolution is target_not_found
      identifier: text, may be empty; Its accessibility identifier, the id in the tree
      title: text, may be empty; Its title, description or help text. The whole text wins over a part, in any case
      role: text, may be empty; Only elements with this accessibility role, with or without AX, in any case. The role, not the subrole: a switch is AXCheckBox, and AXSwitch is an error that says so
      rect: object; A place in the window, used when nothing else is found. It is highlighted, and it is no control for expect
        x: number; points from the top left of the window; required
        y: number; points from the top left of the window; required
        width: number 0 to 20000, not 0, not 20000; points; required
        height: number 0 to 20000, not 0, not 20000; points; required
      window_only: true or false; true highlights the whole window; default false; old spelling windowOnly
      At least one of: element, identifier, title, role, rect, window_only
    action_hint: one of click, toggle, type, select, menu, review; The verb in the pane; old spelling actionHint
    expect: object, or null; How tutor sees that the step is done. Without it only the person or next goes on. null removes the check
      kind: one of checked, value_equals, element_appears, element_disappears, window_title_contains, any_change; required; old spelling valueEquals for value_equals, elementAppears for element_appears, elementDisappears for element_disappears, windowTitleContains for window_title_contains, anyChange for any_change
      target: object; Where to look. Without it the target of the step
        element: whole number at least 0; Its number in the latest get_app_state of your session. Protected apps cannot be read, so use title there. For a number that is not there identifier, title or rect are used; without one of them it is an error, also with role. While a window without it is in front, resolution is target_not_found
        identifier: text, may be empty; Its accessibility identifier, the id in the tree
        title: text, may be empty; Its title, description or help text. The whole text wins over a part, in any case
        role: text, may be empty; Only elements with this accessibility role, with or without AX, in any case. The role, not the subrole: a switch is AXCheckBox, and AXSwitch is an error that says so
        rect: object; A place in the window, used when nothing else is found. It is highlighted, and it is no control for expect
          x: number; points from the top left of the window; required
          y: number; points from the top left of the window; required
          width: number 0 to 20000, not 0, not 20000; points; required
          height: number 0 to 20000, not 0, not 20000; points; required
        window_only: true or false; true highlights the whole window; default false; old spelling windowOnly
        At least one of: element, identifier, title, role, rect, window_only
      With kind checked: A checkbox, radio button or switch is on, or with value false off. The target of expect, or without it that of the step, must name a control with element, identifier, title or role. In a password field or a sign-in sheet nothing is compared: expectRefusal in the answer says so, and tutor wait returns once for it, with lastEvent expect_refused. Then ask the person, and use tutor next
        value: true or false; default true
      With kind value_equals: The control has exactly this value. Spaces at both ends do not count. The target of expect, or without it that of the step, must name a control with element, identifier, title or role. In a password field or a sign-in sheet nothing is compared: expectRefusal in the answer says so, and tutor wait returns once for it, with lastEvent expect_refused. Then ask the person, and use tutor next
        value: text, may be empty, or number; required
      With kind element_appears: The target is there. The target of expect, or without it that of the step, must name a control with element, identifier, title or role. With window_only true in the target of expect itself, the window is what counts
      With kind element_disappears: The target is gone. It must have been there when the step began, and another window in front does not make it gone. The target of expect, or without it that of the step, must name a control with element, identifier, title or role. With window_only true in the target of expect itself, the window is what counts
      With kind window_title_contains: The title of the window has this text, in any case
        value: text; required
      With kind any_change: Value, title, state or place of the control, or the title of the window, is different from the start of the step. Without a control only the title of the window and the number of its direct parts count
    auto_advance: true or false; true goes on by itself 0.9 s after a look has found expect met; the last step then completes the walkthrough. Otherwise the step waits for the person or for next; old spelling autoAdvance
  title: text, may be empty; New name of the walkthrough, not of the step
  At least one of: step_patch, title
Example: tutor {"action":"update","step":2,"step_patch":{"detail":"It is in the first row","expect":null}}
Example: tutor {"action":"update","title":"Turn off Bluetooth and Wi-Fi"}
Command: none, MCP only

## tutor status: Read where the walkthrough is, without a change
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; state: a walkthrough that tutor start began, of any session
The result proves: the answer has status (active, completed or cancelled), currentStep, steps with the status of each one (pending, active, verified, completed or skipped), revision, lastEvent (such as user_next, verified, auto_next, target_lost, expect_lost or expect_refused) and resolution (focused, window_only, offscreen, window_hidden or target_not_found). On the new list searchLimitReached true beside target_not_found says that only the first 2500 elements of the window were looked at, and there are more. appFrontmost says whether the app is in front, ownedBySession whether the walkthrough is of your session. targetFrame is the place of the highlight in points from the top left of the main display. expectRefusal says why expect is not compared, in a password field or a sign-in sheet
Example: tutor {"action":"status"}
Command: none, MCP only

## tutor wait: Wait for the next event: the person goes on, back or skips, a step is seen as done, the control is lost or found again, expect cannot be compared, or the walkthrough ends. Read lastEvent, and wait again while status is active
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; state: a walkthrough that tutor start began, of any session
The result proves: the answer has status (active, completed or cancelled), currentStep, steps with the status of each one (pending, active, verified, completed or skipped), revision, lastEvent (such as user_next, verified, auto_next, target_lost, expect_lost or expect_refused) and resolution (focused, window_only, offscreen, window_hidden or target_not_found). On the new list searchLimitReached true beside target_not_found says that only the first 2500 elements of the window were looked at, and there are more. appFrontmost says whether the app is in front, ownedBySession whether the walkthrough is of your session. targetFrame is the place of the highlight in points from the top left of the main display. expectRefusal says why expect is not compared, in a password field or a sign-in sheet. timedOut true says that revision did not go above since_revision in that time, or without since_revision that it did not change; call it again. When another walkthrough took the place of the one that you wait for, the answer is the last state of yours, with status cancelled and lastEvent replaced
  seconds: number 1 to 120; seconds; Longest wait; default 30; old spelling timeout
  since_revision: whole number; Returns at once when revision is already higher. Give the one from the last answer, so that you miss nothing between two calls. Without it only what happens from now on counts. With it nothing waits while the walkthrough is of another session that is still connected: the answer comes at once, with ownedBySession false and timedOut false. To wait there, leave it out
Example: tutor {"action":"wait","seconds":60,"since_revision":4}
Command: none, MCP only

## tutor next: Mark the step as done and go to the next one; after the last step the walkthrough is completed
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; state: a walkthrough that tutor start began in your session. That of another session is refused while its connection is there; after that any session may use it, if it was started with persist true
Changes: the pane on the screen
The result proves: the answer has status (active, completed or cancelled), currentStep, steps with the status of each one (pending, active, verified, completed or skipped), revision, lastEvent (such as user_next, verified, auto_next, target_lost, expect_lost or expect_refused) and resolution (focused, window_only, offscreen, window_hidden or target_not_found). On the new list searchLimitReached true beside target_not_found says that only the first 2500 elements of the window were looked at, and there are more. appFrontmost says whether the app is in front, ownedBySession whether the walkthrough is of your session. targetFrame is the place of the highlight in points from the top left of the main display. expectRefusal says why expect is not compared, in a password field or a sign-in sheet
Not checked: whether the person did the step
Example: tutor {"action":"next"}
Command: none, MCP only

## tutor prev: Go back one step
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; state: a walkthrough that tutor start began in your session. That of another session is refused while its connection is there; after that any session may use it, if it was started with persist true
The result proves: the answer has status (active, completed or cancelled), currentStep, steps with the status of each one (pending, active, verified, completed or skipped), revision, lastEvent (such as user_next, verified, auto_next, target_lost, expect_lost or expect_refused) and resolution (focused, window_only, offscreen, window_hidden or target_not_found). On the new list searchLimitReached true beside target_not_found says that only the first 2500 elements of the window were looked at, and there are more. appFrontmost says whether the app is in front, ownedBySession whether the walkthrough is of your session. targetFrame is the place of the highlight in points from the top left of the main display. expectRefusal says why expect is not compared, in a password field or a sign-in sheet
Error unknown: it is already the first step. tutor status shows the step
Example: tutor {"action":"prev"}
Command: none, MCP only

## tutor goto: Go to a step and open it. Going forward marks the step that you leave as skipped, also a verified one; those between keep their status
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; state: a walkthrough that tutor start began in your session. That of another session is refused while its connection is there; after that any session may use it, if it was started with persist true
The result proves: the answer has status (active, completed or cancelled), currentStep, steps with the status of each one (pending, active, verified, completed or skipped), revision, lastEvent (such as user_next, verified, auto_next, target_lost, expect_lost or expect_refused) and resolution (focused, window_only, offscreen, window_hidden or target_not_found). On the new list searchLimitReached true beside target_not_found says that only the first 2500 elements of the window were looked at, and there are more. appFrontmost says whether the app is in front, ownedBySession whether the walkthrough is of your session. targetFrame is the place of the highlight in points from the top left of the main display. expectRefusal says why expect is not compared, in a password field or a sign-in sheet
  step: whole number 1 to 20; The first step is 1; a number above totalSteps is an error; required
Example: tutor {"action":"goto","step":3}
Command: none, MCP only

## tutor focus: Bring the app and its window to the front again and flash the highlight
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; state: a walkthrough that tutor start began in your session. That of another session is refused while its connection is there; after that any session may use it, if it was started with persist true
Changes: the front app of the person
The result proves: the answer has status (active, completed or cancelled), currentStep, steps with the status of each one (pending, active, verified, completed or skipped), revision, lastEvent (such as user_next, verified, auto_next, target_lost, expect_lost or expect_refused) and resolution (focused, window_only, offscreen, window_hidden or target_not_found). On the new list searchLimitReached true beside target_not_found says that only the first 2500 elements of the window were looked at, and there are more. appFrontmost says whether the app is in front, ownedBySession whether the walkthrough is of your session. targetFrame is the place of the highlight in points from the top left of the main display. expectRefusal says why expect is not compared, in a password field or a sign-in sheet
Example: tutor {"action":"focus"}
Command: none, MCP only

## tutor stop: End the walkthrough and close its pane and highlight
Needs permission: Accessibility for the app that runs the Mac tools; the person gives it in System Settings, Privacy & Security; state: a walkthrough that tutor start began in your session, also one that is completed or cancelled. An active one of another session is refused while its connection is there
The result proves: the answer has status (active, completed or cancelled), currentStep, steps with the status of each one (pending, active, verified, completed or skipped), revision, lastEvent (such as user_next, verified, auto_next, target_lost, expect_lost or expect_refused) and resolution (focused, window_only, offscreen, window_hidden or target_not_found). On the new list searchLimitReached true beside target_not_found says that only the first 2500 elements of the window were looked at, and there are more. appFrontmost says whether the app is in front, ownedBySession whether the walkthrough is of your session. targetFrame is the place of the highlight in points from the top left of the main display. expectRefusal says why expect is not compared, in a password field or a sign-in sheet
Example: tutor {"action":"stop"}
Command: none, MCP only
