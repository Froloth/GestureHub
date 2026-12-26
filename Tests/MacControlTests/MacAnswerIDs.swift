/// The calls of `4c-old-answers.jsonl`. A call that is lost there, or a new one that nobody wrote here, is an error.
let macAnswerIDs = """
    act chain
    act chain begin
    act chain begin with a receipt
    act chain set_value
    act chain unknown
    act chain wait
    act click button right
    act click button right on an image
    act click checkbox
    act click count
    act click count 3 on an image
    act click element
    act click field
    act click missing element
    act click_at button left
    act click_at button right
    act click_at capture_id
    act click_at count
    act click_at old capture_id
    act click_at outside
    act click_at x,y
    act drag capture_id
    act drag old capture_id
    act drag x,y,to_x,to_y
    act empty texts
    act end
    act end again
    act end of another app
    act error after a wait
    act error after an action
    act foreground
    act goal
    act guides
    act menu
    act menu missing
    act perform
    act perform AX name
    act perform unknown
    act press_key cmd+a
    act press_key function keys
    act press_key key
    act press_key modifier names
    act press_key modifiers
    act press_key named
    act press_key plus
    act press_key text without a key
    act queue wait
    act queue wait 0
    act receipt
    act receipt click
    act receipt same expected and observed
    act receipt without the event tap
    act screenshot
    act scroll
    act scroll left
    act scroll left without an area
    act scroll nothing to scroll
    act scroll right
    act scroll up half a page
    act scroll without an area
    act select_text
    act select_text missing
    act set_value
    act set_value not settable
    act set_value password
    act several actions
    act starts an app
    act starts an app and stops
    act tree delta
    act tree full
    act type_text text
    act wait
    act wait seconds
    act without the chain that is open
    browser apple_events back
    browser apple_events click without an element
    browser apple_events close_tab
    browser apple_events console
    browser apple_events cookies
    browser apple_events fill read
    browser apple_events fill text as a number
    browser apple_events fill without a text
    browser apple_events forward
    browser apple_events js
    browser apple_events key
    browser apple_events navigate
    browser apple_events network
    browser apple_events open
    browser apple_events page
    browser apple_events quit
    browser apple_events reload
    browser apple_events response_body
    browser apple_events screenshot
    browser apple_events select_tab
    browser apple_events tabs
    browser apple_events wait
    browser back
    browser click apple_events
    browser click devtools
    browser click extension
    browser click read apple_events
    browser click read devtools
    browser click read extension
    browser click read tree text_limit
    browser close_tab
    browser close_tab devtools
    browser close_tab extension number
    browser console
    browser console limit
    browser console limit apple_events
    browser cookies
    browser devtools back
    browser devtools click without an element
    browser devtools close_tab
    browser devtools console
    browser devtools cookies
    browser devtools fill read
    browser devtools fill text as a number
    browser devtools fill without a text
    browser devtools forward
    browser devtools js
    browser devtools key
    browser devtools missing tab
    browser devtools navigate
    browser devtools network
    browser devtools open
    browser devtools page
    browser devtools quit
    browser devtools reload
    browser devtools response_body
    browser devtools screenshot
    browser devtools select_tab
    browser devtools tabs
    browser devtools wait
    browser extension back
    browser extension click without an element
    browser extension close_tab
    browser extension console
    browser extension cookies
    browser extension fill read
    browser extension fill text as a number
    browser extension fill without a text
    browser extension forward
    browser extension js
    browser extension key
    browser extension navigate
    browser extension network
    browser extension open
    browser extension page
    browser extension profile
    browser extension quit
    browser extension reload
    browser extension response_body
    browser extension screenshot
    browser extension select_tab
    browser extension tabs
    browser extension wait
    browser extension without the profile
    browser fill apple_events
    browser fill devtools
    browser fill empty apple_events
    browser fill empty devtools
    browser fill empty extension
    browser fill extension
    browser fill read tree text_limit
    browser forward
    browser js apple_events
    browser js devtools
    browser js extension
    browser key
    browser key backspace
    browser key delete
    browser key devtools
    browser key down
    browser key editing command
    browser key end
    browser key esc
    browser key escape
    browser key home
    browser key left
    browser key modifier command
    browser key modifier control
    browser key modifier meta
    browser key modifier option
    browser key modifiers
    browser key pagedown
    browser key pageup
    browser key plus
    browser key plus with a modifier
    browser key read tree text_limit
    browser key return
    browser key right
    browser key space
    browser key tab
    browser key up
    browser key with arrow
    browser navigate
    browser navigate read tree after a page
    browser navigate read tree text_limit
    browser network
    browser network filter
    browser network limit
    browser network limit apple_events
    browser open
    browser page
    browser page again
    browser page browser
    browser page text_limit
    browser page tree delta
    browser page tree full
    browser queue wait
    browser queue wait 0
    browser quit
    browser reload
    browser response_body number
    browser response_body request_id
    browser screenshot
    browser screenshot apple_events
    browser select
    browser select devtools
    browser select extension number
    browser select read tree after a page
    browser select read tree text_limit
    browser select_tab
    browser select_tab devtools
    browser select_tab extension number
    browser select_tab read tree after a page
    browser select_tab read tree text_limit
    browser tabs
    browser wait
    browser wait bad selector
    browser wait selector
    browser wait selector and seconds
    browser wait selector for ten seconds
    get_app_state app
    get_app_state chain
    get_app_state chain unknown
    get_app_state guides
    get_app_state guides screenshot
    get_app_state query
    get_app_state query without a match
    get_app_state queue wait
    get_app_state queue wait 0
    get_app_state queue wait 7
    get_app_state screenshot
    get_app_state starts an app
    get_app_state unknown app
    tutor focus
    tutor focus after another app
    tutor goto beyond the last step
    tutor goto step
    tutor next
    tutor next at the last step
    tutor prev
    tutor queue wait
    tutor start
    tutor start action_hint click
    tutor start action_hint menu
    tutor start action_hint review
    tutor start action_hint select
    tutor start action_hint toggle
    tutor start action_hint type
    tutor start empty texts
    tutor start expect any_change
    tutor start expect checked
    tutor start expect checked false
    tutor start expect element_appears
    tutor start expect element_disappears
    tutor start expect kind in camelCase
    tutor start expect null
    tutor start expect target
    tutor start expect value_equals
    tutor start expect value_equals number
    tutor start expect window_title_contains
    tutor start long texts
    tutor start password
    tutor start persist
    tutor start protected app
    tutor start starts an app
    tutor start step fields
    tutor start step keys in camelCase
    tutor start target element
    tutor start target identifier
    tutor start target rect
    tutor start target role
    tutor start target role alone
    tutor start target role that no app has
    tutor start target window_only
    tutor start title
    tutor start unknown app
    tutor start window
    tutor start window unknown
    tutor status
    tutor status without a walkthrough
    tutor stop
    tutor update empty title
    tutor update expect checked
    tutor update expect window_title_contains
    tutor update keeps the other fields
    tutor update removes expect
    tutor update removes texts
    tutor update step
    tutor update step_patch
    tutor update target
    tutor update target_label,action_hint,expect,auto_advance
    tutor update title
    tutor wait
    tutor wait since_revision
    tutor wait since_revision before a change
    tutor wait timeout
    tutor wait without a walkthrough
    """.split(separator: "\n").map(String.init)
