# Development

This page is for anyone who wants to build, test or change Clipo. If you only want to use the app, start with the [README](../README.md) instead. Is this your first change? [Help to make Clipo better](../CONTRIBUTING.md) has the short version, step by step.

## At a glance

- **Language:** Swift 6, SwiftUI and AppKit.
- **Project type:** a Swift Package Manager executable. There is no Xcode project.
- **Package, product and target:** `CaptureOnly`.
- **Sources:** `Sources/CaptureOnly`, in six folders: `App`, `Capture`, `Directing`, `Files`, `Input` and `UI`.
- **Tests:** `Tests/CaptureOnlyTests`, and `Tests/ClaudeExtensionTests` for the extension.
- **The add-on for the Claude app:** `claude-extension`, plain JavaScript for the Node.js that comes with Claude. The app and the guides call it an add-on. Claude calls it an extension.
- **Dependencies:** none. Only Apple frameworks: ScreenCaptureKit, AVFoundation, Speech, Core Image, AppKit and SwiftUI. The extension has none either.
- **Minimum macOS:** 14 Sonoma.

| Command | What it does |
|---|---|
| `swift build` | Checks that the code compiles |
| `swift test` | Runs the unit, red-team and sandbox tests. Needs Xcode |
| `node --test Tests/ClaudeExtensionTests/server.test.js` | Tests the extension for the Claude app. Needs Node.js 18 or later |
| `./scripts/make-app.sh` | Builds, packages and signs `build/Clipo.app` |
| `./scripts/make-app.sh share <folder>` | Builds the app for other people in that folder, for both kinds of Mac |
| `./scripts/make-certificate.sh` | Makes the certificate that keeps your permissions when you build again, and puts it in your keychain. You need it once |
| `./scripts/make-dmg.sh` | Makes the `Clipo-2.5.dmg` installer with that app in it, the same app as a `.zip`, and their checksums |
| `./scripts/check-private.sh <folder>` | Looks for e-mail addresses and the names of folders and Macs in what is meant for other people. The two above use it |
| `./scripts/check-private.sh --code` | The same for every file that Git keeps, and it looks for keys and private links too. A test runs it |
| `./scripts/check-private.sh --history` | The same for who made each change, and what was written about it. On a Mac where Git has no address for you, it makes one up from your account and the name of that Mac |
| `./scripts/check-hidden.sh <the app>` | Looks for anything in the app for other people that they aren't told about. `make-app.sh share` uses it |
| `./scripts/connect-claude.sh` | Connects the app to the Claude Code on this Mac, for people who use that already. `--remove` undoes it |
| `./scripts/publish-wiki.sh` | Publishes `docs/wiki` to the GitHub wiki, after the same look at who changed it |
| `python3 scripts/make-music.py` | Makes the music and the soft sounds in `assets/` again. Not needed to build |
| `node design/pictures/draw-pictures.js` | Draws the pictures in the guides and the installer background again, with the name from `scripts/Info.plist`. Not needed to build |
| `node design/guide/draw-guide.js` | Draws the install guide again, as a PDF for the installer and as a web page in `build/`. Not needed to build, but do it after a change of version, name or look |
| `open "build/Clipo.app"` | Opens the packaged app |

Always test recording with the packaged app. A bare `swift run` has no `Info.plist`, so macOS will not grant it the camera or microphone.

## Ground rules for changes

These rules keep the app what it is. Please follow them in any pull request.

