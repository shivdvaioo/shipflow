---
name: flutter-security
description: Review the security of a Flutter app the way a mobile security researcher does, with ShipFlow - who could attack, how data flows through sign-in, network, links, web views, storage and payments - then fix what is confirmed and prove it. Use when the user asks whether a Flutter app is secure, asks about attacks, tokens, encryption, certificate pinning, deep links or OWASP, or wants its security hardened.
---

# Review the security of a Flutter app

A tool finds patterns. The serious holes are in how the parts work together, so
do both: the scan, then follow the data yourself.

## Rules

- Work only on this project's own code. Do not send requests to its servers, try
  accounts, intercept traffic or run attack tools unless the user owns the system
  and asks for exactly that. Prefer a test environment.
- Never print a secret, not even in part. Name the file and the line.
- A finding needs proof: the line, who could attack, what they need, and what they
  get. Without all four it is a question, not a finding.
- Say what you did not check. "Nothing found" is not "secure".

## 1. Scan

Call `check_security`. It groups results by who could attack. Open each line and
sort it: **confirmed**, **not a problem here** (say why), or **needs an answer**
from the user. Offer `shipflow security --online` for known holes in packages. It
sends package names and versions to osv.dev, so ask first.

With a device, call `profile_app` or `record_app` too. They see the real requests
of the running app: `cleartext_request` and `secret_in_request`.

## 2. Follow the data

Read [references/attacks.md](references/attacks.md). Draw up a short list of what
is worth stealing in this app: sessions, money, personal data, content. Then go
through each flow the app has, from where data comes in to where it is used:

1. Sign-in, staying signed in, signing out
2. Requests to servers and certificates
3. Links that open the app, notifications, shared files
4. Web views
5. Storage, logs, screenshots, backups
6. Payments, prices, discounts, roles
7. Cloud rules such as Firebase

Skip flows the app does not have, and say so.

## 3. Rate

| Risk | Meaning |
|---|---|
| High | Can be done from afar or at scale, and gives access to accounts, money or data of others |
| Medium | Needs a condition, such as the same network, a tapped link or a second app |
| Low | Needs the unlocked or rooted phone, or only helps another attack |

Do not raise a risk to sound important. Missing pinning, obfuscation or root
detection alone is never high.

## 4. Fix

Ask which ones to fix. Then one at a time, the highest first:

1. Fix the cause, with the platform's own means. Never invent encryption.
2. Existing users matter: when storage changes, move the old value over and delete
   it. When sign-in changes, nobody should be locked out.
3. Run `dart analyze`. Try the normal case **and** the attack: the bad link, the
   wrong certificate, the other user's id must now fail. Write that as a test, and
   follow the project's own rules about where tests run.
4. Call `check_security` again. The finding must be gone because the code is right.
   `// shipflow:ignore` is only for a result the user has accepted, with the reason
   in the same comment.

Changes on a server, in a console or of a leaked key are for the user. A leaked key
has to be **revoked**. Deleting it from the code is not enough.

## 5. Report

Start with the one thing to do first. Then:

| Risk | Who | What they get | Where | Fix | Proof it works |
|---|---|---|---|---|---|

Then: what must be checked on the server, and what was not checked. To keep it that
way, offer `security-fail-on: high` in the ShipFlow workflow. Commit only if the
user asks.
