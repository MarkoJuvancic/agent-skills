# phone-test

An [agent skill](https://agentskills.io/) for manually testing a local .NET web application on a real Android phone, from Windows. Tested with Claude Code. It is also written for OpenAI Codex, but not tested there yet.

You tap through the application on the phone. When something looks wrong, you type "look", and the agent takes the screenshot itself. No more sending screenshots from the phone to the computer.

## What it does

- Starts your local server and waits until it answers.
- Connects the phone over USB or Wi-Fi and repairs a broken connection.
- Makes `http://localhost:<port>` work on the phone with `adb reverse`. No certificate and no firewall changes are needed, and features that require a secure origin work, because browsers treat `localhost` as one.
- Opens the page in Chrome on the phone.
- Takes a screenshot on request, so the agent can see what you see.
- Shows the phone in a window on the computer with [scrcpy](https://github.com/Genymobile/scrcpy).

It does not tap or type on the phone, and it does not read the browser console.

## Requirements

- An agent that runs on your Windows computer, can run PowerShell and can open images. ChatGPT in the browser cannot reach your computer or phone.
- Windows with Windows PowerShell 5.1
- .NET SDK and a web project that starts with `dotnet run`
- An Android phone with Chrome and USB debugging or wireless debugging (Android 11+) switched on
- scrcpy installed with winget (it includes adb):

```powershell
winget install --exact Genymobile.scrcpy
```

iPhone is not supported.

## Installation

Clone the repository and copy this folder into the personal skills folder of your agent:

| Agent | Folder |
|---|---|
| Claude Code | `%USERPROFILE%\.claude\skills` |
| OpenAI Codex | `%USERPROFILE%\.agents\skills` |

```powershell
git clone https://github.com/MarkoJuvancic/agent-skills.git agent-skills
$skills = "$env:USERPROFILE\.claude\skills"   # Codex: "$env:USERPROFILE\.agents\skills"
New-Item -ItemType Directory -Force $skills
Copy-Item -Recurse .\agent-skills\skills\phone-test $skills
```

The skill is then available in all your solutions. If the agent does not list `phone-test`, start a new session.

## Configuration

Add `.agents/phone-test.json` or `.claude/phone-test.json` to each solution, or ask the agent to "set up phone-test for this solution". If both files exist, the one in `.agents` is used.

```json
{
  "project": "src/App.Web",
  "ports": [5138],
  "healthPath": "/"
}
```

| Setting | Meaning |
|---|---|
| `project` | Server project, relative to the source folder. Required. |
| `ports` | Ports on localhost. The first one is opened on the phone. Required. |
| `healthPath` | Path that returns 200 when the server works. Default `/`. |
| `sourceFolder` | Absolute folder with the sources, if it is not the solution folder, e.g. a git worktree. |
| `environment` | Environment variables for the server, as name/value pairs. |

The server runs with `ASPNETCORE_ENVIRONMENT=Development` and without a launch profile. Do not put passwords in this file.

## Usage

Talk to the agent in any language:

| You say | What happens |
|---|---|
| "start a test on the phone" | The server starts and the page opens on the phone |
| "look" | The agent takes a screenshot and reads it |
| "the phone does not load the page" | The connection is restored |
| "show the phone on the computer" | A scrcpy window opens |
| "stop the phone test" | The server stops |

You can also run the script yourself:

```powershell
$phone = "$env:USERPROFILE\.claude\skills\phone-test\phone-test.ps1"   # or your agent's skills folder
& $phone Start -Solution C:\src\app -Path /orders
& $phone Status -Solution C:\src\app
& $phone Shot
& $phone Stop -Solution C:\src\app
```

If PowerShell blocks the script, run it with `powershell -ExecutionPolicy Bypass -File <script> <action>`.

### First connection over Wi-Fi

On the phone, open Developer options > Wireless debugging > Pair device with pairing code, then run:

```powershell
& $phone Pair -PairAddress <ip:port> -PairCode <code>
```

## Privacy and security

- A screenshot contains the **whole screen**, including notifications and other applications, and the agent reads it, so it is sent to your AI provider. The skill tells the agent to take one only when you ask or report a problem. This is an instruction, not a technical restriction.
- Screenshots and server logs stay in `%LOCALAPPDATA%\phone-test` until you delete them.
- Use wireless debugging only on a trusted network and switch it off after testing.
- `Stop` does not stop a server that runs from a different folder.

## Limitations

- One phone at a time.
- Incognito tabs and the fingerprint dialog usually cannot be captured.
- .NET Framework projects that need IIS Express cannot be started by the script. Screenshots and mirroring still work.

## License

[MIT](../../LICENSE)
