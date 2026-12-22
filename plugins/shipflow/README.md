# ShipFlow for Claude Code

Lets Claude find slow code, memory leaks and security problems in a Flutter app,
fix them, and measure whether the fix worked.

## Why

An AI assistant that only reads your code guesses at what is slow, and cannot
tell whether its change helped. This plugin gives it measurements from your
device: the function, the line and the reason before the fix, and a second run
after it that shows what is gone and what is new.

## Install

Needs Flutter. First the command itself, then the plugin:

```sh
dart pub global activate --source git https://github.com/shivdvaioo/shipflow --git-path packages/shipflow_cli
claude plugin marketplace add shivdvaioo/shipflow
claude plugin install shipflow@shipflow
```

Then open your app in Claude Code and ask "why is my app slow?"

## Skills

Claude picks the right one from your question, or you type its name:

| Skill | What Claude does |
|---|---|
| `/shipflow:flutter-health` | Checks the whole app and says what to fix first |
| `/shipflow:flutter-optimize` | Measures, changes one thing, measures again, and undoes what did not help |
| `/shipflow:flutter-leaks` | Finds leaks, fixes them and proves they are gone |
| `/shipflow:flutter-security` | Follows sign-in, network, links, web views, storage and payments the way an attacker would, then fixes and proves it |
| `/shipflow:flutter-release-check` | Go or no-go for a release, with proof for each check |
| `/shipflow:flutter-setup` | Adds ShipFlow to your app and lists your screens |

They carry rules for working on a real app: one change at a time, no claim
without a measurement, no loosened limits to make a check pass, and no commit or
push unless you ask.

## What it runs

A local server, `shipflow mcp`, that offers five tools:

| Tool | Needs a device | Does |
|---|:-:|---|
| `scan_code` | no | Likely leaks and slow lists |
| `check_security` | no | Review against the OWASP Mobile Top 10 |
| `profile_app` | yes | Speed, rebuilds and leaks of every screen |
| `record_app` | yes | The same while you use the app, without leaks |
| `compare_branches` | yes | Whether a change is faster or slower |

It builds and starts your app on your device and writes reports into the project
folder. It sends nothing to any server.
