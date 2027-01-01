# Permissions

Clipo asks for macOS permissions only when it needs them.

| Permission | When it's asked | Required? |
|---|---|---|
| **Screen Recording** | The first time you go to **Record** | Yes |
| **Camera** | The first time you switch on **Record my face** | Only for your face |
| **Microphone** | The first time you pick a microphone, check your voice or direct a recording | Only for sound |
| **Speech Recognition** | On some Macs, the first time you direct a recording | Only for directing |

Dropping a clip or a song on the window asks for nothing. macOS lets the app reach just that file, because you picked it. The app copies it and leaves the original as it is.

Choosing another folder for your projects works the same way. macOS lets the app into that folder because you picked it, and into no other. When you go back to the folder in Movies, the app forgets it.

It never asks for **Input Monitoring** or **Accessibility**. Mouse moves and clicks need neither, and the keyboard is never watched.

## Screen Recording

The app shows a card called **Let Clipo see your screen** until this is done.

1. Press **Ask for permission**. macOS shows a question. Choose **Open System Settings**.
2. Turn on **Clipo** in the list. On newer macOS versions the list is called **Screen & System Audio Recording**. If the app isn't there, press **+** and pick it.
3. Say yes when macOS offers to quit and reopen the app. If it doesn't, press **Command and Q**, then open the app again. macOS only applies the permission after a restart of the app.

### macOS asks about "the private window picker"

Since macOS 15 there can be a second question. It says that Clipo "is requesting to bypass the system private window picker and directly access your screen and audio". Press **Allow**. An early macOS 15 calls that button **Allow For One Month**. macOS shows it for apps that record the whole screen, and [asks it again now and then](https://www.macrumors.com/2024/10/07/apple-screen-recording-popup-update/), less often for an app that you use a lot.

It also names the sound of your Mac, because macOS has one permission for both. Clipo never records that sound, only the microphone that you pick.

## Camera

The webcam is off every time the app starts. When you first switch it on, macOS asks **"Clipo would like to access the camera"**. Click **Allow**.

If you clicked **Don't Allow** by mistake, the app shows a note with an **Open System Settings** button. Turn on Clipo there, then quit and reopen.

Screen recording keeps working without the camera, in every case.

## Microphone

The microphone is **Off** until you pick one. Seeing the list of microphones needs no permission. When you first pick one, macOS asks **"Clipo would like to access the microphone"**. Click **Allow**.

Have you never picked one, and do you check your voice in **Settings** or direct a recording? Then the question comes there. Some headphones can record as well as play, and with those macOS wants your answer before Clipo plays or reads any sound.

If it is refused, the app shows a note with an **Open System Settings** button. Your recording still works, but without sound it can't be directed.

The microphone only runs while you're recording, so the orange microphone dot in the menu bar only shows then.

## Speech Recognition

To direct a recording, your Mac turns your voice into words by itself. The sound isn't sent to Apple or to anyone else.

- **macOS 26 and later:** often no question at all. The app uses the speech engine that is already on your Mac.
- **macOS 14 and 15, or when that engine isn't ready:** macOS asks once for **Speech Recognition**, and then for the microphone if you haven't picked one yet. Click **Allow** both times. **Dictation** has to be on as well, in **System Settings > Keyboard**, because without it macOS turns no speech into text for any app.

You can do this before your first recording. **Settings** in Clipo has **Check it now** under **Your voice**, and it says what is still missing.

**Why does macOS say that speech is sent to Apple?** It uses the same words for every app. Clipo asks macOS each time to do it on this Mac only, and stops when that isn't possible. Do you use Dictation yourself as well, to type with your voice? That is a part of macOS, with [its own rules](https://support.apple.com/guide/mac-help/use-dictation-mh40584/mac).

## After an update

Your permissions stay. Every version of Clipo is signed with the same certificate since 1 January 2027, and that is how macOS knows that it is the same app.

**Is Clipo on in the list, but does it still ask to see your screen?** Then that switch belongs to a Clipo that was signed in another way, such as one from before that day or one that you built yourself. Turning it off and on doesn't help.

1. Open **System Settings > Privacy & Security > Screen & System Audio Recording**.
2. Click **Clipo** in the list, and press **−** under it.
3. Press **+**, and pick Clipo in **Applications**.
4. Press **Quit & Reopen**.

For the camera and the microphone, macOS asks again by itself. Press **Allow**.

Do you build the app yourself, and does macOS ask after every rebuild? Run `./scripts/make-certificate.sh` once, and the permissions stay. [The certificate](https://github.com/benno-v/clipo/blob/main/docs/LOCAL-SIGNING.md) says more.

## Coming from Capture Only

Until version 2 this app was called Capture Only. On the inside it still is, so macOS keeps the permissions you gave it. If macOS does ask again, allow each one once more.
