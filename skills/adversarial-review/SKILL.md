---
name: adversarial-review
description: Review work adversarially, looking for the ways it is wrong.
---

Do _not_ trigger this skill automatically - it should only ever be invoked deliberately by a user.

# Adversarial review

This skill takes a PR as input, in the form of a GitHub url, or the short-form `<owner>/<name>#<number>`.

Spin up sub-agents to review the PR, with focuses on the following areas:
* Maintainability
* Code readability, and consistency with surrounding/existing code conventions
* Security
* Performance
* A sub-agent that is not reviewing, but rather is looking at comments on the PR by review bots

Wait for the sub-agents to complete, then collate their findings to the user.

As a meta-point, you should advise the user on how to update this skill to get better outcomes - for instance, advise on directly specifying prompts for the sub-agents.
