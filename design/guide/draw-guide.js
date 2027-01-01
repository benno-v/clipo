// Draws "How to install": every step from the download to a first finished video, with each window
// that comes up on the way. It makes two things from the same words and drawings:
//
//     assets/installer/How to install.pdf   the guide in the installer window
//     build/how-to-install.html             the same as one web page, to send to somebody
//
// Design source only: the app does not need it. It uses Node, Playwright with Chromium, and the free
// font Inter. Run it from the project folder, also after a change of name or version:
//
//     node design/guide/draw-guide.js
//
// The windows of macOS and Claude are drawn here, word for word the way macOS 15 and the Claude app
// show them. The pieces of the app itself are in design/guide/pieces. After a change of look, cut them
// again from the pictures that a test makes (docs/assets/README.md says how to make those):
//
//     node design/guide/draw-guide.js ~/Desktop/stills
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const root = path.resolve(__dirname, '..', '..'), pieces = path.join(__dirname, 'pieces');
const plist = fs.readFileSync(path.join(root, 'scripts', 'Info.plist'), 'utf8');
const value = key => plist.match(new RegExp(`<key>${key}</key>\\s*<string>([^<]+)</string>`))[1];
const name = value('CFBundleName'), version = value('CFBundleShortVersionString'), file = `${name.replace(/ /g, '-')}-${version}.dmg`;
/** The same links as in the installer window. */
const links = Object.fromEntries(fs.readFileSync(path.join(root, 'assets', 'installer', 'links.txt'), 'utf8').split('\n').filter(l => l.includes('|') && !l.startsWith('#')).map(l => l.split('|').map(s => s.trim())));
const link = label => `<a href="${links[label]}" target="_blank" rel="noopener">${label}</a>`;
const inline = place => `data:image/${place.endsWith('.png') ? 'png' : 'jpeg'};base64,${fs.readFileSync(place).toString('base64')}`;

/** Which piece comes from which picture: x, y, width and height, in points of a window that is `wide` points wide. */
const cuts = {
  gear: ['app-claude-7-connected', 1320, 0, 0, 470, 79],
  voice: ['app-claude-7-voice-not-checked', 1320, 228, 454, 864, 176],
  add: ['app-claude-2-connect', 1320, 244, 344, 832, 74],
  done: ['app-claude-3-install', 1080, 128, 352, 700, 170],
  connected: ['app-claude-7-connected', 1320, 244, 196, 832, 256],
  project: ['app-projects-1-empty', 1320, 178, 110, 964, 95],
  allow: ['app-record-1-permission', 1320, 366, 286, 588, 420],
  microphone: ['app-record-2-ready', 1320, 948, 315, 372, 253],
  start: ['app-record-2-ready', 1320, 0, 835, 470, 76],
  saved: ['app-record-4-saved', 1320, 12, 698, 470, 78],
  make: ['app-direct-03-what-to-make', 1320, 316, 284, 690, 380],
  notes: ['app-direct-16-finished', 1320, 948, 491, 372, 266],
  video: ['app-direct-05-notes', 1320, 1008, 33, 312, 47],
  finished: ['app-direct-16-finished', 1320, 948, 121, 372, 157],
};

// MARK: The windows

let icon = '';
const pointer = '<svg class="hand" viewBox="0 0 24 24"><path d="M5 2.5v16.2l4.1-3.9 2.7 6.2 3-1.3-2.7-6.1h5.7z"/></svg>';
/** What to press gets a ring and a pointer. */
const press = (words, look = '') => `<span class="btn press ${look}">${words}${pointer}</span>`;
const button = (words, look = '') => `<span class="btn ${look}">${words}</span>`;
/** The signs that macOS puts next to a question. */
const record = '<rect x="37" y="37" width="25" height="25" rx="7" fill="#F0453D"/><circle cx="49.5" cy="49.5" r="6.6" fill="none" stroke="#FFF" stroke-width="2.2"/><circle cx="49.5" cy="49.5" r="2.9" fill="#FFF"/>';
const signs = {
  warning: '<svg viewBox="0 0 64 64"><path d="M32 9L59 55H5z" fill="#F6C432" stroke="#F6C432" stroke-width="7" stroke-linejoin="round"/><path d="M32 25V41" stroke="#FFF" stroke-width="5.5" stroke-linecap="round"/><circle cx="32" cy="50" r="3.2" fill="#FFF"/></svg>',
  hand: '<svg viewBox="0 0 64 64"><rect x="3" y="3" width="52" height="52" rx="12" fill="#1C7BF2"/><g fill="#FFF" stroke="#FFF" stroke-linecap="round" stroke-linejoin="round"><path d="M20.5 32V19.5M26.5 30V14.5M32.5 30V15.5M38.5 32V20.5" stroke-width="4.6"/><path d="M19.5 31H39.5V37Q39.5 46 30 46Q24.5 46 21.5 42L14.5 33.5" stroke-width="3.6"/></g>' + record + '</svg>',
  speech: '',
  lock: '<svg viewBox="0 0 64 64"><path d="M17 30V19a13 13 0 0 1 26 0V30" fill="none" stroke="#C9CCD1" stroke-width="5.5"/><rect x="7" y="25" width="46" height="33" rx="4" fill="#E9A23B"/><path d="M7 33H53M7 41H53M7 49H53" stroke="#D08A24" stroke-width="1.6"/>' + record + '</svg>',
};
signs.speech = signs.hand.replace(record, '<rect x="37" y="37" width="25" height="25" rx="7" fill="#8E8E93"/><path d="M42.5 47.5V51.5M47 44V55M51.5 46V53M56 48V51" stroke="#FFF" stroke-width="2.4" stroke-linecap="round"/>');
/** A question from macOS. */
const ask = (sign, title, text, ...buttons) => `<div class="ask">${signs[sign] ?? ''}<b>${title}</b><p>${text}</p>${buttons.join('')}</div>`;
/** The first time that an app wants to see the screen, macOS asks it in a small window. */
const askInWindow = (bar, sign, title, text, ...buttons) => `<div class="win small"><div class="bar"><span>${bar}</span></div><div class="line">${signs[sign]}<div><b>${title}</b><p>${text}</p></div></div><footer><em>?</em>${buttons.join('')}</footer></div>`;
/** A window of macOS. */
const frame = (title, inside) => `<div class="win"><div class="bar"><i></i><i></i><i></i><span>${title}</span></div>${inside}</div>`;
/** System Settings, with one line in it. */
const settings = (page, heading, words, end) => frame(page, `<div class="panes"><ul>${['General', 'Privacy &amp; Security', 'Keyboard'].map(one => `<li${one === page ? ' class="on"' : ''}>${one}</li>`).join('')}</ul><div><h5>${heading}</h5><div class="row"><span>${words}</span>${end}</div></div></div>`);
/** A piece of the app, with a ring at x, y, width and height, in percent of the piece. */
const piece = (key, ring) => `<div class="app" style="max-width:${cuts[key][4] / 16}rem"><img src="${inline(path.join(pieces, `${key}.jpg`))}" alt="">${ring ? `<span class="ring" style="left:${ring[0]}%;top:${ring[1]}%;width:${ring[2]}%;height:${ring[3]}%">${pointer}</span>` : ''}</div>`;

