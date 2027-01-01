// Draws the pictures around the app: the ones on GitHub and in the wiki (docs/assets), and the
// background of the installer window (assets/installer). They get the app's name from
// scripts/Info.plist, so after a change of name you only run this again.
//
// Design source only: the app does not need it. It uses Node, Playwright with Chromium, and the
// free font Inter. Run it from the project folder:
//
//     node design/pictures/draw-pictures.js
//
// The pictures of the app itself (directing-room.png, record-room.png and projects-room.png), the two
// frames of a finished video (video-full-size.jpg and video-short.jpg) and the thumbnail come from a test,
// see docs/assets/README.md. Put new ones there first, because they are in the pictures drawn here.
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const root = path.resolve(__dirname, '..', '..');
const assets = path.join(root, 'docs', 'assets');
const plist = fs.readFileSync(path.join(root, 'scripts', 'Info.plist'), 'utf8');
const name = plist.match(/<key>CFBundleName<\/key>\s*<string>([^<]+)<\/string>/)[1];
const inline = file => `data:image/${file.endsWith('.jpg') ? 'jpeg' : 'png'};base64,${fs.readFileSync(file).toString('base64')}`;
const icon = inline(path.join(root, 'assets', 'AppIcon-1024.png'));
const room = inline(path.join(assets, 'directing-room.png'));
const fullSize = inline(path.join(assets, 'video-full-size.jpg')), short = inline(path.join(assets, 'video-short.jpg')), thumbnail = inline(path.join(assets, 'thumbnail.jpg'));

const white = '#F0F0FA', ice = '#7DC7FF', red = '#FF4B44';
const font = `Inter, -apple-system, "Helvetica Neue", Arial, sans-serif`;

const style = `
  :root { --void: #050608; --deck: #0B0D11; --raised: #14171E; --white: ${white}; --soft: #9EA7B5; --dim: #6E7786;
          --line: rgba(240, 240, 250, .13); --edge: rgba(240, 240, 250, .26); --ice: ${ice}; --red: ${red}; }
  * { box-sizing: border-box; margin: 0; }
  html, body { background: transparent; }
  body { font-family: ${font}; color: var(--white); -webkit-font-smoothing: antialiased; }
  .page { position: relative; overflow: hidden; background: var(--void); }
  .page > * { position: absolute; }
  h1 { font-weight: 600; letter-spacing: -.022em; line-height: 1; white-space: nowrap; }
  .soft { color: var(--soft); }
  .label { font-size: 13px; font-weight: 500; letter-spacing: .16em; text-transform: uppercase; color: var(--ice); white-space: nowrap; }
  .facts { display: flex; align-items: center; gap: 16px; font-size: 14px; color: var(--soft); white-space: nowrap; }
  .facts i { width: 1px; height: 13px; background: var(--edge); }
  .icon { display: block; object-fit: cover; }
  .shot { border: 1px solid var(--edge); border-radius: 9px; overflow: hidden; background: #000; box-shadow: 0 30px 80px #000; }
  .shot img { display: block; width: 100%; }
  .frame { border: 1.5px solid var(--ice); border-radius: 4px; overflow: hidden; }
  .frame img { display: block; width: 100%; height: 100%; object-fit: cover; }
  svg { display: block; overflow: visible; }`;

/** The icon without the empty edge that Apple wants around it. */
const mark = size => `<div style="width:${size}px;height:${size}px;overflow:hidden;position:relative"><img src="${icon}" style="position:absolute;width:${size * 1024 / 824}px;left:${-size * 100 / 824}px;top:${-size * 100 / 824}px"></div>`;

/** A dial like the ones in the app: thin rings, small marks, and a part of it lit. */
function dial(w, h, x, y, r, from, to, lit) {
  const at = (deg, d) => [x + d * Math.cos(deg * Math.PI / 180), y + d * Math.sin(deg * Math.PI / 180)].map(v => v.toFixed(2)).join(' ');
  const arc = (d, a, b) => `M${at(a, d)}A${d} ${d} 0 ${b - a > 180 ? 1 : 0} 1 ${at(b, d)}`;
  let marks = '';
  for (let a = from; a <= to + .01; a += 1.5) {
    const long = Math.round((a - from) / 1.5) % 10 === 0;
    marks += `M${at(a, r - 10)}L${at(a, r - (long ? 26 : 17))}`;
  }
  return `<svg width="${w}" height="${h}" style="left:0;top:0" fill="none"><path d="${arc(r, from, to)}" stroke="${white}" stroke-opacity=".17"/>` +
    `<path d="${arc(r * .8, from, to)}" stroke="${white}" stroke-opacity=".07"/><path d="${marks}" stroke="${white}" stroke-opacity=".24"/>` +
    `<path d="${arc(r, lit[0], lit[1])}" stroke="${ice}" stroke-width="2.5" stroke-linecap="round"/></svg>`;
}

