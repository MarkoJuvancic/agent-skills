---
name: phone-test
description: Manual testing of a local .NET web application on a real Android phone from Windows. Use when the user asks (in any language) to start a test on the phone, to look at the phone ("look", "check the phone"), to show the phone on the computer, says the phone does not load the page, or reports something seen on the phone during a test. Starts the server, connects the phone over adb (USB or Wi-Fi) and takes the screenshot itself, so the user never sends phone screenshots.
license: MIT
---

# Testing on the phone

Script: `phone-test.ps1` in the same folder as this `SKILL.md`. Run it by its absolute path in PowerShell from the solution folder, or pass `-Solution <folder>`:

`& "<folder of this SKILL.md>\phone-test.ps1" <Action>`

| The user wants | Action |
|---|---|
| start a phone test | `Start` (`-Path /page` opens a specific page); allow the command 10 minutes, the first build takes time |
| "look", or describes a visible problem | `Shot`, then open the PNG at the printed path with your image viewing tool |
| page does not load, connection hangs | `Connect` |
| phone in a window on the computer | `Mirror` |
| state | `Status` |
| end | `Stop`; remind the user to switch off wireless debugging |

## Rules

- **`Shot` only when the user asks for it or reports something they see on the phone.** It captures the whole screen, including notifications and other applications. Never run it to test the script or "just to check". If the image shows something unrelated to the test, do not describe it; ask the user to open the right page.
- Do not ask for a screenshot while the phone is connected.
- After a code change: `Stop`, then `Start`. `Stop` refuses a server that runs from another folder; do not kill it by other means without asking.
- The server output is in `%LOCALAPPDATA%\phone-test\server-<port>.log`.
- Incognito tabs and the fingerprint dialog usually cannot be captured. iPhone is not supported.
- Check the layout at phone width in a browser on the computer first; leave to the user what needs a real phone (keyboard, camera, fingerprint, sound, feel).
- The script starts processes, uses localhost and adb, and writes to `%LOCALAPPDATA%`. If your sandbox blocks this, ask the user to approve the command; do not work around the sandbox.
- Report to the user in their language.

## No phone found

1. Cable: connect, unlock, allow USB debugging.
2. Wi-Fi (Android 11+, trusted network only): Developer options > Wireless debugging on. The first time: "Pair device with pairing code", then `Pair -PairAddress <ip:port> -PairCode <code>`.

## New solution

If neither `.agents/phone-test.json` nor `.claude/phone-test.json` exists in the solution, create one: in `.claude` for Claude Code, otherwise in `.agents` (format in the script header). If both exist, `.agents` wins. Take the project, ports and required environment variables from `launchSettings.json` and `appsettings.Development.json`. Never put passwords in it. Example:

```json
{ "project": "src/App.Web", "ports": [5138], "healthPath": "/" }
```