const caution = 'Use caution before running this prompt. Malicious content could trick Claude into attempting harmful actions or sharing your data.';
const line = `${name} has a question for you. Please read it and hand your answer back to ${name}. Use only ${name}'s own two tools.`;

/** A step: what to do, more about it, a drawing, and what the drawing shows. */
const words = () => [
  { title: 'Put it on your Mac', steps: [
    ['Get the file', `It is called ${file}. Did you get a link? Open it in Safari and press <b>Download</b>. Does Safari ask if that site may download? Press <b>Allow</b>. Does the file come by AirDrop? Press <b>Accept</b>. Both ways, it lands in your Downloads folder.`],
    ['Open it', `Open Downloads in Finder and double-click ${file}. A small white window opens. It may do that by itself.`],
    ['Drag the icon onto Applications', `That installs ${name}. Then close the window. Don't open ${name} in there, because it only works from Applications.`,
      frame(`${name} ${version}`, `<div class="disk"><h4>${name}</h4><p>Drag ${name} onto Applications to install</p><div class="drag">
        <span><img src="${icon}" alt="">${name}</span><svg viewBox="0 0 130 30"><path d="M2 15H124M112 4L125 15L112 26"/></svg>
        <span><svg viewBox="0 0 120 100" class="folder"><path d="M6 18q0-8 8-8h26l10 10h56q8 0 8 8v56q0 8-8 8H14q-8 0-8-8z" fill="#4E9FD8"/><path d="M6 34q0-6 6-6h96q6 0 6 6v50q0 8-8 8H14q-8 0-8-8z" fill="#7CC4EF"/><g fill="none" stroke="#3F8FC8" stroke-width="5" stroke-linecap="round"><path d="M60 42L46 76M60 42L74 76M51 65H69"/></g></svg>Applications</span></div></div>`),
      `The window with the ${name} icon on the left, an arrow, and the Applications folder on the right.`],
  ] },
  { title: 'Open it the first time', about: `macOS stops every app that Apple hasn't checked, and ${name} is one of them. You allow it once. After that it opens like any other app.`, steps: [
    [`Double-click ${name} in Applications`, `macOS says that it was not opened. Press <b>Done</b>. The blue button next to it, Move to Bin or Move to Trash, throws ${name} away.`,
      ask('warning', `“${name}” Not Opened`, `Apple could not verify “${name}” is free of malware that may harm your Mac or compromise your privacy.`, `<div class="side">${press('Done')}${button('Move to Bin', 'blue')}</div>`), 'The first question from macOS, with a ring around Done.'],
    ['Open System Settings, then Privacy &amp; Security', `Scroll all the way down, to Security. Press <b>Open Anyway</b>.`,
      settings('Privacy &amp; Security', 'Security', `“${name}” was blocked to protect your Mac.`, press('Open Anyway')), 'Privacy and Security in System Settings, with a ring around Open Anyway.',
      `Is the button gone? It only stays for about an hour. Double-click ${name} again, and it is back.`],
    ['Press Open Anyway once more', `It is the button in the middle. Then type the password of this Mac. ${name} opens.`,
      ask('warning', `Open “${name}”?`, `Apple is not able to verify that it is free from malware that could harm your Mac or compromise your privacy. Don't open this unless you are certain it is from a trustworthy source.`, button('Move to Bin', 'blue'), press('Open Anyway'), button('Done')), 'The second question from macOS, with a ring around Open Anyway.'],
  ] },
  { title: 'Connect your Claude', about: `${name} has no Claude of its own. It works with yours, and you connect it once. Do you only want to record? Then you can skip this part.`, steps: [
    [`Press the gear, then Add ${name} to Claude`, `The gear is at the top of ${name}, next to Direct, and it opens Settings. The Claude app opens.`,
      piece('gear', [54.4, 46, 8.6, 49]) + piece('add', [74.6, 16, 24.6, 68]), `The top of ${name} with a ring around the gear, and the Claude app in Settings with a ring around Add ${name} to Claude.`,
      'No Claude app on this Mac yet? Then the button says Get the Claude app. Install that, sign in to it, and come back.'],
    ['Press Install in Claude', `Claude shows the add-on from ${name}. Claude calls it an extension. Press <b>Install</b>. It asks if you are sure, so press <b>Install</b> again. Then go back to ${name} and press <b>Done</b>.`,
      piece('done', [1.1, 74.5, 11.8, 23]), 'The two steps in Settings, with a ring around Done.',
      'Claude warns you that an extension can reach everything on your Mac. It says that about every extension that comes from a file. This one only uses one small folder of its own.'],
    ['Press Check it now, then Open Claude', `Claude opens with one line filled in, and a caution above it. The caution is normal. Claude shows it whenever another app fills in a line for you. Is the line the same as here? Then press <b>Return</b>, or the orange arrow.`,
      `<div class="claude"><div><svg viewBox="0 0 20 20"><circle cx="10" cy="10" r="9" fill="#CC333B"/><path d="M10 5v6" stroke="#fff" stroke-width="2" stroke-linecap="round"/><circle cx="10" cy="14.4" r="1.2" fill="#fff"/></svg><p>${caution}</p></div><div><p>${line}</p><footer><em>+</em>${press('↑', 'send')}</footer></div></div>`,
      'Claude with a caution, one line that is filled in, and a ring around the orange arrow.', `Does Claude ask if it may use ${name}? Choose Always allow.`],
    [`Go back to ${name}`, `It says <b>Connected</b>, and shows what Claude said. Do you see <b>Go to your projects</b>? Then your Mac is ready. Press it, and go on with your first recording.`, piece('connected', [1.7, 58, 24.8, 18.5]), 'Settings says Connected, with a ring around Go to your projects.',
      'Does it say that one thing is left? Then do the next two steps first.'],
  ] },
  { title: 'Let your Mac write down what you say', about: 'Claude makes your cuts from what you say. macOS 26 can often write that down right away. macOS 14 and 15 need your okay first, and Dictation has to be on.', steps: [
    ['Under Your voice, press Check it now', `macOS asks if ${name} may use speech recognition, and then if it may use the microphone. Press <b>Allow</b> both times.`,
      piece('voice', [1.7, 71.2, 16.8, 23]) + ask('speech', `“${name}” Would Like to Access Speech Recognition.`, 'Speech data from this app will be sent to Apple to process your requests. This will also help Apple improve its speech recognition technology.', `<div class="side">${button("Don't Allow")}${press('Allow')}</div>`),
      'Your voice in Settings, with a ring around Check it now, and the question from macOS, with a ring around Allow.', `The first question says that speech is sent to Apple. macOS says that about every app. ${name} only uses the part that stays on this Mac.`],
    [`Switch on Dictation, if ${name} asks for it`, `On a new Mac it is off. Press <b>Open System Settings</b>, scroll down to Dictation, and switch it on. Does macOS ask if you are sure? Press <b>Enable</b>. Then go back to ${name}. As soon as it says <b>Ready</b>, press <b>Go to your projects</b>.`,
      settings('Keyboard', 'Dictation', 'Use Dictation wherever you can type text.', press('', 'switch')), 'The page Keyboard in System Settings, with a ring around the switch for Dictation.', `You don't have to use Dictation yourself.`],
  ] },
  { title: 'Make your first recording', steps: [
    ['Press New project', 'Type a name, such as My first video, and press <b>Make the project</b>.', piece('project', [84.7, 9, 14.9, 48]), 'The Projects room, with a ring around New project.'],
    ['Press Record at the top, then Ask for permission', `${name} has to see your screen before it can record it. macOS wants you to allow that yourself.`, piece('allow', [5.4, 81.6, 32, 11.1]), `Let ${name} see your screen, with a ring around Ask for permission.`],
    [`Press Open System Settings, and turn on ${name}`, `${name} is in the list that opens. Turn it on. macOS can ask for the password of this Mac. Then press <b>Quit &amp; Reopen</b>, and ${name} comes back by itself.`,
      askInWindow('Screen Recording', 'lock', `“${name}” would like to record this computer's screen and audio.`, 'Grant access to this application in Privacy &amp; Security settings, located in System Settings.', press('Open System Settings'), button('Deny')) + ask('', `“${name}” may not be able to record the contents of your screen until it is quit.`, `You can choose to quit “${name}” now, or do it on your own later.`, `<div class="side">${button('Later')}${press('Quit &amp; Reopen')}</div>`),
      'Two questions from macOS, with rings around Open System Settings and around Quit and Reopen.'],
    ['Press Record again', `On macOS 15 there can be one more question. Press <b>Allow</b>. An early macOS 15 calls that button Allow For One Month. macOS asks it again now and then, for every app that records the screen.`,
      ask('hand', `“${name}” is requesting to bypass the system private window picker and directly access your screen and audio.`, `This will allow ${name} to record your screen and system audio, including personal or sensitive information that may be visible or audible.`, press('Allow'), button('Open System Settings')),
      'The third question from macOS, with a ring around Allow.', `It also names the sound of your Mac. ${name} doesn't record that, only your microphone.`],
    ['Pick your microphone', `It is on the right. Does macOS ask if ${name} may use it? Press <b>Allow</b>. Would you like to be in the video too? Turn on Record my face, and press <b>Allow</b> there as well.`,
      piece('microphone', [3.6, 69.4, 92.8, 16.6]), 'Camera and Microphone in the Record room, with a ring around the list of microphones.'],
    ['Press Start recording', 'Talk in English for about a minute, and click around while you do. Show a friend something that you like on your Mac. Slip up once on purpose, and say it again. Then press <b>Stop recording</b>.',
      piece('start', [3.6, 22, 41, 58]), 'The bar at the bottom of the Record room, with a ring around Start recording.', 'What is on your screen gets recorded. Close what nobody should see, and say no passwords out loud.'],
  ] },
  { title: 'Direct it', about: 'You say what you think. Claude makes the cuts.', steps: [
    ['Press Direct this recording, then A short', `Your Mac writes down what you said, and your voice stays on it. With an Intel chip that takes about as long as the recording. Did you skip the part about your voice? Then ${name} asks for it now, and says what to do.`,
      piece('saved', [1.2, 34, 46.4, 58]) + piece('make', [50.6, 24.6, 47.4, 57]), 'Recording saved, with a ring around Direct this recording. Under it is the question what we are making, with a ring around A short.'],
    ['Press Let Claude make the first cut', `Claude opens with the same line as before. Press <b>Return</b> there, and go back to ${name}. The cut comes in by itself.`],
    ['Watch it, and say what you think', 'Type it the way you would say it to a person. Then press <b>Make the next cut</b>, and press <b>Return</b> in Claude again. Do this until you like it.',
      piece('notes', [3.4, 81, 49, 15.5]), 'The notes, where you type what you think of the cut, with a ring around Make the next cut.'],
    ['Press Make the video', 'It is at the top on the right. When the video is ready, press <b>Show in Finder</b>, and watch your first video.', piece('video', [46, 8, 50.5, 84]) + piece('finished', [50.8, 69, 32, 23]), 'The button Make the video, and the message that your video is ready, with a ring around Show in Finder.',
      'Would you like to post one? Get ready to post makes the thumbnails and all the texts that go with it.'],
  ] },
];

