# Security policy

Clipo records screens, faces and voices, so security problems are taken seriously.

## Supported versions

Only the latest version on the `main` branch receives security fixes.

## Reporting a vulnerability

Please **do not** open a public issue for a security problem.

1. Go to the repository's **Security** tab.
2. Click **Report a vulnerability**.
3. Describe the problem, how to reproduce it and what it could affect.

Is that button not there, or do you have no GitHub account? Use the [contact page of The Vermeulen Group](https://www.thevermeulengroup.com/contact) instead. Say that it is about security, and leave the details out until you get a reply.

You should get a first reply within seven days. Once a fix is ready, the report is credited unless you'd rather stay anonymous.

## What counts

Anything that breaks one of the app's promises:

- The app making a network connection
- Anything going to Claude other than the text described in [Privacy and security](docs/wiki/Privacy-and-Security.md), or going without the user pressing a button for it
- The add-on for the Claude app using anything outside its own folder, `~/Movies/.clipo-claude`, or doing anything else than passing on a question and an answer
- Claude being able to read files, run commands or change anything through the script for Claude Code
- The app looking at the clipboard without the user pressing a button for it
- Words in a recording, or a damaged file next to it, making the app do anything other than show a cut
- Writing anywhere other than the folder with the projects, `~/Movies/CaptureOnly` and `~/Movies/.clipo-claude`, or reading anything else than a clip or song that the user picked
- Changing or deleting anything in a picked folder that the app didn't make, or following a link out of it
- Changing or deleting the original of a clip or song
- Throwing away a recording without asking, or deleting one for good instead of moving it to the Bin
- Recordings readable by other accounts on the Mac
- Personal data such as user names, computer names or paths leaking into a recording or into the installer
- Keystrokes being logged, or mouse activity outside the recorded screen
- The camera or microphone turning on without the user choosing it
- Weakening of the App Sandbox or hardened runtime

## Design notes

The full list of protections is in [Privacy and security](docs/wiki/Privacy-and-Security.md).
