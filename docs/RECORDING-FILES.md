# Recording files: what each recording produces and how to sync them

Each recording is a set of **separate files** in a folder of its own, all with the same base name.
While recording, the **screen video is never merged with anything**, and a finished recording
is **never changed** afterwards.

The one thing kept in a single file: with the webcam on, the **webcam picture and the microphone
sound** are recorded together into `….webcam.mov`, already in sync with each other.

The **Directing room** reads these files and only makes new ones: see "Files from the Directing
room" below. Any other editor can use the recording in the same way (for
example Claude Code with ffmpeg, Final Cut Pro or DaVinci Resolve).

(Recordings made before the app was renamed stay in the old folder, `~/Movies/ScreenStudioLite`,
exactly as they were. The app never opens, moves, changes or cleans that folder. Their files follow
the older formats described below: a webcam file without sound and a separate `.mic.m4a`.)

## Where everything is

Each project is one folder, called what the project is called:

```
How to connect your files/
  Recordings/
    Recording 2026-12-29 at 15.04.05/   one folder for each recording
  Full size/      finished videos, 16:9
  Shorts/         finished videos, 9:16
  Ready to post/  what goes with a video, one folder for each
  Clips/          copies of your own videos
  Music/          copies of your own songs
  .project.json   hidden
```

- The projects are in `~/Movies/Clipo`, or in the folder that you choose. When the app gets
  another name, a folder that is already in use keeps its own.
- `.project.json` holds `version` (1) and `made` (the date). It shows that the app made this folder.
  A folder without it is never shown, changed or deleted, because the folder you work from can hold
  other things too.
- A recording that you put in `Recordings` yourself, without a folder of its own, counts too.
- Everything is owner-only, as far as the drive can do that. A drive in ExFAT or FAT can't.

**Recordings from before there were projects** (version 2.0 and older) are next to each other in
`~/Movies/CaptureOnly`. The app shows them as **Earlier recordings**, and nothing new goes there.
Their finished videos are next to them, and their clips and songs are in `Your files/Clips` and
`Your files/Music`.

## Files per recording, for each webcam / microphone choice

| Webcam | Microphone | Files |
|---|---|---|
| Off | Off | `X.mov` (screen), `X.cursor.json` |
| On | Off | `X.mov`, `X.cursor.json`, `X.webcam.mov` (**picture only**), `X.webcam.json` (`audio.hasAudio = false`) |
| On | chosen | `X.mov`, `X.cursor.json`, `X.webcam.mov` (**picture + microphone sound**), `X.webcam.json` (`audio.hasAudio = true`) |
| Off | chosen | `X.mov`, `X.cursor.json`, `X.mic.m4a` (sound only), `X.mic.json` |

`X` stands for `Recording <date> at <time>`. The screen `X.mov` is always silent, in every row.

| File | What |
|---|---|
| `X.mov` | Screen video. H.264 in a QuickTime `.mov`, exactly **one video track**: the screen chosen in the **Screen** menu (the main display unless you pick another) at full pixel size, **no mouse pointer**, **never any sound**. It runs from Start to Stop, also while nothing on the screen changes. Time 0 = the first screen frame, which is the moment you pressed Start. |
| `X.cursor.json` | Cursor positions and mouse clicks, timed in seconds from the first screen frame (written unless saving it failed). |
| `X.webcam.mov` | Webcam. H.264 video track: the camera's full picture (usually 1280×720), **not mirrored**, **no bubble mask**. With a microphone chosen, also one **AAC sound track** from that microphone, on the same timeline. Time 0 = the first webcam picture. |
| `X.webcam.json` | Timing offset between the screen and the webcam file, the bubble layout (metadata only) and what sound is in the webcam file. |
| `X.mic.m4a` | Only with a microphone chosen **and the webcam off**: microphone sound, AAC in an MPEG-4 audio file, **sound only**, mono or stereo like the device, usually 48 kHz. Time 0 = the first sound sample. (Also used as a fallback, see "When something goes wrong".) |
| `X.mic.json` | Next to a `.mic.m4a`: timing offset between the screen video and the microphone sound. |
| `X.ssproject.json` | Only next to **older** recordings: edits made in the old in-app editor. The app no longer reads, writes, changes or deletes these. |

Nothing is drawn into either video while recording: no bubble, no cursor, no zoom, no callout. The
webcam is never put into the screen video, nor the screen into the webcam file. All files are
owner-only (only your Mac account can open them).