/** What you see, and what you do then. */
const stuck = [
  [`macOS says that ${file} was not opened`, 'Press Done. Then allow that file the way you allow Clipo in steps 5 and 6, and open it once more.'],
  ['macOS says that it is damaged', 'Something went wrong on the way. Throw it in the Bin, and download it again. Does macOS say the same again? Then take the .zip file from github.com/benno-v/clipo/releases. It has the same app in it. Double-click that file, and drag Clipo onto Applications in Finder.'],
  ['Clipo says that you should put it in Applications first', 'You opened the one in the white window. Drag it onto Applications, and open it there.'],
  ['macOS says that Clipo differs from previously opened versions', 'You had another version of Clipo on this Mac. That is fine, so open it.'],
  ['Clipo is on in the list, but it still asks to see your screen', 'Quit Clipo with Command and Q, and open it again. Still the same? Then that switch belongs to an earlier Clipo. Click Clipo in the list and press the minus button. Then press the plus button, and pick Clipo in Applications.'],
  ['You can\'t find the line in Claude any more', 'Go back to Clipo and press Open Claude again.'],
  ['Claude says it can\'t find Clipo', 'Quit Claude and open it. Then press Open Claude again in Clipo. Still the same? Press Stop, then Add it again in Settings.'],
  ['You can\'t add an extension in Claude, or you don\'t want to', 'Press Use copy and paste in Settings. You then take each question to Claude yourself, and bring the answer back.'],
  ['Your voice stays on Not ready yet', 'Open System Settings > Keyboard. Next to Languages, under Dictation, press Edit, and add English (United States). Give macOS a few minutes to download it.'],
  ['It still says Not ready yet, on a Mac with an Intel chip', 'Then that Mac can record, but it can\'t direct. Copy the folder of your project from Movies > Clipo to a Mac with an Apple chip, and direct there.'],
].map(row => row.map(words => words.replaceAll(/Clipo(?!-)/g, name).replaceAll('>', '&gt;')));

