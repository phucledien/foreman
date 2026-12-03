---
name: negctl-mutation-must-take-effect
description: A negative control whose mutation changes the file but not the behavior stays green; check the computed result of the break before blaming the test.
---

`scripts/negctl.sh` only checks that the mutation changed a tracked file. A CSS edit can change the file and nothing on screen: a declaration repeated later in the same rule wins (`display:none` then `display:block`), and `visibility:hidden` keeps an element in the flow, so nothing moves.

Why: a layout-shift test for a page section stayed green under two such mutations. A third that really took the step text out of the flow turned it red.

How to apply: when a control stays green, first load the page with the mutation in place and read the computed style or the positions the break should change. If they did not change, fix the mutation, not the test. Only a break you have seen take effect proves that a green test covers it.
