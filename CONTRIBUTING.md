# Help to make Clipo better

I built Clipo fully with AI, and I find it very useful. You are welcome to help make it better, also when you're not a developer.

Benjamin Vermeulen

## Four ways to help

- **Say what doesn't work, or what you miss.** [Open an issue](../../issues/new/choose) and say it the way you would to a person. What did you do, what did you expect, and what happened?
- **Try it on a Mac that nobody has tried yet.** Two are missing: one with macOS 14, and one with an Intel chip and its own camera and microphone. [Installing Clipo](docs/INSTALL.md) has every step.
- **Make the words clearer.** Where did you stop, or have to guess? The guides are plain text files in [docs](docs), and you can change them on this website.
- **Build something.** The [Roadmap](docs/wiki/Roadmap.md) has ideas. For anything big, open an issue first, so you don't build something that doesn't fit.

Everybody can read an issue. So don't attach a recording or a `.directing.json` file. They hold your screen, your face and your words.

Did you find a **security problem**? Then don't open an issue. [SECURITY.md](SECURITY.md) says how to tell it in private.

## Change it with AI

You can change Clipo the way it was built: say what you want, and let AI write it. Open the project folder in [Claude Code](https://code.claude.com/docs/en/overview), or in another tool that writes code. The rules of the project are in [CLAUDE.md](CLAUDE.md). Claude Code reads them by itself. Tell another tool to read them first.

You need:

- A Mac with **Xcode**, version 26 or later. It is free. The newest one needs an Apple chip and macOS 26.6. [Apple's list](https://developer.apple.com/support/xcode/) shows which one runs on an older Mac, from macOS 15.6. Open it once after you installed it.
- A free GitHub account.

Then:

1. **Make your own copy.** Press **Fork** at the top of this page on GitHub. In your copy, press **Code** and copy the address.
2. **Get it on your Mac.** Open **Terminal**, type `git clone`, a space and that address, and press Return. Then type `cd`, a space and the name of the folder that you got, and press Return again.
3. **Change one thing at a time.** That is easier to look at, and easier to undo.
4. **Check that everything still works.** The tests use no camera, no microphone and none of your own recordings.

   ```sh
   swift build
   swift test
   ```

   Does it say that it can't find XCTest? Then your Mac still uses Apple's smaller tools. Type `sudo xcode-select --switch /Applications/Xcode.app` once, and try again.

5. **Try it in the real app.** This makes it and opens it. Quit any other Clipo first.

   ```sh
   ./scripts/make-app.sh
   open "build/Clipo.app"
   ```

6. **Send it in.** Push it to your copy and open a **pull request** on GitHub. Claude Code can do both when you ask it. Say what it changes for somebody who uses Clipo, and how you tried it.

Git writes your name and your e-mail address under every change, and everybody can read those. GitHub has an address for you that keeps yours private. You find it there under **Settings > Emails**.

Did something go wrong, or do you want to know how it all fits together? [Development](docs/DEVELOPMENT.md) explains the code, the tests and the packing.

## What has to stay

People let Clipo see their screen and their face, and hear their voice. So a change can't break these promises:

- **No internet.** The app and its add-on never connect to anything, and they count nothing.
- **Five permissions and no more.** They are in `scripts/CaptureOnly.entitlements`.
- **No code from somebody else.** The app only uses what comes with macOS, and the add-on only what comes with Claude. Do you really need more? Ask in an issue first.
- **A recording never changes.** A cut or a video is always a new file, and only you can open it.
- **Nothing is thrown away without your yes.** And then it goes to the Bin first.
- **Only text goes to Claude,** and only when you press a button. Every answer is checked before it is used.
- **You direct, Claude edits.** There is no timeline, and the small edits by hand stay small.
- **Plain language.** The app says what is about to happen, what went wrong and what to do next.

The tests watch over most of these. Never switch one off to get your change through.

## What happens then

Benjamin looks at what comes in and decides what goes into Clipo. That can take a while, and not every idea fits.

What you add comes under the same [MIT licence](LICENSE) as the rest. Leave out anything that you may not share, such as code, music or pictures of somebody else. And be kind to each other.
