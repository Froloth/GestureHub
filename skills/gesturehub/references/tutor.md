# Guide the person on the Mac: tutor

Use `tutor` when the person does the step: they want to learn it, or it is theirs (System Settings, privacy, passwords, a final
confirmation). It shows a pane with steps and a highlight on the control. It never clicks or types, and it asks for no approval,
because it only reads and points. It works on System Settings and other protected apps, which `get_app_state` and `act` refuse.

Do not do the step with `act` after you guided the person to it. Parameters: `help {"tool":"tutor","action":"start"}`.

## Flow

1. **Find the controls.** For a normal app read it with `get_app_state` and note titles and identifiers. Protected apps cannot
   be read: use the title that the person sees.
2. **Start** with few, small steps:

```json
tutor {"action":"start","app":"System Settings","title":"Turn off Bluetooth",
 "steps":[{"title":"Open Bluetooth in the sidebar","target":{"title":"Bluetooth"},
           "expect":{"kind":"window_title_contains","value":"Bluetooth"},"auto_advance":true},
          {"title":"Turn off the switch","target":{"title":"Bluetooth"},"action_hint":"toggle",
           "expect":{"kind":"checked","value":false},"auto_advance":true}]}
```

3. **Look at `resolution`** in the answer. `focused` is good. With `target_not_found` or `window_hidden` the person sees no
   highlight: correct the step with `update`, or ask what is on the screen. Do not guess a place.
4. **Wait:** `tutor {"action":"wait","seconds":60,"since_revision":4}` with the `revision` of the last answer, so that you miss
   nothing. `timedOut` only says that nothing changed: wait again, or ask the person.
5. **React** to `lastEvent` and the state of the step, then wait again. End with `tutor stop`.

## Choose target and check

- `title` or `identifier` is enough in most cases. Leave `role` out unless two controls have the same title: a switch has the role
  of a checkbox, and a wrong role is an error.
- To show the whole window, leave `target` out or set `window_only`. An empty target is an error.
- Give each step a check in `expect` when the result can be seen, and `auto_advance` when the person needs no time to read.
  Without a check only the person or `next` goes on. The check is looked at every 0.35 s; the next step comes 0.9 s after the
  look that finds it met, not after the click. On the last step this completes the walkthrough.
- A check of a control needs a target that names the control, in the step or in `expect`. A place (`rect`) is no control.

## What the answers mean

- `verified` on a step: the check was met. `completed` after `next`: only that someone went on. Ask, or look for the result.
- `expect_refused`: the field is a password or a sign-in, so nothing is compared. `expectRefusal` says why. Ask the person, then use
  `next`.
- `replaced`: another walkthrough took the place of yours. There is one at a time on the Mac.
- `appFrontmost` false: the person is in another app. `tutor focus` brings the window back; use it only when they lost it.
- `ownedBySession` false: the walkthrough is of another session. You can read it, but not move it while that session is there.
  After its connection ended, any session can go on with it, also with `update`, if it was started with `persist`. While another
  session owns it, a `wait` with `since_revision` returns at once; to really wait, leave it out.
- The person closes the pane: the status is `cancelled`. Accept it, and ask how to go on.
