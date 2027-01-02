# Installation

Clipo runs on **macOS 14 Sonoma or later**, on Macs with an Apple chip and on Macs with an Intel chip. To check yours, open the Apple menu and pick **About This Mac**.

There are two ways to install it:

- **From the installer.** Open `Clipo-2.5.dmg` and drag the app into Applications. See [Install from the DMG](#install-from-the-dmg) below.
- **From source.** Build it yourself. It takes about five minutes and you only type a few commands.

## What you need

- A Mac with **macOS 14 or later**. It can have an Apple chip or an Intel chip, see [Macs with an Intel chip](#macs-with-an-intel-chip) below.
- To build it yourself: the **Xcode Command Line Tools**, version 26 or later. They are free from Apple, and [they need macOS 15.6 or later](https://developer.apple.com/xcode/system-requirements). Full Xcode also works. The build needs about 500 MB of free disk space.
- To direct your recordings: **your own Claude**. The Claude app is the easiest, and Claude in your browser works too. See [Connect your Claude](#connect-your-claude) below.

## Install from the DMG

1. [Download `Clipo-2.5.dmg`](https://github.com/benno-v/clipo/releases/download/v2.5/Clipo-2.5.dmg) and open it. Drag **Clipo** onto **Applications** and close that window.
2. Open Clipo from **Applications**. macOS stops it the first time, because Apple hasn't checked it. That takes a paid certificate, and Clipo has none. Press **Done**.
3. Open **System Settings > Privacy & Security**, scroll down to **Security** and press **Open Anyway**. Press it once more, and type the password of your Mac.

You do this once. [Installing Clipo](https://github.com/benno-v/clipo/blob/main/docs/INSTALL.md) has every step up to your first video, and the installer has them with a picture of every window, as **How to install**.

### Macs with an Intel chip

These are new in version 2.4. It was tried on one with macOS 15, up to a finished video. That was a virtual Mac, so one with its own camera and microphone still has to be tried. Two things are good to know:

- **Turning your voice into text takes longer.** Count on about as long as the recording itself.
- **Dictation has to be on**, the same as on every Mac with macOS 14 or 15. **Settings** in Clipo checks it under **Your voice**, and opens the right place.

Does **Your voice** stay on **Not ready yet**? Then copy the folder of your project from **Movies > Clipo** to a Mac with an Apple chip, and direct it there.

To make the installer yourself, follow the build steps below, then run `./scripts/make-dmg.sh`. Signing and hosting are covered in [Distribution](https://github.com/benno-v/clipo/blob/main/docs/DISTRIBUTION.md).

## Build from source

### Step 1. Install the Command Line Tools

1. Open **Terminal**. Press **Cmd+Space**, type `Terminal` and press **Return**.
2. Type this and press **Return**:

   ```sh
   xcode-select --install
   ```

3. A window appears. Click **Install** and wait for it to finish.

If it says the tools are already installed, you can skip ahead.

### Step 2. Download the code

In Terminal, run:

```sh
git clone https://github.com/benno-v/clipo.git
cd clipo
```

### Step 3. Build the app

```sh
./scripts/make-app.sh
```

The script does three things:

1. Compiles the code with `swift build -c release`.
2. Wraps it into a real Mac app at `build/Clipo.app`.
3. Signs it with Apple's **hardened runtime** and the **App Sandbox**, then checks the signature.

Near the end it prints **App Sandbox and hardened runtime: on** and **Done**. If you also see a **WARNING: signing ad-hoc** line, the app still works. See step 5 for why you may want to fix it.

### Step 4. Open the app

```sh
open "build/Clipo.app"
```

You can drag `build/Clipo.app` into your **Applications** folder if you like. Then allow the permissions, as described in [Permissions](Permissions.md).

### Step 5. Keep your permissions between builds

This step is optional but saves a lot of clicking.

Without a signing certificate, every rebuild looks like a new app to macOS. It then asks for Screen Recording, Camera and Microphone permission all over again.

The fix is a free certificate that lives only in your own keychain. You make it once:

```sh
./scripts/make-certificate.sh
```

Then build the app again. [The certificate](https://github.com/benno-v/clipo/blob/main/docs/LOCAL-SIGNING.md) says what you see the first time.

## Connect your Claude

Recording works without this. The **Direct** side needs it, because Claude does the editing. Clipo has no Claude of its own. It works with the one you already use, and you connect it once on each Mac.

1. In Clipo, press the gear at the top, next to **Direct**. That opens **Settings**.
2. Press **Add Clipo to Claude**. The Claude app opens and shows what it is about to add.
3. In Claude, press **Install** and confirm.
4. Go back to Clipo and press **Done**. Is that button already gone? Then Clipo has seen it by itself.
5. Press **Check it now**, then **Open Claude**. Claude opens with one line filled in, and a caution above it. The caution is normal. Claude shows it whenever another app fills in a line for you. Clipo shows you the line before Claude opens, so check that it is the same and press **Return**.
6. Does Claude ask if it may use Clipo? Choose **Always allow**. Go back to Clipo. It says **Connected**.

Don't you have the Claude app, or would you rather add nothing? Press **Use copy and paste** in the same list. [Directing a recording](Directing-a-Recording.md) explains both ways.

### With Claude Code

This is only for people who build the app themselves and use Claude Code already. It answers without opening a chat, and all of its tools are switched off.

1. In the project folder, run `./scripts/connect-claude.sh`.
2. Wait for **Done. Claude is ready.**
3. Did you pick another way before? In Clipo, open **Settings** and press **Use Claude Code**.

To disconnect it, run `./scripts/connect-claude.sh --remove`.

## Updating

**With the installer.** Quit Clipo, open [the newest `.dmg`](https://github.com/benno-v/clipo/releases/latest) and drag Clipo onto **Applications** again. Press **Replace**. macOS makes you allow it once more, and your permissions stay. [Getting a newer version](https://github.com/benno-v/clipo/blob/main/docs/INSTALL.md#getting-a-newer-version) has the steps.

**The add-on in Claude.** Sometimes a newer Clipo comes with a newer add-on, as in version 2.5. Clipo sees that and says so in **Settings**. Press **Open it in Claude** there, and then **Install** in Claude, or **Update** if it says that.

**From source.** Quit Clipo first. Then run:

```sh
cd clipo
git pull
./scripts/make-app.sh
```

If the app is still open, the script stops and says so. That way it never cuts off a recording.

If you still have a **Capture Only** app in Applications, that is this app under its old name. Quit it and delete it. Your recordings and settings stay.

## Uninstalling

1. Quit Clipo.
2. Did you add Clipo to the Claude app? In Claude, open **Settings**, then **Desktop app**, and press **Manage** next to **Extensions**. Remove Clipo there. If you connected Claude Code, run `./scripts/connect-claude.sh --remove`.
3. Delete `Clipo.app`.
4. Optional: remove it from **System Settings > Privacy & Security** under Screen Recording, Camera, Microphone and Speech Recognition.

Your projects stay in **Movies > Clipo**, or in the folder that you chose. Older recordings stay in **Movies > CaptureOnly**. Remove them yourself if you no longer need them.

One tiny hidden folder stays in Movies too, called `.clipo-claude`. Your words are only in it while Claude is at work. After a crash they go when you open Clipo again. To see it in Finder, open **Movies** and press **Command, Shift and the full stop**.
