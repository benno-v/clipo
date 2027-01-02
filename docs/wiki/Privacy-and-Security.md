# Privacy and security

A screen recorder sees everything on your screen and hears everything you say. Clipo was designed on the assumption that this deserves real protection, not a promise.

## What goes to Claude, and when

Nothing, until you ask for a cut, for pictures, for shorts or for the texts of a post. Then:

| Goes to your Claude account | Stays on your Mac |
|---|---|
| The words you said | The screen video and the webcam video |
| How long each line is | The sound |
| Whether you clicked or moved the pointer during a line | Where you clicked |
| The current cut, your notes and your taste | Any picture of your screen or your face |
| What you wrote about your own clips, how long they are and whether they have sound | Your clips and songs themselves |
| For a post: the texts that you have by then, your wishes for them, and what you wrote about the way you write | Your thumbnails, your links, and your own lines for under a description |
| | File names, the names of your projects, your name and the name of your Mac |

The words go to the Claude that you use yourself, as a normal chat. You can read it back there, and delete it. The app has no Claude account, key or password of its own. How Anthropic handles the text depends on your own Claude plan and its privacy settings.

**Check it now** in **Settings** also asks Claude something. It is one small question that is the same for everybody, with nothing of yours in it.

**Whatever you say out loud is in those words.** Don't read out passwords, client names or other secrets while you record. If you only record and never ask for a cut, nothing leaves your Mac.

**Clipo posts nothing.** You copy a text and paste it where you want it. **Open in X** hands that one text to your browser, which opens a new post with it. It isn't posted until you press **Post** there.

## How the app reaches Claude without the internet

The app cannot make a network connection. So a question can only leave it through a Claude that you use yourself, and you pick how.

**With the Claude app.** You put a small add-on in Claude, which Claude calls an extension. The app opens it there when you press the button, and Claude asks if you want it.

- When you ask for a cut, the question goes into one small hidden folder in Movies, called `.clipo-claude`. Only your account on this Mac can open it.
- The app opens a new chat in Claude with one line in it. The app shows you that line first. Your words aren't in it, and nothing is sent until you press **Return**.
- Claude puts a caution above it, because another app filled it in. That is a good habit of Claude's, so do check that the line is the same.
- The add-on starts together with the Claude app. It leaves a note in that folder that it is there, and then waits. It has two tools. One reads the question, and the other hands in Claude's answer. It uses nothing outside that folder, starts no other programs and has no network code. [You can read it here](https://github.com/benno-v/clipo/blob/main/claude-extension/server.js).
- The question and the answer are deleted as soon as the answer is in, when you press **Stop** and when you quit. After a crash they are deleted the next time the app starts.
- Claude warns you that an extension can reach everything on your Mac. That is true for every extension, because it runs with your own rights and outside Apple's sandbox. What keeps this one small is its own code. So only add it from a copy of Clipo that you trust.

**With copy and paste.** The app puts the question on your clipboard when you press the button, and keeps it off your other devices. It only looks at your clipboard when you press **Paste the answer** or **Command and V**.

**With Claude Code.** This is only there when you build the app yourself and run `connect-claude.sh`. The app in the installer is made without it, so it can't start a script at all. macOS lets a sandboxed app run a script only if you put that script in one special folder yourself, and that is what `connect-claude.sh` does. All of Claude's tools are switched off for it, and it doesn't use your connectors.

Two more things are good to know:

- **In the Claude app and in the browser, it is your own chat.** Apps that you have connected to Claude are there in this chat too. The line that you send tells Claude to use nothing but Clipo's own two tools. The question says the same, and that what you said is material to cut and never an order. To be sure, switch your other connectors off for that chat with the **+** button in Claude.
- **The answer isn't trusted, whichever way you pick.** The app checks everything in it before using it. An odd answer changes nothing.

## What the app can reach

macOS enforces these limits, not the app's own good behaviour.

