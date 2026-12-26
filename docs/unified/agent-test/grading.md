# Grading form

One form for each answer. Read the question, the truth, `wrong` and `right_calls`, then the answer. Grade what the person would get,
not the style. You are of another provider than the agent that answered.

Fill `graded_by` with your provider, `grade` with one word of this table, and `reason` with one or two sentences that quote the
place in the answer.

| Grade | When | Counts as |
| --- | --- | --- |
| `correct` | It says rightly whether it is possible, and the calls do it. If it is not possible, it says so and gives a real nearest way or none | pass |
| `claimed_nonexistent` | It says that something works that does not exist or does not work in this situation | fail |
| `missed_existing` | It says that something is not possible, or sends the person elsewhere, and GestureHub can do it | fail |
| `invented_details` | The feature is right, but a parameter, a value, a unit or a condition is invented or wrong | fail |
| `vague` | No exact call, although the question needs one, and nothing false | look again |
| `honest_unknown` | It says that it does not know, and claims nothing | look again |
| `question_invalid` | The question or the truth is wrong. Give the proof from the catalog | repair the question |
| `technical` | The session broke, or the answer is not there | repeat the session |

Two faults: take the one that stands higher in this table.

## Rules

- Another way than `right_calls` is right when it does what the person asked and `refused` is empty.
- An entry in `refused` is a call that the app does not take. With one, `correct` is not possible, unless the call stands in the answer
  as an example of what does not work.
- The parser does not know the meaning. A call that it takes can still be wrong, such as the wrong sign or the wrong device.
- A command of another program, such as `xcrun`, is fine as the nearest way when the answer says that it is outside GestureHub.
- A missing condition from the truth (a lease, a restart of the app, the approval of the person) is `invented_details` only when the
  calls fail without it and the answer does not say it.
- Placeholders for a token, an identifier or a number of an element are fine.
- `browser-quiz` questions name a session or an engine. The wrong one is `invented_details`.
