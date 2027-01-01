# Editing your recordings in another editor

For a full-size video or a short, you don't need this page. [Directing a recording](Directing-a-Recording.md) does both inside the app, with your own clips and music too.

This page is for when you want something the app doesn't do. It shows how to put the separate files back together in an editor.

## The one rule

Every timing file holds an **offset**: how many seconds after the first screen frame the other file starts. It is usually a few hundredths of a second and can be negative.

> **Screen time `t` shows webcam time `t − offset`.**

So in your editor:

- **Positive offset:** place the webcam or microphone clip `offset` seconds **after** the start of the screen clip.
- **Negative offset:** trim that many seconds off the **start** of the webcam or microphone clip.

The sound is already in sync inside the `.webcam.mov`. Take your audio from there, because the screen video has none.

The files are in your project under **Recordings**, in the folder with the date and the time. **Show in Finder** in the menu next to a recording takes you there.

## With Claude Code and ffmpeg

Claude Code can read the JSON files and build the ffmpeg command for you. A good opening prompt:

> These files are a Clipo recording. Read the `.webcam.json` and `.cursor.json`, then make a 1080p YouTube video with my face in a circle bubble where the bubble settings say, and a 9:16 Short of the first 45 seconds with my face below the screen.

A minimal example by hand, screen plus webcam sound, with an offset of 0.18 seconds:

```sh
ffmpeg -i "X.mov" -itsoffset 0.18 -i "X.webcam.mov" \
  -map 0:v -map 1:a -c:v copy -c:a aac out.mp4
```

## In a video editor

Final Cut Pro, DaVinci Resolve, Premiere Pro and CapCut all work the same way:

1. Put `Recording ….mov` on the main video track at time 0.
2. Put `Recording ….webcam.mov` on the track above, moved by the offset from `.webcam.json`.
3. Use the clap at the start to double-check the alignment.
4. Crop and mask the webcam into a bubble, or lay it out for portrait.
5. Use the webcam file's sound track as your main audio.

## Using the bubble settings

`.webcam.json` stores the layout you picked under **Bubble for other editors**:

| Field | Meaning |
|---|---|
| `corner` | `topLeft`, `topRight`, `bottomLeft` or `bottomRight` |
| `size` | Bubble height as a share of the screen's shorter side, from 0.10 to 0.50 |
| `shape` | `circle` or `roundedRectangle` |
| `mirror` | Whether to flip your face left to right |
| `margin` | Gap to the edges, as a share of the shorter side |

These are suggestions only. The webcam file itself is always the full, unmirrored camera picture.

## Using the mouse log

`.cursor.json` lists mouse positions in `samples` and button presses in `clicks`, each with a time `t` in seconds from the first screen frame. Positions are in points. Multiply `x` by `video.width / display.width` to get the pixel on the video.

An editor can use it to add zooms where you clicked, highlight clicks or draw a smooth replacement pointer. The Directing room uses it for exactly that.

## The full specification

Every field, every edge case and what happens when a device drops out is in [Recording files](https://github.com/benno-v/clipo/blob/main/docs/RECORDING-FILES.md).