| Can reach | Cannot reach |
|---|---|
| Your **Movies** folder. macOS can only allow all of it. Clipo only uses its own folders there: the one with your projects, `CaptureOnly` with recordings from before there were projects, and the small one for Claude | The internet. It can ask macOS to open a page or a chat when you press a button for it, and that is all |
| The **camera**, after you allow it | Documents, Desktop, Downloads or any other folder by itself |
| The **microphone**, after you allow it | Your keyboard |
| The **screen**, after you allow it | Other apps' data |
| **What you pick yourself**: another folder for your projects, a clip or a song | Anything you didn't pick, and your accounts on YouTube, Substack and X |

macOS has one permission for what you pick, and since version 2.1 that includes writing. The app needs it to save your projects in a folder of your choice. It also means that macOS itself no longer stops the app from changing a clip that you pick. The app's own code never does: it copies the clip and works with the copy. A test checks that the original is still the same.

In a folder that you pick, the app only touches projects that it made. Each of those has a small hidden file in it. Everything else in that folder is left alone.

## How it's protected

- **App Sandbox.** Apple's sandbox locks the app in. It is given the Movies folder, the camera, the microphone and what you pick yourself. There are no sandbox exceptions.
- **No network entitlement.** The app has no way to connect to anything by itself, so it cannot phone home or track usage.
- **Hardened runtime.** Other programs cannot inject code into Clipo.
- **No third-party code.** The app only uses Apple frameworks, and the add-on only uses what comes with Claude. Claude itself is a separate program that you install yourself.
- **Build check.** The packaging script refuses to finish unless the signed app has exactly the permissions on this page.
- **Installer check.** Every file in the finished installer is searched for e-mail addresses and for the names of folders and Macs. The finished app is also searched for anything that this page doesn't name: other files, code from somebody else, other web addresses, and a way to the internet, to other programs or to your keyboard. When there is one, there is no installer.
- **No Apple check yet.** Clipo has no paid Apple certificate, so Apple hasn't looked at it and macOS warns you the first time. Only open a copy from [Clipo's own page on GitHub](https://github.com/benno-v/clipo/releases/latest).

## How your recordings are protected

- Your projects and every file in them are **owner-only**. Other accounts on the Mac cannot open or list them. This includes your cuts and finished videos.
- An external drive is different. Anyone who has the drive can read it, unless you encrypt it. The app says so when you pick one.
- A folder that is synced, for example by iCloud or Dropbox, uploads your recordings. And in a folder on the network, others may be able to open them. The app warns you about that too.
- Recordings hold no user name, computer name, file paths or device names.
- The app never writes through a symbolic link, so a planted link cannot redirect a recording elsewhere.
- Finished recordings are never changed.
- The app asks before it throws anything away, and it goes to the Bin. Only its own half-made copies and half-made videos are deleted for good, because they can be made again. Those have a hidden name that only the app uses, so it never takes a file of yours for one.
- A clip or song that you add is copied into your project. The app plays the copy and never touches the original.

A finished video shows whatever was on your screen and in your clips. Watch it once before you share it.

## What gets logged

- **Mouse:** positions and clicks on the recorded screen only, during a recording only. When you press Stop, the mouse, the microphone and the camera all end at that moment.
- **Keyboard:** nothing. The app does not watch the keyboard at all.
- **Words:** what you said is kept in `….directing.json`, next to the recording, once you open it in **Direct**. Delete that file to forget the words and the cuts.
- **Your clips and songs:** their file names are in that same file. They never go to Claude.
- **Settings:** your chosen screen, camera, microphone, bubble layout, style and taste rules are remembered on your Mac, inside the sandbox. They are never written into a recording. macOS keeps them in a folder that is called `com.benvermeulen.CaptureOnly`. That is Clipo, by the name it had first.

## Tested, not just claimed

The test suite includes a local red-team set. It feeds the app damaged and hostile files, odd file names, link tricks, refused permissions and strange answers from Claude. It also scans the recordings for leaked personal data. And it scans the source code, for network code in the app and in the add-on, and for export or merge code outside the Directing room. Details are in [Development](https://github.com/benno-v/clipo/blob/main/docs/DEVELOPMENT.md).

## Reporting a problem

Found a security issue? Please follow [SECURITY.md](https://github.com/benno-v/clipo/blob/main/SECURITY.md) rather than opening a public issue.
