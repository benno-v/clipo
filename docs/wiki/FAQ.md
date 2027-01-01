# FAQ

## Is it really free?

Yes. Clipo is free to use and released under the MIT licence. Directing uses your own Claude. Every [Claude plan](https://claude.com/pricing) has what this needs, also the free one, which has a lower limit. Recording needs no Claude at all.

## Do I have to sign up or subscribe?

No. You need no account for Clipo, and you don't have to subscribe to anything. Do you like it? Then following Benjamin on [YouTube](https://www.youtube.com/@SIwithBen), [X](https://x.com/BenVermeulen) or [Substack](https://substack.com/@benjaminvermeulen) supports the work on it.

## Do I need Terminal or Claude Code?

No. You add Clipo to the Claude app with one button, or you use copy and paste. [Directing a recording](Directing-a-Recording.md) shows both. Claude Code is only an option for people who build the app themselves.

## Why do I have to press Return in Claude?

Because it is your Claude. The app fills in one line for you, and nothing is sent until you say so. [Anthropic's rules](https://code.claude.com/docs/en/legal-and-compliance) also say that an app from somebody else may not use your Claude plan for you.

## Why does Claude show a caution?

Because Clipo filled in the line, and not you. Claude can't know which app did that, so it always warns you to read the line first. Clipo shows you the line before Claude opens. Is it the same? Then you can press Return.

## How do I edit in it?

Mostly you don't. You watch a cut and say what you think, and Claude makes the next one. There is no timeline. For small things, such as a wrong word in a caption or a late start, you can change the moment yourself under **Moment**. See [Directing a recording](Directing-a-Recording.md).

## Can I use it without Claude?

Yes. Recording works without it. The app also shows a rough cut without the long pauses. You can change that by hand, add titles, clips and music, and make a video from it. Claude is what makes it quick.

## Can it make a wide 16:9 video?

Yes. Pick **A full-size video** when you open a recording. You fill the picture while you talk, and the screen takes over when you show something. You can cut shorts from it afterwards, or make only a short.

## Does it post my video for me?

No, because it can't reach the internet. It gets everything ready: the thumbnails, the title, the description, the tags, the posts and articles if you want them. You copy and drag those to YouTube, Substack and X yourself. [Getting ready to post](Getting-Ready-to-Post.md) shows how.

## Do the texts sound like me?

Claude goes by what you say in the video. For more of your own voice, paste your rules for writing, or a piece that you wrote yourself, under **Your way** and **How you write**. Say what you think of a text, and Claude changes it. Do read everything before you post it.

## Can I add my own clips and music?

Yes. Drop a video or a song on the window. The app makes its own copy and never changes the original. Three pieces of music come with the app. They were made for it, so nobody can claim them.

## Can YouTube block my video because of the music?

Not because of the music that comes with the app. It was made from scratch for it. A song of your own is another matter. Only use songs that you may use, because YouTube can block a video over one.

## Which fonts can I use for the captions?

Any font on your Mac. The menu starts with the ones that read well on video. Titles can use the same font, or keep the font of their own style.

## Can I direct in a language other than English?

Not yet. The app only turns English speech into words.

## Why is my face not in the screen video?

So the layout can change during the video, and between videos. Your face is in its own `.webcam.mov`.

## Why can't I see the mouse pointer in the screen video?

The pointer is left out of the recording and drawn again when you direct, so it is always large enough to see on a phone, with a ring in your colour where you click. Its positions and clicks are in the `.cursor.json`.

## Does it record my Mac's sound, like a video I'm playing?

No. Only the microphone you choose. System audio is not recorded.

## Does it record my keystrokes?

No. The app never watches the keyboard.

## Does it send anything to the internet?

The app itself has no internet access, and macOS enforces that. When you ask for a cut or for texts, the words you said go to your own Claude account, through the Claude app or by copy and paste. The video, the sound and the pictures never leave your Mac. The full list is in [Privacy and security](Privacy-and-Security.md).

## How do I see if my Claude is connected?

Press the gear at the top, next to **Direct**. **Settings** shows which Claude Clipo uses and when it last answered. **Check it now** tries it with one small question. **Start from scratch** forgets it, so you can connect it again or pick another way.

## How much of my Claude plan does a cut use?

Each cut is one question to Claude. A longer recording has more words, so it uses more. On a paid plan, **Settings > Usage** in Claude shows how much you have used.

## A word in my captions is wrong. Can I fix it?

Yes. Pause there, open **Moment** and change the word. You can also say it in a note, for example "the word in the captions should be Cowork", and make the next cut. Claude also puts misheard words right by itself and tells you which ones.

## Where are my recordings?

In **Movies > Clipo**, in the folder of your project, together with your finished videos. Under **Projects**, the menu with the dots takes you there with **Show in Finder**. Recordings from before there were projects are in **Movies > CaptureOnly**.

## Can I keep my projects on another drive?

Yes. Under **Projects**, press **Folder** and pick **Choose another folder**. It can be any folder, and your projects can come along. [Projects and files](Projects-and-Files.md) shows how.

## How much room does a recording take?

An hour of screen and face can take up to 20 GB. A screen where little happens takes much less. The app shows how much room is left before you start.

## Does the app ever delete my recordings?

Not by itself. When you throw something away, it asks first and moves it to the Bin. You empty the Bin yourself.

## Can I record just one window?

Not yet. You can pick which screen to record. Single-window recording is on the [Roadmap](Roadmap.md).

## Which Macs does it support?

Any Mac with macOS 14 Sonoma or later. It can have an Apple chip or an Intel chip. Turning your voice into text takes longer on an Intel chip, about as long as the recording itself. On macOS 14 and 15 **Dictation** has to be on for that. **Settings** checks it for you, under **Your voice**. Recording doesn't need any of this.

## Why does macOS say that it can't check Clipo?

Apple only checks apps of makers who pay for a certificate, and Clipo has none for now. So you allow it once yourself, under **System Settings > Privacy & Security > Open Anyway**. [Installing Clipo](https://github.com/benno-v/clipo/blob/main/docs/INSTALL.md) shows how. Only do that with a copy from [Clipo's own page on GitHub](https://github.com/benno-v/clipo/releases/latest).

## Can I use it for things other than YouTube?

Of course. Course videos, product demos, bug reports and training material all work the same way.

## Wasn't this called Capture Only?

Yes, until version 2. The folder with your recordings from before there were projects still has that name.

## Who made it?

**Benjamin Vermeulen** of [The Vermeulen Group](https://thevermeulengroup.com). Clipo was built fully with AI.

## Can I change it, or help to make it better?

Yes, both. You can use and change the code under the MIT licence. You're also welcome to send in what you made, or to say what doesn't work. You don't have to be a developer. [How to help](https://github.com/benno-v/clipo/blob/main/CONTRIBUTING.md) shows the steps.