## Files from the Directing room

These only appear after you open a recording in **Direct**. They are owner-only as well.

| File | What |
|---|---|
| `X.directing.json` | What you said, split into lines, and every video with its cuts. Delete it to start that recording over: the app then listens to your voice again. |
| `Full size/NAME, cut N.mp4` | A finished full-size video: 1920 × 1080, 30 frames per second, H.264 with AAC sound. `NAME` is what you called the video, or else the project. `N` is the cut. |
| `Shorts/NAME, cut N.mp4` | A finished short: the same, but 1080 × 1920. |

A finished video that is already there is never written over. The next one gets a number, such as
`NAME, cut 2 (2).mp4`. You can rename them as you like.

Next to an earlier recording the names are `X.fullV.cutN.mp4` and `X.shortV.cutN.mp4`, where `V` is
the number of the video in this recording. `X.cutN.mp4` is a short made with version 1.1 of the app.
Make the same cut again there, and the video from before goes to the Bin.

The clips and songs that you add are copied into `Clips` and `Music`, and shared by all recordings
in the project. The app never touches the original.

### Ready to post

Each video that you get ready to post has a folder there, called after its topic. `NAME` is the title
of the video on YouTube, or else the topic.

| File | What |
|---|---|
| `NAME.mp4` | A copy of the finished video. On a drive in Apple's own format it takes no extra room. |
| `1 YouTube/YouTube thumbnail.jpg` | 3840 × 2160, or 2160 × 3840 for a short. At most about 2 MB. |
| `1 YouTube/YouTube text.docx` | The title, the description with the chapters and your own lines under it, the tags, and other ideas for the title. |
| `2 Substack/Substack thumbnail.jpg` | 1456 × 1048. |
| `2 Substack/Substack post.docx` | The title, the subtitle and the text. With an article it is called `Substack article.docx`. |
| `3 X/X thumbnail.jpg` | 1600 × 900, or 1080 × 1920 for a short. |
| `3 X/X posts.docx` | The post that goes with the video, and three for the days after. |
| `3 X/X article.docx`, `X article header.jpg` | Only when you want an article on X. The picture is 2500 × 1000. |

The app brings this folder up to date when you change something. It knows by a fingerprint what it put
there itself. A file that you changed stays as it is, and the newer one goes next to it with a number.
An older one that you didn't change goes to the Bin when there is no use for it any more. When the
folder isn't there under its own name, the app makes no new one until you ask for it.

### `.directing.json`

Version 2. Times are seconds from the first screen frame, like everywhere else.

- `lines`: one entry for each sentence or phrase, or for a silent moment in which you clicked
  something. `id` (`p1`, `p2` and so on), `start`, `end`, `words` (`text`, `start`, `end`), `clicks`
  (`t`, `x`, `y`) and `rests` (the places where the pointer stopped, when it travelled). Here `x` and
  `y` go from 0 to 1 across the recorded screen.
- `videos`: every video you make from this recording. Each has an `id`, a `format` (`wide` or
  `tall`), a `name`, its `cuts`, `current` (the cut you were looking at, counted from 0), `captions`
  (on or off) and maybe `music` (`track` and `loudness`, 0 to 1). A `track` is one of the app's own,
  such as `app:drift`, or the name of a file in `Music`.
- `made`, in a video that is finished: the name of the `file`, its `chapters` for YouTube, and a
  `fingerprint` of everything you see and hear in it. That is how the app knows that it is still the newest.
- `post`, in a video that you got ready to post:
  - `topic`, the name of its `folder`, the `channels` where you post, and those with an article (`articles`).
  - `texts`: one for each place where a text goes, such as `youTubeTitle`, `xPost` or `promo1`. A gap in
    square brackets is something that only you know, or a link that isn't there yet. `titles` has the
    other ideas, and `cut` is the cut that they are about.
  - `picture`, the thumbnail: its `design` (`bold`, `window` or `photo`), `words` and other `ideas`, the
    moments that you see in it (`face` and `screen`) and maybe an `accent`, its colour.
  - `links` to what you posted, what Claude `said` and wants to `ask`, and what the app put in the folder
    (`written` and `drawn`).