/** A frame of a finished video. */
const frame = (picture, x, y, w, h) => `<div class="frame" style="left:${x}px;top:${y}px;width:${w}px;height:${h}px"><img src="${picture}"></div>`;

/** The four corners of a viewfinder around a place. */
function corners(x, y, w, h, arm = 16) {
  const one = (cx, cy, dx, dy) => `M${cx} ${cy + dy * arm}V${cy}H${cx + dx * arm}`;
  return one(x, y, 1, 1) + one(x + w, y, -1, 1) + one(x, y + h, 1, -1) + one(x + w, y + h, -1, -1);
}

/** Record once, get separate files, direct, and get it ready to post. */
function workflow() {
  const soft = '#9EA7B5', words = (x, y, rows, look) => rows.map((row, i) => `<text x="${x}" y="${y + i * (look.step || 22)}" fill="${look.fill || soft}" font-size="${look.size}" font-weight="${look.weight || 400}" text-anchor="${look.anchor || 'start'}">${row}</text>`).join('');
  const head = (x, text) => `<text x="${x}" y="58" fill="${ice}" font-size="14" font-weight="500" letter-spacing="2.2" text-anchor="middle">${text}</text>`;
  const box = (x, y, w, h) => `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="4" fill="#0B0D11" stroke="${white}" stroke-opacity=".26" stroke-width="1.5"/>`;
  const file = (y, a, b) => box(286, y, 236, 62) + words(306, y + 28, [a], { fill: white, size: 17, weight: 600 }) + words(306, y + 49, [b], { size: 15 });
  const place = (y, a, b) => box(924, y, 246, 40) + words(940, y + 25.5, [a], { fill: white, size: 15.5, weight: 600 }) + words(1154, y + 25, [b], { size: 14, anchor: 'end' });
  const arrow = x => `<path d="M${x} 235h54M${x + 46} 228l9 7l-9 7" fill="none" stroke="${ice}" stroke-width="1.8"/>`;
  return `
    <svg width="1200" height="440" style="left:0;top:0">
      ${head(115, '1. RECORD')}
      <path d="${corners(30, 90, 170, 290, 26)}" fill="none" stroke="${white}" stroke-opacity=".6" stroke-width="2"/>
      <circle cx="115" cy="190" r="40" fill="none" stroke="${white}" stroke-width="3"/><circle cx="115" cy="190" r="28" fill="${red}"/>
      ${words(115, 276, ['One take'], { fill: white, size: 21, weight: 600, anchor: 'middle' })}
      ${words(115, 304, ['Space to start,', 'Space to stop'], { size: 15.5, anchor: 'middle' })}
      ${arrow(216)}
      ${head(404, '2. SEPARATE FILES')}
      ${file(90, 'Screen', 'Silent, without pointer')}
      ${file(166, 'Face and voice', 'Together, in sync')}
      ${file(242, 'Mouse and clicks', 'With the time of each')}
      ${file(318, 'Timing', 'How they line up')}
      ${arrow(538)}
      ${head(726, '3. DIRECT')}
      ${words(712, 262, ['Full size,', 'shorts, or both'], { fill: white, size: 17, weight: 600 })}
      ${words(712, 318, ['You say what you', 'think. Claude', 'makes the cut.'], { size: 14.5, step: 20 })}
      ${arrow(853)}
      ${head(1047, '4. READY TO POST')}
      ${place(240, '1 YouTube', 'Title, text and tags')}
      ${place(290, '2 Substack', 'Post or article')}
      ${place(340, '3 X', 'Four posts')}
    </svg>
    ${frame(fullSize, 614, 90, 224, 126)}${frame(short, 614, 239, 80, 141)}${frame(thumbnail, 924, 90, 246, 138)}`;
}