1. **A recording is never changed.** The recorder only records, into separate files. Compositing and export code lives in `Directing/` and nowhere else, and it always makes new files.
2. **No network.** No network calls, telemetry or analytics, ever, in the app or in the extension. Claude is only reached in the three ways described under [How the app reaches Claude](#how-the-app-reaches-claude), with text only, and only when the user presses a button.
3. **No new dependencies** without a clear reason and the maintainer's approval.
4. **Owner-only files.** Everything the app writes must stay private to the user.
5. **Nothing gets lost.** What the user throws away goes to the Bin, after a question. Only half copies and half videos are deleted for good, because they can be made again. In a folder that the user picked, the app only touches projects that it made.
6. **No keyboard logging.** Only mouse moves and clicks on the recorded screen.
7. **Plain language.** Messages in the app explain what happened and what to do next.

## Build and run in detail

Use the packaging script. It builds the code and wraps it into a real Mac app at `build/Clipo.app`:

```sh
cd ~/clipo        # the project folder
./scripts/make-app.sh
open "build/Clipo.app"
```

**The name.** People see `Brand.name` in `Sources/CaptureOnly/App/Brand.swift`, the names and permission texts in `scripts/Info.plist`, `NAME` in `scripts/connect-claude.sh`, `claude-extension`, and the guides. Tests check that the code agrees. The pictures in the guides get the name by themselves when you draw them again. Everything hidden keeps the old name: the bundle id `com.benvermeulen.CaptureOnly`, the package and the folder with recordings from before there were projects. The folder in Movies that new projects go into is called after the app, but once it has been used the app remembers it. So a new name never costs you a permission, a recording or a project.

`swift build` on its own still works for checking that the code compiles, and `swift run CaptureOnly` still opens the window, but screen recording should be tested with the packaged app (see below). `swift test` runs the unit tests (308 of them, of which 14 only run when you ask for them, see "The test suite": projects, moving them and throwing things away; saving a recording that a crash cut off; the Directing room, both kinds of video, your own clips and the music; getting a video ready to post; the packaging and the name; the Screen choice; the App Sandbox entitlements, the real recordings folder and the cursor log limited to the recorded screen; the webcam bubble layout and sync rule; the `.webcam.json` (bubble fields, the new version-3 audio section, older version 1 and 2 files, range checks and fuzzing); the webcam file with the microphone sound in it (exactly one picture and one sound track, in sync, made from made-up pictures and sound with known times; video only with the microphone Off; a separate `.mic.m4a` with the webcam off; the microphone or camera dropping out mid-recording; a camera that never sends a picture); the microphone (device list and choice, remembering it by its ID, falling back to Off when it is missing, the `.mic.json`, the `.mic.m4a` writer); proof that the recorded files are separate (export, merge and MP4 code only in the Directing room, no system-sound code, sound code only where sound is recorded or directed, the screen file always one silent video track, the webcam file not mirrored or masked, older `.ssproject.json` files never changed); the new name and the owner-only `~/Movies/CaptureOnly`; and the privacy and safety checks: owner-only files, unfinished-file clean-up, JSON size limits, links and odd file names, permissions and metadata). No camera, microphone, screen or speech permission is needed for the tests (they use made-up devices, pictures, sound and answers from Claude), and they never touch your projects, `~/Movies/CaptureOnly` or `~/Movies/ScreenStudioLite`.

The webcam and microphone only work in the packaged app: a bare `swift run` program has no camera or microphone explanation (`NSCameraUsageDescription`, `NSMicrophoneUsageDescription`), and macOS would stop it on access, so in that case the app just shows a note and records the screen only.

### Why a packaging script?

macOS only lets proper apps record the screen. A proper app is a folder ending in `.app` with an `Info.plist` that gives it a name and an ID (here `com.benvermeulen.CaptureOnly`) and explains why it wants to record the screen. A plain `swift run` program has none of that, so macOS may not list it under Screen Recording, or may give the permission to Terminal instead.

`scripts/make-app.sh` stops when the app is open, because it may be recording. An older copy with another name may stay open. The script leaves it alone and clears it away the next time. It does three things:

1. `swift build -c release` (compiles the code).
2. Copies the program, `scripts/Info.plist`, the music and the sounds into `build/Clipo.app`, and packs `claude-extension` into it as `Clipo.mcpb`.
3. Signs it with the **hardened runtime** (`codesign --force --options runtime --entitlements scripts/CaptureOnly.entitlements --sign …`), then checks the signature. The hardened runtime stops other programs from injecting code into the app. Since milestone 14 the app also runs in the **App Sandbox** (see "App Sandbox" below). The only entitlements are the sandbox itself, the Movies folder, the camera, the microphone and what the user picks: a folder to work from, or a clip or a song. There is no network access and no exception that would weaken the hardened runtime. The script stops with an error unless the signed app has exactly the entitlements in that file.

**The app for other people.** `make-app.sh share <folder>` makes the copy that goes into the installer. It is the same code, but:

- **It is built twice**, for `arm64` and for `x86_64`, and `lipo` puts the two together. Each half keeps its own build folder, `.build/share-<chip>`.
- **It can't run a script.** It is compiled with `FOR_SHARING`, which leaves out the part of `ClaudeConnector.swift` that uses `NSUserUnixTask`.
- **Nothing hidden is in it.** `check-hidden.sh` looks at the finished app. It stops for that word, and for anything else that people aren't told about: a file that doesn't belong in it, code that isn't Apple's or ours, a way to the internet, to other programs, to passwords or to the keyboard, and a web address that isn't in `App/Links.swift`.
- **It says nothing about this Mac.** `strip` takes out the names in the code and the paths they came from. `check-private.sh` then looks for e-mail addresses, `/Users/`, your temporary folder, the names of this Mac and the ID of its disk in every file, also inside the signature.
- **It is always signed with Ben's certificate**, **Clipo Signing**. macOS keeps the permissions after an update when that is the same one as before, so the script has its number in it and stops when it isn't on this Mac. Then it asks macOS itself if the finished app is the same app as the one people have. Only `CAPTURE_ONLY_SIGN_IDENTITY` changes that, for example with a Developer ID, or with `-` to try the script without a certificate.

**Trying the half for Intel.** A Mac with an Apple chip can't run it without Rosetta. GitHub has Intel Macs with macOS 15 (`runs-on: macos-15-intel`, [until August 2027](https://github.com/actions/runner-images/issues/13045)). They are virtual ones, without a real graphics chip. For version 2.4 a script used the app from the installer there the way somebody new does it: it pressed the buttons, switched Dictation on, recorded, directed and made a video. That test isn't in the code any more, because it costs 6 dollar cents a minute and most changes don't need it. What it found is under milestone 22 in [HISTORY.md](HISTORY.md).

`make-dmg.sh` packs that copy in a folder in `/private/tmp`, because Finder writes down inside the installer where it was made. It opens the finished installer, checks what is really in it, and only then puts it in `build/`. Nothing of this shows on the screen. The look of the window is a hidden file that only Finder can make, with the window open. So it is kept in `assets/installer/window-layout`, next to what Finder was told (`window-layout.applescript`). After a change of the version, the links or the background, Finder makes it again: the window then opens for a few seconds, and both files have to go into Git. Finder also writes down the ID of the disk in this Mac, so the script takes that out. Your own app there isn't touched.

We chose this over an Xcode project because it is one short script, needs nothing extra installed, and keeps the project a simple Swift package. The `build/` folder is ignored by git.

**The certificate.** macOS ties every permission to the signature of an app. Is there a certificate called **Clipo Signing** in your keychain? Then the script signs with it, macOS sees every rebuild as the same app, and the permissions stay. `./scripts/make-certificate.sh` makes one, once. **[LOCAL-SIGNING.md](LOCAL-SIGNING.md)** has the steps. Without it the script signs "ad-hoc" and prints a warning: that signature is another one after every rebuild, so macOS asks for everything again. To use another certificate: `CAPTURE_ONLY_SIGN_IDENTITY="name" ./scripts/make-app.sh`, and `CAPTURE_ONLY_SIGN_IDENTITY=-` is ad-hoc. `make-app.sh` only looks for a certificate. It never makes one or changes the keychain.

Is Clipo on in the list for your screen, but does it keep asking? Then that switch belongs to a Clipo with another signature. Take it off the list with the − button, and add Clipo again with the + button.

## Permissions the app uses

**Screen Recording** (required), **Camera** (only if you switch the webcam on) and **Microphone** (only if you pick a microphone). **Speech Recognition** is only asked for when the newer speech engine of macOS 26 isn't there or has no model for your language. macOS then needs Dictation to be on as well. No Input Monitoring and no Accessibility permission are needed or asked for.

### Mouse logging (no permission needed)

While recording, the app writes down where the mouse is and every click, using AppKit's mouse event monitors. Mouse moves, drags and clicks need no extra permission, so the app never asks for Input Monitoring. **No keystrokes are ever recorded**: the app does not watch the keyboard at all. Since milestone 14, only mouse moves and clicks **on the recorded screen** are written down: with a second monitor, what you do on the other screen is not logged.

### App Sandbox

Since milestone 14 the app runs in Apple's **App Sandbox**. The sandbox is a locked box around the app: macOS itself stops it from touching anything it was not given. Clipo is given only:

- read and write access to your **Movies** folder (the app itself only uses the folder with your projects, `~/Movies/CaptureOnly` and `~/Movies/.clipo-claude`),
- the **camera** and the **microphone** (macOS still asks you first),
- **what you pick yourself**: a folder to work from, or a clip or a song that you pick or drop on the window. Until version 2.0 this was read only. A folder needs writing, and macOS has no permission that allows writing in a picked folder but not in a picked file. So since version 2.1 it is the app's own code, and a test, that make sure your original clip never changes. The app copies it and works with the copy,
- screen recording (macOS still asks you first).

`Files/WorkFolder.swift` remembers the picked folder with a security-scoped bookmark, kept in the app's own settings. Going back to the folder in Movies forgets it.

The app has **no network access**, no access to your Documents, Desktop, Downloads or other folders by itself, and no sandbox exceptions. So even if something inside the app ever went wrong, it could not reach the rest of your Mac or the internet. Your projects are in the real Movies folder, not in a hidden sandbox folder.

### How the app reaches Claude

A sandboxed app without network access can't talk to Claude, and it can't start other programs. So every question goes through a Claude that the user uses themselves. `Directing/ClaudeLink.swift` knows the three ways and remembers which one they picked. All of it is in **Settings** (`UI/SettingsView.swift`), and the rooms only lead there.

**Checking it.** The app can't see whether somebody is signed in to Claude. So **Check it now** asks one small question, `CutPrompt.check`, the same way a cut is asked for. Only a real answer counts as **Connected**, and the app remembers when it came. When a check fails, it says why and doesn't call it connected any more.

**Starting from scratch.** The app forgets the way, the answers and `claude.json`. Until the user picks a way, it doesn't use what happens to be there, such as the script for Claude Code. In Claude itself nothing changes.

**Through the Claude app.** This is the way for most people. `claude-extension` is an add-on, in Claude's words a [desktop extension](https://claude.com/docs/connectors/building/mcpb), a small MCP server that the Claude app runs with its own Node.js. The button **Add Clipo to Claude** opens it in Claude, and Claude asks before it adds it. The two sides meet in one owner-only folder, `~/Movies/.clipo-claude` (`Directing/Mailbox.swift`). It is in Movies because the app may already be there, so this needed no new entitlement.

The extension writes `claude.json` when the Claude app starts it, and that is how the app sees that it was added. Anthropic doesn't say when that happens after installing. So the user can also press **Done**, and nobody gets stuck on that card.

1. `Mailbox` leaves `question.json`: a ticket, the text from `CutPrompt` or `PostPrompt`, and how to hand in the answer.
2. The app opens `claude://claude.ai/new` with one fixed line filled in, `ClaudeLink.line`. The user presses Return. Links can only be made in `App/Links.swift`. Claude puts a caution above every line that another app filled in. So until Claude has answered once, the app first shows a drawing of both (`InClaude`), and Claude only opens after **Open Claude**. When Anthropic changes the words of that caution, change them there and in `design/guide/draw-guide.js` too.
3. Claude calls `read_question`. The extension writes the ticket in `claude.json`, so the app can show that Claude is working. A long question goes in parts, because Claude cuts off long results.
4. Claude calls `hand_in_answer`. The extension leaves `answer.json`. The app looks for it every 0.4 seconds, and deletes the question and the answer.

Every question has its own ticket, so a late answer to an earlier question is never used. `GENERATION` in `server.js` and `Mailbox.generation` have to be the same number. Raise both when a change means that people have to add the extension again, and the `version` in `manifest.json` too. The app then sees that Claude still has the older one (`needsNewExtension`) and asks for the new one. The extension speaks the MCP version of July 2026 and the older ones.

**By hand.** The app puts the question on the clipboard, with the shape of the answer in it. The user pastes it in any Claude, copies the answer and pastes that in the app. `PastedAnswer` finds the answer in it.

**Through Claude Code.** macOS makes one exception for sandboxed apps: they may run scripts that the user has put in `~/Library/Application Scripts/<bundle id>`. The app can read that folder but never write to it. `scripts/connect-claude.sh` puts one short script there, `ask-claude.sh`, and `Directing/ClaudeConnector.swift` runs it with macOS's own `NSUserUnixTask`. All of Claude Code's tools, connectors, hooks and personal settings are switched off. It works in an empty temporary folder, keeps no session and gives up after five minutes. The app never picks this way by itself, also when the script is there. The app for other people is built without it, because [Anthropic's rules](DISTRIBUTION.md#what-anthropic-allows) don't fit an app for other people that does this.

**The answer isn't trusted**, whichever way it comes in. `CutCheck` drops unknown lines, repeats and odd values, limits every length and removes control characters. A misheard word is only replaced where it really is in that line, and the app shows each replacement. The worst a bad answer can do is a bad cut, a wrong word in a caption or a bad text, and the one before it is still there.

### Getting a video ready to post

`Directing/PostModel.swift` runs this last step. One press on **Get it ready** makes the video and asks Claude at the same time. Everything is saved with the video, in the `.directing.json`, and every change brings the folder up to date a moment later, one folder at a time. It isn't a step in the cut: **Undo** leaves it alone.

- **The question** is in `PostPrompt`. Its rules are the same for everybody. How somebody writes is their own text, which they type or paste under **How you write** (`PostModel.voice`). Never put somebody's style in the app.
- **What each place takes** is in `Post.Slot`: how long a text may be, and how that place counts it. X counts a link as 23 characters and an emoji as 2 (`XCount`), and YouTube counts bytes. Look these up again before you change them, because they do change.
- **Articles** come back with a few marks for headings, bold words, lists and links. `Markup` reads those, and makes what you see, what you copy (HTML and plain text) and what goes in the document (`WordFile`). Anything else stays plain text, so nothing in an answer can become code.
- **The folder** is the work of `PostFolder`. It keeps a fingerprint of everything that it put there, so it never writes over a file that somebody changed.
- **The thumbnails** are drawn by `Thumbnail`, in the exact size for each place. `GoodFrames` looks for moments with a sharp face (`VNDetectFaceCaptureQualityRequest`), for moments just after a click, and cuts the person out (`VNGeneratePersonSegmentationRequest`). `ScreenPart` chooses which part of the screen you get to see: near the pointer, with words and buttons in it, and without cutting a line of words in half. All of that happens on the Mac.

### Side effect of the sandbox

The app's own settings (the remembered microphone, the bubble options and your taste rules) live inside the sandbox, so the first time you open the sandboxed app the microphone menu shows **Off** once. Pick your microphone again and it is remembered from then on.

## Privacy of your recordings

- Every project is **owner-only**: other user accounts on this Mac cannot open or list it. The app creates its folders that way, and tightens them if they already existed. The same goes for `~/Movies/CaptureOnly`. Never for `~/Movies`, and never for a folder that you picked, because other things can be in there.
- Every file the app writes (the `.mov`, `.webcam.mov`, `.webcam.json`, `.mic.m4a`, `.mic.json`, `.cursor.json`, `.directing.json`, the finished `.mp4` files, everything under `Ready to post` and the copies of clips and songs) is owner-only as well.
- The old folder `~/Movies/ScreenStudioLite` (from before the rename) is never opened, moved, tightened, cleaned or deleted by the app; it stays exactly as it was.
- While recording, the videos are written as `….partial.mov` / `….webcam.partial.mov` (a separate microphone file as `….mic.partial.m4a`) and only get their real name when the recording is finished. They are written in pieces (`Rescue.writeInPieces`), so after a crash they still open up to the last ten seconds or so. The next time the app starts, `Rescue` gives them their real names. What can't be opened goes to the Bin.
- In `~/Movies/CaptureOnly`, unfinished files from versions before 2.1 go to the Bin at the start, because those can't be opened. Half-made exports that older versions left in the temporary folder are deleted.
- While a video is being made, or something is being copied, it has a hidden name that only the app uses (`Project.hidden`). What a crash leaves behind under such a name is deleted at the start, because it can be made again. A file of yours is never taken for a leftover, whatever you call it.
- Because of that clean-up, only one copy of the app can be open. A second one, also under the old name, says so and closes before it touches a file (`OnlyOneCopy`). Versions 1.0 and 1.1 don't have this check yet.
- Finished recordings and their files never change, including `.ssproject.json` files from older versions. Throwing something away is always your own choice. It goes to the Bin after a question, one recording or project at a time.
- Moving to another drive is a copy first. Only when every file has arrived with the same size does the old one go to the Bin.
- The `.webcam.json` file only stores the timing, bubble and sound format, not the camera's or microphone's name (older files that still have the name open fine). Likewise the `.mic.json` does not store the microphone's name.
- The chosen microphone is remembered in the app's own settings on this Mac (its unique ID and last known name), never in a recording.
- The app makes no network connections. When you ask Claude for a cut, for pictures, for shorts or for the texts of a post, this text goes to your own Claude account, the way you connected it: the words you said, how long each line is, whether there was a click or pointer movement during it, what you wrote about your own clips with their length and whether they have sound, the current cut, your notes and your taste rules. For a post it is also the texts that you have by then, your wishes for them and what you wrote about the way you write. No video, sound, pictures, links, file names, device names or click positions.
- Speech is turned into text on the Mac, by macOS itself. The app never starts the download of a speech model.
- A clip or song that you pick is copied once and played from the copy. The app never writes to the original. File names are checked, so a saved cut can only ever play a file from its own project.
- The app never writes through a symbolic link ("alias"-like link) next to a recording: a linked `.mov`, `.webcam.mov`, `.cursor.json`, `.webcam.json`, `.mic.json` or `.mic.m4a` is never overwritten. A recordings folder that is itself a link is refused for new recordings and left alone at start-up.

## The test suite

`swift test` runs a local "red-team" suite (`Tests/CaptureOnlyTests/RedTeam*.swift`) on made-up files in a temporary folder. It never touches your projects, `~/Movies/CaptureOnly` (or the old `~/Movies/ScreenStudioLite`), the camera, the screen, the privacy settings or the real Bin. It checks:

- **Damaged or hostile sidecar files** (`.cursor.json`, `.webcam.json`, `.mic.json`, read with the app's reference readers): empty, cut-off, wrong types, invalid text encoding, huge/negative/not-a-number values, damaged or out-of-range bubble values, many entries, deeply nested JSON, files over the size limits, unknown keys, plus a few thousand seeded random mutations of valid files. Everything must load or be refused without a crash, in bounded time, with every value clamped to a safe range.
- **Paths and links**: odd file names (`..`, newlines, right-to-left marks, emoji, very long names), `../` tricks, linked sidecar files pointing outside the folder (never read or written through), a linked recordings folder. Files in the recordings folder must be owner-only.
- **Permissions** (with the answers passed in as values): Camera denied / restricted / not asked / unknown, Screen Recording declined or revoked, and recordings stopped before or during recording are either finished (owner-only) or removed, never left half-written. Messages are in plain language.
- **Metadata in recordings**: a made-up screen, webcam-with-sound and microphone recording (from the app's own writers) is checked with AVFoundation, a raw byte scan, `ffprobe` (if already installed) and `mdls` for the user name, computer name, `/Users/` or file paths, and so are the two JSON files. The videos only contain the recording time, the generic label "Core Media Video" and the standard QuickTime brand names.
- **Separate files**: the app's source code is scanned to make sure export, merge, compositing and MP4 code only lives in the Directing room, that there is no system-sound or network code anywhere, that web addresses are only in `App/Links.swift`, that only `ClaudeConnector.swift` can run a script, that only one line reads the clipboard, that sound code never gets into the screen writer or screen capture, and that nothing can write the screen into the webcam file or the other way round; made-up files are checked: the screen file has exactly one video track and no sound, the webcam file one video and (with a microphone) one sound track, the `.mic.m4a` one sound track and no picture.
- **Directing room**: words become lines, lines become a cut, and a cut becomes a real full-size video and a real short made from made-up files, checked for size, length, picture and sound. Titles make way for what you click, music goes down while you talk, and files from version 1.1 still open. Claude's answers are made up too: broken ones, empty ones, unknown lines, repeats, extreme values and hidden control characters are all dropped or refused, and a cut is never lost.
- **The app for other people**: the packaging scripts are checked for every step above, `check-private.sh` is tried on made-up files with an address or a path in them, `check-hidden.sh` has to stop for your own app, which can start a script, and the app has to notice when it was opened from a disk that can't be written to, such as the installer window.
- **Your own Claude**: the app and a stand-in for the extension pass a question and an answer through a made-up folder. Late answers, unreadable ones, very big ones and links are refused. Nothing stays behind after an answer, after **Stop** or after a crash. No real Claude, clipboard or Movies folder is used. The extension has tests of its own in `Tests/ClaudeExtensionTests`: both versions of MCP, long questions, wrong tickets, links and damaged files.
- **Getting ready to post**: with a made-up recording and a stand-in for Claude, one press makes the video, the thumbnails in the right sizes and all the documents. Every document is taken apart again, and opened with the part of macOS that reads them. The folder follows each change, and a file that somebody changed stays as it is. Lengths are counted the way X and YouTube do it.
- **Your own clips and music**: copies are owner-only and the original stays as it was. Links, odd names, wrong kinds of files and damaged files are refused, and nothing outside the project can be played.
- **Projects**: names with odd characters, names that are taken and names that only differ in capitals. Moving on one drive and to another one, a copy that isn't complete, links that point out of the project, and folders that the app didn't make. Nothing in there may change or go away. The Bin is a made-up one.
- **Recordings that end badly**: the app's own writers make real files, which are copied in the middle, the way a crash leaves them. They have to open with all but the last ten seconds or so.
- **Microphone choice**: with a made-up list of devices, the chosen microphone is remembered by ID, a missing one gives Off with a note (never another device, even one with the same name), it is picked again when plugged back in, and the choice never changes during a recording.

### Tests that only run when you ask

| Command | What it does |
|---|---|
| `CAPTURE_ONLY_STILLS=~/Desktop/stills swift test --filter PictureTests` | Saves pictures of the finished video and of all three rooms, and of Settings, so you can look at them after changing the look |
| `CAPTURE_ONLY_DRIVE=1 swift test --filter RescueTests` | Makes a small drive out of a file, fills it up and unplugs it in the middle of a made-up recording. Takes about a minute |
| `CAPTURE_ONLY_SPEECH=1 swift test --filter SpeechTests` | Lets the Mac read a made-up script out loud into a file and turns it back into words |
| `CAPTURE_ONLY_ASK=<folder>/ask-claude.sh swift test --filter RealClaudeTests` | Asks the real Claude the small question behind **Check it now**, for cuts, pictures and shorts of made-up takes, and for the texts that go with a video, and prints them. `CAPTURE_ONLY_VOICE=<text file>` goes along as what you typed under **How you write**. Uses a little of your Claude plan. First run `CAPTURE_ONLY_SCRIPTS=<folder> ./scripts/connect-claude.sh`, which makes the script in a folder of your choice without connecting the app |

## Code layout

- `App/` app entry point (one window; `OnlyOneCopy`, which closes a second copy before it can touch the unfinished files of the first; launch clean-up; the questions before you quit), root view (**Projects**, **Record**, **Direct** and **Settings**), `StillPacked` (says to put the app in Applications first when it was opened in the installer window), `Studio` (the rooms, which one you are in, and what they need to know about each other), `Links` (the only web addresses) and `MacFiles` (the real Bin, the folder bookmark, the clipboard and opening other apps, so tests can use made-up ones).
- `Capture/` ScreenCaptureKit stream (`ScreenCaptureEngine`, system sound capture switched off), permission handling (`ScreenPermission`), `CaptureGeometry` (where the recorded display is, video size), `WebcamCapture` (AVCaptureSession: live preview layer, camera list and choice, frames to `WebcamWriter`, frame times on the same host clock as the screen; picture only), `CameraPermission` (status, prompt, open Settings), `MicrophoneSelection` (the device list, the choice and remembering it by ID, as pure testable logic), `MicrophoneCapture` (lists sound inputs and watches them come and go; records exactly the chosen one with AVCaptureSession, only while recording), `MicSoundRouter` (where the sound goes: the webcam file, or a `.mic.m4a` with the webcam off or as a fallback) and `MicrophonePermission`.
- `Directing/` everything behind the Directing room.
  - What you said and the cuts: `Take` (words, clicks and pointer rests become lines), `Cut` (the two shapes of video, shots, b-roll, and `CutCheck`, which checks everything from outside), `Transcriber` (speech to text on the Mac), `DirectingFile` (videos, music and the `.directing.json` file), `OwnFiles` (copies of the clips and songs you pick), `DirectingModel` (what the room shows, small edits and undo).
  - Claude: `CutPrompt` (what goes to Claude and how its answer is read), `ClaudeLink` (which Claude you use, and every question on its way there and back), `Mailbox` (the folder that the app and the extension share) and `ClaudeConnector` (runs the script for Claude Code).
  - Ready to post: `Post` (the texts, what each place takes, the links and the gaps), `PostPrompt` (the question for the texts), `PostModel` (the last step, from the button to the folder), `Markup` (headings, lists and links in an article), `Thumbnail` (draws them), `GoodFrames` (finds good moments and cuts you out), `ScreenPart` (chooses the part of the screen for a thumbnail) and `Taste` (your rules for cuts, and your wishes for texts).
  - The picture: `CutTimeline` (a cut laid out in time, the titles and the captions), `Stage` (where the screen, your face and the captions sit, and the zoom maths), `Look` (fonts, colours and styles), `Lettering` (setting type), `Signs` (titles, chapters and your name), `Graphics` (the drawn pictures) and `FrameRenderer` (draws every frame, for the preview and the export alike).
  - The sound: `Bed` (the music that comes with the app), `Soundtrack` (how loud the music is at every moment, and the soft sounds) and `CutAssembler` (a cut as something that plays, and the export).
- `Input/` `InputLogger` (AppKit global + local mouse monitors; no keyboard, no Input Monitoring) and `CursorLog` (the `.cursor.json` format).
- `Files/` everything written to disk: `Project` (a project and its folders: making, naming, moving, throwing away and tidying up, and `ProjectContents`, what is in it), `WorkFolder` (the folder with your projects, the bookmark, and `Drive`: how much room there is and what kind of drive it is), `PostFolder` (the folder with everything to post a video), `WordFile` (makes a Word document, without anybody else's code), `Rescue` (what is saved after a crash, a full drive or an unplugged drive), `RecordingWriter` (screen frames → `.mov`, from Start to Stop even when the screen stays still), `WebcamWriter` (camera frames and, with a microphone, its sound → `.webcam.mov`, one writing session on one timeline; remembers the host time of its first frame; copes with either side dropping out), `WebcamMetadata` (`WebcamBubbleSettings`, the `WebcamLayout` maths, the `WebcamSync` rule, `WebcamAudioInfo` and `WebcamTrackInfo`, the `.webcam.json` format), `MicWriter` (microphone sound → `.mic.m4a` when the webcam is off, remembers the host time of its first sample), `MicMetadata` (`MicTrackInfo`, the `.mic.json` format), `RecordingOutputs` (the list of files per recording) and `RecordingFiles` (owner-only folder and files, `.partial.mov` / `.partial.m4a` names and finishing them, clean-up at launch, never writing through links, and `JSONFileLimit`: cursor log and `.directing.json` up to 50 MB, other JSON up to 5 MB).
- `UI/` the window: `Theme` (colours, type and thin lines), `Controls` (buttons, switches, sliders and choices), `ProjectsView` and `ProjectsModel` (the Projects room), `RecordingPicture` (the small pictures in the lists), `DirectingView` (the list of recordings, and what are we making), `DirectingDesk` (the player, the tabs, the script and the map), `DirectingPanels` (Notes, Moment, Pictures and Style), `PostDesk` (everything to post a video: the thumbnail, and short steps for each place), `SettingsView` (connecting your Claude, checking it and starting from scratch, whether this Mac can turn speech into text, and who makes the app), `ClaudeCards` (what the rooms show about your Claude, what you will see in Claude, and what to do while you wait), `RecorderView` (preview, button, what gets recorded, **Recording saved** card), `RecorderModel`, `CapturePreviewView`, `WebcamBubbleView` (the live bubble on the preview).
- `claude-extension/` the extension for the Claude app: `server.js` (the two tools), `manifest.json` (what Claude shows about it), `answer-schema.json` (the shape of an answer, the same as `CutPrompt.schema`) and `icon.png`.
- `scripts/` `make-app.sh` (build, icon, signing, and the app for other people), `make-certificate.sh` (what it signs with, once), `connect-claude.sh` (connects the user's Claude Code, run by the user), `make-dmg.sh` (the downloadable installer, the same app as a `.zip`, and their checksums), `check-private.sh` (nothing personal in it, or in the code), `check-hidden.sh` (nothing in it that people aren't told about), the app's `Info.plist` and `CaptureOnly.entitlements` (App Sandbox, Movies folder, camera, microphone and what you pick yourself).
- `assets/AppIcon-1024.png` the app icon; `assets/music/` and `assets/sounds/` the music and soft sounds, made from scratch by `scripts/make-music.py`; `assets/installer/` the installer window (background, links and `window-layout`) and the install guide; `design/` the scripts that draw them, and the photos of the made-up person in the pictures of the app (design source only, not needed to build).
- `docs/RECORDING-FILES.md` the files per recording and how to sync them; `docs/LOCAL-SIGNING.md` the certificate that keeps the permissions, and how to make one; `docs/DISTRIBUTION.md` the installer, Apple signing and where to host the download.

