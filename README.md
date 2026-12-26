# Padlark

Padlark is a free, open source macOS menu bar app that turns the MacBook trackpad into a control pad while you hold a key: slide an edge for volume or brightness, tap a button for play/pause, draw a shape to run an action. It also adds a panel at the notch with the music player, a timer, a file shelf, notes, a terminal and more. Written in Swift.

Let go of the key and the trackpad is a normal trackpad again.

**[Download Padlark for Mac](https://github.com/imrajeshkr/padlark/releases/latest/download/Padlark.dmg)** (Apple silicon, macOS 14 or later). Then follow the [four install steps](#install).

[![Watch the one minute film: two hands on a laptop, one holding the Command key, one sliding along the edge of the trackpad while the screen shows Volume 83%](docs/images/film.jpg)](https://imrajeshkr.github.io/padlark/#film)

*Watch the film (one minute, with sound).*

> **This is new.** It was built and tested on one Mac: Apple silicon, macOS 27.3. Drawn shapes and per-app layouts have automated tests, but little real use so far. Padlark relies on private Apple frameworks, so a macOS update can break it.

## What it does

### Trackpad control pad

Hold left Command (you can choose another key or a combination) and:

- **Slide an edge.** Left is display brightness, right is volume, bottom is the position in the current track. Each edge can instead do keyboard brightness, scroll, zoom, switch apps, tabs or desktops, or undo/redo. There is a haptic tick per step, which you can turn off.
- **Tap a button.** Up to eight buttons along the bottom or top of the trackpad. The default three are Previous, Play/Pause and Next.
- **Draw a shape.** Teach a one-stroke shape by drawing it three times and give it an action. If a drawing matches nothing clearly, nothing happens.

Buttons and shapes can control media, take screenshots, open Mission Control, Spotlight, apps, files and links, press any keyboard shortcut, type text, or run an Apple Shortcut.

Each app can have its own layout, which switches as you change apps. There are templates to start from. Layouts can be saved to a file and shared; an imported layout shows what it would do before it is used.

Two-finger scrolling, clicks and keyboard shortcuts that use the same key keep working while you hold it.

![The lower half of the laptop: one finger draws a circle on the trackpad while the left Command key is held, and the same circle shows on the pad on the screen](docs/images/scene-shape.png)

### Island: a panel at the MacBook notch

Closed, it is the size of the notch and grows a little to show what is going on. Move the pointer there or click to open it. On a Mac without a notch it is a small black pill at the top of the screen.

![The top of the screen with the panel closed: the notch in the middle of the menu bar, a little wider while music plays, with small artwork and a progress ring on its left and moving bars on its right](docs/images/scene-notch.png)

![The top of the screen with the panel open below the notch, showing the music player: artwork, song title, position in the track, and previous, pause and next buttons](docs/images/scene-player.png)

- **Music:** what is playing, with artwork, a scrubber and controls, whichever app or browser tab it comes from, as long as that app reports it to macOS.
- **Timer:** drag a ruler, tap a preset or type a number, from 1 minute to 3 hours.
- **Keep awake and battery.**
- **Shelf:** drop files on the notch, drag them out later. It keeps references, not copies.
- **Notes:** plain text, saved as you type.
- **Terminal:** your own shell, in the panel. It starts when you first open it and ends when Padlark quits.
- **Color picker:** pick any colour on the screen, copy it as HEX, RGB or HSL, and find the recent ones again.
- **Stats:** processor, memory, disk and network, read only while you look at them.
- **Downloads, next meeting, Bluetooth devices, mirror:** off until you turn them on, because macOS asks for your permission. Next meeting has a Join button, devices show their batteries, and the mirror uses the camera only while it is open.
- **Short signs** for volume, brightness, charger, Caps Lock, headphones connecting, network lost or back, microphone or camera in use, and a screen recorder being open.

Every one of these has its own switch, and the whole Island can be turned off. Ready-made sets (Everyday, Developer, Minimal, Student, Designer) choose the switches for you, show what they would change first, and can be undone.

![The timer in the panel below the notch: 25 minutes set on a ruler, the time it ends, four presets and a Start button](docs/images/scene-timer.png)

![The shelf in the panel below the notch, holding a PDF, a photo and a text file](docs/images/scene-shelf.png)

![The terminal in the wider panel below the notch, after listing a folder and running a script](docs/images/scene-terminal.png)

In the pictures, Padlark's parts are its real views in their real places and proportions. The laptop, the screen around them and the content are made up (`Padlark --render-docs <folder>`).

## Requirements

- A Mac with Apple silicon and a built-in trackpad or Magic Trackpad. Intel Macs are not supported: the music part is built for Apple silicon only.
- macOS 14 or later is the build target. It has only been run on macOS 27.3, on one Mac.
- Xcode, only if you build it yourself. It has only been built with Xcode 27.3, and an older one may not be able to. The package needs Swift 6.0 or later.

## Install

1. [Download Padlark.dmg](https://github.com/imrajeshkr/padlark/releases/latest/download/Padlark.dmg) and open it.
2. Drag **Padlark** onto **Applications**.
3. Open the Terminal app, paste this line and press Return:

   ```sh
   xattr -dr com.apple.quarantine /Applications/Padlark.app && open /Applications/Padlark.app
   ```

   The Terminal shows no message. Padlark opens, and its icon appears in the menu bar.

4. Allow **Accessibility** when Padlark asks.

**What step 3 does.** macOS blocks apps that Apple has not checked, and that check needs a paid developer account, which Padlark does not have. The line removes the "downloaded" mark from this one app, so macOS opens it and its music part can load. Then it opens Padlark. It changes nothing else. Run it only if you trust this project. The code is all here, and you can build the app yourself instead.

If you saw "Padlark Not Opened", click **Done**, then do step 3. To update, quit Padlark and repeat the steps with the new download.

## Build from source

```sh
git clone https://github.com/imrajeshkr/padlark.git
cd padlark
scripts/install.sh
```

The script builds the app, signs it, copies it to `/Applications/Padlark.app` and opens it. Padlark appears in the menu bar and has no Dock icon.

**Keep permissions between rebuilds.** Without a signing certificate the script signs the app "ad hoc". That works, but macOS then sees each rebuild as a new app, and you must remove Padlark from the lists in System Settings > Privacy & Security and grant its permissions again. If you plan to rebuild, make a certificate once:

1. Open Keychain Access and choose Certificate Assistant > Create a Certificate.
2. Name it `Padlark Local`, Identity Type **Self Signed Root**, Certificate Type **Code Signing**.
3. Run `scripts/install.sh` again and click **Always Allow** when macOS asks about the key.

**Check what works on your Mac:**

```sh
/Applications/Padlark.app/Contents/MacOS/Padlark --selftest
```

This prints which trackpads, levels and system parts Padlark can read. It changes nothing.

**Uninstall:** quit Padlark from the menu bar, delete `/Applications/Padlark.app`, `~/Library/Application Support/Padlark` and `~/Library/Preferences/local.padlark.app.plist`, and remove Padlark from the lists in System Settings > Privacy & Security.

## Permissions, and why each is needed

| Permission | Why | When it is asked |
|---|---|---|
| Accessibility (called "System & App Protection Override" on macOS 27) | To notice the key you hold, keep the pointer still meanwhile, and press shortcuts for you | First launch. The control pad does not work without it |
| Input Monitoring | To see key and pointer events | Only if macOS reports it is missing |
| Automation (Music, Spotify) | To move the position in a track when the usual way fails | The first time that happens |
| Downloads folder | To list recent files and show downloads in progress | When you turn on Downloads |
| Calendar | To show your next meeting and its Join button | When you turn on Next meeting and click Allow |
| Bluetooth | To list connected devices and their batteries | When you turn on Bluetooth devices and click Allow |
| Camera | To show you the camera picture in Mirror. Nothing is recorded | The first time you open Mirror, once it is turned on |

Accessibility is a powerful permission: an app that has it can see and send keyboard and mouse input. The code that uses it is in [`InputGuard.swift`](Sources/Padlark/InputGuard.swift) and [`Keyboard.swift`](Sources/Padlark/Keyboard.swift).

## Privacy

- **No network requests.** Padlark has no accounts, analytics, crash reports or update checks. Links you open and meetings you join go to your browser. Programs you run in the terminal are your own and may use the network. The "network" sign and the Stats view read the connection's state and counters on your Mac.
- **What is stored:** in `~/Library/Application Support/Padlark/`, as plain JSON, `settings.json` (settings and layouts), `notes.json` (your notes), `shelf.json` (references to files on the shelf) and `colors.json` (picked colours). The timer is kept in the app's macOS preferences. None of it is encrypted, so do not put passwords in notes or in "Type text" buttons.
- **Keys:** Padlark sees key presses to tell a shortcut from holding the pad key. It does not store them. Its log records modifier keys and the kinds of action used, not what you type.
- **Microphone and camera:** for the sign it reads only whether they are in use. It never opens the microphone, and opens the camera only for Mirror.

## How it works

1. Apple's private MultitouchSupport framework reports finger positions, normalised to the trackpad's size.
2. An event tap watches for the key you hold, keeps the pointer still and filters clicks that belong to the pad.
3. The zone where a finger lands decides what it does until it lifts. A second finger cancels.
4. Shapes are matched with our own implementation of the published [$1 unistroke recognizer](https://depts.washington.edu/acelab/proj/dollar/index.html), without its rotation step, so direction matters.
5. What is playing comes from [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), run by the Perl that ships with macOS.

`Sources/PadCore` holds the gesture, shape and layout logic. `swift test` runs the tests. Most calls to Apple's private frameworks are in `Sources/CPrivate`; the terminal makes one more, in `ShellSession.swift`, so that programs in it do not inherit Padlark's permissions.

## Limits

- **It uses private Apple interfaces** for finger positions, haptics, display and keyboard brightness, Mission Control, show desktop and now playing. A macOS update can break any of them without warning.
- **It cannot be in the Mac App Store,** which allows only public interfaces.
- **It has been tested on one Mac.** Reports from others are welcome; please include the `--selftest` output.
- Brightness is meant for the built-in display. External displays are not supported.
- macOS still shows its own volume and brightness display as well.
- Screenshots, Spotlight, lock screen and desktop switching press the standard macOS shortcuts, so those must be on in System Settings > Keyboard.
- While the pad key is left Command, use right Command for a Command-click.
- To use fn as the pad key, set "Press Globe key to" to "Do Nothing" in System Settings > Keyboard.

## FAQ

### Can I control volume and brightness from the MacBook trackpad?
Yes. With Padlark, hold left Command and slide along the right edge for volume or the left edge for brightness.

### Is there a Dynamic Island for Mac?
Not from Apple. Dynamic Island is an iPhone feature. Padlark puts a panel at the MacBook notch, with music, a timer, files, notes, a terminal and short signs.

### Does it work on a Mac without a notch?
It is built to: the panel becomes a small black pill at the top centre of the screen. This has not been tried on such a Mac yet. The control pad does not depend on the notch.

### Does it work with a Magic Trackpad?
It is written to, and picks up trackpads as they connect. It has not been confirmed on one yet.

### Do scrolling, clicking and shortcuts still work while I hold the key?
Yes. Two-finger scrolling and clicks work, and pressing another key, such as C for Copy, turns the pad off until you let go.

### Can I use a key other than Command?
Yes: Command, Option, Control, Shift or fn, left, right or either side, or several together.

### Why does it need the Accessibility permission?
To notice the key you hold, keep the pointer still and press shortcuts for you. The pad cannot work without it.

### Is Padlark on the Mac App Store or Homebrew?
No. It uses private Apple interfaces, which the App Store does not allow, and Apple has not checked it, which needs a paid developer account. Download it from GitHub, or build it from source.

### Does it send any data anywhere?
No. Padlark makes no network requests. Programs you run in its terminal are your own and may use the network.

### Is it free?
Yes. It is free and open source, with nothing to buy.

## Who made this

Made by [Rajesh Kumar](https://github.com/imrajeshkr) ([LinkedIn](https://www.linkedin.com/in/rajesh-kumar-5531811b3)). If Padlark is useful to you, a star helps other people find it, and [a report of what breaks](https://github.com/imrajeshkr/padlark/issues/new) helps even more.

## Credits and licences

- Padlark is released under the [MIT License](LICENSE).
- [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), copyright (c) 2025 Jonas van den Berg and contributors, BSD 3-Clause. Included as source in [`vendor/mediaremote-adapter`](vendor/mediaremote-adapter) with its [licence](vendor/mediaremote-adapter/LICENSE).
- The shape matching follows the $1 unistroke method by Wobbrock, Wilson and Li (2007). The code is our own.

Padlark is an independent project, not affiliated with or endorsed by Apple Inc. Mac, MacBook, macOS, Magic Trackpad, Mission Control, Spotlight and Dynamic Island are trademarks of Apple Inc., registered in the U.S. and other countries and regions.