/** The picture that a link shows. GitHub wants 1280 x 640, a web page 1200 x 630. */
function social(w, h) {
  return [w, h, 1, `
    ${dial(w, h, w - 200, h + 50, 570, 180, 360, [188, 206])}
    <div class="shot" style="left:${w - 700}px;top:92px;width:940px;-webkit-mask-image:linear-gradient(#000 72%, transparent 88%)"><img src="${room}"></div>
    <div style="left:72px;top:120px">${mark(96)}</div>
    <h1 style="left:69px;top:252px;font-size:84px">${name}</h1>
    <p class="soft" style="left:72px;top:360px;width:400px;font-size:25px;line-height:1.4">Record once. Say what you think. Claude makes the cut.</p>
    <div class="facts" style="left:72px;top:${h - 110}px;font-size:17px">Free for Mac<i></i>By Benjamin Vermeulen</div>`];
}

const pages = {
  'docs/assets/banner.png': [1280, 400, 2, `
    ${dial(1280, 400, 1010, 470, 430, 180, 360, [205, 232])}
    <div class="shot" style="left:640px;top:58px;width:704px;-webkit-mask-image:linear-gradient(#000 70%, transparent 98%)"><img src="${room}"></div>
    <div style="left:64px;top:74px">${mark(74)}</div>
    <h1 style="left:62px;top:176px;font-size:66px">${name}</h1>
    <p class="soft" style="left:64px;top:256px;width:540px;font-size:20px;line-height:1.42">Record your screen, face and voice once.<br>Say what you think. Claude makes the cut.</p>
    <div class="facts" style="left:64px;top:342px">Full-size video<i></i>Shorts<i></i>Ready to post<i></i>Free for Mac</div>`],

  'docs/assets/wiki-header.png': [1280, 320, 2, `
    ${dial(1280, 320, 1080, 330, 250, 180, 360, [206, 246])}
    <svg width="1280" height="320" style="left:0;top:0" fill="none"><path d="${corners(1000, 190, 160, 92, 22)}" stroke="${white}" stroke-width="3"/><circle cx="1080" cy="236" r="9" fill="${red}"/></svg>
    <div style="left:64px;top:106px">${mark(108)}</div>
    <div class="label" style="left:204px;top:116px">Documentation</div>
    <h1 style="left:201px;top:144px;font-size:62px">${name} wiki</h1>`],

  'docs/assets/how-it-works.png': [1280, 640, 2, (() => {
    const files = [['Recording.mov', 'The screen. Silent, no pointer.'], ['Recording.webcam.mov', 'Your face and your voice, in sync.'],
      ['Recording.cursor.json', 'Pointer and clicks, timed.'], ['Recording.webcam.json', 'How they line up.']];
    const top = 212, high = 74, gap = 14, x = 338, wide = 500, middle = top + (high * 4 + gap * 3) / 2;
    const out = [['Full-size video', '1920 × 1080', 244, 137, top + 68.5, fullSize], ['Shorts', '1080 × 1920', 84, 150, 2 * middle - top - 75, short]];
    return `
      <div class="label" style="left:64px;top:58px">How it works</div>
      <h1 style="left:62px;top:88px;font-size:50px">One take. Separate files. Any video.</h1>
      <svg width="1280" height="640" style="left:0;top:0" fill="none" stroke="${ice}" stroke-width="1.5">
        ${files.map((_, i) => `<path d="M212 ${middle}H275V${top + i * (high + gap) + high / 2}H${x}"/>`).join('')}
        ${out.map(o => `<path d="M${x + wide} ${middle}H898V${o[4]}H972"/>`).join('')}
      </svg>
      <div style="left:84px;top:${middle - 64}px">${mark(128)}</div>
      <div style="left:64px;top:${middle + 80}px;width:168px;text-align:center;font-size:19px;font-weight:600">${name}</div>
      <div class="soft" style="left:44px;top:${middle + 108}px;width:208px;text-align:center;font-size:15px">Space to start and stop</div>
      ${files.map((f, i) => `<div style="left:${x}px;top:${top + i * (high + gap)}px;width:${wide}px;height:${high}px;border:1px solid var(--edge);border-radius:4px;background:var(--deck);padding:14px 20px">
        <div style="font-size:18px;font-weight:600">${f[0]}</div><div class="soft" style="font-size:15px;margin-top:4px">${f[1]}</div></div>`).join('')}
      ${out.map((o, i) => `${frame(o[5], 972, o[4] - o[3] / 2, o[2], o[3])}
        <div style="left:${i === 0 ? 972 : 1076}px;top:${i === 0 ? o[4] + 79 : o[4] - 24}px;font-size:18px;font-weight:600;white-space:nowrap">${o[0]}</div>
        <div class="soft" style="left:${i === 0 ? 1112 : 1076}px;top:${i === 0 ? o[4] + 81 : o[4] + 2}px;font-size:15px;white-space:nowrap">${o[1]}</div>`).join('')}
      <svg width="1280" height="640" style="left:0;top:0" fill="${ice}">${files.map((_, i) => `<circle cx="${x}" cy="${top + i * (high + gap) + high / 2}" r="4"/>`).join('')}${out.map(o => `<circle cx="972" cy="${o[4]}" r="4"/>`).join('')}</svg>
      <div class="soft" style="left:64px;top:584px;font-size:15px">Your recording never changes. Every cut and every video is a new file, on your Mac.</div>`;
  })()],

  'docs/assets/workflow.png': [1200, 440, 2, workflow()],
  'docs/assets/social-preview.png': social(1280, 640),
  'docs/assets/social-preview-web.png': social(1200, 630),
};

