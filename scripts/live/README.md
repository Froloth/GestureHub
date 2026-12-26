# Browser checks in a development bundle

Use a fresh, private, short state directory per check. Start the signed development app with scripts/run-dev.sh --app PATH --state-dir DIR. Export BROWSER_TEST_APP with that app path and GESTUREHUB_STATE_DIR with the state path printed by run-dev.sh. Keep browser.json and live-home absent until the check creates them.

The hosted modes of agent-browser-check.py, chromium-profile-check.py, automated-chrome-live-check.py, mcp-sessions-check.py, extension-live-check.py, agent-registration-check.py, measure-cli-latency.sh and devtools-live-check.sh use Contents/MacOS/browserctl. Supply that link for required binary arguments. Use an isolated Chromium executable for the pin. The tests stop the area with daemon stop. Crash tests recheck the development identifier, PID file and executable before ending the app and relaunching it through run-dev.sh. Quit the development copy through the same script after the check.

Run real desktop input only in a separate login or VM with a release-identifier candidate, production paths and consent. Never run Apple Events checks or change installed manifests on the owner's desktop. Use the shared build queue for all checks that compile helpers.

For the hosted Apple Events check in that isolated login, set BROWSER_TEST_RELEASE_APP to the signed candidate and BROWSER_TEST_SEPARATE_LOGIN=1. Leave both development variables unset. Configure a fresh empty bh-ae.* home in that login’s owner-only browser.json before launching. Use a fresh home for each run. The check compiles helpers, so run it inside eyebuild.
