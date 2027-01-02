# Recording a YouTube tutorial

This is the workflow Clipo was built for. You record one session, then direct it into a full-size video, shorts, or both.

## Why separate files matter here

A full-size video and a short need very different pictures.

- **Full size (16:9):** you fill the picture while you talk. When something happens on the screen, the screen takes over and you move to a small box in the corner.
- **Short (9:16):** a close view of the screen sits above a large shot of your face, or one of them fills the picture.

If your face were burned into the screen video, you couldn't do both. With separate files, each video is laid out from the same raw material.

## Before you record

**Make a project**

- Under **Projects**, press **New project** and type what the video is about. Everything for it ends up in that one folder.
- Look at the free room next to **Folder**. An hour can take up to 20 GB.

**Set up your screen**

- Close anything private, such as email, messages and notifications.
- Turn on **Do Not Disturb** from Control Centre.
- Make text larger than you think you need. Viewers often watch on a phone.
- If you have two monitors, pick the one to record under **Screen**. Keep your notes on the other one. Mouse activity on the other screen is not logged.
- Planning shorts? Make the window you are showing fairly narrow. A short shows a tall piece of the screen, so a narrow window stays larger.

**Set up your camera**

- Face a window or a soft light. Avoid a bright window behind you.
- Put the camera at eye level.
- Switch on **Record my face** and check yourself in the preview.
- Sit in the middle of the picture and leave room above your head. A short cuts off the sides.

**Set up your sound**

- A dedicated microphone makes the biggest difference. A Rode Wireless GO II receiver plugged in by USB works well.
- Pick it by name under **Microphone**. The app never swaps to another mic by itself.
- Record a 10-second test. Press **Show in Finder** and play the `.webcam.mov` in QuickTime.

## During the recording

1. Press the **space bar** to start.
2. Talk the way you would to a friend. Don't worry about pauses.
3. Say what you are doing while you do it. "Now I press Connect" helps Claude match your words to the click.
4. Move the mouse deliberately. Each click is remembered, so the video can move in close there.
5. If you make a mistake, pause, then say the whole sentence again. Claude keeps the best one.
6. Moving to a new part? Say so. "Now let's set it up" gives Claude a good place for a chapter.
7. Press the **space bar** to stop.

**Tip:** record one topic at a time, about two to ten minutes. Shorter recordings are quicker to direct. They all go into the same project.

Planning to use another editor as well? Clap once on camera at the start. It gives you a visual check that sound and picture line up.

## After the recording

Press **Direct this recording** and pick **A full-size video** or **A short**. Then follow [Directing a recording](Directing-a-Recording.md): ask for a first cut, say what you think, pick the pictures and the music, and make the video.

Three things to check before you publish:

1. Watch the whole video once, with sound.
2. Look for anything private on the screen.
3. Read the captions. If a word is wrong, say so in a note, or put it right yourself under **Moment**.

Then press **Get ready to post**. You get a thumbnail, a title, a description with your chapters in it, tags, and what you need to tell people about the video on Substack and X. [Getting ready to post](Getting-Ready-to-Post.md) goes through it.

## Turning one take into many videos

| Output | How |
|---|---|
| **Full-size video, 16:9** | Pick **A full-size video** when you open the recording. |
| **Shorts from it, 9:16** | Press **Find shorts** under **Notes**. Claude picks the moments that work by themselves. |
| **One short about one thing** | Press **+** next to the tabs, pick **A short** and say what it is about: "under 30 seconds, only the part about the button". |
| **A shorter version** | Go on from any cut and say how long it may be. Make the video again. Each cut gets its own file. |

## The files you get

A typical take with webcam and microphone gives you four files, in a folder of its own under **Recordings**. Directing it adds one more:

| File | What it is for |
|---|---|
| `Recording ….mov` | The screen |
| `Recording ….webcam.mov` | Your face and your voice |
| `Recording ….webcam.json` | The timing between the two |
| `Recording ….cursor.json` | Clicks and movement, for the pointer and the zooms |
| `Recording ….directing.json` | The words you said and every cut |

Keep these files together and don't rename just one of them. Their shared name is how the app knows they belong together.

The finished videos are in the same project, under **Full size** and **Shorts**. You can call those what you like. What goes with them is under **Ready to post**.

Done with the video and short of room? Pick **Keep only the finished videos** in the menu of the project. [Projects and files](Projects-and-Files.md) explains it.
