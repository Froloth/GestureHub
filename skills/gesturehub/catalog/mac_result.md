# mac_result

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## mac_result (document): What structuredContent says in the answers of get_app_state, act and the browser tool of mac-cu, and in the errors of tutor. The other answers of tutor have the state of the walkthrough, see tutor status
  effect: one of verified, sent, partial, refused, none; verified: each action was read back, or after end of act the app before it is in front again. The old list does not make this difference and says unverifiable. sent, in the old list unverifiable: the actions were taken or their events were sent, but not every action was confirmed. partial: an error after something may have changed, also when only an app was started or a window came to the front, or a refused browser fill moved the focus or the selection of the page; scrolling a page of the browser alone does not count. none: what the call names is not there, so nothing was done; the old list says refused. refused: an error before anything changed. Every error has one of them. An error with sent and the reason partial_execution: a browser did not answer in time, or no read confirmed what was selected, and what was done is not known. An answer without effect does not say what changed: a read has none, and in the old list a good answer to end of act and of the browser has none either; old spelling confirmed for verified, unverifiable for sent
  completed: whole number at least 0; Actions that ended without an error
  failedStep: whole number at least 1; The action that failed; the first is 1
  skipped: whole number at least 0; Actions after it that were not started
  advisoryRisk: list of one of pay, delete, send, credential; A control, menu item or key that you used or tried looks like one that pays, deletes, sends or signs in. Nothing held it back; tell the person. click_at and drag are not looked at
  capture_id: text; Belongs to the picture in this answer. Give it with click_at and drag
  receipt: text; For a second try of this action in the foreground
  chain: text; The ID of your chain
  expiresInSeconds: number at least 0; What is left of the chain
  hint: text; What to do, in one or two sentences
  recovery: object; After an error: why, and what may come next
    reason: one of foreground_readback_required, foreground_explanation_required, receipt_invalid, target_changed, stale_target, authentication_required, protected_surface, accessibility_required, approval_denied, approval_timeout, cancelled, partial_execution, resource_busy, invalid_call, unknown; required
    action: one of ask_user, correct_request, inspect, reconcile, stop; What to do now; required
    resume_when: one of distinct_evidence, fresh_state, none, outcome_verified, permission_verified, resource_available, same_window_observed, user_confirmed_then_verify, valid_call; What must be true before you go on; none means do not go on; required
    guidance: list of one of manual, tutor, defer; What to offer the person: do it alone, with tutor, or later
    With reason foreground_readback_required: Read the same window with get_app_state without query. Check the prior effect before considering a reversible retry.
    With reason foreground_explanation_required: Supply distinct expected and observed results only if the readback shows the action failed. Never invent a difference or repeat an uncertain action.
    With reason receipt_invalid: Check what happened in the intended window. Never repeat input just to obtain a receipt.
    With reason target_changed: Check what happened in the intended window. Never repeat input just to obtain a receipt.
    With reason stale_target: Read the window again with get_app_state and use its current numbers, capture_id and coordinates.
    With reason authentication_required: Ask the user to authenticate directly in the app. Offer Tutor or pause. Never request secrets in chat. After confirmation, check a non-sensitive success signal.
    With reason protected_surface: Ask the user to perform this step directly. Offer Tutor or pause. After confirmation, check the outcome outside the protected surface.
    With reason accessibility_required: Ask the user to enable GestureHub in System Settings > Privacy & Security > Accessibility or pause. Check permission before resuming.
    With reason approval_denied: Tell the user which task stopped. Do not retry, request approval again or use a workaround.
    With reason approval_timeout: Tell the user which task stopped. Do not retry, request approval again or use a workaround.
    With reason cancelled: Tell the user which task stopped. Do not retry, request approval again or use a workaround.
    With reason partial_execution: Check completed and uncertain effects before continuing. Never replay the batch.
    With reason resource_busy: Wait for the current owner to finish. Check the target again before continuing.
    With reason invalid_call: Nothing was done. Correct the call as the error says, then send it again.
    With reason unknown: Explain what remains unfinished and the reported problem. Do not automatically repeat the action.
  next_call: any object, its keys are not checked; A read that you can send as it is
  coordination: object
    waiting: list of object; Other sessions that wait for what you hold. End your chain soon; required
      resource: text; What the other session waits for; required
      resourceLabel: text
      position: whole number; 1 is next
      session: text
      label: text
      agent: text
      project: text, may be empty
      pid: whole number
  gesturehub: any object, its keys are not checked; The app belongs to a simulator or a device; the call was refused
Example: {"effect":"sent","completed":1,"receipt":"R"}
Example: {"effect":"partial","completed":1,"failedStep":2,"skipped":1,"hint":"Check what happened.","recovery":{"reason":"partial_execution","action":"reconcile","resume_when":"outcome_verified"}}