const ending = `
  <section><h2>If something goes differently</h2><dl>${stuck.map(([see, act]) => `<div><dt>${see}</dt><dd>${act}</dd></div>`).join('')}</dl></section>
  <section class="two"><div><h2>What leaves your Mac</h2><p>Only words, and only when you ask for a cut, for pictures, for shorts or for the texts of a post. They go to your own Claude account: what you said, how long each line is, whether you clicked or moved the pointer, the cut you have, your notes and your taste. Of your own clips it is only what you wrote about them, how long they are and whether they have sound. For a post it is also the texts that you have by then, and what you wrote about the way you write. The video, the sound and the pictures stay on your Mac. ${name} has no internet access of its own.</p></div>
  <div><h2>Taking ${name} off your Mac again</h2><p>Quit ${name} and drag it from Applications to the Bin. In Claude, open Settings, then Desktop app, press Manage next to Extensions, and remove ${name} there. Your recordings and videos stay in Movies &gt; ${name} until you throw them away. Two small things stay that you don't see: your settings, and a hidden folder in Movies called .clipo-claude. They do nothing by themselves.</p></div></section>
  <section class="two like"><div><h2>Do you like ${name}?</h2><p>I built it fully with AI, and I find it very useful. It is free, and you don't have to subscribe to use it. If you like it, follow or subscribe to support my work.</p><p>${link('YouTube')}${link('X')}${link('Substack')}</p></div>
  <div><h2>Can you make it better?</h2><p>Everybody is welcome to help, also when you're not a developer. Tell me what you miss, or build it yourself, with or without AI.</p><p>${link('GitHub')}</p></div></section>
  <section class="test"><h2>Tell me how it went</h2><p>These four answers help the most. You can put them on ${link('GitHub')}, under Issues, where everybody can read them.</p><ol><li>Where did you stop, or have to guess?</li><li>What does Your voice say in Settings: Ready, or Not ready yet?</li><li>Which chip and which macOS does your Mac have? Open the Apple menu and pick About This Mac.</li><li>Did you get to a finished video?</li></ol></section>
  <footer class="end">Free, by Benjamin Vermeulen, The Vermeulen Group. This guide is for ${name} ${version}.</footer>`;

