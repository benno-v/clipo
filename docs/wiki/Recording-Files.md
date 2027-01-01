# Recording files

Every recording is a set of files with the same base name, in a folder of its own inside your project. `X` below stands for `Recording <date> at <time>`. [Projects and files](Projects-and-Files.md) shows where the folders are.

![One recording, separate files](../assets/how-it-works.png)

## Which files you get

| Webcam | Microphone | Files |
|---|---|---|
| Off | Off | `X.mov`, `X.cursor.json` |
| On | Off | `X.mov`, `X.cursor.json`, `X.webcam.mov` with picture only, `X.webcam.json` |
| On | Chosen | `X.mov`, `X.cursor.json`, `X.webcam.mov` with **picture and sound in sync**, `X.webcam.json` |
| Off | Chosen | `X.mov`, `X.cursor.json`, `X.mic.m4a` with sound only, `X.mic.json` |

Opening a recording in **Direct** adds `X.directing.json`. **Make the video** puts the finished video in **Full size** or **Shorts**, such as `How to connect your files, cut 2.mp4`.

Recordings from before there were projects are next to each other in **Movies > CaptureOnly**. Their finished videos have longer names:

| File | What it is |
|---|---|
| `X.full1.cut2.mp4` | The full-size video, made from cut 2 |
| `X.short3.cut1.mp4` | A short, made from cut 1. The 3 is its number among all videos of this recording |
| `X.cut2.mp4` | A short made with version 1.1 of the app |

## What each file holds

| File | Contents |
|---|---|
| `X.mov` | The screen. H.264, exactly one video track, full pixel size, no mouse pointer, never any sound. |
| `X.cursor.json` | Mouse positions and clicks on the recorded screen, timed from the first screen frame. |
| `X.webcam.mov` | The camera. H.264, not mirrored, not cropped. With a microphone, also one AAC sound track on the same timeline. |
| `X.webcam.json` | Timing offset, the bubble layout and a note on whether the webcam file has sound. |
| `X.mic.m4a` | The microphone on its own, AAC. Only when the webcam is off. |
| `X.mic.json` | Timing offset, sample rate and channel count for the `.mic.m4a`. |
| `X.directing.json` | The words you said with their times, every video with its cuts and pictures, and which clips and music they use. Delete it to start again from nothing. |
| A finished full-size video | H.264, 1920 x 1080, 30 pictures per second, with your voice. |
| A finished short | The same, but upright: 1080 x 1920. |

## Your own clips and music

The clips and songs you add are copied into your project, in the folders **Clips** and **Music**. Every recording in that project can use them. When you throw a copy away, a video that used it shows your normal picture in that place.

## What never happens to a recording

- Nothing is drawn into it. The webcam is never in the screen video, and the screen is never in the webcam video.
- It never changes after you stop. Cuts and videos are always new files.
- It has no system audio, meaning the sound your Mac plays.
- It holds no user name, computer name or device names.

## Unfinished files

While recording, files are written with `.partial` in their name. They get their real name when the recording is finished.

The files are written in pieces, so they still open when something goes wrong halfway. After a crash or a power cut, the app gives them their real names the next time it starts. You keep all but the last ten seconds or so. Only the pointer is missing, because `X.cursor.json` is written at the end. A file that can't be opened goes to the Bin.

A finished video that was only half made is deleted, because the app can make it again. Finished recordings are never touched.

## Full specification

The exact JSON formats, the sync maths and what happens when a camera or microphone drops out are in [docs/RECORDING-FILES.md](https://github.com/benno-v/clipo/blob/main/docs/RECORDING-FILES.md).
