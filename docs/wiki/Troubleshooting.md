# Troubleshooting

Start with the note in the app window, if there is one. It usually names the problem and the fix.

## Installing

### macOS won't open Clipo

That is normal the first time, because Apple hasn't checked it. Press **Done**. Open **System Settings > Privacy & Security**, scroll down to **Security** and press **Open Anyway**. That button only stays for about an hour. Is it gone? Double-click Clipo again, and it is back.

### macOS says that the installer was not opened

Press **Done**. Allow the installer the same way, and open it once more. After that, macOS asks you the same for Clipo itself.

### macOS says that Clipo or the installer is damaged

Something went wrong on the way. Throw it in the Bin and download it again. Does macOS say the same again? Then take the `.zip` file, [next to the installer](https://github.com/benno-v/clipo/releases/latest). It has the same app in it. Double-click that file, and drag Clipo onto **Applications** in Finder.

### Clipo says that I should put it in Applications first

You opened the copy in the window that Clipo came in. Drag it onto **Applications**, close that window, and open Clipo from Applications.

### macOS says that Clipo differs from previously opened versions

You had another version of Clipo on this Mac. That is fine, so open it.

## Projects

### It says my folder isn't there

The app can't get to the folder with your projects. Most of the time its drive isn't connected.

- Connect the drive and press **Try again**.
- Did you move or rename the folder in Finder? Press **Choose a folder** and pick it again.
- **Use the one in Movies** takes you back to the folder that the app started with. Your projects stay where they are.

### One of my projects is missing

- Look at the line next to **Folder**. The app only shows projects in that folder.
- Did you move the project in Finder? Put it back, or choose the folder it is in now.
- The app only shows folders that it made itself. It knows them by a small hidden file, `.project.json`. A copy without that file is left alone.

### I threw something away by mistake

Open the Bin in Finder. Press **Control**, click the item and pick **Put Back**. Then go back to the app. If there is no **Put Back**, drag the item to where it was.

### There is little room, also after I threw things away

The room is only free once you empty the Bin.

### It won't start a recording because there is too little room

A recording needs at least 2 GB. Throw something away and empty the Bin, or work from a folder on another drive. [Projects and files](Projects-and-Files.md) shows how.

### The app or my Mac stopped during a recording

Open the app again. All but the last ten seconds or so comes back by itself, in the same project. The pointer is missing in that recording. If the recording was on a drive that came loose, connect the drive first.

## Recording

### The card "Let Clipo see your screen" keeps coming back

- Check **System Settings > Privacy & Security > Screen & System Audio Recording**. Clipo must be switched on.
- **Quit with Command and Q, then open the app again.** This step is easy to miss, and macOS needs it.
- Still stuck? Then that switch belongs to an earlier Clipo. Click Clipo in the list and press **−**. Then press **+**, and pick Clipo in **Applications**. [Permissions](Permissions.md) says why.

### It says the app is already open

Another copy is running, maybe an older one that is still called **Capture Only**. Two copies at once could spoil a recording, so only one can be open.

- Go to the other copy. When it isn't recording, press **Command and Q**.
- Open Clipo again.
- Delete the old copy, so this doesn't come back. Your recordings and settings stay.

### macOS asks about "the private window picker"

Press **Allow**, or **Allow For One Month** on an early macOS 15. macOS 15 and later ask this for apps that record the whole screen, and ask it again now and then. [Permissions](Permissions.md) says more about it.

### macOS asks for permissions after every rebuild

There is no certificate for it in your keychain. Run `./scripts/make-certificate.sh` once, and build the app again. [The certificate](https://github.com/benno-v/clipo/blob/main/docs/LOCAL-SIGNING.md) says more.

### The webcam doesn't appear

- Make sure **Record my face** is switched on. It is off every time the app starts.
- Check **System Settings > Privacy & Security > Camera**.
- Close other apps that may be using the camera, such as Zoom, Teams or FaceTime.
- If you have more than one camera, pick the right one under **Camera**.

### My microphone isn't listed, or shows Off

- Plug it in and click the **↻** button next to the menu.
- For a wireless kit such as a Rode Wireless GO II, connect the **receiver** to the Mac by USB.
- If the remembered microphone is missing at launch, the app shows **Off** with a note. It never swaps to another mic by itself. Plug yours back in and it is picked again.

### The recording has no sound

- The screen `.mov` never has sound. Check the `.webcam.mov`, or the `.mic.m4a` if the webcam was off.
- Make sure a microphone was chosen, not **Off**.
- Check **System Settings > Privacy & Security > Microphone**.

### My microphone shows Off after an update

Since the App Sandbox arrived, the app keeps its settings in a new place. Pick your microphone once more and it is remembered from then on.

### The second monitor isn't in the Screen menu

The **Screen** menu only appears with more than one display connected. Unplug and replug the monitor and the list refreshes by itself. Mirrored displays are listed once.

### My face and the screen don't match in an older recording

Version 1.0 only started the screen video at the first change on the screen. If nothing changed for more than ten seconds after you pressed **Start**, it lost track of where the webcam belongs. Version 1.1 starts the screen video straight away. An older recording like that has to be lined up by hand in an editor, or recorded again.

## Directing

### Is my Claude connected?

Press the gear at the top, next to **Direct**. **Settings** shows which Claude Clipo uses and when it last answered. Press **Check it now** to try it with one small question. Does it say **No answer**? Then the yellow note under the button says why.

To connect it again from the first step, press **Start from scratch**. Clipo only forgets which Claude you use. Your projects, recordings and cuts stay.

### Nothing happens when I press Add Clipo to Claude

- Quit the Claude app and open it again. Check that you are signed in. Then press **Open it again** in Clipo.
- In Claude, open **Settings**, then **Desktop app**, and look for **Extensions**. Isn't it there? Then the people who manage your Claude at work have switched extensions off. Press **Use copy and paste** in Clipo.

### Claude shows a red caution

It says "Use caution before running this prompt. Malicious content could trick Claude into attempting harmful actions or sharing your data." That is normal. Claude shows it for every line that another app filled in. Clipo shows you what its line says. Is it the same one? Then press **Return**. Is it another one? Then don't, and press **Stop** in Clipo.

### I can't find the line in Claude any more

Go back to Clipo and press **Open Claude again**. A new chat opens with the same line. An empty chat that is left over does nothing.

### Claude says it can't find Clipo

1. In Clipo, press **Open Claude again** and press **Return** in the new chat. Claude may still have been starting up.
2. In Claude, open **Settings**, then **Desktop app**, and press **Manage** next to **Extensions**. Clipo has to be in that list and switched on.
3. Isn't it in the list? In Clipo, press **Stop**. Open **Settings**, press **Add it again**, and press **Install** in Claude.
4. It is in the list, but Claude still can't find it? In the chat, press **+** and look for Clipo there. It has to be on.
5. Still nothing? Quit Claude, open it again and go back to step 1.

### Claude says that Clipo isn't waiting for anything

The question was taken back, because you pressed **Stop** or quit Clipo. Press the button in Clipo again, such as **Make the next cut**. It opens a new chat.

### I pressed Return in Claude, but no cut comes in

- Look at the chat in Claude. It may be asking if it may use Clipo, also at the end, when the cut is ready. Choose **Always allow**.
- Did Claude write its answer in the chat? Type "Hand in your answer to Clipo".
- Has your Claude plan reached its limit? Claude says so in the chat. Press **Stop** in Clipo and ask again later. Your cut and your notes are still there.

### It says that Claude still uses the add-on of an earlier Clipo

Version 2.5 came with a new add-on, because Claude can now write texts too. In Clipo, open **Settings** and press **Open it in Claude**. In Claude, press **Install**, or **Update** if it says that. Then ask again.

Does nothing open in Claude? Then remove Clipo from Claude first: **Settings**, **Desktop app**, **Manage** next to **Extensions**. Quit Claude, open it again, and press **Open it again** in Clipo.

### It says there is no answer in what I pasted

- Copy the whole answer in Claude. The copy button under it does that.
- Does the answer stop halfway? Type "Write the whole answer again" in Claude, and copy that one.
- Is it the answer to an earlier question? The app says so. Copy the newest one.
- Does it say there is nothing to paste? Copy the whole answer in Claude once more. If macOS asks whether Clipo may paste, allow it.

### Claude Code didn't answer

This is only for people who connected Claude Code from the source code.

- Read the end of the message. It gives the reason that Claude Code gave.
- Open Terminal, type `claude` and check that you are signed in and that your plan has something left.
- If you moved or reinstalled Claude Code, run `./scripts/connect-claude.sh` once more.
- Press **Check it now** in **Settings** to see if it answers again.
- Nothing is lost. Your cut and your notes are still there, so press the button again.

### Your voice says "Not ready yet"

This is in **Settings**. It means that your Mac can't turn speech into text yet, and directing needs that. Clipo says what is missing:

- **Dictation is off.** That is normal on a new Mac. Press **Open System Settings**, scroll down to **Dictation** and switch it on. Press **Enable** if macOS asks whether you are sure. Clipo sees by itself when it is done.
- **Clipo isn't allowed to turn speech into text.** Press **Open System Settings** and turn on Clipo.
- **The English part isn't there.** Under **Dictation**, press **Edit** next to **Languages** and add **English (United States)**. Give macOS a few minutes to download it.
- **macOS doesn't answer yet.** That can happen right after you switch on Dictation. Give it a few minutes. If it stays like that, restart your Mac.

Does it stay like that on a Mac with an Intel chip? Then you can record there, and direct on a Mac with an Apple chip. Copy the folder of your project from **Movies > Clipo** to that Mac.

### It says the recording can't be directed

- **No voice in it.** Claude edits from what you say. Pick a microphone and record again.
- **No words were heard.** Play the `.webcam.mov` in QuickTime. If you can't hear yourself, the wrong microphone was picked.
- **Dictation is off, or Clipo isn't allowed yet.** Press **Open System Settings** there, change it, and press **Try again**. Your recording is safe.

### A caption is wrong

Pause there, open **Moment** and change the word. You can also say it in a note, for example "it should say Cowork in the captions", and press **Make the next cut**. The fix applies to every cut of that recording.

### The cut isn't what I meant

- Say what you want to see or hear, and where. "Start with the result" works better than "make it better".
- Pause the video on the moment you mean and press **This drags** or **Keep this**.
- Go back to an older cut by clicking its number, and direct from there.

### I changed something by hand and want it back

Press **Undo** at the top, or **Command and Z**. Every cut is also kept, so you can go back to an older one with the numbers under the video.

### My finished video is missing a shot

- A shot marked **You film it** needs a clip. Film it, open **Pictures** and press **Add your clip**. Until then the video shows your normal picture there.
- A clip that you threw away can't be shown. Add it again.

### The app doesn't take my clip or song

- Clips can be `.mov`, `.mp4` or `.m4v` files. Music can be `.mp3`, `.m4a`, `.wav`, `.aif`, `.aiff`, `.aac`, `.caf` or `.flac` files.
- Songs from Apple Music and other streaming services are protected and can't be used.
- Drop the file itself, not a link to it.

### I can't hear the music

- Pick a piece under **Style** and turn up **Loudness**.
- Music goes down by itself while you talk. It comes up again in the pauses.

### The folder isn't where the app put it

You moved the folder under **Ready to post**, or gave it another name in Finder. Then it is yours, and Clipo leaves it alone. Press **Make it again** to get a new one that follows your changes.

### There is only a link on Substack where my video should be

Cut that link in the editor on Substack and paste it once more, by itself on an empty line. [Substack then shows the video](https://on.substack.com/p/how-to-use-the-substack-editor).

### YouTube doesn't take my thumbnail

YouTube only takes your own picture when your account is verified. [You do that once, with a code on your phone](https://support.google.com/youtube/answer/171664?hl=en).

### The button for YouTube chapters isn't there

YouTube wants at least three chapters of ten seconds or more. The button shows as soon as your chapters fit that. Ask Claude for them in a note, or type a name under **Moment** where a new part starts.

## Other editors

### Sound and picture seem out of sync in my editor

- Take the sound from the `.webcam.mov`, where it is already in sync with your face.
- Apply the `offset` from `.webcam.json` to line the webcam up with the screen. See [Editing your recordings](Editing-Your-Recordings.md).
- Use the clap at the start of the take to check.

## Building it yourself

### The build script fails

- Run `xcode-select --install` to make sure the Command Line Tools are installed.
- You need Command Line Tools or Xcode **version 26 or later**, and those [need macOS 15.6 or later](https://developer.apple.com/xcode/system-requirements). To check yours, run `swift --version`. It has to say Swift 6.2 or later.
- Run `swift build` on its own to see the exact error.

## Still stuck?

Open an issue on [GitHub](https://github.com/benno-v/clipo/issues). Include your macOS version and what the note in the app says. Don't attach a recording or a `.directing.json`, because they hold what you said and showed.