// MARK: The page

const css = `
  :root { color-scheme: light dark; --ground: light-dark(#FFFFFF, #050608); --ink: light-dark(#0B0D11, #F0F0FA); --soft: light-dark(#4C5563, #A7B0BE);
    --blue: light-dark(#1E6FB0, #7DC7FF); --panel: light-dark(#EEF1F5, #0F1218); --line: light-dark(#0B0D1122, #F0F0FA22); --edge: light-dark(#0B0D1166, #F0F0FA66); }
  :root[data-theme=light] { color-scheme: light } :root[data-theme=dark] { color-scheme: dark }
  * { box-sizing: border-box; min-width: 0; margin: 0 }
  html { font-size: 16px; scroll-padding-top: 1rem; -webkit-text-size-adjust: 100% }
  body { background: var(--ground); color: var(--ink); font: 1rem/1.5 Inter, -apple-system, "Helvetica Neue", Arial, sans-serif; overflow-x: clip }
  main, header > div:first-child, nav { width: min(100% - 2rem, 68rem); margin-inline: auto }
  h1, h2, h3 { font-weight: 600; letter-spacing: -.02em; text-wrap: balance }
  h1 { font-size: clamp(2.1rem, 5vw, 3.1rem); line-height: 1.06 } h2 { font-size: clamp(1.5rem, 3vw, 1.9rem); line-height: 1.15 } h3 { font-size: 1.12rem; line-height: 1.3; letter-spacing: -.01em }
  b { font-weight: 600 } p { max-width: 44rem } a { color: var(--blue) }
  ul, ol { list-style: none; padding: 0 }

  header { position: relative; overflow: hidden; padding: 3.2rem 0 2.6rem; border-bottom: 1px solid var(--line) }
  header .say { width: min(100%, 31rem) }
  header .mark { width: 4rem; display: block; margin-bottom: 1.3rem }
  header p { margin-top: 1rem; color: var(--soft); font-size: 1.06rem }
  header h2 { font-size: 1.05rem; margin-top: 1.8rem; letter-spacing: 0 }
  header li { position: relative; padding: .5rem 0 .5rem 1.7rem; border-bottom: 1px solid var(--line) }
  header li::before { content: ""; position: absolute; left: .15rem; top: .92rem; width: .8rem; height: .45rem; border: solid var(--blue); border-width: 0 0 2px 2px; transform: rotate(-45deg) }
  header .goal { position: absolute; left: calc(50% + 1.5rem); right: 0; top: 3.2rem; bottom: 2.2rem; display: flex; flex-direction: column }
  header .goal div { flex: 1; overflow: hidden; border-radius: .6rem 0 0 .6rem; background: #050608 } header .goal img { display: block; width: 100%; height: 100%; object-fit: cover; object-position: 0 0 }
  header .goal p { font-size: .9rem; margin-top: .8rem }

  nav { display: flex; gap: 1.5rem; overflow-x: auto; padding: 1rem 0; scrollbar-width: none }
  nav a { flex: none; color: var(--blue); text-decoration: none; font-weight: 500; padding: .35rem 0 } nav a:hover, nav a:focus-visible { text-decoration: underline }

  main > section { padding: 2.8rem 0 .4rem; border-top: 1px solid var(--line) }
  .start > p, .test > p { margin-top: .6rem; color: var(--soft) }
  .block { display: grid; grid-template-columns: minmax(0, 23rem) minmax(0, 1fr); gap: 1.6rem 3rem; align-items: start; padding: 1.7rem 0; break-inside: avoid }
  .block + .block, .start + .block { border-top: 1px solid var(--line) }
  .steps { padding-top: .5rem } .steps li { position: relative; padding-left: 3rem } .steps li + li { margin-top: 1.5rem }
  .steps li::before { content: attr(data-n); position: absolute; left: 0; top: -.2rem; width: 2rem; height: 2rem; border: 1.5px solid var(--blue); border-radius: 50%; color: var(--blue); font-weight: 600; font-size: .92rem; display: grid; place-items: center }
  .steps p { margin-top: .35rem } .steps .more { color: var(--soft); font-size: .92rem; margin-top: .65rem }

  .show { position: relative; padding: 2rem 1.6rem; display: grid; gap: 1.1rem; justify-items: center; background: var(--panel) }
  .show::before { content: ""; position: absolute; inset: 0; pointer-events: none; --c: linear-gradient(var(--edge), var(--edge));
    background: var(--c) 0 0 / 1.1rem 1.5px, var(--c) 0 0 / 1.5px 1.1rem, var(--c) 100% 0 / 1.1rem 1.5px, var(--c) 100% 0 / 1.5px 1.1rem, var(--c) 0 100% / 1.1rem 1.5px, var(--c) 0 100% / 1.5px 1.1rem, var(--c) 100% 100% / 1.1rem 1.5px, var(--c) 100% 100% / 1.5px 1.1rem; background-repeat: no-repeat }

  .win, .ask { color: #1D1D1F; background: #FAFAFA; box-shadow: 0 .7rem 1.8rem #0003, 0 0 0 1px #0002; font-size: .86rem; line-height: 1.4 }
  .win { width: 100%; max-width: 34rem; border-radius: .7rem; overflow: hidden }
  .bar { display: flex; align-items: center; gap: .42rem; padding: .6rem .8rem; background: #ECECEE; border-bottom: 1px solid #0002 }
  .bar i { width: .72rem; height: .72rem; border-radius: 50%; background: #FF5F57 } .bar i:nth-child(2) { background: #FEBC2E } .bar i:nth-child(3) { background: #28C840 }
  .bar span { margin-left: .5rem; font-weight: 600 }
  .ask { width: 100%; max-width: 17.5rem; border-radius: .95rem; padding: 1.1rem 1rem 1.1rem; text-align: center; display: grid; gap: .5rem; justify-items: stretch; align-content: start }
  .small { max-width: 27rem; background: #F2F2F4 } .small .bar { justify-content: center; background: none; border: 0; padding-bottom: .2rem } .small .bar span { margin: 0; color: #86868B; font-size: .8rem }
  .line { display: grid; grid-template-columns: 3.2rem minmax(0, 1fr); gap: 1rem; padding: .7rem 1.2rem 0 } .line p { font-size: .8rem; margin-top: .35rem }
  .small footer { display: flex; justify-content: flex-end; align-items: center; gap: .8rem; padding: .9rem 1.2rem 1.2rem } .small em { font-style: normal; font-weight: 600; margin-right: auto; width: 1.4rem; height: 1.4rem; display: grid; place-items: center; border-radius: 50%; background: #FFF; box-shadow: 0 0 0 1px #0002 } .small .btn { background: #FFF; box-shadow: 0 0 0 1px #0001, 0 1px 2px #0002 }
  .ask svg:not(.hand) { width: 3.4rem; justify-self: center } .side { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: .6rem } .ask b { line-height: 1.3 } .ask p { font-size: .8rem; margin-bottom: .25rem }
  .btn { position: relative; display: inline-block; flex: none; padding: .34rem .8rem; border-radius: .42rem; background: #E1E1E4; text-align: center; font-weight: 500; white-space: nowrap }
  .blue { background: #0A7AFF; color: #FFF }
  .press { z-index: 1; outline: .19rem solid #1E6FB0; outline-offset: .14rem; background: #FFF }
  .hand { position: absolute; right: -.85rem; bottom: -1.15rem; width: 1.6rem; fill: #0B0D11; stroke: #FFF; stroke-width: 1.6; stroke-linejoin: round; paint-order: stroke }
  .disk { background: linear-gradient(#FFFFFF, #EDEFF3); text-align: center; padding: 1.3rem 1rem 1.6rem } .disk h4 { font-size: 1.25rem; font-weight: 600 } .disk p { color: #4C5563; margin: .2rem auto 0 }
  .drag { display: flex; justify-content: center; align-items: center; gap: 1.1rem; margin-top: 1.1rem } .drag span { display: grid; gap: .4rem; justify-items: center; width: 6.6rem }
  .drag img, .folder { width: 5rem; height: 5rem } .drag > svg { width: 7rem; fill: none; stroke: #1E6FB0; stroke-width: 3 }
  .panes { display: grid; grid-template-columns: 9.6rem minmax(0, 1fr); min-height: 8.6rem } .panes ul { background: #F0F0F2; padding: .7rem .5rem; border-right: 1px solid #0002 }
  .panes li { padding: .3rem .55rem; border-radius: .4rem } .panes .on { background: #1E6FB0; color: #FFF } .panes > div { padding: 1rem } .panes h5 { font-size: .9rem; font-weight: 600; margin-bottom: .55rem }
  .row { display: flex; align-items: center; justify-content: space-between; gap: 1rem; background: #FFF; border-radius: .5rem; box-shadow: 0 0 0 1px #0002; padding: .8rem .9rem 1rem }
  .claude { width: 100%; max-width: 34rem; background: #E6E6E3; border-radius: .8rem; padding: .7rem; display: grid; gap: .5rem; color: #1F1F1F; font-size: .9rem; line-height: 1.42; box-shadow: 0 .7rem 1.8rem #0003 }
  .claude > div { background: #FFF; border-radius: .6rem; padding: .75rem .85rem } .claude > div:first-child { display: flex; gap: .6rem } .claude div > svg { flex: none; width: 1.05rem; height: 1.05rem; margin-top: .1rem }
  .claude footer { display: flex; justify-content: space-between; align-items: center; margin-top: .6rem } .claude em { font: 400 1.35rem/1 Inter, sans-serif }
  .switch { width: 2.9rem; height: 1.6rem; padding: 0; border-radius: 1rem; background: #0A7AFF } .switch::before { content: ""; position: absolute; right: .13rem; top: .13rem; width: 1.34rem; height: 1.34rem; border-radius: 50%; background: #FFF; box-shadow: 0 1px 2px #0004 }
  .send { background: #C96442; color: #FFF; padding: .2rem .62rem; font-weight: 600 }
  .app { position: relative; width: 100%; max-width: 38rem; box-shadow: 0 .7rem 1.8rem #0004; border-radius: .35rem } .app img { display: block; width: 100%; border-radius: .35rem }
  .ring { position: absolute; border: .19rem solid #7DC7FF; border-radius: .4rem; box-shadow: 0 0 0 .16rem #050608 }

  dl > div { display: grid; grid-template-columns: minmax(0, 23rem) minmax(0, 1fr); gap: .3rem 3rem; padding: .85rem 0; border-bottom: 1px solid var(--line); break-inside: avoid } dl { margin-top: 1rem } dt { font-weight: 600 } dd { color: var(--soft) }
  .two { break-inside: avoid; display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 2rem 3rem; border-top: 0 !important } .two h2, .test h2 { font-size: 1.3rem } .two p { margin-top: .6rem; color: var(--soft) }
  .like a { display: inline-block; margin: .1rem 1.6rem .1rem 0; padding: .3rem 0; color: var(--blue); font-weight: 600; text-underline-offset: .2rem }
  .test { break-inside: avoid; margin: 2.4rem 0 0; padding: 1.6rem 1.6rem 1.5rem !important; background: var(--panel); border-top: 0 !important } .test ol { counter-reset: n; margin-top: .8rem }
  .test li { counter-increment: n; position: relative; padding: .35rem 0 .35rem 1.6rem } .test li::before { content: counter(n); position: absolute; left: 0; color: var(--blue); font-weight: 600 }
  .end { color: var(--soft); font-size: .88rem; padding: 2rem 0 3rem }

  @media (max-width: 62rem) { header .goal { position: static; width: min(100% - 2rem, 68rem); margin: 2rem auto 0 } header .goal div { border-radius: .6rem } header .goal img { height: auto } header .say { width: 100% } }
  @media (max-width: 46rem) { .block, dl > div, .two { grid-template-columns: minmax(0, 1fr) } .show { padding: 1.5rem .9rem } .panes { grid-template-columns: minmax(0, 1fr) } .panes ul { display: none } .drag { gap: .5rem } .drag > svg { width: 3.6rem } }
  @page { size: A4; margin: 14mm 14mm 17mm }
  @media print {
    :root { color-scheme: light !important } html { font-size: 12.4px } nav { display: none } main, header > div:first-child { width: 100% }
    header { padding: 0 0 1.4rem } header .say { width: 27rem } header .goal { position: absolute; left: 30rem; right: 0; top: .3rem; bottom: 1.6rem; width: auto; margin: 0 } header .goal div { border-radius: .6rem } header .goal img { height: 100%; object-position: 88% 0 }
    main > section { padding-top: 1.7rem } .start { break-inside: avoid } .block, .two { grid-template-columns: minmax(0, 20rem) minmax(0, 1fr); gap: 1.2rem 1.8rem; padding: 1.05rem 0 } .two { grid-template-columns: repeat(2, minmax(0, 1fr)) } .show { padding: 1.2rem; gap: .9rem }
    dl > div { grid-template-columns: minmax(0, 20rem) minmax(0, 1fr); gap: 1.8rem; padding: .7rem 0 } .panes { grid-template-columns: 9.6rem minmax(0, 1fr) } .panes ul { display: block } .test { margin-top: 1.2rem; padding: 1.2rem 1.6rem !important } .end { padding: 1rem 0 0 }
  }`;

