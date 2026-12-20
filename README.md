# Mkeys

Menu-bar app for macOS that keeps track of your keyboards.

- Lists every keyboard you plug in and how long it has been connected.
- Optional key-press count per keyboard. Only the count is stored, never which keys.
- Opens a board in the [mholic keyboard tool](https://mholic.com/kb/index.html) (VIA / Vial keymaps).
- Keyboard level from time connected and key presses; the name in the Statistics window gets an effect per level (can be turned off).
- Optional account: adds up the usage of several computers. Sign-in by a code sent to your email.
- Sends QMK source to mholic.com and receives Vial firmware for the board.
- Optional 한/영 typo repair: retype the last word in the other layout with a shortcut (default Shift+Delete).

Builds and the Windows version: https://mholic.com/kb/app.html

## Build

macOS 11 or later, Xcode command line tools.

```
cd mac && ./build.sh
```

Produces `mac/Mkeys.app` and `mac/Mkeys.dmg`. Without `SIGN_ID` the app is signed ad hoc, so
Input Monitoring and Accessibility have to be granted again after each rebuild.

## Permissions

- Input Monitoring: only when key counting is turned on.
- Accessibility: only for typo repair.

## Data

`data/words.gz` and `data/syl.txt` are the word and syllable lists used to decide whether a word
was typed in the wrong layout. They are built from public-domain texts and from the English
headwords of the Korean Wiktionary (via kaikki.org), licensed CC BY-SA 4.0.

`mac/fx/` holds particle textures from Kenney's Particle Pack (CC0, kenney.nl). See `mac/fx/LICENSE-kenney-particle-pack.txt`.
