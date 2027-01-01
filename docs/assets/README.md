# Image assets

Images used by the README and the wiki. The wiki gets a copy of this folder when `scripts/publish-wiki.sh` runs.

| File | Size | Used in |
|---|---|---|
| `banner.png` | 2560 × 800 | Top of `README.md` |
| `wiki-header.png` | 2560 × 640 | Top of the wiki Home page |
| `how-it-works.png` | 2560 × 1280 | README "What you get" and wiki "Recording files" |
| `workflow.png` | 2400 × 880 | README "Why it exists" and wiki Home |
| `directing-room.png` | 2240 wide | The Directing room with a made-up recording. README "What it does", the banner, the social previews, and wiki "Directing a recording" |
| `directing-room-short.png` | 2240 wide | The same room with a short. README "Direct" and wiki "Directing a recording" |
| `ready-to-post.png` | 2240 wide | The last step, with everything to post a video. README "Ready to post" and wiki "Getting ready to post" |
| `connect-claude.png` | 2240 wide | Settings, where you connect your own Claude. Wiki "Directing a recording" |
| `record-room.png` | 2240 wide | The Record side with a made-up screen and person. Wiki "Quick start" |
| `projects-room.png` | 2240 wide | The Projects room with made-up projects. Wiki "Projects and files" |
| `video-full-size.jpg` | 1920 × 1080 | One frame of a finished full-size video. In `how-it-works.png` and `workflow.png` |
| `video-short.jpg` | 1080 × 1920 | One frame of a finished short. In the same two pictures |
| `thumbnail.jpg` | 1280 × 720 | A finished thumbnail. In `workflow.png` |
| `download-button.svg` | 300 × 56 | Download button, ready for when the hosted installer exists. See the `DOWNLOAD SLOT` comment in `README.md` |
| `tvg-mark.svg` | 100 × 104 | The Vermeulen Group mark in the README "About" section |
| `social-preview.png` | 1280 × 640 | Not shown on a page. Upload it under **Settings > General > Social preview** on GitHub |
| `social-preview-web.png` | 1200 × 630 | The same picture in the size that a web page needs, for the page on thevermeulengroup.com |

The pictures in the install guide are pieces of the same pictures of the app. They are in `design/guide/pieces`.

The images follow the look of the app: black `#050608`, white `#F0F0FA`, ice blue `#7DC7FF`, red `#FF4B44` for recording only, thin lines, and the font Inter. The TVG mark keeps The Vermeulen Group's own colours.

## The person in the pictures

She doesn't exist. The photos in `design/pictures/people` were made with AI, so no real person's face is used anywhere, and nobody has to give permission. In the app's own pictures she is called Maya and works as a project manager. Don't present her as a real user of the app.

## Making them again

The pictures of the app are made by a test, so they never show a real screen, person or project. After changing the look, make them again:

```sh
CAPTURE_ONLY_STILLS=~/Desktop/stills swift test --filter PictureTests
```

Then copy these from that folder to here, the first six 2240 pixels wide. The sixth stops above **About Clipo**. Save them in the colours of the web (sRGB) and without a colour profile, because the test puts the profile of your own screen in them:

| From | To |
|---|---|
| `app-direct-05-notes.png` | `directing-room.png` |
| `app-direct-13-short.png` | `directing-room-short.png` |
| `app-post-04-thumbnail.png` | `ready-to-post.png` |
| `app-record-2-ready.png` | `record-room.png` |
| `app-projects-3-list.png` | `projects-room.png` |
| `app-claude-2-connect.png` | `connect-claude.png` |
| `frame-full-size.jpg` | `video-full-size.jpg` |
| `frame-short.jpg` | `video-short.jpg` |
| `thumbnail-bold.jpg` | `thumbnail.jpg`, 1280 wide |

Then draw all the others, except the TVG mark. They take the name of the app from `scripts/Info.plist`, so do this after a change of name too:

```sh
node design/pictures/draw-pictures.js
```

That script also draws the background of the installer window in `assets/installer`.

The install guide has its own script. It cuts the pieces of the app from the same folder, draws the windows of macOS and Claude, and makes `assets/installer/How to install.pdf` and a web page, `build/how-to-install.html`:

```sh
node design/guide/draw-guide.js ~/Desktop/stills
```

Leave the folder out when only the words or the version changed. The app icon has its own script, `design/icon/draw-app-icon.py`.
