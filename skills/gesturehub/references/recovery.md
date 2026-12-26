# After a refusal, an error or a sign-in on the Mac

Read `effect` and `recovery` in the answer first; `help {"tool":"mac_result"}` explains every word. A failed second try does not
prove that the first one failed.

| `recovery.action` | What to do |
| --- | --- |
| `inspect` | Read again, then go on with the new numbers. With the reason `resource_busy`, another session works there: let it finish first |
| `inspect`, reason `foreground_readback_required` | A command is off behind another app and the answer has a `receipt`, or a call with `foreground` came without a read before it. Read the same window without `query`, then send the same action with `foreground`, the `receipt`, `expected` and `observed`, as [mac-apps](mac-apps.md) says |
| `correct_request`, reason `invalid_call` | Nothing was done. Correct the call as the error says, and send it. A `receipt` is needed only when the answer gave one |
| `correct_request`, reason `foreground_explanation_required` | The evidence for the foreground is missing. Give `expected` and `observed` that differ, only when a read showed that the harmless action did nothing |
| `reconcile` | Something was done, or the target is another one now. Find out what was done, and do only the rest. Never send the batch again, and never repeat an input to get a `receipt` |
| `ask_user` | A person must do this step. See below |
| `stop` | Tell the person what is not finished. No retry, no second question, no other way |

With `partial`, `completed` and `failedStep` tell where it ended. The failed action itself may have done something.

## Give a step to the person

Passwords, codes, sign-in sheets, security settings and payments are steps of the person, also when no tool refused. Do not test
a password field, and do not open saved passwords.

1. End your chain, so that the person has the keyboard.
2. Say where the step is, what you will do after it, and how to answer. Keep secrets out of the chat.
3. Offer the choice: do it now, be guided on the screen with [tutor](tutor.md), or later. Offer the guide only when the person can
   see that Mac.

For example: "Chrome에서 직접 로그인해 주세요. 비밀번호나 인증 코드는 채팅에 보내지 마세요. 화면 안내가 필요하면 '안내', 로그인하셨으면 '완료'라고
알려 주세요. 지금 어렵다면 나중에 이어서 하겠습니다."

After the answer, check a harmless sign of success, such as the name of the account in the window. A skipped step, the end of a
wait and a closed guide prove nothing. Then go on with the rest, with new numbers and a new picture.
