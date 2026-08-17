# Command-K

A macOS menu-bar app: press a global hotkey (⌘K by default, remappable) to open a
floating command palette that reads context from whatever app/window is
focused, sends it plus your typed request to Gemini, and — with your
explicit confirmation on every action — creates calendar events, reminders,
notes, sends messages, opens links, or reveals files in Finder.

## Requirements

- macOS 14 (Sonoma) or later
- Xcode 15 or later
- A [Google Gemini API key](https://aistudio.google.com/app/apikey) (free tier works)

## Setup

1. Clone the repo and open `CommandK.xcodeproj` in Xcode.
2. Build and run (⌘R).
3. On first launch, Command-K will ask for **Accessibility** access (to read
   the focused app/selected text) — grant it in the dialog that appears, or
   via **System Settings > Privacy & Security > Accessibility**.
4. Press the hotkey (⌘K by default) — since no Gemini key is saved yet,
   **Settings** will open automatically. Paste in your API key and save.
5. You're set. Press the hotkey from any app to try it.

Every other permission (Calendar, Reminders, Contacts, Automation for
Notes/Messages) is requested on-demand, the first time you actually use a
feature that needs it — not all up front.

## Configuration

Everything user-specific lives in Settings, opened from the menu bar icon:

- **Gemini API key** — stored in the macOS Keychain, never in a file or in
  source control.
- **Global hotkey** — click the shortcut field and press a new combo to
  remap it (must include at least one modifier key).

## How it works

- **Context capture**: reads the frontmost app's name, focused UI element,
  and selected text via the Accessibility API, falling back to the
  clipboard if nothing's selected. Chromium-based browsers (Chrome, Arc,
  etc.) need an extra activation step since they lazily build their
  accessibility tree — handled automatically.
- **LLM + tools**: requests go to `gemini-flash-latest` with function
  declarations for each supported action. Read-only tools (looking up a
  contact, listing calendar events/reminders) run automatically with no
  prompt, since they can't change anything. Anything that *does* change
  something on your Mac always shows a confirm/cancel card first — nothing
  executes silently.
- **Audit log**: every confirmed action is appended to
  `~/Library/Logs/CommandK/actions.log`.
- **Recent Actions**: the menu bar has a "Recent Actions…" window showing
  the last 10 confirmed actions this session, with one-click Undo for
  reversible ones.

## Distribution

This app is unsandboxed by design (`ENABLE_APP_SANDBOX = NO`), since it
needs Accessibility and Automation permissions the App Sandbox blocks. That
means:

- It's **not** distributable through the Mac App Store as-is.
- Anyone running a build you distribute (rather than building from source
  themselves) will need it code-signed and notarized, or they'll need to
  right-click → Open to bypass Gatekeeper on an unsigned build.
- Anyone who clones and builds from source in Xcode with their own Apple ID
  (even a free one) can run it locally without notarization — Xcode handles
  ad-hoc signing automatically for local development.

## Project structure

```
CommandK/
├── HotKey/          Global hotkey registration + user-remappable preference
├── Permissions/      Accessibility permission gate
├── Context/          Frontmost-app/selection capture
├── Security/         Keychain-backed API key storage
├── Settings/          API key + hotkey configuration UI
├── LLM/               Gemini client, tool declarations, conversation state
├── Actions/            Calendar/Reminders/Notes/Messages/Contacts/Finder/URL,
                         action logging, session undo history
└── UI/                 The command palette itself, Recent Actions window
```

## License

Add a license of your choice (MIT is a common default for a project like
this) before making the repo public, if you haven't already.