- `cuts`: every cut of that video, oldest first.
  - `shots`, in the order they play. Each has a `line` and a `layout`: `screen` (the whole screen,
    with you in a small box), `split` (the screen and you, both big), `face` (only you) or `alone`
    (only the screen). These are there when they aren't the usual: `zoom` (goes in close on what you
    show), `title`, `chapter`, `speed`, `head` and `tail` (seconds taken off the start and the end)
    and `mine` (you set this shot by hand).
  - `broll`, the pictures over a line. `use` is true when you approved one, and `clip` names the clip
    of yours that plays there.
  - What Claude `said` and wants to `ask`, and the `fixes` it made: words that the Mac misheard
    (`line`, `heard`, `meant`). The words in `lines` already have those fixes in them.
  - `byHand` is true for a cut that you changed yourself.
- `clips`: your own clips in this recording: `id` (`c1`, `c2` and so on), `file` (the name of the
  copy), `about` (your words, which is all that Claude knows), `seconds` and `hasSound`. A shot can
  have a clip as its `line`. Then the clip plays by itself.
- `look`: the font, size and style of the captions and titles, the colour, your name and what you do,
  and whether the soft sounds are on.
- `open`: which video you were working on.

The app checks every value when it opens the file, and leaves out anything it doesn't know. Files
over 50 MB and symbolic links are refused. A version 1 file opens as one short. A damaged file is kept
under the name `X.directing.unreadable.json` and you start fresh. A file from a newer version of the
app is left alone.

### How the Directing room uses the recording

- The webcam `offset`, the microphone `offset` and `mirror` are used exactly as described below. The
  bubble's corner, size, shape and margin are not: the Directing room places your face by itself.
- The pointer and the zooms come from `X.cursor.json`. Without that file there is no pointer, and
  every line counts as talk.
- Clicks before your first word, and silent clicks in the last 3 seconds, are not steps of the demo.
  That is you getting ready, and going back to the app's window to press Stop.
- In recordings from before version 1.1 the screen video starts at the first change on the screen and
  ends at the last one. When you talked before or after that, its nearest picture is held.

## Sound

- **Microphone:** only the input chosen under **Microphone** in the recorder window (for example a
  Rode Wireless GO II receiver, a USB mic or the built-in microphone). With the webcam on it goes
  into `X.webcam.mov`; with the webcam off into its own `X.mic.m4a`. With **Off** (the default) no
  sound is recorded.
- **System audio** (sound the Mac plays) is **not** recorded: screen capture has
  `capturesAudio = false`.
- When you press Stop, the sound, the camera and the log of the mouse all end at that moment, however
  long it then takes to save the files.
- Unfinished files are written as `….partial.mov`, `….webcam.partial.mov` or `….mic.partial.m4a` and
  get their real name when the recording is finished. See "When something goes wrong" for what
  happens to them after a crash.

### How the sound and picture are kept in sync inside the webcam file

The webcam picture and the microphone sound are written by one writer (AVAssetWriter) into one
file, in one writing session. Each picture and each sound block is placed on the file's timeline
by its capture time on the Mac's own clock (the same clock the screen recording uses): file time
0 is the first picture; the first sound block is placed at its own clock time minus the first
picture's clock time (usually a few hundredths of a second), and the following sound blocks follow
it by the microphone's own sample timing, so the sound is continuous and never jumps back. Sound
from before the first picture is not part of the file.

## `.webcam.json`

Version 3 (written by this version of the app):

```json
{
  "audio" : {
    "channels" : 1,
    "hasAudio" : true,
    "offset" : 0.012,
    "sampleRate" : 48000
  },
  "audioNote" : "audio.hasAudio = true: the .webcam.mov has a sound track (AAC) from the chosen microphone, …",
  "bubble" : {
    "corner" : "bottomRight",
    "margin" : 0.04,
    "mirror" : true,
    "shape" : "circle",
    "size" : 0.26
  },
  "bubbleNote" : "Metadata only: nothing is drawn into either video. …",
  "offset" : 0.183,
  "timeBase" : "offset = seconds from the first screen frame to the start of the webcam file (its first picture)",
  "version" : 3
}
```

- `offset` (seconds): how long after the first **screen** frame the webcam file starts (its first
  picture). Positive = the webcam started later (the usual case, a fraction of a second). Both are
  timed on the Mac's own clock, so this is exact to within a frame. If the clocks ever disagree by
  more than 10 s, the app writes 0 and shows a note. **This one number syncs the whole webcam
  file, picture and sound together.**
