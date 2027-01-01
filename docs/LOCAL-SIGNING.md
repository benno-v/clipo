# The certificate that signs Clipo

This page is about keeping the app's permissions (Screen Recording, Camera and Microphone) when there is a new version. For what the app does, see the [README](../README.md) and [RECORDING-FILES.md](RECORDING-FILES.md).

## Why

Every permission that you give an app belongs to its signature. When there is a new version, macOS looks at that [to see if it is the same app](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

- **With a certificate**, two versions have the same signature when they are signed with the same one. The permissions stay.
- **Without one**, which is called **ad-hoc**, every version is a new app to macOS. It asks for everything again. Worse, the switch of the old version stays in the list for your screen. It is on, it does nothing for the new one, and turning it off and on doesn't help. Ben ran into that on 1 January 2027, when the first download took the place of an earlier Clipo.

So all of Ben's copies are signed with one certificate, **Clipo Signing**: the installer and the app on Ben's own Mac. It is free and made on that Mac. It has no name, e-mail address or account in it, and it is good for 20 years.

Apple doesn't know this certificate. So macOS still stops a download the first time, and people press **Open Anyway**. Only a paid one from Apple changes that (see [DISTRIBUTION.md](DISTRIBUTION.md)). For keeping the permissions, [a certificate that you make yourself is enough](https://developer.apple.com/library/archive/technotes/tn2206/_index.html), also on somebody else's Mac.

## Do you build Clipo yourself?

Then you can have a certificate of your own. You make it once:

```sh
cd ~/clipo        # the project folder
./scripts/make-certificate.sh
```

It puts **Clipo Signing** in your keychain. From then on `./scripts/make-app.sh` signs with it, and says **Signing with your own Clipo Signing**.

- The first time, macOS may ask: **"codesign wants to sign using key "Clipo Signing" in your keychain"**. Type the password of your Mac and press **Always Allow**. From then on, everything that runs codesign in your account can sign with it. Do you want to say yes each time? Then press **Allow**. It asks once for each chip.
- Your first app with the certificate is a new app to macOS. So it asks for the permissions one last time. Do the steps under "The switch is on, but Clipo keeps asking" first.

Your certificate has the same name as Ben's, and another number. macOS looks at the number. So your copy is another app to macOS than the download, and you have to allow it again when you go from one to the other.

To see what an app is signed with, look at the line that starts with `designated =>`:

```sh
codesign -d -r- "build/Clipo.app"
```

It should name `certificate leaf` and a number. Does it say `cdhash`? Then it was signed ad-hoc.

## Ben's certificate

`make-app.sh` has the number of Ben's certificate in it, and the app for other people is only made with that one. Everybody who has Clipo gave their permissions to that number.

**Keep the key to yourself.** A certificate has a secret part, the key. Whoever has it can make an app that macOS takes for Clipo, with all of its permissions. So it stays in the keychain, it never goes in the project folder, and nobody else gets it. Git leaves such files out, and `check-private.sh --code` stops for them.

**Make a copy of it**, for when this Mac breaks. Without the key there has to be a new certificate, and then everybody who updates has to allow everything again.

1. Press Command and the space bar, type `Keychain Access` and press **Return**. Does macOS suggest the Passwords app instead? Pick **Open Keychain Access**.
2. On the left, pick **login**. At the top, pick **My Certificates**. Then click **Clipo Signing**.
3. In the menu bar, pick [**File > Export Items**](https://support.apple.com/guide/keychain-access/kyca35961/mac).
4. Next to **File Format**, pick **Personal Information Exchange (.p12)**. Save the file outside the project folder, such as on a USB stick.
5. Make up a password for that file, and keep it in your password manager. After that macOS asks for the password of your Mac, because the key leaves the keychain.

**On a new Mac**, double-click that file and type its password. Then **Clipo Signing** is in the keychain there too. Did you move everything to the new Mac with Migration Assistant? Then it is there already.

## The switch is on, but Clipo keeps asking

Then the switch belongs to a Clipo that was signed in another way.

1. Open **System Settings > Privacy & Security > Screen & System Audio Recording**. On an older macOS it is called **Screen Recording**.
2. Click **Clipo** in the list, and press the minus button under it. Type the password of your Mac if macOS asks.
3. Press the plus button, and pick Clipo again.
4. Press **Quit & Reopen**.

For the camera and the microphone, macOS asks again by itself. Press **Allow**.

Does it still act strangely? These commands take away what macOS remembers about Clipo, and nothing else. Then open the app and allow it again:

```sh
tccutil reset ScreenCapture com.benvermeulen.CaptureOnly
tccutil reset Camera com.benvermeulen.CaptureOnly
tccutil reset Microphone com.benvermeulen.CaptureOnly
```

## Old entries in the list

Earlier test versions may still be in the list for your screen: **Terminal** (from `swift run`), or **ScreenStudioLite**, which is what this app was called at first. You can take those off with the minus button too. Without Terminal in the list, Terminal itself can't record the screen any more. Clipo still can.

## The certificate from before version 2.4

Until then Ben's own app was signed with **Capture Only Local Signing**. macOS puts an e-mail address in a certificate that you make in Keychain Access, and every app that you sign with it carries that address. So it was never used for the installer, and now it isn't used any more. In Keychain Access you can right-click it and pick **Delete**.

## Signing with something else

```sh
CAPTURE_ONLY_SIGN_IDENTITY="Name of the certificate" ./scripts/make-app.sh
```

`CAPTURE_ONLY_SIGN_IDENTITY=-` signs without a certificate.