/** The installer window. Light, because Finder writes the names under the icons in dark letters.
 *  The places must match scripts/make-dmg.sh: the app at 170, 160, Applications at 490, 160,
 *  How to install at 520, 300, and the links in a row at 450. */
const installer = `
  <div class="page" style="width:660px;height:560px;background:linear-gradient(#FFFFFF, #EDEFF3);color:#0B0D11">
    <h1 style="left:0;width:660px;top:30px;text-align:center;font-size:27px">${name}</h1>
    <p style="left:0;width:660px;top:67px;text-align:center;font-size:14px;color:#4C5563">Drag ${name} onto Applications to install</p>
    <svg width="660" height="560" style="left:0;top:0" fill="none" stroke="#1E6FB0">
      <path d="M264 160H394" stroke-width="2.5"/><path d="M383 149L396 160L383 171" stroke-width="2.5"/>
      <path d="M408 300H452" stroke-width="2"/><path d="M444 292L453 300L444 308" stroke-width="2"/>
      <path d="M60 240.5H600M60 372.5H600" stroke="#0B0D11" stroke-opacity=".13"/>
    </svg>
    <div style="left:80px;top:270px;font-size:15px;font-weight:600">Opening it for the first time?</div>
    <div style="left:80px;top:294px;font-size:13px;line-height:20px;color:#4C5563">macOS asks you to allow it once.<br>The guide shows you where to click.</div>
    <div style="left:0;width:660px;top:386px;text-align:center;font-size:14px;font-weight:600">Enjoying it? Follow or subscribe, or help improve it on GitHub.</div>
    <div style="left:0;width:660px;bottom:13px;text-align:center;font-size:11px;color:#4C5563">Free, and you don't have to subscribe. Built fully with AI by Benjamin Vermeulen  ·  The Vermeulen Group</div>
  </div>`;

/** Ice blue, because it has to stand out on a white page and on a black one. */
const button = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 300 56" width="300" height="56" role="img" aria-label="Download for macOS">
<rect width="300" height="56" rx="4" fill="${ice}"/>
<g fill="none" stroke="#050608" stroke-width="2.6" stroke-linecap="square"><path d="M36 16 V36"/><path d="M28 29 L36 37 L44 29"/><path d="M26 42 H46"/></g>
<text x="62" y="35" fill="#050608" font-family="Inter, -apple-system, 'Helvetica Neue', Arial, sans-serif" font-size="19" font-weight="600">Download for macOS</text>
</svg>
`;

(async () => {
  const browser = await chromium.launch();
  async function draw(file, width, height, scale, html) {
    const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: scale });
    await page.setContent(`<style>${style}</style>${html}`);
    await page.evaluate(() => Promise.all([document.fonts.ready, ...[...document.images].map(i => i.decode())]));
    await page.screenshot({ path: path.join(root, file) });
    await page.close();
    console.log(file);
  }
  for (const [file, [w, h, scale, inside]] of Object.entries(pages)) {
    await draw(file, w, h, scale, `<div class="page" style="width:${w}px;height:${h}px">${inside}</div>`);
  }
  await draw('assets/installer/background.png', 660, 560, 1, installer);
  await draw('assets/installer/background@2x.png', 660, 560, 2, installer);
  await browser.close();
  fs.writeFileSync(path.join(assets, 'download-button.svg'), button);
  console.log('docs/assets/download-button.svg');
})();