- `audio` (new in version 3): what sound is inside `X.webcam.mov`.
  - `hasAudio`: `true` = there is a microphone sound track; `false` = picture only (microphone Off).
  - `sampleRate` (Hz) and `channels` (1 = mono, 2 = stereo): the format of that sound track, when
    known. The `.webcam.mov` itself is the authority.
  - `offset` (seconds, only written when not zero): how long after the start of the webcam file the
    first sound sample is. **Information only**: it is already part of the file's own timeline (an
    empty stretch at the start of the sound track), so players and editors place the sound there by
    themselves. **Do not shift the sound by it again.**
- `audioNote`: the sound rules in words, so the file explains itself.
- `bubble`: how the webcam bubble should look, chosen in the recorder window (**metadata only**):
  - `corner`: `topLeft`, `topRight`, `bottomLeft` or `bottomRight`.
  - `size`: bubble **height** as a fraction of the screen video's **shorter side** (0.1 to 0.5;
    small 0.18, medium 0.26, large 0.36).
  - `margin`: gap between the bubble and the frame edges, as a fraction of the shorter side (0.04).
  - `shape`: `circle` (width = height) or `roundedRectangle` (width = height × the webcam's
    width/height, kept between 0.5 and 2.5 and never wider than the frame minus the margins;
    corner radius = 14% of the bubble's shorter side).
  - `mirror`: `true` = flip the webcam left-right when showing it, like a mirror. The
    `.webcam.mov` file itself is never flipped.
- `bubbleNote`: the bubble rules in one sentence.
- No camera or microphone **names** are saved (they can contain a person's name).

Older versions, which still load:

- **Version 2** (milestones 11 and 12): `version`, `timeBase`, `offset`, `bubble`, `bubbleNote`. No
  `audio` section: the `.webcam.mov` has no sound (with a microphone, the sound is in a separate
  `.mic.m4a`).
- **Version 1** (older): only `version`, `timeBase` and `offset` (sometimes also `cameraName`, which
  should be ignored).

**Treat `bubble` and `audio` as optional.** When `bubble` is missing, use the defaults: bottom
right, size 0.26, circle, mirrored. When `audio` is missing, assume the `.webcam.mov` has no sound.

Readers should be lenient, like the app's own reference reader (`WebcamTrackInfo.load`): `offset`
is required; a missing `version` means 1; ignore unknown keys; clamp `size` to 0.1…0.5 and fall back
to the default for any missing or unknown bubble value; drop an `audio` section without a true/false
`hasAudio`; drop an out-of-range `sampleRate` (outside 1,000 to 384,000), `channels` (outside 1 to
32) or `audio.offset` (not a number, zero, or beyond ±3,600 s); refuse files over 5 MB and symbolic
links.

## How to sync the screen with the webcam file

Screen time `t` shows webcam file time `t − offset` (picture **and** sound).

- In practice: delay the **whole** webcam input by `offset` seconds (for example ffmpeg's
  `-itsoffset` on the webcam input; if `offset` is negative, trim that much from the start of the
  webcam file instead, e.g. `-ss`), then crop and scale its picture to the bubble, flip it if
  `mirror` is true, cut it to the shape and overlay it in the corner with the margin. Pixel sizes for
  a W×H screen video: shorter side `s = min(W, H)`, bubble height `size × s`, gap to the edges
  `margin × s`.
- Take the **sound from the webcam file** (it is already in sync with the picture). The screen video
  has none.
- Example (screen + webcam with its sound, positive offset 0.18 s; the bubble overlay is left out to
  keep it short):
  `ffmpeg -i "X.mov" -itsoffset 0.18 -i "X.webcam.mov" -map 0:v -map 1:a -c:v copy -c:a aac out.mp4`
  (this is for another editor; the Directing room does it for you).
- If the webcam started up to 0.5 s after the screen, it looks better to show its first picture
  from the start rather than have the bubble pop in.
- When the webcam picture ends before the screen video, hide the bubble from then on (the sound may
  carry on, see below).

The app's reference for this rule is `WebcamSync.webcamTime(atVideoTime:)` in
`Sources/CaptureOnly/Files/WebcamMetadata.swift`.

## `.mic.json` (webcam off)

Version 1 (unchanged since milestone 12):

```json
{
  "channels" : 2,
  "offset" : -0.0213,
  "sampleRate" : 48000,
  "syncNote" : "Screen time t plays microphone time t - offset. …",
  "timeBase" : "offset = seconds from the first screen frame to the first microphone sample",
  "version" : 1
}
```

- `offset` (seconds): how long after the first **screen** frame the first **microphone** sample was
  captured. The microphone is opened just before the screen recording starts, so the offset is
  usually a few hundredths of a second, and it can be **negative**. If the clocks ever disagree by
  more than 10 s, the app writes 0 and shows a note.
- `sampleRate` (Hz) and `channels` (1 = mono, 2 = stereo): the format of the `.mic.m4a`.
- The microphone's **name is not saved**.

Readers: `offset` is required; a missing `version` means 1; an out-of-range `sampleRate` or
`channels` is dropped; an offset that is not a number within ±3,600 s reads as 0; files over 5 MB
and symbolic links are refused.

### How to sync a separate microphone file

Screen time `t` plays microphone time `t − offset`.

- `offset` positive: delay the microphone by `offset` seconds (ffmpeg: `-itsoffset <offset>` before
  the `.mic.m4a` input, or the `adelay` filter).
- `offset` negative: cut `−offset` seconds from its start (ffmpeg: `-ss <−offset>` before the
  `.mic.m4a` input, or `atrim=start=<−offset>`).
- Example: `ffmpeg -i "X.mov" -itsoffset 0.04 -i "X.mic.m4a" -map 0:v -map 1:a -c:v copy -c:a aac out.mp4`.

## When something goes wrong

- **The app or the Mac stops in the middle:** all files are written in pieces, the first after one
  second and then every ten seconds. So they open up to the last piece. The next time the app starts,
  it gives them their real names. `X.webcam.json` is already written during the recording, so your
  face and voice still line up. `X.cursor.json` and `X.mic.json` are written at the end, so they are
  missing. Without the pointer every line counts as talk. A separate sound file starts within a few
  hundredths of a second of the screen, so without its offset it is still in sync.
- **The drive is full:** the app stops the recording when less than 500 MB is left, while it can
  still be saved. If the drive fills up faster than that, you keep all but the last piece.
- **The drive is unplugged:** the recording stops with a note. Connect the drive again, and what was
  on it comes back in the same way as after a crash.
- **A file that can't be opened after a crash** goes to the Bin. Half a recording is never deleted
  for good.
- **Microphone unplugged or failing mid-recording (webcam on):** the webcam keeps recording its
  picture; the sound recorded up to then stays in `X.webcam.mov` (its sound track simply ends
  early). A note says so. No other microphone is ever used.
- **Microphone unplugged mid-recording (webcam off):** the `.mic.m4a` ends early; the screen video
  carries on.
- **Camera unplugged or failing mid-recording (microphone on):** the sound **carries on in
  `X.webcam.mov`** until you stop; only the picture track ends early. Nothing is lost and no extra
  file is made. A note says so. (Chosen because the sound then stays in the one file, in sync, with
  no gap.)
- **Camera sends no picture at all (microphone on):** the app holds the first second of sound, then
  moves it and everything after it to a separate `X.mic.m4a` + `X.mic.json` (the formats above), so
  no sound is lost, and shows a note. The same happens if the webcam file stops working, or if the
  microphone's sound comes back after a long silence (more than 2 s) — then the first part is in
  the webcam file and the rest in `X.mic.m4a`.
- **Microphone permission refused:** the screen and webcam still record (the webcam file has no
  sound), with a note and an **Open Microphone Settings** button.
- If the chosen microphone is not connected, the menu shows **Off** with a note; the app never
  records from another microphone.

## `.cursor.json`

- `samples`: `{t, x, y}`, cursor positions many times per second.
- `clicks`: `{t, x, y, button, phase, buttonNumber}`. `phase` is `down` (press) or `up` (release);
  `button` is `left`, `right` or `other`. Since version 1.1, clicks on Clipo's own window are
  left out, because that window is not in the picture.
- `t` is in seconds from the **first screen frame** (same clock as the screen video).
- `x`, `y` are in points on the recorded display, from its top-left corner, y going down. To get a
  pixel on the screen video: `x × video.width / display.width` (same for y with heights). Values
  outside the display mean the pointer was on another screen.
- No keystrokes are ever recorded.

The Directing room uses the cursor log to draw the pointer, to know which lines are the demo and to
move in on what you show. Another editor can use it in the same way.
