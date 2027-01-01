# Sharing Clipo: installer, signing and hosting

This page explains how to turn Clipo into a download that other people can install, and the choices that come with it. Nothing here is published automatically. You decide when and where.

## What Anthropic allows

An app that works with other people's own Claude has rules, on Anthropic's page [Legal and compliance](https://code.claude.com/docs/en/legal-and-compliance) (read on 30 Dec 2026). The one that decides how Clipo connects says that developers may not "offer Claude.ai login into their own applications, or to route requests through Free, Pro, Max, or Ultra plan credentials on behalf of their users".

So a copy that you share never signs in for anyone, and never asks Claude anything by itself:

- **With the Claude app.** The person adds a small add-on. Claude calls that an extension, and it is [Anthropic's own way](https://claude.com/docs/connectors/custom/add-unlisted) to connect something on a Mac to Claude. For every question they press Return in their own Claude.
- **With copy and paste.** The person takes the question to Claude and brings the answer back.
- Everyone signs in on Anthropic's own app or website. Clipo never sees a password, key or token.
- You don't pay for, resell or pass on anybody's Claude use.

**The app for other people can't use Claude Code.** Until version 2.1, Clipo asked the Claude Code on somebody's Mac without that person sending each question. For your own videos that is ordinary use of your own plan. In an app for other people it came too close to that rule. The script for it is only in the source code now, and since version 2.4 the app for other people is built without the part that can run it.

This is how we read the public page. Anthropic hasn't looked at Clipo. Do you want to be certain, or will Clipo make money one day? Ask them through the **contact sales** link on that page.

Don't use the Claude or Anthropic name or logo in the app's name, icon or logo, or in a way that makes it look as if Anthropic made it. Saying in plain text that it works with Claude is fine.

## 1. Build the installer

```sh
cd ~/clipo
./scripts/make-dmg.sh
```

This takes a few minutes, because it builds the app twice: for Macs with an Apple chip and for Macs with an Intel chip. Both are in the same file, so nobody has to choose. Your own app in `build` is left alone, and it can stay open. No window opens while it works. Only when you have changed the version, the links or the background, Finder has to lay out the installer window again. You then see that window for a few seconds, and macOS may ask once whether Terminal may control Finder: click **OK**.

You get these files in the `build` folder:

- `Clipo-2.5.dmg`, the installer. Opening it shows a branded window: **Clipo** with an arrow to the **Applications** folder (people drag one onto the other), and below it **How to install** plus your links as clickable icons (GitHub, YouTube, Substack and so on, from `assets/installer/links.txt`).
- `Clipo-2.5.zip`, exactly the same app without that window. It is plan B, for a Mac that says that the installer is damaged. Some people report that a newer macOS does that with an installer that Apple hasn't checked.
- A `.sha256` file next to each of them, a checksum. You put this number on the download page, so anyone can check that the file was not changed on the way.

**The app in it isn't quite the same as your own.** Everything works the same, except that this one:

- runs on both kinds of Mac,
- can't start a script, so the way through Claude Code isn't in it,
- has no names of folders on your Mac in it.

So never send somebody the `Clipo.app` from your own `build` folder. Send the installer. Both are signed with the same certificate, **Clipo Signing**. So macOS knows that they are the same app, and the permissions stay when one takes the place of the other.

Nothing goes into `build` before all of this is checked. The script stops with an error unless:

- the hardened runtime is on, which stops other programs from injecting code,
- the app has exactly the five permissions in `scripts/CaptureOnly.entitlements`, and nothing more,
- it is made for both kinds of Mac, and it can't start a script,
- nothing hidden is in it. `scripts/check-hidden.sh` stops for a file that doesn't belong in the app, code from somebody else, another web address, and any way to the internet, to other programs, to passwords or to the keyboard,
- nothing about you or your Mac is in it: no e-mail address, no names of your folders or of your Mac, and not the ID of its disk. `scripts/check-private.sh` looks for that in every file of the finished installer.

**Macs with an Intel chip** are new in version 2.4. Ben's own Mac has an Apple chip, so the app from the installer was tried on an Intel Mac with macOS 15 at GitHub, from its first start up to a finished video (milestone 22 in [HISTORY.md](HISTORY.md)). The biggest surprise: on a new Mac **Dictation** is off, and then macOS 14 and 15 turn no speech into text, for any app. So Clipo checks that under **Your voice** in **Settings**, and opens the right place.

Three things still have to be tried by a person:

- Opening the downloaded installer on an Intel Mac and dragging Clipo onto Applications by hand. At GitHub a script put it there.
- An Intel Mac with its own screen, camera and microphone. The one at GitHub is a virtual one.
- macOS 14.

## 2. The signing choice

macOS checks who made an app before it opens a download. What people see depends on how the app is signed.

| | No certificate | Our own free certificate | Apple Developer ID |
|---|---|---|---|
| Used for | Nothing any more, since 1 January 2027 | The installer, and the app on your own Mac | The installer, if you want that later |
| Cost | Free | Free | US$99 per year for the Apple Developer Program |
| On someone else's Mac | Blocked at first. They open **System Settings > Privacy & Security**, press **Open Anyway** and confirm. | The same | Opens normally, after the usual "downloaded from the internet" question |
| After an update | They press **Open Anyway** again, and macOS asks for every permission again. They first have to take the old Clipo off the list for the screen. | They press **Open Anyway** again. The permissions stay. | It opens normally, and the permissions stay |
| What it needs from you | | Keep its key safe, and make a copy of it | The same, and US$99 every year |

**Decision (20 and 30 Dec 2026):** no paid certificate for now. **And on 1 January 2027:** our own free one, because every update cost people their permissions. [LOCAL-SIGNING.md](LOCAL-SIGNING.md) says what that is, and how to keep it.

Without a paid one macOS stops Clipo the first time. So the installer has every step in it, with a picture of each window, as **How to install**. That is `assets/installer/How to install.pdf`, made by `design/guide/draw-guide.js`. The same steps are in [INSTALL.md](INSTALL.md). Put them next to the download link too.

**What a paid one would change:** nobody sees that warning any more. It puts some people off, and on recent macOS versions the old right-click shortcut no longer skips it. Ben chose to go public without it, and to give everybody the steps.

### Setting up the Developer ID later (one-off)

Only after you have joined the Apple Developer Program:

1. Open **Xcode**, then **Xcode > Settings > Accounts**. Add your Apple ID.
2. Select your team, click **Manage Certificates**, click **+** and choose **Developer ID Application**.
3. On [appleid.apple.com](https://appleid.apple.com), under **Sign-In and Security > App-Specific Passwords**, make a password called `capture-only-notary`.
4. In Terminal, save it for the notary tool. Replace the parts in capitals with your own details:

   ```sh
   xcrun notarytool store-credentials capture-only-notary --apple-id YOUR@EMAIL --team-id YOURTEAMID
   ```

   Paste the app-specific password when asked. It is stored in your keychain, never in the project.
5. Build a signed and notarised installer:

   ```sh
   CAPTURE_ONLY_SIGN_IDENTITY="Developer ID Application: YOUR NAME (YOURTEAMID)" \
   CAPTURE_ONLY_NOTARY_PROFILE=capture-only-notary \
   ./scripts/make-dmg.sh
   ```

   This is the only time the build contacts the internet: it sends the installer to Apple to be checked and waits for the result, usually a few minutes.

**This costs everybody their permissions once.** To macOS, Clipo with Apple's certificate is another app than Clipo with our own. So everybody who has it by then takes it off the list for the screen and allows it again. The fewer people have it by then, the better.

## 3. Send it to a few people first

**Getting the file there**

- **AirDrop** is the easiest when the other Mac is close by.
- **Google Drive** works anywhere. Upload the file and share it with just that person. Google may warn them that it can't check the file, or that it is suspicious, because hardly anybody has downloaded it.
- **Gmail** [doesn't take a .dmg file](https://support.google.com/mail/answer/6590?hl=en), also not in a .zip.
- Send the steps along (`assets/installer/How to install.pdf`), so they can read them before they open the file.

**Trying it out like somebody new**

A second Mac is best, because nothing of Clipo is on it yet. No second Mac? Make a new account on your own Mac, under **System Settings > Users & Groups**. Then know two things:

- macOS keeps the permission to record the screen [for the whole Mac](https://github.com/yo-yo-yo-jbo/macos_tcc). Did you give it to Clipo already? Then Clipo doesn't ask for it in the new account. Take it off the list with the minus button first, if you want to see that question too.
- The app lands in the Applications folder that all accounts share. So it takes the place of your own Clipo, if that one is in there.

**What to ask them**

1. Where did you stop, or have to guess?
2. What does **Your voice** say in **Settings**: Ready, or Not ready yet?
3. Which chip and which macOS does your Mac have?
4. Did you get to a finished video?

## 4. Where the download is

**Everybody can get it (31 Dec 2026).** Nobody has to subscribe or sign up for the download. The invitation to follow along on YouTube, X or Substack goes next to the button, and never in front of it. The installer, the install guide and **Settings** in the app do the same.

**On GitHub, next to the code (1 Jan 2027).** [The page with the newest version](https://github.com/benno-v/clipo/releases/latest) has the installer, the same app as a `.zip`, and a checksum for each. The buttons in the [README](../README.md) and on [thevermeulengroup.com/clipo](https://thevermeulengroup.com/clipo) go straight to the installer there. Until that day the plan was to keep the files on the website itself.

Next to a button, say "macOS 14 Sonoma or later, with an Apple chip or an Intel chip", and link to the install steps ([INSTALL.md](INSTALL.md)), because of the Open Anyway step.

## 5. A new version on GitHub

1. Build the installer (step 1, with the Developer ID if you have it).
2. On GitHub, open [Releases](https://github.com/benno-v/clipo/releases), then **Draft a new release**.
3. Tag: `v` and the version, such as `v2.5`. Title: `Clipo 2.5`.
4. Drag in the four files from step 1.
5. In the notes, say what is new and what people need: **macOS 14 Sonoma or later, with an Apple chip or an Intel chip**. Paste the two SHA-256 numbers. Did the add-on for Claude change? Say that people have to add it again, in **Settings**. Clipo tells them too.
6. Click **Publish release**. This makes the files public.
7. Change the address of the button in the README and on the website. The version is in it twice: `https://github.com/benno-v/clipo/releases/download/v2.5/Clipo-2.5.dmg`. The older address keeps working.

## Changing the links in the installer

Edit `assets/installer/links.txt`: one line per link, `Label | https://address`. Up to six links. Only `https://` addresses are accepted, and the label must be plain letters, numbers and spaces. Then run `./scripts/make-dmg.sh` again.

## What the installer never does

- It adds nothing outside the app: no background helpers, no login items, no updater.
- The app makes no network connections of its own. Updates are manual: download the new version and replace the old app.
- It doesn't connect Claude. Each person does that themselves, inside the app, and can undo it.
- Removing it: drag **Clipo** from Applications to the Bin. Projects and recordings stay until you delete them.
