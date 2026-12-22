# ShipFlow for Claude Code

Lets Claude find slow code, memory leaks and security problems in a Flutter app,
fix them, and measure whether the fix worked.

## Install

Needs Flutter. First the command itself, then the plugin:

```sh
dart pub global activate --source git https://github.com/shivdvaioo/shipflow --git-path packages/shipflow_cli
claude plugin marketplace add shivdvaioo/shipflow
claude plugin install shipflow@shipflow
```

Then open your app in Claude Code and ask "why is my app slow?" or run
`/shipflow:flutter-health`.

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