function page() {
  let n = 0;
  const parts = words(), id = i => `part-${i + 1}`;
  const step = ([title, text, , , more]) => `<li data-n="${++n}"><h3>${title}</h3><p>${text}</p>${more ? `<p class="more">${more}</p>` : ''}</li>`;
  /** Steps without a drawing go with the next one that has a drawing. */
  function blocks(steps) {
    const out = [];
    let group = [];
    for (const one of steps) {
      group.push(one);
      if (one[2]) { out.push(group); group = []; }
    }
    if (group.length) out.push(group);
    return out.map(g => { const drawn = g.find(s => s[2]); return `<div class="block"><ol class="steps">${g.map(step).join('')}</ol>${drawn ? `<div class="show" role="img" aria-label="${drawn[3]}">${drawn[2]}</div>` : ''}</div>`; });
  }
  /** The heading of a part stays on one page with its first step. */
  const part = (p, i, [first, ...rest] = blocks(p.steps)) => `<section id="${id(i)}"><div class="start"><h2>${p.title}</h2>${p.about ? `<p>${p.about}</p>` : ''}${first}</div>${rest.join('')}</section>`;
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Install ${name}</title>
<meta name="claude:search" content="How to install the Mac app ${name} ${version} and make a first video with it, for somebody who has never seen it. More than twenty steps with a drawing of every window: the download, the warning from macOS, connecting your own Claude, the permissions, a first recording and a first cut. Black on white, or the other way round at night. Also called the install guide.">
<meta name="viewport" content="width=device-width, initial-scale=1">
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600&display=swap">
<style>${css}</style>
</head>
<body>
<header>
  <div><div class="say">
    <img class="mark" src="${icon}" alt="">
    <h1>Install ${name}, and make your first video</h1>
    <p>${name} records your screen, your face and your voice. You say what you think of a cut, and Claude makes the next one. It is free, and you don't have to subscribe to use it. Here is every step, with a drawing of each window. A ring shows what to press.</p>
    <h2>What you need</h2>
    <ul><li>A Mac with macOS 14 Sonoma or later. It can have an Apple chip or an Intel chip.</li><li>The password of that Mac.</li><li>A Claude account. A free one works too, with a lower limit.</li><li>The file ${file}. The newest one is always on <a href="${links.GitHub}/releases/latest" target="_blank" rel="noopener">GitHub</a>.</li></ul>
  </div></div>
  <div class="goal"><div><img src="${inline(path.join(pieces, 'goal.jpg'))}" alt="The Directing room of ${name}, with a video on the left and notes on the right."></div><p>This is where you end up. The person in the picture is made with AI.</p></div>
</header>
<nav aria-label="The parts">${parts.map((p, i) => `<a href="#${id(i)}">${p.title}</a>`).join('')}<a href="#help">If something goes differently</a></nav>
<main>${parts.map((p, i) => part(p, i)).join('')}${ending.replace('<section>', '<section id="help">')}</main>
</body>
</html>
`;
}

(async () => {
  const browser = await chromium.launch();
  const [, , stills] = process.argv;
  if (stills) {
    const tab = await browser.newPage();
    const save = async (from, out, wide, x, y, w, h, to) => {
      const source = ['png', 'jpg'].map(end => path.join(stills, `${from}.${end}`)).find(f => fs.existsSync(f));
      if (!source) return console.log(`not there: ${from}`);
      const data = await tab.evaluate(async ([src, wide, x, y, w, h, to]) => {
        const picture = new Image();
        picture.src = src;
        await picture.decode();
        const s = picture.width / wide, canvas = document.createElement('canvas');
        canvas.width = Math.min(to, Math.round(w * s));
        canvas.height = Math.round(canvas.width * h / w);
        const pen = canvas.getContext('2d');
        pen.imageSmoothingQuality = 'high';
        pen.drawImage(picture, x * s, y * s, w * s, h * s, 0, 0, canvas.width, canvas.height);
        return canvas.toDataURL('image/jpeg', .9);
      }, [inline(source), wide, x, y, w, h, to]);
      fs.writeFileSync(path.join(pieces, `${out}.jpg`), Buffer.from(data.split(',')[1], 'base64'));
      console.log(`design/guide/pieces/${out}.jpg`);
    };
    fs.mkdirSync(pieces, { recursive: true });
    for (const [key, [from, wide, ...rest]] of Object.entries(cuts)) await save(from, key, wide, ...rest, 1500);
    await save('app-direct-05-notes', 'goal', 1320, 0, 0, 1320, 911, 1800);
    await tab.close();
  }

  // The app icon, without the empty edge that Apple wants around it.
  const tab = await browser.newPage({ viewport: { width: 128, height: 128 }, deviceScaleFactor: 2 });
  await tab.setContent(`<style>*{margin:0}</style><div style="width:128px;height:128px;overflow:hidden;position:relative"><img src="${inline(path.join(root, 'assets', 'AppIcon-1024.png'))}" style="position:absolute;width:${128 * 1024 / 824}px;left:${-128 * 100 / 824}px;top:${-128 * 100 / 824}px"></div>`);
  await tab.evaluate(() => Promise.all([...document.images].map(i => i.decode())));
  icon = `data:image/png;base64,${(await tab.screenshot({ omitBackground: true })).toString('base64')}`;
  await tab.close();

  const html = page(), web = path.join(root, 'build', 'how-to-install.html');
  fs.mkdirSync(path.dirname(web), { recursive: true });
  fs.writeFileSync(web, html);
  console.log('build/how-to-install.html');

  const guide = await browser.newPage();
  // Everything it needs is in the page or on this computer, so it asks the internet for nothing.
  await guide.route('**/*', route => route.request().url().startsWith('http') ? route.abort() : route.continue());
  await guide.setContent(html);
  await guide.evaluate(() => Promise.all([document.fonts.ready, ...[...document.images].map(i => i.decode())]));
  await guide.pdf({ path: path.join(root, 'assets', 'installer', 'How to install.pdf'), preferCSSPageSize: true, printBackground: true, tagged: true, outline: true, displayHeaderFooter: true, headerTemplate: '<span></span>',
    footerTemplate: `<div style="width:100%;padding:0 14mm;font:8px Inter,Helvetica,Arial,sans-serif;color:#4C5563;display:flex;justify-content:space-between"><span>${name} ${version}, how to install</span><span><span class="pageNumber"></span> of <span class="totalPages"></span></span></div>` });
  console.log('assets/installer/How to install.pdf');
  await browser.close();
})();
