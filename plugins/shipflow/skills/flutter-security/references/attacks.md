# How mobile apps are attacked, and what to look for

For each flow: what an attacker does, what to look for in the code, what is right.
**(scan)** marks what `check_security` already looks for. The rest needs reading.

Two facts to start from:

- **The app is public.** Anyone can unpack it. Whatever is inside is known,
  including `--dart-define` values and obfuscated text.
- **The phone may belong to the attacker.** Every check inside the app can be
  removed there: price, role, root detection, certificate pinning. The server
  has to decide.

## Network

| Attack | Look for | Right |
|---|---|---|
| Reading traffic on public Wi-Fi | `http://`, `ws://`, `usesCleartextTraffic`, `NSAllowsArbitraryLoads` (scan) | https everywhere. Exceptions for single hosts only |
| A false certificate | `badCertificateCallback`, `onBadCertificate`, empty `checkServerTrusted`, `onReceivedSslError` with `proceed` (scan) | No custom trust in release builds |
| A certificate the user was talked into installing | `<certificates src="user">` outside `<debug-overrides>` (scan) | System certificates only |
| Tokens in logs of servers and proxies | Tokens in addresses (scan), and `secret_in_request` at run time | Authorization header or body |
| A tester or criminal reading their **own** traffic | Secret endpoints, hidden fields, trust in what the app sends | Assume they see and change every request |

The settings for cleartext in Android and iOS cover native code and web views.
Flutter's documentation says they do not cover connections that Dart opens itself.
So check the addresses in Dart code too.

**Pinning** helps against false certificates in sensitive apps such as banking.
It does not protect the server from the owner of the phone: public tools switch
off certificate checks inside Flutter's engine. If the app pins: a backup key must
be pinned as well, and there must be a plan for a new certificate, or all
installed apps stop working. Do not recommend it to every app.

## Sign-in and sessions

- Another app registers the same custom address scheme (`myshop://`) and catches
  the code. Right: https links that belong to the site, PKCE, the browser and not a
  web view (RFC 8252, sections 6, 7 and 8.12). (scan: missing PKCE)
- `state` is created, sent, and **compared** when the answer comes back.
- Tokens: short-lived access token, refresh token in secure storage (scan: plain
  storage). Never a password on the phone.
- Signing out ends the session **on the server** and deletes tokens, caches, local
  databases and web view cookies. Look for what stays.
- One-time codes: the server limits attempts. The app never receives the code to
  compare it itself. Search answers of the sign-in request for it.
- "Forgot password" and "change email" ask for the current password or a new code.
- Biometrics: `local_auth` only answers yes or no (scan). Enough to hide a screen.
  For money, the token itself has to be locked by the biometric key.

## Can one user reach another user's data?

The most damaging hole, and no scan of an app can prove it is absent.

- List requests with an id in them: `/orders/$id`, `userId:` in a body. Ask for each:
  does the server compare it with the signed-in user? Read the server code if it is
  there. If not, list the requests for the user to test with two test accounts.
- Hidden is not forbidden: `if (user.isAdmin)` around a button protects nothing.
- Firebase: rules are the only protection. `if true` (scan) and "any signed-in
  user" (scan) are both open. Look at storage and functions too.

## Money

- Price, discount, shipping fee, stock and points come from the server at checkout.
  Search for amounts sent by the app.
- "Paid" is decided by the payment provider's message to the server, never by a
  return address such as `/success` or a value the app sends.
- A repeated request must not pay, redeem or refund twice.
- Purchases in the app are checked with the store on the server.

## Links, notifications and other apps

- Follow every link handler (`app_links`, `onGenerateRoute`, `GoRouter`,
  `getInitialMessage`): what can a stranger's link make the app do? It must not
  change anything without asking, skip the sign-in, or open a given address in a
  web view that is signed in.
- Classic takeover: `myshop://open?url=https://evil.example` loads that page and adds
  the user's token to it. Right: compare the **parsed** scheme and host with a list.
  `startsWith('https://shop.com')` and `contains('shop.com')` both let
  `https://shop.com.evil.example` through.
- Exported Android components check what they receive (scan: exported).
- File sharing gives out one folder, not the whole storage (scan: `root-path`).
- Older Android versions let another app put its window into your task
  (StrandHogg). Android's advice is a minimum SDK of 30. If that shuts out too many
  users, say so and let the user decide.
- `PendingIntent` in native code: `FLAG_IMMUTABLE` and an explicit target.

## Web views

- Which addresses can be loaded, and who chooses them? Allow a list of hosts (scan:
  no limit).
- JavaScript channels are a door into the app (scan). Treat each message as input
  from a stranger. No tokens through them.
- No access from local pages to other files (scan).
- Never sign in to another service in a web view.

## On the phone

- Look for private data in `SharedPreferences` (scan), Hive, SQLite, files,
  caches of images and answers, and in backups (scan).
- Logs and crash reports: print, HTTP loggers (scan), Sentry or Crashlytics with
  user data and request bodies.
- The picture in the list of recent apps, and screenshots, on screens with cards or
  codes. Android: `FLAG_SECURE`.
- Text fields for secrets: `obscureText`, no suggestions, no learning by the keyboard.
- Encryption: a key in the code protects nothing (scan). A new random value for
  every message (scan).

## Supply chain and release

- Packages with known holes (`--online`), git packages without a fixed commit (scan),
  packages nobody maintains with access to native code.
- Build secrets only in the CI's secret store. Releases signed with a private key
  (scan). Actions pinned.
- Obfuscation makes reading slower and hides no secret.
- Play Integrity and App Attest tell the **server** whether a request comes from
  the real app. Useful against bots and fraud, not a replacement for the checks
  above.

## Background

- OWASP Mobile Application Security: https://mas.owasp.org/
- Android, common risks: https://developer.android.com/privacy-and-security/risks
- OAuth for native apps: https://www.rfc-editor.org/rfc/rfc8252
- How testers read Flutter traffic:
  https://blog.nviso.eu/2022/08/18/intercept-flutter-traffic-on-ios-and-android-http-https-dio-pinning/
